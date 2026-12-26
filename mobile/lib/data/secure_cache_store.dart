import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class DashboardCacheStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// What an encode function gives [BackgroundCacheStore.writeInBackground]:
/// the [text] to store, or null to leave what's stored as it is, and a
/// [result] for the caller either way.
typedef CacheEncoding<R> = ({String? text, R result});

/// A [DashboardCacheStore] that turns a large value into text and encrypts
/// it on a background isolate, and decrypts and decodes it there too, so
/// saving or loading the whole history doesn't hold up the screen.
abstract interface class BackgroundCacheStore implements DashboardCacheStore {
  /// Stores what [encode] makes of [value] under [key] (nothing when it
  /// gives no text) and returns its result. [encode] runs on another
  /// isolate where the platform has them, so it must be a top-level or
  /// static function that only uses [value].
  Future<R> writeInBackground<T, R>(
    String key,
    T value,
    CacheEncoding<R> Function(T value) encode,
  );

  /// What [decode] makes of the text stored under [key]; null when nothing
  /// is stored. [decode] runs like [writeInBackground]'s encode, and an
  /// error it throws comes back to the caller.
  Future<R?> readInBackground<R>(String key, R Function(String text) decode);
}

/// Small secrets kept in the platform's secure storage (Android Keystore,
/// iOS Keychain): the cache encryption key and the Supabase session.
abstract interface class SecureKeyStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

class PlatformSecureKeyStore implements SecureKeyStore {
  PlatformSecureKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Stores large cache payloads in preferences after AES-256-GCM encryption.
/// The encryption key itself stays in the platform's secure key store.
///
/// Each value is stored as `{"v": 1, "nonce", "ciphertext", "mac"}` (base64),
/// with the preference key as associated data. Encrypting and decrypting
/// run on a background isolate for [writeInBackground], [readInBackground]
/// and any value longer than [inlineLimit]; the stored format is the same
/// either way, so what earlier versions stored still reads.
class SecureDashboardCacheStore implements BackgroundCacheStore {
  SecureDashboardCacheStore({
    SecureKeyStore? keyStore,
    SharedPreferences? preferences,
  }) : _keyStore = keyStore ?? PlatformSecureKeyStore(),
       // ignore: prefer_initializing_formals
       _preferences = preferences;

  static const _keyName = 'money_master.cache_encryption_key.v1';

  /// Values up to this many characters are encrypted and decrypted right
  /// away (the offline queue, usually): starting an isolate would take
  /// longer than the work.
  static const inlineLimit = 32 * 1024;

  final SecureKeyStore _keyStore;
  final SharedPreferences? _preferences;
  final AesGcm _cipher = AesGcm.with256bits();
  SecretKey? _secretKey;
  Future<SecretKey>? _keyFuture;

  /// The latest write or delete of each key, settled. Each one waits for
  /// the one before it, so they land in the order they were made even when
  /// a long value is encrypted on another isolate (the offline queue
  /// relies on its last write winning).
  final Map<String, Future<void>> _lastChange = {};

  @override
  Future<String?> read(String key) {
    return _open(key, _sameText, inBackground: null);
  }

  @override
  Future<R?> readInBackground<R>(String key, R Function(String text) decode) {
    return _open(key, decode, inBackground: true);
  }

  /// Reads and decrypts [key], then [decode]s it; on a background isolate
  /// when [inBackground] is true, or when it's null and the value is long.
  Future<R?> _open<R>(
    String key,
    R Function(String text) decode, {
    required bool? inBackground,
  }) async {
    final prefs = _preferences ?? await SharedPreferences.getInstance();
    final encoded = prefs.getString(key);
    if (encoded == null || encoded.isEmpty) return null;

    // Outside the decryption on purpose: if the platform key store can't be
    // read right now (a Keystore hiccup), the stored value is fine and must
    // not be deleted. The error goes to the caller, and a later read
    // tries again. Only a value that can't be decrypted is removed.
    final secretKey = await _loadKey();
    final job = _OpenJob<R>(
      stored: encoded,
      keyBytes: await secretKey.extractBytes(),
      aad: utf8.encode(key),
      decode: decode,
    );
    final background = inBackground ?? encoded.length > inlineLimit;
    final opened = background
        ? await compute(_openStored<R>, job)
        : await _openStored(job);
    if (!opened.readable) {
      await prefs.remove(key);
      return null;
    }
    return opened.value;
  }

  @override
  Future<void> write(String key, String value) {
    return _seal(key, value, _asStoredText, inBackground: null);
  }

  @override
  Future<R> writeInBackground<T, R>(
    String key,
    T value,
    CacheEncoding<R> Function(T value) encode,
  ) {
    return _seal(key, value, encode, inBackground: true);
  }

  /// Encodes [value] and encrypts it, then stores it under [key]; on a
  /// background isolate when [inBackground] is true, or when it's null and
  /// the value is a long string.
  Future<R> _seal<T, R>(
    String key,
    T value,
    CacheEncoding<R> Function(T value) encode, {
    required bool? inBackground,
  }) {
    return _inOrder(key, () async {
      final prefs = _preferences ?? await SharedPreferences.getInstance();
      final secretKey = await _loadKey();
      final job = _SealJob<T, R>(
        value: value,
        encode: encode,
        keyBytes: await secretKey.extractBytes(),
        nonce: _cipher.newNonce(),
        aad: utf8.encode(key),
      );
      final background =
          inBackground ?? (value is String && value.length > inlineLimit);
      final sealed = background
          ? await compute(_sealValue<T, R>, job)
          : await _sealValue(job);
      final stored = sealed.stored;
      if (stored != null) await prefs.setString(key, stored);
      return sealed.result;
    });
  }

  @override
  Future<void> delete(String key) {
    return _inOrder(key, () async {
      final prefs = _preferences ?? await SharedPreferences.getInstance();
      await prefs.remove(key);
    });
  }

  /// Runs [change] to [key] once the change before it has finished.
  Future<R> _inOrder<R>(String key, Future<R> Function() change) {
    final previous = _lastChange[key];
    final result = previous == null
        ? change()
        : previous.then<R>((_) => change());
    _lastChange[key] = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<SecretKey> _loadKey() async {
    final existing = _secretKey;
    if (existing != null) return existing;
    // Memoize the in-flight load/create so concurrent read()/write() calls
    // on first run await the same key instead of racing to each generate
    // and persist their own, which would leave one caller silently unable
    // to decrypt what the other wrote. A load that fails isn't kept, so the
    // next call tries again instead of failing for the rest of the session.
    final future = _keyFuture ??= _loadOrCreateKey();
    try {
      return await future;
    } catch (_) {
      if (identical(_keyFuture, future)) _keyFuture = null;
      rethrow;
    }
  }

  Future<SecretKey> _loadOrCreateKey() async {
    final encoded = await _keyStore.read(_keyName);
    if (encoded != null && encoded.isNotEmpty) {
      final key = SecretKey(base64Decode(encoded));
      _secretKey = key;
      return key;
    }

    final key = await _cipher.newSecretKey();
    final bytes = await key.extractBytes();
    await _keyStore.write(_keyName, base64Encode(bytes));
    _secretKey = key;
    return key;
  }
}

/// The stored format's version, in each value's `v`.
const _storedVersion = 1;

/// What [_sealValue] needs: everything is copied to the isolate it runs on.
class _SealJob<T, R> {
  const _SealJob({
    required this.value,
    required this.encode,
    required this.keyBytes,
    required this.nonce,
    required this.aad,
  });

  final T value;
  final CacheEncoding<R> Function(T value) encode;
  final List<int> keyBytes;
  final List<int> nonce;
  final List<int> aad;
}

/// Encodes and encrypts [job]'s value: the text to store (null when the
/// encoding gave none) and the encoding's result.
Future<({String? stored, R result})> _sealValue<T, R>(
  _SealJob<T, R> job,
) async {
  final encoding = job.encode(job.value);
  final text = encoding.text;
  if (text == null) return (stored: null, result: encoding.result);

  final cipher = AesGcm.with256bits();
  final secretBox = await cipher.encrypt(
    utf8.encode(text),
    secretKey: SecretKey(job.keyBytes),
    nonce: job.nonce,
    aad: job.aad,
  );
  final stored = jsonEncode({
    'v': _storedVersion,
    'nonce': base64Encode(secretBox.nonce),
    'ciphertext': base64Encode(secretBox.cipherText),
    'mac': base64Encode(secretBox.mac.bytes),
  });
  return (stored: stored, result: encoding.result);
}

/// What [_openStored] needs: everything is copied to the isolate it runs on.
class _OpenJob<R> {
  const _OpenJob({
    required this.stored,
    required this.keyBytes,
    required this.aad,
    required this.decode,
  });

  final String stored;
  final List<int> keyBytes;
  final List<int> aad;
  final R Function(String text) decode;
}

/// Decrypts [job]'s stored value and decodes it. Not readable when it can't
/// be decrypted (another key, an older format, or damaged), so the caller
/// removes it; an error from decode is the caller's.
Future<({bool readable, R? value})> _openStored<R>(_OpenJob<R> job) async {
  final String text;
  try {
    final envelope = jsonDecode(job.stored);
    if (envelope is! Map || envelope['v'] != _storedVersion) {
      return (readable: false, value: null);
    }

    final secretBox = SecretBox(
      base64Decode(envelope['ciphertext'].toString()),
      nonce: base64Decode(envelope['nonce'].toString()),
      mac: Mac(base64Decode(envelope['mac'].toString())),
    );
    final cipher = AesGcm.with256bits();
    final clearBytes = await cipher.decrypt(
      secretBox,
      secretKey: SecretKey(job.keyBytes),
      aad: job.aad,
    );
    text = utf8.decode(clearBytes);
  } catch (_) {
    return (readable: false, value: null);
  }
  return (readable: true, value: job.decode(text));
}

String _sameText(String text) => text;

CacheEncoding<void> _asStoredText(String value) => (text: value, result: null);

class MemoryDashboardCacheStore implements BackgroundCacheStore {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  /// Encodes right away: nothing to keep off the screen's isolate here, and
  /// widget tests can't wait for another isolate.
  @override
  Future<R> writeInBackground<T, R>(
    String key,
    T value,
    CacheEncoding<R> Function(T value) encode,
  ) async {
    final encoding = encode(value);
    final text = encoding.text;
    if (text != null) _values[key] = text;
    return encoding.result;
  }

  @override
  Future<R?> readInBackground<R>(
    String key,
    R Function(String text) decode,
  ) async {
    final text = _values[key];
    return text == null ? null : decode(text);
  }
}

class MemorySecureKeyStore implements SecureKeyStore {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}
