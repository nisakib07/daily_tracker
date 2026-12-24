import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/preferences_sync.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/auth/sign_out.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('unsyncedSignOutWarning', () {
    test('says nothing when everything has synced', () {
      expect(unsyncedSignOutWarning(pending: 0, failed: 0), isNull);
    });

    test('names what would be deleted', () {
      expect(
        unsyncedSignOutWarning(pending: 1, failed: 0),
        "1 change hasn't reached the server yet. Signing out deletes it "
        'from this phone. To keep it, cancel and let it sync first.',
      );
      expect(
        unsyncedSignOutWarning(pending: 2, failed: 1),
        "2 changes haven't reached the server yet. 1 change couldn't be "
        'saved. Signing out deletes them from this phone. To keep them, '
        'cancel, then sync or retry them under Unsaved changes.',
      );
    });
  });

  test("signing out deletes this account's data from the phone", () async {
    SharedPreferences.setMockInitialValues({
      'dmt_custom_expense_categories': ['Rickshaw'],
      'dmt_quick_add_shortcuts': '[]',
      PreferencesSync.baseKey: '{}',
      'dmt_preferences_owner': 'user-1',
      'dmt_preferences_unsynced': false,
      'dmt_theme_mode': 'dark',
      'dmt_app_lock_enabled': true,
    });
    final store = MemoryDashboardCacheStore();
    await store.write('money_master.dashboard_cache.user-1', 'snapshot');
    final queue = OfflineMutationQueue(
      store: store,
      key: 'money_master.mutation_queue.user-1',
    );
    await queue.enqueue(queue.create('money_out', {'amount': 60}));
    final dataSource = CachedMoneyDataSource(
      _NoRemote(),
      cacheKey: 'user-1',
      cacheStore: store,
      mutationQueue: queue,
    );
    var signedOut = false;

    await signOutAndClearPhone(
      dataSource: dataSource,
      signOut: () async => signedOut = true,
    );

    expect(signedOut, isTrue);
    expect(await store.read('money_master.dashboard_cache.user-1'), isNull);
    expect(await store.read('money_master.mutation_queue.user-1'), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('dmt_custom_expense_categories'), isFalse);
    expect(prefs.containsKey('dmt_quick_add_shortcuts'), isFalse);
    expect(prefs.containsKey(PreferencesSync.baseKey), isFalse);
    expect(prefs.containsKey('dmt_preferences_owner'), isFalse);
    // Settings of the phone itself stay.
    expect(prefs.getString('dmt_theme_mode'), 'dark');
    expect(prefs.getBool('dmt_app_lock_enabled'), isTrue);
  });

  test('categories the account has not got yet stay on the phone', () async {
    SharedPreferences.setMockInitialValues({
      'dmt_custom_expense_categories': ['Rickshaw'],
      'dmt_preferences_owner': 'user-1',
      'dmt_preferences_unsynced': true,
    });

    await signOutAndClearPhone(signOut: () async {});

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('dmt_custom_expense_categories'), [
      'Rickshaw',
    ]);
  });

  test('a failure while deleting never keeps anyone signed in', () async {
    SharedPreferences.setMockInitialValues({});
    final dataSource = CachedMoneyDataSource(
      _NoRemote(),
      cacheKey: 'user-1',
      cacheStore: _FailingStore(),
    );
    var signedOut = false;

    await signOutAndClearPhone(
      dataSource: dataSource,
      signOut: () async => signedOut = true,
    );

    expect(signedOut, isTrue);
  });
}

class _NoRemote implements MoneyDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FailingStore implements DashboardCacheStore {
  @override
  Future<String?> read(String key) async => throw StateError('storage');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('storage');

  @override
  Future<void> delete(String key) async => throw StateError('storage');
}
