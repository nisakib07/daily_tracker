import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/budget_advisor.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/analytics/analytics_sheet.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// A new user enters a starting balance of ৳25,000 with the account form's
// "Add" adjustment, spends ৳500 on lunch, and later removes ৳300 after
// counting cash. Only the lunch is spending; the adjustments only move the
// balance.
void main() {
  testWidgets('adjustments move balances but not Money in, out or budgets', (
    tester,
  ) async {
    await _pumpDashboard(tester, const Size(900, 2600));
    await tester.pumpAndSettle();

    // The balance still includes both adjustments: 25,000 - 500 - 300.
    expect(find.text('৳24,200'), findsWidgets);

    // Home's today and this-month figures leave them out too.
    for (final key in const ['home-today', 'home-month']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('$key-income')),
          matching: find.text('৳0'),
        ),
        findsOneWidget,
        reason: key,
      );
      expect(
        find.descendant(
          of: find.byKey(ValueKey('$key-spent')),
          matching: find.text('৳500'),
        ),
        findsOneWidget,
        reason: key,
      );
    }

    final details = find.byKey(const ValueKey('home-month-details-toggle'));
    await _scrollTo(tester, details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('monthly-stat-income')),
        matching: find.text('৳0'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('monthly-stat-expense')),
        matching: find.text('৳500'),
      ),
      findsOneWidget,
    );

    await _openTab(tester, 'dashboard-tab-activity');
    final moneyIn = find.byKey(const ValueKey('activity-money-in'));
    await _scrollTo(tester, moneyIn);
    expect(
      find.descendant(of: moneyIn, matching: find.text('+৳0')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('activity-money-out')),
        matching: find.text('-৳500'),
      ),
      findsOneWidget,
    );

    // The Income chip still lists the adjustment, since it moved a balance.
    final incomeChip = find.widgetWithText(ChoiceChip, 'Income');
    await _scrollTo(tester, incomeChip);
    await tester.tap(incomeChip);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('transaction-swipe-opening')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('transaction-swipe-lunch')), findsNothing);
    expect(tester.takeException(), isNull);

    // Budget actuals: only the lunch counts, and there's no
    // "Balance Adjustment" row.
    await _openTab(tester, 'dashboard-tab-budget');
    await _scrollTo(tester, find.text('Food'));
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Balance Adjustment'), findsNothing);
    // The Food row and Total Progress: ৳500 of ৳1,000.
    expect(find.text('50%'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('analytics leaves adjustments out of income and spending', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AnalyticsSheet(snapshot: _snapshot),
      ),
    );
    await tester.pumpAndSettle();

    final flow = find.byKey(const ValueKey('analytics-flow-card'));
    // Income is ৳0; the ৳25,000 opening balance isn't income.
    expect(
      find.descendant(of: flow, matching: find.text('৳0')),
      findsOneWidget,
    );
    expect(find.textContaining('৳25,000'), findsNothing);
    expect(find.textContaining('Balance Adjustment'), findsNothing);
    expect(find.text('Top spending: Food'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('budget suggestions ignore balance adjustments', () {
    final transactions = [
      _tx(
        id: 'opening',
        type: 'income',
        amount: 90000,
        date: DateTime.now().subtract(const Duration(days: 30)),
        category: TransactionRecord.balanceAdjustmentCategory,
      ),
      _tx(
        id: 'salary',
        type: 'income',
        amount: 30000,
        date: DateTime.now().subtract(const Duration(days: 25)),
        category: 'Salary',
      ),
      _tx(
        id: 'recount',
        type: 'expense',
        amount: 3000,
        date: DateTime.now().subtract(const Duration(days: 5)),
        category: TransactionRecord.balanceAdjustmentCategory,
      ),
      for (var i = 1; i <= 30; i++)
        _tx(
          id: 'food-$i',
          type: 'expense',
          amount: 200,
          date: DateTime.now().subtract(Duration(days: i)),
          category: 'Food',
        ),
    ];

    final history = summarizeBudgetHistory(transactions: transactions);
    expect(history.hasEnoughData, isTrue);
    // 30 days of history, so one month: the salary alone.
    expect(history.avgMonthlyIncome, 30000);
    expect(history.avgCategorySpending.keys, ['Food']);

    final suggestion = suggestBudgets(transactions: transactions);
    expect(suggestion.amounts.keys, ['Food']);
  });

  test('spend-cut figures ignore balance adjustments', () {
    final context = summarizeSpendCutContext(
      now: DateTime(2026, 12, 15, 12),
      transactions: [
        _tx(
          id: 'opening',
          type: 'income',
          amount: 50000,
          date: DateTime(2026, 12, 2, 9),
          category: TransactionRecord.balanceAdjustmentCategory,
        ),
        _tx(
          id: 'salary',
          type: 'income',
          amount: 20000,
          date: DateTime(2026, 12, 1, 9),
          category: 'Salary',
        ),
        _tx(
          id: 'recount',
          type: 'expense',
          amount: 3000,
          date: DateTime(2026, 12, 3, 9),
          category: TransactionRecord.balanceAdjustmentCategory,
        ),
        _tx(
          id: 'food',
          type: 'expense',
          amount: 900,
          date: DateTime(2026, 12, 4, 9),
          category: 'Food',
        ),
      ],
    );

    expect(context.thisMonthIncome, 20000);
    expect(context.thisMonthCategorySpending, {'Food': 900});
  });
}

Future<void> _pumpDashboard(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: DashboardScreen(user: _user, snapshotLoader: () async => _snapshot),
    ),
  );
}

Future<void> _openTab(WidgetTester tester, String key) async {
  final tab = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(tab, 300, scrollable: _dashboardScrollable());
  await tester.pumpAndSettle();
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Finder _dashboardScrollable() {
  return find
      .descendant(
        of: find.byKey(const ValueKey('dashboard-scroll-view')),
        matching: find.byType(Scrollable),
      )
      .first;
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    260,
    scrollable: _dashboardScrollable(),
  );
  await tester.pumpAndSettle();
}

final _now = DateTime.now();

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'adjustments@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

final _snapshot = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: const [],
  budgets: [
    Budget(
      id: 'budget-food',
      month: DateTime(_now.year, _now.month),
      category: 'Food',
      amount: 1000,
      createdAt: _now,
      updatedAt: _now,
    ),
  ],
  transactions: [
    _tx(
      id: 'opening',
      type: 'income',
      amount: 25000,
      date: _now,
      category: TransactionRecord.balanceAdjustmentCategory,
    ),
    _tx(
      id: 'lunch',
      type: 'expense',
      amount: 500,
      date: _now,
      category: 'Food',
    ),
    _tx(
      id: 'recount',
      type: 'expense',
      amount: 300,
      date: _now,
      category: TransactionRecord.balanceAdjustmentCategory,
    ),
  ],
);

TransactionRecord _tx({
  required String id,
  required String type,
  required double amount,
  required DateTime date,
  String? category,
}) {
  final incoming = type == 'income';
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    toAccountId: incoming ? 'cash' : null,
    fromAccountId: incoming ? null : 'cash',
    category: category,
    occurredAt: date,
    createdAt: date,
  );
}
