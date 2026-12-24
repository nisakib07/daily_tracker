import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/category_store.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/models/money_models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('uses the in-memory snapshot without another remote fetch', () async {
    final remote = _FakeMoneyDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'memory-read',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );

    final first = await cache.fetchDashboard();
    final second = await cache.fetchDashboard();

    expect(first.transactions, hasLength(1));
    expect(second.transactions, hasLength(1));
    expect(remote.fetchCount, 1);
    await cache.close();
  });

  test('hydrates persisted data without blocking on a remote fetch', () async {
    final store = MemoryDashboardCacheStore();
    final firstRemote = _FakeMoneyDataSource(_snapshot(amount: 10));
    final firstCache = CachedMoneyDataSource(
      firstRemote,
      cacheKey: 'persisted-read',
      staleAfter: const Duration(days: 1),
      cacheStore: store,
    );
    await firstCache.fetchDashboard();
    await firstCache.close();

    final secondRemote = _FakeMoneyDataSource(_snapshot(amount: 20));
    final secondCache = CachedMoneyDataSource(
      secondRemote,
      cacheKey: 'persisted-read',
      staleAfter: const Duration(days: 1),
      cacheStore: store,
    );
    final cached = await secondCache.fetchDashboard();

    expect(cached.transactions.single.amount, 10);
    expect(secondRemote.fetchCount, 0);
    await secondCache.close();
  });

  test('a successful CRUD operation invalidates the cache once', () async {
    final remote = _FakeMoneyDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'mutation-invalidation',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );

    await cache.fetchDashboard();
    await cache.createMoneyIn(
      amount: 25,
      accountId: 'cash',
      category: 'Test',
      occurredAt: DateTime(2026, 7, 10),
    );
    await cache.fetchDashboard();

    expect(remote.createMoneyInCount, 1);
    expect(remote.fetchCount, 2);
    await cache.close();
  });

  test('concurrent refreshes share one remote request', () async {
    final remote = _BlockingMoneyDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'dedupe',
      cacheStore: MemoryDashboardCacheStore(),
    );

    final first = cache.refresh();
    final second = cache.refresh();
    expect(remote.fetchCount, 1);

    remote.complete();
    expect((await Future.wait([first, second])).length, 2);
    await cache.close();
  });

  test('failed changes are exposed and a retry syncs them and refreshes the '
      'snapshot', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'failed-retry');
    final failed = queue.create('money_in', {'amount': 25});
    await queue.enqueue(failed);
    await queue.drain(
      _ScriptedExecutor(const PostgrestException(message: 'fk', code: '23503')),
    );

    final remote = _FakeMoneyDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'failed-retry',
      staleAfter: const Duration(days: 1),
      cacheStore: store,
      mutationQueue: queue,
    );
    await cache.fetchDashboard();
    expect(cache.failedMutationCount, 1);
    expect(cache.failedMutations.single.id, failed.id);

    final statusEvents = <int>[];
    final subscription = cache.statusChanges.listen(statusEvents.add);
    await cache.retryFailedMutations(id: failed.id);
    await Future<void>.delayed(Duration.zero);

    expect(remote.createMoneyInCount, 1);
    expect(cache.failedMutationCount, 0);
    expect(cache.pendingMutationCount, 0);
    expect(remote.fetchCount, 2);
    expect(statusEvents, isNotEmpty);
    await subscription.cancel();
    await cache.close();
  });

  test('a change saved offline shows at once and is not duplicated once it '
      'syncs', () async {
    final remote = _OfflineCapableDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'offline-overlay',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    await cache.fetchDashboard();
    final published = <DashboardSnapshot>[];
    final subscription = cache.snapshots.listen(published.add);

    remote.offline = true;
    await cache.createMoneyOut(
      amount: 40,
      accountId: _account.id,
      category: 'Food',
      occurredAt: DateTime(2026, 7, 10, 12),
    );
    await Future<void>.delayed(Duration.zero);

    expect(cache.lastMutationQueued, isTrue);
    expect(cache.pendingMutationCount, 1);
    final offlineView = await cache.fetchDashboard();
    final pending = offlineView.transactions.where((item) => item.pending);
    expect(pending.single.amount, 40);
    expect(pending.single.existsOnServer, isFalse);
    expect(offlineView.totalBalance, 60);
    // The dashboard redraws from this stream, so it must carry the change
    // even though no refresh succeeded.
    expect(published.last.transactions.any((item) => item.pending), isTrue);

    remote.offline = false;
    // Syncs everything queued (nothing has failed) and waits for it, unlike
    // the background sync fetchDashboard starts.
    await cache.retryFailedMutations();
    await cache.refresh();
    final synced = await cache.fetchDashboard();

    expect(cache.pendingMutationCount, 0);
    expect(synced.transactions.where((item) => item.pending), isEmpty);
    expect(
      synced.transactions.where((item) => item.type == 'expense'),
      hasLength(1),
    );
    expect(synced.totalBalance, 60);
    await subscription.cancel();
    await cache.close();
  });

  test(
    'a save shows at once, before the refresh brings the server copy',
    () async {
      final remote = _OfflineCapableDataSource(_snapshot());
      final cache = CachedMoneyDataSource(
        remote,
        cacheKey: 'instant-save',
        staleAfter: const Duration(days: 1),
        cacheStore: MemoryDashboardCacheStore(),
      );
      await cache.fetchDashboard();

      await cache.createMoneyOut(
        amount: 40,
        accountId: _account.id,
        category: 'Food',
        occurredAt: DateTime(2026, 7, 10, 12),
      );

      // Shown right away, from the save itself, and not as waiting to sync.
      final beforeRefresh = cache.snapshot!;
      final shown = beforeRefresh.transactions.where(
        (t) => t.type == 'expense',
      );
      expect(shown.single.pending, isFalse);
      expect(shown.single.existsOnServer, isFalse);
      expect(beforeRefresh.totalBalance, 60);
      expect(cache.lastMutationQueued, isFalse);

      final refreshed = await cache.refresh();
      final expenses = refreshed.transactions.where((t) => t.type == 'expense');
      expect(expenses.single.existsOnServer, isTrue);
      expect(refreshed.totalBalance, 60);
      await cache.close();
    },
  );

  test('a save made while a refresh downloads survives that refresh', () async {
    final remote = _SlowRemote(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'save-during-refresh',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    remote.autoRelease = true;
    await cache.fetchDashboard();
    remote.autoRelease = false;

    // This refresh asks the server before the save below happens.
    final early = cache.refresh();
    await Future<void>.delayed(Duration.zero);
    await cache.createMoneyOut(
      amount: 40,
      accountId: _account.id,
      category: 'Food',
      occurredAt: DateTime(2026, 7, 10, 12),
    );
    remote.releaseAll();
    final afterEarly = await early;

    expect(
      afterEarly.transactions.where((t) => t.type == 'expense'),
      hasLength(1),
    );
    expect(afterEarly.totalBalance, 60);

    // A refresh that started after the save replaces it with the real row.
    remote.autoRelease = true;
    final afterLate = await cache.refresh();
    final expenses = afterLate.transactions.where((t) => t.type == 'expense');
    expect(expenses.single.existsOnServer, isTrue);
    expect(afterLate.totalBalance, 60);
    await cache.close();
  });

  test('a save made while an older download runs is counted once, and the '
      'refresh asked for after it downloads again', () async {
    final remote = _ReadsLateRemote(_snapshot())..useMutationIds = true;
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'save-during-early-refresh',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    remote.autoRelease = true;
    await cache.fetchDashboard();
    remote.autoRelease = false;

    // Sent before the save, but it reads the table after the save has
    // committed, so its answer already has the expense.
    final early = cache.refresh();
    await Future<void>.delayed(Duration.zero);
    await cache.createMoneyOut(
      amount: 40,
      accountId: _account.id,
      category: 'Food',
      occurredAt: DateTime(2026, 7, 10, 12),
    );
    // What the dashboard does after every save.
    final afterSave = cache.fetchDashboard();
    remote.autoRelease = true;
    remote.releaseAll();

    final fromEarly = await early;
    expect(
      fromEarly.transactions.where((t) => t.type == 'expense'),
      hasLength(1),
    );
    expect(fromEarly.totalBalance, 60);

    // Not handed the early download: it downloads again.
    final latest = await afterSave;
    final expenses = latest.transactions.where((t) => t.type == 'expense');
    expect(expenses.single.existsOnServer, isTrue);
    expect(latest.totalBalance, 60);
    expect(remote.fetchCount, 3);
    await cache.close();
  });

  test('a save made while older changes wait to sync goes after them, so '
      'the server gets them in order', () async {
    final remote = _OfflineCapableDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'save-order',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    await cache.fetchDashboard();

    remote.offline = true;
    await cache.createMoneyOut(
      amount: 40,
      accountId: _account.id,
      category: 'Food',
      occurredAt: DateTime(2026, 7, 10, 12),
    );
    expect(cache.lastMutationQueued, isTrue);

    remote.offline = false;
    await cache.createMoneyIn(
      amount: 25,
      accountId: _account.id,
      category: 'Gift',
      occurredAt: DateTime(2026, 7, 10, 13),
    );

    expect(remote.executedKinds, ['money_out', 'money_in']);
    expect(cache.lastMutationQueued, isFalse);
    expect(cache.pendingMutationCount, 0);
    await cache.close();
  });

  test('signing out stops a sync in progress, and the rest stays queued '
      'for next time', () async {
    final store = MemoryDashboardCacheStore();
    final remote = _OfflineCapableDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'close-stops-sync',
      staleAfter: const Duration(days: 1),
      cacheStore: store,
    );
    await cache.fetchDashboard();
    remote.offline = true;
    for (final amount in [10.0, 20.0, 30.0]) {
      await cache.createMoneyIn(
        amount: amount,
        accountId: _account.id,
        category: 'Gift',
        occurredAt: DateTime(2026, 7, 10, 12),
      );
    }
    expect(cache.pendingMutationCount, 3);

    remote.offline = false;
    final gate = Completer<void>();
    remote.beforeExecute = () => gate.future;
    final sync = cache.retryFailedMutations();
    await Future<void>.delayed(Duration.zero);
    await cache.close();
    gate.complete();
    await sync;

    expect(remote.executedKinds, ['money_in']);
    final queue = OfflineMutationQueue(
      store: store,
      key: 'money_master.mutation_queue.close-stops-sync',
    );
    await queue.load();
    expect(queue.pendingCount, 2);
  });

  test('renaming a category waits until changes on this phone have '
      'synced', () async {
    final remote = _RenamingRemote(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'rename-unsynced',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    await cache.fetchDashboard();
    remote.offline = true;
    await cache.createMoneyOut(
      amount: 40,
      accountId: _account.id,
      category: 'Food',
      occurredAt: DateTime(2026, 7, 10, 12),
    );

    await expectLater(
      cache.renameCategory(
        kind: CategoryKind.expense,
        from: 'Food',
        to: 'Meals',
      ),
      throwsA(isA<UnsyncedChangesException>()),
    );
    expect(remote.renames, isEmpty);

    // Once back online the queued expense syncs first, then the rename runs.
    remote.offline = false;
    await cache.renameCategory(
      kind: CategoryKind.expense,
      from: 'Food',
      to: 'Meals',
    );
    expect(remote.executedKinds, ['money_out']);
    expect(remote.renames, ['Food->Meals']);
    await cache.close();
  });

  test('discarding a failed change removes it for good', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'failed-discard');
    final failed = queue.create('money_in', {'amount': 25});
    await queue.enqueue(failed);
    await queue.drain(
      _ScriptedExecutor(const PostgrestException(message: 'fk', code: '23503')),
    );

    final remote = _FakeMoneyDataSource(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'failed-discard',
      staleAfter: const Duration(days: 1),
      cacheStore: store,
      mutationQueue: queue,
    );
    await cache.fetchDashboard();
    await cache.discardFailedMutation(failed.id);

    expect(cache.failedMutationCount, 0);
    expect(remote.createMoneyInCount, 0);
    final reloaded = OfflineMutationQueue(store: store, key: 'failed-discard');
    await reloaded.load();
    expect(reloaded.failedCount, 0);
    await cache.close();
  });

  test(
    'large snapshots round-trip all transactions through the cache codec',
    () {
      final now = DateTime(2026, 7, 10);
      final snapshot = DashboardSnapshot(
        accounts: [_account],
        people: const [],
        investments: const [],
        budgets: const [],
        transactions: List.generate(
          5000,
          (index) => TransactionRecord(
            id: 'transaction-$index',
            type: index.isEven ? 'income' : 'expense',
            amount: index + 1,
            fromAccountId: index.isEven ? null : 'cash',
            toAccountId: index.isEven ? 'cash' : null,
            category: 'Stress test',
            occurredAt: now.subtract(Duration(minutes: index)),
            createdAt: now.subtract(Duration(minutes: index)),
          ),
        ),
      );

      final restored = DashboardSnapshot.fromJson(snapshot.toJson());

      expect(restored.transactions, hasLength(5000));
      expect(restored.transactions.last.id, 'transaction-4999');
    },
  );
}

final _account = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 1, 1),
);

DashboardSnapshot _snapshot({double amount = 100}) {
  final now = DateTime(2026, 7, 10, 10);
  return DashboardSnapshot(
    accounts: [_account],
    people: const [],
    investments: const [],
    budgets: const [],
    transactions: [
      TransactionRecord(
        id: 'transaction-1',
        type: 'income',
        amount: amount,
        toAccountId: _account.id,
        category: 'Test',
        occurredAt: now,
        createdAt: now,
      ),
    ],
  );
}

class _FakeMoneyDataSource
    implements MoneyDataSource, IdempotentMoneyMutationExecutor {
  _FakeMoneyDataSource(this.snapshot);

  DashboardSnapshot snapshot;
  int fetchCount = 0;
  int createMoneyInCount = 0;

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    fetchCount++;
    return snapshot;
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    if (mutation.kind == 'money_in') createMoneyInCount++;
  }

  @override
  Future<void> createMoneyIn({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    createMoneyInCount++;
  }

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) => _unsupported();

  @override
  Future<void> createTransfer({
    required double amount,
    required String fromAccountId,
    required String toAccountId,
    required DateTime occurredAt,
    String? note,
  }) => _unsupported();

  @override
  Future<void> createPerson({
    required String name,
    String? phone,
    String? note,
  }) => _unsupported();

  @override
  Future<void> updatePerson({
    required String personId,
    required String name,
    String? phone,
    String? note,
  }) => _unsupported();

  @override
  Future<void> deletePerson(String personId) => _unsupported();

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required double adjustmentAmount,
    required bool addMoney,
    String? note,
  }) => _unsupported();

  @override
  Future<void> createAccount({
    required String name,
    required String type,
    double openingBalance = 0,
  }) => _unsupported();

  @override
  Future<void> setAccountArchived({
    required String accountId,
    required bool archived,
  }) => _unsupported();

  @override
  Future<void> createLoanTransaction({
    required String type,
    required double amount,
    required String accountId,
    required String personId,
    required DateTime occurredAt,
    String? note,
  }) => _unsupported();

  @override
  Future<void> createInvestment({
    required String name,
    required double amount,
    required String fromAccountId,
    required DateTime occurredAt,
    String? description,
    String? note,
  }) => _unsupported();

  @override
  Future<void> addInvestmentFunds({
    required String investmentId,
    required double amount,
    required String fromAccountId,
    required DateTime occurredAt,
    String? note,
  }) => _unsupported();

  @override
  Future<void> recordInvestmentReturn({
    required String investmentId,
    required double amount,
    required String toAccountId,
    required DateTime occurredAt,
    required bool closeInvestment,
    String? note,
  }) => _unsupported();

  @override
  Future<void> updateTransaction({
    required TransactionRecord transaction,
    required double amount,
    required DateTime occurredAt,
    required String accountId,
    String? toAccountId,
    String? personId,
    String? category,
    String? note,
  }) => _unsupported();

  @override
  Future<void> saveBudgetChanges({
    required DateTime month,
    required Map<String, double?> changes,
  }) => _unsupported();

  @override
  Future<void> clearBudgetsForMonth(DateTime month) => _unsupported();

  @override
  Future<void> deleteInvestment(String investmentId) => _unsupported();

  @override
  Future<void> updateInvestment({
    required String investmentId,
    String? name,
    String? description,
    String? status,
  }) => _unsupported();

  @override
  Future<void> deleteTransaction(String transactionId) => _unsupported();

  Future<void> _unsupported() async {
    throw UnimplementedError();
  }
}

/// A server that can be taken offline, and that records an expense as a
/// real transaction once one syncs.
class _OfflineCapableDataSource extends _FakeMoneyDataSource {
  _OfflineCapableDataSource(super.snapshot);

  bool offline = false;

  /// Give a saved expense the mutation's id, as apply_money_mutation does
  /// from migration 004 on.
  bool useMutationIds = false;

  /// Awaited before each mutation is applied, to hold one in flight.
  Future<void> Function()? beforeExecute;

  /// Kinds of the mutations applied, in the order the server got them.
  final List<String> executedKinds = [];

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    if (offline) throw TimeoutException('offline');
    return super.fetchDashboard();
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    if (offline) throw TimeoutException('offline');
    final gate = beforeExecute;
    if (gate != null) await gate();
    executedKinds.add(mutation.kind);
    if (mutation.kind != 'money_out') return super.executeMutation(mutation);
    final at = DateTime.parse(mutation.payload['occurred_at'] as String);
    snapshot = DashboardSnapshot(
      accounts: snapshot.accounts,
      people: snapshot.people,
      investments: snapshot.investments,
      budgets: snapshot.budgets,
      transactions: [
        TransactionRecord(
          id: useMutationIds ? mutation.id : 'server-${mutation.id}',
          type: 'expense',
          amount: (mutation.payload['amount'] as num).toDouble(),
          fromAccountId: mutation.payload['account_id'] as String,
          category: mutation.payload['category'] as String,
          occurredAt: at,
          createdAt: at,
        ),
        ...snapshot.transactions,
      ],
    );
  }
}

/// Answers each fetch with the data as it was when the fetch was sent, but
/// only once released, so a save can happen while a download is in flight.
class _SlowRemote extends _OfflineCapableDataSource {
  _SlowRemote(super.snapshot);

  bool autoRelease = false;
  final _gates = <Completer<void>>[];

  void releaseAll() {
    for (final gate in _gates) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    final asked = snapshot;
    if (!autoRelease) {
      final gate = Completer<void>();
      _gates.add(gate);
      await gate.future;
    }
    fetchCount++;
    return asked;
  }
}

class _RenamingRemote extends _OfflineCapableDataSource
    implements CategoryRenamer {
  _RenamingRemote(super.snapshot);

  final List<String> renames = [];

  @override
  Future<void> renameCategory({
    required CategoryKind kind,
    required String from,
    required String to,
  }) async {
    if (offline) throw TimeoutException('offline');
    renames.add('$from->$to');
  }
}

/// Like [_SlowRemote], but reads the data only once released, so a save
/// made while the request waits is already in its answer (it committed
/// before the download read the table).
class _ReadsLateRemote extends _OfflineCapableDataSource {
  _ReadsLateRemote(super.snapshot);

  bool autoRelease = false;
  final _gates = <Completer<void>>[];

  void releaseAll() {
    for (final gate in _gates) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    if (!autoRelease) {
      final gate = Completer<void>();
      _gates.add(gate);
      await gate.future;
    }
    fetchCount++;
    return snapshot;
  }
}

class _ScriptedExecutor implements IdempotentMoneyMutationExecutor {
  _ScriptedExecutor(this.error);

  final Object error;

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    throw error;
  }
}

class _BlockingMoneyDataSource extends _FakeMoneyDataSource {
  _BlockingMoneyDataSource(super.snapshot);

  final Completer<DashboardSnapshot> _completer =
      Completer<DashboardSnapshot>();

  @override
  Future<DashboardSnapshot> fetchDashboard() {
    fetchCount++;
    return _completer.future;
  }

  void complete() => _completer.complete(snapshot);
}
