import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/data/secure_session_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'sb-abcdefgh-auth-token';
const _session = '{"access_token":"a","refresh_token":"r"}';

void main() {
  test('uses the same key as supabase_flutter', () {
    expect(supabaseSessionKey('https://abcdefgh.supabase.co'), _key);
  });

  test('a session saved in plain preferences by an older version is moved '
      'to secure storage, so updating keeps you signed in', () async {
    SharedPreferences.setMockInitialValues({_key: _session});
    final secure = MemorySecureKeyStore();
    final storage = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: secure,
    );

    await storage.initialize();

    expect(await storage.hasAccessToken(), isTrue);
    expect(await storage.accessToken(), _session);
    expect(await secure.read(_key), _session);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(_key), isFalse);
    expect(prefs.getBool(SecureSessionStorage.installMarkKey), isTrue);
  });

  test('a session already in secure storage is used', () async {
    SharedPreferences.setMockInitialValues({
      SecureSessionStorage.installMarkKey: true,
    });
    final secure = MemorySecureKeyStore();
    await secure.write(_key, _session);
    final storage = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: secure,
    );

    await storage.initialize();

    expect(await storage.accessToken(), _session);
  });

  test('a session left in the Keychain by an earlier install is not '
      'used', () async {
    // Deleting the app clears preferences but iOS keeps the Keychain.
    SharedPreferences.setMockInitialValues({});
    final secure = MemorySecureKeyStore();
    await secure.write(_key, _session);
    final storage = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: secure,
    );

    await storage.initialize();

    expect(await storage.hasAccessToken(), isFalse);
    expect(await secure.read(_key), isNull);
  });

  test('when secure storage cannot be read, the old copy is used and kept '
      'for the next launch; reading never throws', () async {
    SharedPreferences.setMockInitialValues({_key: _session});
    final storage = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: _BrokenKeyStore(),
    );

    await storage.initialize();

    expect(await storage.accessToken(), _session);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_key), _session);

    // With no old copy, it counts as signed out instead of failing the
    // app's start.
    SharedPreferences.setMockInitialValues({});
    final empty = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: _BrokenKeyStore(),
    );
    await empty.initialize();
    expect(await empty.hasAccessToken(), isFalse);
  });

  test('new sessions go to secure storage only, and signing out removes '
      'every copy', () async {
    SharedPreferences.setMockInitialValues({});
    final secure = MemorySecureKeyStore();
    final storage = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: secure,
    );
    await storage.initialize();

    await storage.persistSession(_session);

    final prefs = await SharedPreferences.getInstance();
    expect(await secure.read(_key), _session);
    expect(prefs.containsKey(_key), isFalse);
    expect(prefs.getBool(SecureSessionStorage.installMarkKey), isTrue);
    expect(await storage.accessToken(), _session);

    // A plain copy a failed move left behind goes on the next save.
    await prefs.setString(_key, 'old');
    await storage.persistSession(_session);
    expect(prefs.containsKey(_key), isFalse);

    await prefs.setString(_key, 'old');
    await storage.removePersistedSession();
    expect(await storage.hasAccessToken(), isFalse);
    expect(await secure.read(_key), isNull);
    expect(prefs.containsKey(_key), isFalse);

    // The next launch finds no session.
    final next = SecureSessionStorage(
      persistSessionKey: _key,
      secureStore: secure,
    );
    await next.initialize();
    expect(await next.hasAccessToken(), isFalse);
  });
}

class _BrokenKeyStore implements SecureKeyStore {
  @override
  Future<String?> read(String key) async => throw StateError('Keystore');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('Keystore');

  @override
  Future<void> delete(String key) async => throw StateError('Keystore');
}
