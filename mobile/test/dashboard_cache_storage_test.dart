import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/data/stored_snapshot.dart';
import 'package:money_master/models/money_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cacheKey = 'money_master.dashboard_cache.user-1';
const _checkedKey = '$_cacheKey.checked_at';
const _queueKey = 'money_master.mutation_queue.user-1';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('values encrypted on a background isolate read back either way, in '
      'the same stored format', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = SecureDashboardCacheStore(
      keyStore: MemorySecureKeyStore(),
      preferences: preferences,
    );
    // Long enough to be encrypted on a background isolate.
    final large = 'private finance ' * 4000;
    expect(large.length, greaterThan(SecureDashboardCacheStore.inlineLimit));

    await store.write('large', large);
    expect(await store.writeInBackground('encoded', 21, _twice), 42);

    expect(await store.read('large'), large);
    expect(await store.readInBackground('large', _length), large.length);
    expect(await store.read('encoded'), '21 21');
    expect(await store.readInBackground('encoded', _length), 5);
    expect(await store.readInBackground('missing', _length), isNull);
    expect(preferences.getString('large'), isNot(contains('private')));
    final envelope = jsonDecode(preferences.getString('encoded')!) as Map;
    expect(envelope['v'], 1);
    expect(envelope.keys, containsAll(['nonce', 'ciphertext', 'mac']));
  });

  test('changes to one key land in the order they were made, even when the '
      'first is encrypted on a background isolate', () async {
    final preferences = await SharedPreferences.getInstance();
    final store = SecureDashboardCacheStore(
      keyStore: MemorySecureKeyStore(),
      preferences: preferences,
    );
    final large = 'queued change ' * 4000;

    await Future.wait([
      store.write('queue', large),
      store.write('queue', 'short'),
    ]);
    expect(await store.read('queue'), 'short');

    await Future.wait([store.write('queue', large), store.delete('queue')]);
    expect(await store.read('queue'), isNull);
    expect(preferences.getString('queue'), isNull);
  });

  test('a cache saved by an earlier version still loads, and the next refresh '
      'saves it again with a fingerprint', () async {
    final preferences = await SharedPreferences.getInstance();
    final keyStore = MemorySecureKeyStore();
    final keyBytes = List<int>.generate(32, (index) => index * 7 % 256);
    await keyStore.write(
      'money_master.cache_encryption_key.v1',
      base64Encode(keyBytes),
    );
    final savedAt = DateTime(2026, 7, 10, 9);
    final legacy = jsonEncode({
      'version': 1,
      'saved_at': savedAt.toIso8601String(),
      'snapshot': _snapshot(amount: 10).toJson(),
    });
    await preferences.setString(
      _cacheKey,
      await _encryptedLikeBefore(legacy, keyBytes: keyBytes, key: _cacheKey),
    );

    final remote = _Remote(_snapshot(amount: 20));
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'user-1',
      staleAfter: const Duration(days: 1),
      clock: () => DateTime(2026, 7, 10, 12),
      cacheStore: SecureDashboardCacheStore(
        keyStore: keyStore,
        preferences: preferences,
      ),
    );

    final cached = await cache.fetchDashboard();
    expect(cached.transactions.first.amount, 10);
    expect(cached.transactions, hasLength(40));
    expect(cache.lastSyncedAt, savedAt);
    expect(remote.fetchCount, 0);

    await cache.refresh();
    await cache.close();
    final reread = SecureDashboardCacheStore(
      keyStore: keyStore,
      preferences: preferences,
    );
    final stored = decodeStoredSnapshot((await reread.read(_cacheKey))!)!;
    expect(stored.fingerprint, isNotNull);
    expect(stored.snapshot.transactions.first.amount, 20);
    expect(stored.savedAt, DateTime(2026, 7, 10, 12));
  });

  test('a cache that cannot be read is dropped and downloaded again without '
      'an error', () async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_cacheKey, '{"v":1,"nonce":"broken"}');
    final store = SecureDashboardCacheStore(
      keyStore: MemorySecureKeyStore(),
      preferences: preferences,
    );
    final remote = _Remote(_snapshot(amount: 20));
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'user-1',
      cacheStore: store,
    );

    final loaded = await cache.fetchDashboard();

    expect(loaded.transactions.first.amount, 20);
    expect(remote.fetchCount, 1);
    final stored = decodeStoredSnapshot((await store.read(_cacheKey))!)!;
    expect(stored.snapshot.transactions.first.amount, 20);
    await cache.close();
  });

  test('the stored text is the snapshot JSON the app has always stored, and '
      'an unchanged snapshot gives none', () {
    final snapshot = _snapshot();
    final job = StoredSnapshotJob(
      snapshot: snapshot,
      savedAt: DateTime(2026, 7, 10, 12),
      storedFingerprint: null,
    );
    final encoded = encodeStoredSnapshot(job);

    final envelope = jsonDecode(encoded.text!) as Map<String, dynamic>;
    expect(envelope['version'], 1);
    expect(envelope['saved_at'], DateTime(2026, 7, 10, 12).toIso8601String());
    expect(envelope['fingerprint'], encoded.result);
    expect(envelope['snapshot'], jsonDecode(jsonEncode(snapshot.toJson())));
    final decoded = decodeStoredSnapshot(encoded.text!)!;
    expect(decoded.fingerprint, encoded.result);
    expect(decoded.snapshot.transactions, hasLength(40));

    final unchanged = StoredSnapshotJob(
      snapshot: _snapshot(),
      savedAt: DateTime(2026, 7, 10, 13),
      storedFingerprint: encoded.result,
    );
    final again = encodeStoredSnapshot(unchanged);
    expect(again.text, isNull);
    expect(again.result, encoded.result);

    final changed = StoredSnapshotJob(
      snapshot: _snapshot(amount: 101),
      savedAt: DateTime(2026, 7, 10, 13),
      storedFingerprint: encoded.result,
    );
    expect(encodeStoredSnapshot(changed).text, isNotNull);
    expect(snapshotFingerprint('ab'), isNot(snapshotFingerprint('ba')));
  });

  test('a refresh that brings nothing new keeps the stored snapshot and '
      'stores only the time it was checked', () async {
    final store = MemoryDashboardCacheStore();
    var now = DateTime(2026, 7, 10, 12);
    final remote = _Remote(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'user-1',
      clock: () => now,
      cacheStore: store,
    );
    await cache.fetchDashboard();
    final first = await store.read(_cacheKey);
    expect(first, contains('"fingerprint"'));

    now = DateTime(2026, 7, 10, 13);
    await cache.refresh();
    expect(await store.read(_cacheKey), first);
    expect(await store.read(_checkedKey), now.toIso8601String());

    // What the app finds when it starts again.
    final reopened = CachedMoneyDataSource(
      remote,
      cacheKey: 'user-1',
      clock: () => now,
      cacheStore: store,
    );
    await reopened.fetchDashboard();
    expect(reopened.lastSyncedAt, now);
    expect(remote.fetchCount, 2);
    await reopened.close();

    remote.snapshot = _snapshot(amount: 55);
    now = DateTime(2026, 7, 10, 14);
    await cache.refresh();
    final changed = decodeStoredSnapshot((await store.read(_cacheKey))!)!;
    expect(changed.snapshot.transactions.first.amount, 55);
    expect(changed.savedAt, now);

    await cache.discardLocalData();
    expect(await store.read(_cacheKey), isNull);
    expect(await store.read(_checkedKey), isNull);
  });

  test('a refreshed snapshot is shown before it is saved', () async {
    final store = _CountingStore();
    final remote = _Remote(_snapshot(amount: 1));
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'user-1',
      cacheStore: store,
    );
    await cache.fetchDashboard();
    expect(store.snapshotWrites, 1);
    final shown = <DashboardSnapshot>[];
    final subscription = cache.snapshots.listen(shown.add);

    store.holdWrites = Completer<void>();
    remote.snapshot = _snapshot(amount: 2);
    final refreshing = cache.refresh();
    await Future<void>.delayed(Duration.zero);

    expect(shown.single.transactions.first.amount, 2);
    expect(store.snapshotWrites, 1);
    store.holdWrites!.complete();
    expect((await refreshing).transactions.first.amount, 2);
    expect(store.snapshotWrites, 2);
    final stored = decodeStoredSnapshot((await store.read(_cacheKey))!)!;
    expect(stored.snapshot.transactions.first.amount, 2);
    await subscription.cancel();
    await cache.close();
  });

  test('the saved snapshot and the queue are read together', () async {
    final store = _GatedStore();
    final cache = CachedMoneyDataSource(
      _Remote(_snapshot()),
      cacheKey: 'user-1',
      cacheStore: store,
    );

    final loading = cache.fetchDashboard();
    await Future<void>.delayed(Duration.zero);

    expect(store.waiting, containsAll([_cacheKey, _queueKey]));
    store.open.complete();
    expect((await loading).transactions, hasLength(40));
    await cache.close();
  });
}

CacheEncoding<int> _twice(int value) =>
    (text: '$value $value', result: value * 2);

int _length(String text) => text.length;

/// Encrypts [text] the way the cache store always has, written out here so
/// the test doesn't lean on the store's own code.
Future<String> _encryptedLikeBefore(
  String text, {
  required List<int> keyBytes,
  required String key,
}) async {
  final secretBox = await AesGcm.with256bits().encrypt(
    utf8.encode(text),
    secretKey: SecretKey(keyBytes),
    aad: utf8.encode(key),
  );
  return jsonEncode({
    'v': 1,
    'nonce': base64Encode(secretBox.nonce),
    'ciphertext': base64Encode(secretBox.cipherText),
    'mac': base64Encode(secretBox.mac.bytes),
  });
}

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 1, 1),
);

DashboardSnapshot _snapshot({double amount = 100}) {
  final day = DateTime(2026, 7, 10, 10);
  return DashboardSnapshot(
    accounts: [_cash],
    people: const [],
    investments: const [],
    budgets: const [],
    transactions: [
      for (var index = 0; index < 40; index++)
        TransactionRecord(
          id: 'transaction-$index',
          type: 'income',
          amount: amount + index,
          toAccountId: _cash.id,
          category: 'Salary',
          occurredAt: day.subtract(Duration(days: index)),
          createdAt: day,
        ),
    ],
  );
}

/// Only downloads; nothing else is used here.
class _Remote implements MoneyDataSource {
  _Remote(this.snapshot);

  DashboardSnapshot snapshot;
  int fetchCount = 0;

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    fetchCount++;
    return snapshot;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Counts the snapshots written, and holds each write until [holdWrites]
/// completes, when it is set.
class _CountingStore extends MemoryDashboardCacheStore {
  int snapshotWrites = 0;
  Completer<void>? holdWrites;

  @override
  Future<R> writeInBackground<T, R>(
    String key,
    T value,
    CacheEncoding<R> Function(T value) encode,
  ) async {
    await holdWrites?.future;
    if (key == _cacheKey) snapshotWrites++;
    return super.writeInBackground(key, value, encode);
  }
}

/// Holds every read until [open] completes, noting which keys were asked.
class _GatedStore extends MemoryDashboardCacheStore {
  final open = Completer<void>();
  final waiting = <String>[];

  @override
  Future<String?> read(String key) async {
    waiting.add(key);
    await open.future;
    return super.read(key);
  }

  @override
  Future<R?> readInBackground<R>(
    String key,
    R Function(String text) decode,
  ) async {
    waiting.add(key);
    await open.future;
    return super.readInBackground(key, decode);
  }
}
