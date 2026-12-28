import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/amount_input.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/pending_mutations.dart';
import 'package:money_master/data/reconcile.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/accounts/account_edit_sheet.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/features/sync/unsynced_changes_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _sizes = [Size(320, 568), Size(1440, 900)];

void main() {
  group('working out the difference', () {
    test('says what is added, taken off, or that it matches', () {
      expect(
        Reconciliation(appBalance: 1000, realBalance: 1120).summary,
        '+\u09F3120 will be added',
      );
      expect(
        Reconciliation(appBalance: 1000, realBalance: 920).summary,
        '\u09F380 will be taken off',
      );
      final same = Reconciliation(appBalance: 1000, realBalance: 1000);
      expect(same.matches, isTrue);
      expect(same.summary, 'Already matches. Nothing will be saved.');
    });

    test('works in whole paisa', () {
      // A balance summed from many entries carries floating-point dust.
      final dust = Reconciliation(appBalance: 0.1 + 0.2, realBalance: 0.3);
      expect(dust.matches, isTrue);

      final fee = Reconciliation(appBalance: 4350.1, realBalance: 4230);
      expect(fee.difference, -120.1);
      expect(fee.addsMoney, isFalse);
      expect(fee.adjustmentAmount, 120.1);
      expect(fee.summary, '\u09F3120.10 will be taken off');
    });

    test('a real balance of 0 takes everything off', () {
      final empty = Reconciliation(appBalance: 350, realBalance: 0);
      expect(empty.adjustmentAmount, 350);
      expect(empty.addsMoney, isFalse);
    });

    test('a card below 0 compares as a negative balance', () {
      final owedMore = Reconciliation(appBalance: -4800, realBalance: -5000);
      expect(owedMore.summary, '\u09F3200 will be taken off');
      final paidOff = Reconciliation(appBalance: -5000, realBalance: 0);
      expect(paidOff.summary, '+\u09F35,000 will be added');
    });
  });

  group('typing a real balance', () {
    test('a minus in front is read as below 0', () {
      expect(parseSignedAmount('-5,000'), -5000);
      expect(parseSignedAmount('\u09F3 -18.50'), -18.5);
      expect(parseSignedAmount('\u2212250'), -250);
      expect(parseSignedAmount('0'), 0);
      expect(parseSignedAmount('-0'), 0);
      expect(parseSignedAmount('4,230'), 4230);
      expect(parseSignedAmount('-'), isNull);
      expect(parseSignedAmount('--5'), isNull);
      expect(parseSignedAmount('5-'), isNull);
    });

    test('0 is allowed, and the usual limits apply', () {
      expect(validateSignedAmount('', required: false), isNull);
      expect(validateSignedAmount(''), 'Enter an amount');
      expect(validateSignedAmount('-'), 'Enter an amount');
      expect(validateSignedAmount('0'), isNull);
      expect(validateSignedAmount('-250'), isNull);
      expect(validateSignedAmount('-1.234'), 'Use at most 2 decimal places');
      expect(
        validateSignedAmount('-2000000000'),
        "That's over \u09F3100 crore. Check the amount",
      );
    });
  });

  group('reconcile adjustments', () {
    test('the note says what the real balance was', () {
      expect(reconcileNote(realBalance: 4230), 'Reconciled to \u09F34,230');
      expect(
        reconcileNote(realBalance: -5000, note: ' Card bill '),
        'Reconciled to -\u09F35,000 \u00B7 Card bill',
      );
      expect(
        reconcileNoteParts('Reconciled to \u09F34,230 \u00B7 Missed a fee'),
        (realBalance: '\u09F34,230', note: 'Missed a fee'),
      );
      expect(reconcileNoteParts('Reconciled to \u09F3920'), (
        realBalance: '\u09F3920',
        note: null,
      ));
      expect(reconcileNoteParts('Manual balance decrease'), isNull);
      expect(reconcileNoteParts(null), isNull);
    });

    test('are still neither income nor spending', () {
      final taken = _adjustment('r1', 'expense', 80, 'Reconciled to ৳920');
      final added = _adjustment('r2', 'income', 120, 'Reconciled to ৳1,120');
      for (final transaction in [taken, added]) {
        expect(transaction.isBalanceAdjustment, isTrue);
        expect(transaction.isReconcileAdjustment, isTrue);
        expect(transaction.countsAsIncome, isFalse);
        expect(transaction.countsAsExpense, isFalse);
      }
      // The same words in another category, or a plain adjustment, aren't.
      final food = TransactionRecord(
        id: 'f',
        type: 'expense',
        amount: 80,
        fromAccountId: 'bkash',
        category: 'Food',
        note: 'Reconciled to ৳920',
        occurredAt: DateTime(2026, 12, 1),
        createdAt: DateTime(2026, 12, 1),
      );
      expect(food.isReconcileAdjustment, isFalse);
      final plain = _adjustment('m', 'income', 5, 'Manual balance increase');
      expect(plain.isReconcileAdjustment, isFalse);
    });

    test('the latest one per account is when it was last reconciled', () {
      final transactions = [
        _adjustment(
          'old',
          'income',
          10,
          'Reconciled to ৳500',
          at: DateTime(2026, 3, 5),
        ),
        _adjustment(
          'new',
          'expense',
          20,
          'Reconciled to ৳480',
          at: DateTime(2026, 12, 24, 9),
        ),
        _adjustment(
          'plain',
          'income',
          30,
          'Manual balance increase',
          at: DateTime(2026, 12, 25),
        ),
        _adjustment(
          'cash',
          'income',
          40,
          'Reconciled to ৳40',
          account: 'cash',
          at: DateTime(2026, 12, 26),
        ),
      ];
      expect(
        lastReconciledAt(transactions, 'bkash'),
        DateTime(2026, 12, 24, 9),
      );
      expect(lastReconciledAt(transactions, 'card'), isNull);
      expect(
        lastReconciledLabel(
          DateTime(2026, 12, 24, 9),
          now: DateTime(2026, 12, 25),
        ),
        'Last reconciled Dec 24',
      );
      expect(
        lastReconciledLabel(
          DateTime(2025, 12, 24, 9),
          now: DateTime(2026, 1, 2),
        ),
        'Last reconciled Dec 24, 2025',
      );
    });

    test('one saved offline shows at once and is described', () {
      final queue = OfflineMutationQueue(
        store: MemoryDashboardCacheStore(),
        key: 'reconcile-test',
      );
      final mutation = queue.create('update_account', {
        'account_id': 'bkash',
        'name': 'bKash',
        'adjustment_amount': 80,
        'add_money': false,
        'note': reconcileNote(realBalance: 920),
      });
      final server = _snapshot();
      final shown = applyPendingMutations(server, [mutation]);

      expect(_balanceOf(shown, 'bkash'), 920);
      final adjustment = shown.transactions.firstWhere((item) => item.pending);
      expect(adjustment.isReconcileAdjustment, isTrue);
      expect(shown.monthExpense, server.monthExpense);
      expect(lastReconciledAt(shown.transactions, 'bkash'), isNotNull);

      final description = describeQueuedMutation(mutation, shown);
      expect(description.title, 'Reconcile bKash');
      expect(description.detail, 'real balance ৳920 \u00B7 -৳80');
    });
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('a lower real balance takes the difference off ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _openForm(
        tester,
        size,
        AccountBalance(account: _bkash, balance: 1000),
        source,
        startReconciling: true,
      );

      final field = find.byKey(const ValueKey('account-real-balance-field'));
      expect(_editable(tester, field).focusNode.hasFocus, isTrue);
      expect(
        find.text('Type the balance your bKash app shows.'),
        findsOneWidget,
      );

      await tester.enterText(field, '920');
      await tester.pumpAndSettle();
      expect(_text(tester, 'reconcile-app-balance'), '\u09F31,000');
      expect(_text(tester, 'reconcile-real-balance'), '\u09F3920');
      expect(_text(tester, 'reconcile-summary'), '\u09F380 will be taken off');
      expect(tester.takeException(), isNull);

      final note = find.byKey(const ValueKey('account-adjust-note-field'));
      await tester.ensureVisible(note);
      await tester.enterText(note, 'Missed a cash out fee');
      await _save(tester);

      expect(source.updates, [
        (
          accountId: 'bkash',
          name: 'bKash',
          amount: 80.0,
          addMoney: false,
          note: 'Reconciled to \u09F3920 \u00B7 Missed a cash out fee',
        ),
      ]);
      expect(host.result, AccountEditResult.reconciled);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a higher real balance adds the difference ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _openForm(
        tester,
        size,
        AccountBalance(account: _bkash, balance: 1000),
        source,
      );

      await tester.enterText(_realBalanceField, '1,120.50');
      await tester.pumpAndSettle();
      expect(_text(tester, 'reconcile-summary'), '+\u09F3120.50 will be added');
      await _save(tester);

      expect(source.updates.single.amount, 120.5);
      expect(source.updates.single.addMoney, isTrue);
      expect(source.updates.single.note, 'Reconciled to \u09F31,120.50');
      expect(host.result, AccountEditResult.reconciled);
    });

    testWidgets('a real balance of 0 empties it ($label)', (tester) async {
      final source = _Recorder();
      await _openForm(
        tester,
        size,
        AccountBalance(account: _bkash, balance: 1000),
        source,
      );

      await tester.enterText(_realBalanceField, '0');
      await tester.pumpAndSettle();
      expect(
        _text(tester, 'reconcile-summary'),
        '\u09F31,000 will be taken off',
      );
      await _save(tester);

      expect(source.updates.single.amount, 1000);
      expect(source.updates.single.addMoney, isFalse);
      expect(source.updates.single.note, 'Reconciled to \u09F30');
    });

    testWidgets('a balance that already matches saves nothing ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _openForm(
        tester,
        size,
        AccountBalance(account: _bkash, balance: 1000),
        source,
      );

      await tester.enterText(_realBalanceField, '1,000');
      await tester.pumpAndSettle();
      expect(
        _text(tester, 'reconcile-summary'),
        'Already matches. Nothing will be saved.',
      );
      expect(
        find.byKey(const ValueKey('account-adjust-note-field')),
        findsNothing,
      );
      await _save(tester);

      expect(source.updates, isEmpty);
      expect(host.result, AccountEditResult.alreadyMatched);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a card owed on takes a minus ($label)', (tester) async {
      final source = _Recorder();
      await _openForm(
        tester,
        size,
        AccountBalance(account: _card, balance: -4800),
        source,
      );
      expect(find.textContaining('Type a minus, like -5000'), findsOneWidget);

      await tester.enterText(_realBalanceField, '-5,000');
      await tester.pumpAndSettle();
      expect(_text(tester, 'reconcile-app-balance'), '-\u09F34,800');
      expect(_text(tester, 'reconcile-real-balance'), '-\u09F35,000');
      expect(_text(tester, 'reconcile-summary'), '\u09F3200 will be taken off');
      await _save(tester);

      expect(source.updates.single.amount, 200);
      expect(source.updates.single.addMoney, isFalse);
      expect(source.updates.single.note, 'Reconciled to -\u09F35,000');
      expect(tester.takeException(), isNull);
    });

    testWidgets('it compares with the balance the app shows now ($label)', (
      tester,
    ) async {
      final snapshots = StreamController<DashboardSnapshot>.broadcast();
      addTearDown(snapshots.close);
      final source = _Recorder();
      await _openForm(
        tester,
        size,
        AccountBalance(account: _bkash, balance: 1000),
        source,
        snapshots: snapshots.stream,
      );
      expect(
        find.byKey(const ValueKey('account-last-reconciled')),
        findsNothing,
      );

      await tester.enterText(_realBalanceField, '920');
      await tester.pumpAndSettle();
      expect(_text(tester, 'reconcile-summary'), '\u09F380 will be taken off');

      // A refresh lands while the form is open: an expense from another
      // phone, and an earlier reconcile.
      final year = DateTime.now().year;
      snapshots.add(
        _snapshot(
          extra: [
            _adjustment(
              'earlier',
              'income',
              1,
              'Reconciled to ৳1,001',
              at: DateTime(year, 3, 5),
            ),
            _spend('tea', 'bkash', 51),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Current balance \u09F3950'), findsOneWidget);
      expect(_text(tester, 'reconcile-app-balance'), '\u09F3950');
      expect(_text(tester, 'reconcile-summary'), '\u09F330 will be taken off');
      expect(_text(tester, 'account-last-reconciled'), 'Last reconciled Mar 5');
      await _save(tester);

      expect(source.updates.single.amount, 30);
      expect(source.updates.single.addMoney, isFalse);
    });

    testWidgets('Add and Remove work as before ($label)', (tester) async {
      final source = _Recorder();
      final host = await _openForm(
        tester,
        size,
        AccountBalance(account: _bkash, balance: 1000),
        source,
      );

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(_realBalanceField, findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('account-adjust-amount-field')),
        '50',
      );
      await tester.pumpAndSettle();
      expect(find.text('New balance'), findsOneWidget);
      expect(find.text('\u09F31,050'), findsOneWidget);
      await _save(tester);

      expect(source.updates.single.amount, 50);
      expect(source.updates.single.addMoney, isTrue);
      expect(source.updates.single.note, '');
      expect(host.result, AccountEditResult.saved);
    });

    testWidgets('reconciling from the dashboard, offline ($label)', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final remote = _FakeRemote(_snapshot());
      final cache = CachedMoneyDataSource(
        remote,
        cacheKey: 'user-1',
        staleAfter: const Duration(days: 1),
        cacheStore: MemoryDashboardCacheStore(),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DashboardScreen(user: _user, dataSource: cache),
        ),
      );
      await tester.pumpAndSettle();
      remote.offline = true;

      Future<void> openReconcile() async {
        final button = find.byKey(const ValueKey('account-reconcile-bkash'));
        // Along the swipeable row of accounts, then up from under the +
        // button on a small phone.
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.dragUntilVisible(
          button.hitTestable(),
          _dashboardScrollable(),
          const Offset(0, -100),
        );
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.byType(AccountEditSheet), findsOneWidget);
      }

      await openReconcile();
      expect(find.text('Current balance \u09F31,000'), findsOneWidget);
      expect(_editable(tester, _realBalanceField).focusNode.hasFocus, isTrue);
      await tester.enterText(_realBalanceField, '920');
      await tester.pumpAndSettle();
      expect(_text(tester, 'reconcile-summary'), '\u09F380 will be taken off');
      await _save(tester);

      expect(find.byType(AccountEditSheet), findsNothing);
      expect(
        find.text(
          'bKash reconciled on this phone. It will sync when you are back '
          'online.',
        ),
        findsOneWidget,
      );
      expect(cache.pendingMutationCount, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('account-card-bkash')),
          matching: find.text('\u09F3920'),
        ),
        findsOneWidget,
      );
      // Let that message go, so the next one shows.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Opened again: it now shows the reconciled balance (with the change
      // still waiting to sync) and when it was reconciled.
      await openReconcile();
      expect(find.text('Current balance \u09F3920'), findsOneWidget);
      expect(
        _text(tester, 'account-last-reconciled'),
        lastReconciledLabel(DateTime.now()),
      );
      await tester.enterText(_realBalanceField, '920');
      await tester.pumpAndSettle();
      await _save(tester);
      expect(
        find.text('bKash already matches. Nothing was saved.'),
        findsOneWidget,
      );
      expect(cache.pendingMutationCount, 1);

      final reconciled = find.text('Reconciled bKash');
      await tester.scrollUntilVisible(
        reconciled,
        260,
        scrollable: _dashboardScrollable(),
      );
      await tester.pumpAndSettle();
      expect(reconciled, findsOneWidget);
      expect(find.textContaining('Real balance \u09F3920'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await cache.close();
    });
  }
}

final _realBalanceField = find.byKey(
  const ValueKey('account-real-balance-field'),
);

EditableText _editable(WidgetTester tester, Finder field) {
  return tester.widget<EditableText>(
    find.descendant(of: field, matching: find.byType(EditableText)),
  );
}

String? _text(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey(key))).data;
}

Future<void> _save(WidgetTester tester) async {
  final save = find.widgetWithText(FilledButton, 'Save Changes').last;
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

final _created = DateTime(2026, 1, 1);
final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: _created,
);
final _bkash = Account(
  id: 'bkash',
  name: 'bKash',
  type: 'wallet',
  createdAt: _created,
);
final _card = Account(
  id: 'card',
  name: 'Card',
  type: 'card',
  createdAt: _created,
);

TransactionRecord _adjustment(
  String id,
  String type,
  double amount,
  String note, {
  String account = 'bkash',
  DateTime? at,
}) {
  final when = at ?? DateTime(2026, 12, 1);
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: type == 'expense' ? account : null,
    toAccountId: type == 'income' ? account : null,
    category: TransactionRecord.balanceAdjustmentCategory,
    note: note,
    occurredAt: when,
    createdAt: when,
  );
}

TransactionRecord _spend(String id, String from, double amount) {
  final now = DateTime.now();
  return TransactionRecord(
    id: id,
    type: 'expense',
    amount: amount,
    fromAccountId: from,
    category: 'Tea',
    occurredAt: now,
    createdAt: now,
  );
}

/// Cash with ৳300 and bKash with ৳1,000, plus [extra].
DashboardSnapshot _snapshot({List<TransactionRecord> extra = const []}) {
  TransactionRecord income(String id, String to, double amount) {
    return TransactionRecord(
      id: id,
      type: 'income',
      amount: amount,
      toAccountId: to,
      category: 'Salary',
      occurredAt: DateTime(2026, 11, 30),
      createdAt: DateTime(2026, 11, 30),
    );
  }

  return DashboardSnapshot(
    accounts: [_cash, _bkash],
    people: const [],
    investments: const [],
    budgets: const [],
    transactions: [
      ...extra,
      income('pay-cash', 'cash', 300),
      income('pay-bkash', 'bkash', 1000),
    ],
  );
}

double _balanceOf(DashboardSnapshot snapshot, String accountId) {
  return snapshot.accountBalances
      .firstWhere((item) => item.account.id == accountId)
      .balance;
}

class _Host {
  Object? result;
}

Future<_Host> _openForm(
  WidgetTester tester,
  Size size,
  AccountBalance account,
  MoneyDataSource source, {
  Stream<DashboardSnapshot>? snapshots,
  bool startReconciling = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final host = _Host();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                host.result = await showAccountEditSheet(
                  context: context,
                  accountBalance: account,
                  dataSource: source,
                  snapshots: snapshots,
                  startReconciling: startReconciling,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return host;
}

Finder _dashboardScrollable() {
  return find
      .descendant(
        of: find.byKey(const ValueKey('dashboard-scroll-view')),
        matching: find.byType(Scrollable),
      )
      .first;
}

typedef _Update = ({
  String accountId,
  String name,
  double amount,
  bool addMoney,
  String? note,
});

class _Recorder implements MoneyDataSource {
  final updates = <_Update>[];

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required double adjustmentAmount,
    required bool addMoney,
    String? note,
  }) async {
    updates.add((
      accountId: accountId,
      name: name,
      amount: adjustmentAmount,
      addMoney: addMoney,
      note: note,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRemote implements MoneyDataSource, IdempotentMoneyMutationExecutor {
  _FakeRemote(this.snapshot);

  final DashboardSnapshot snapshot;
  bool offline = false;

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    if (offline) throw TimeoutException('offline');
    return snapshot;
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    if (offline) throw TimeoutException('offline');
  }

  // Everything else goes through executeMutation via the cache.
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'me@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);
