import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/formatters.dart';
import 'package:money_master/data/budget_status.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/budget/budget_entry_sheet.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _sizes = [Size(320, 568), Size(1440, 900)];

void main() {
  group('budget status', () {
    test('budgets for a month leave out other months and zero amounts', () {
      expect(
        budgetsForMonth([
          _budget(_thisMonth, 'Food', 1000),
          _budget(_thisMonth, 'Rent', 0),
          _budget(_lastMonth, 'Transport', 500),
        ], _thisMonth),
        {'Food': 1000},
      );
    });

    test('a warning says how far over a category goes', () {
      final budgets = [_budget(_thisMonth, 'Food', 1000)];
      final spent = [_expense('lunch', 900, _today, 'Food')];

      expect(
        budgetWarning(
          budgets: budgets,
          transactions: spent,
          category: 'Food',
          date: _today,
          amount: 100,
        ),
        isNull,
      );
      expect(
        budgetWarning(
          budgets: budgets,
          transactions: spent,
          category: 'Food',
          date: _today,
          amount: 250,
        ),
        startsWith('This takes Food ৳150 over its ৳1,000 budget'),
      );
      expect(
        budgetWarning(
          budgets: budgets,
          transactions: [...spent, _expense('dinner', 300, _today, 'Food')],
          category: 'Food',
          date: _today,
          amount: 50,
        ),
        startsWith('Food is already ৳200 over its ৳1,000 budget'),
      );
      // No budget for the category, or for that month: nothing to say.
      expect(
        budgetWarning(
          budgets: budgets,
          transactions: spent,
          category: 'Transport',
          date: _today,
          amount: 5000,
        ),
        isNull,
      );
    });
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('Set Budgets copies last month in one tap ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      await _pumpPage(
        tester,
        size,
        BudgetEntrySheet(
          month: _thisMonth,
          categories: const ['Food', 'Transport'],
          existingBudgets: const {},
          previousMonthBudgets: const {'Food': 3000, 'Rent': 12000},
          transactions: const [],
          dataSource: source,
        ),
      );

      await tester.tap(find.byKey(const ValueKey('budget-copy-last-month')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Filled in 2 budgets'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Save Budgets'));
      await tester.pumpAndSettle();
      expect(source.budgetChanges, [
        {'Food': 3000, 'Rent': 12000},
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Budget tab offers last month\'s budgets ($label)', (
      tester,
    ) async {
      final source = _Recorder(
        _snapshot(
          budgets: [
            _budget(_lastMonth, 'Food', 3000),
            _budget(_lastMonth, 'Rent', 12000),
          ],
        ),
      );
      await _pumpDashboard(tester, size, source: source);
      await _openTab(tester, 'dashboard-tab-budget');

      final copy = find.byKey(const ValueKey('budget-copy-last-month'));
      await tester.dragUntilVisible(
        copy.hitTestable(),
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Copy ${formatMonth(_lastMonth)} (৳15,000)'),
        findsOneWidget,
      );
      await tester.tap(copy);
      await tester.pumpAndSettle();

      expect(source.budgetChanges, [
        {'Food': 3000, 'Rent': 12000},
      ]);
      expect(source.budgetMonths, [_thisMonth]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Budget tab warns about categories over budget ($label)', (
      tester,
    ) async {
      await _pumpDashboard(
        tester,
        size,
        snapshot: _snapshot(
          budgets: [
            _budget(_thisMonth, 'Food', 1000),
            _budget(_lastMonth, 'Food', 1000),
          ],
          transactions: [_expense('groceries', 1500, _today, 'Food')],
        ),
      );
      await _openTab(tester, 'dashboard-tab-budget');

      final warning = find.byKey(const ValueKey('budget-over-warning'));
      await tester.dragUntilVisible(
        warning,
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Food is ৳500 over budget for ${formatMonth(_thisMonth)}.'),
        findsOneWidget,
      );
      // This month already has budgets, so there's nothing to copy.
      expect(
        find.byKey(const ValueKey('budget-copy-last-month')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('browsing Activity months leaves Budget alone ($label)', (
      tester,
    ) async {
      await _pumpDashboard(tester, size, snapshot: _snapshot());

      await _openTab(tester, 'dashboard-tab-activity');
      final modes = find.byKey(const ValueKey('activity-mode-switcher'));
      await tester.dragUntilVisible(
        modes.hitTestable(),
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: modes, matching: find.text('Monthly')),
      );
      await tester.pumpAndSettle();

      final previous = find.byTooltip('Previous month').last;
      await tester.dragUntilVisible(
        previous.hitTestable(),
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(
        find.text('Activity in ${formatMonth(_lastMonth)}'),
        findsOneWidget,
      );

      await _openTab(tester, 'dashboard-tab-budget');
      expect(
        find.widgetWithText(OutlinedButton, formatMonth(_thisMonth)),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(OutlinedButton, formatMonth(_lastMonth)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pumpPage(WidgetTester tester, Size size, Widget page) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: page));
  await tester.pumpAndSettle();
}

Future<void> _pumpDashboard(
  WidgetTester tester,
  Size size, {
  MoneyDataSource? source,
  DashboardSnapshot? snapshot,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: source != null
          ? DashboardScreen(user: _user, dataSource: source)
          : DashboardScreen(user: _user, snapshotLoader: () async => snapshot!),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTab(WidgetTester tester, String key) async {
  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    final label = switch (key) {
      'dashboard-tab-home' => 'Home',
      'dashboard-tab-activity' => 'Activity',
      'dashboard-tab-ledger' => 'Ledger',
      'dashboard-tab-budget' => 'Budget',
      'dashboard-tab-investments' => 'Invest',
      _ => throw ArgumentError.value(key, 'key'),
    };
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
    return;
  }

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

class _Recorder implements MoneyDataSource {
  _Recorder([this.snapshot]);

  final DashboardSnapshot? snapshot;
  final budgetChanges = <Map<String, double?>>[];
  final budgetMonths = <DateTime>[];

  @override
  Future<DashboardSnapshot> fetchDashboard() async => snapshot!;

  @override
  Future<void> saveBudgetChanges({
    required DateTime month,
    required Map<String, double?> changes,
  }) async {
    budgetMonths.add(month);
    budgetChanges.add(Map<String, double?>.from(changes));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'someone@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _today = DateTime.now();
final _thisMonth = DateTime(_today.year, _today.month);
final _lastMonth = DateTime(_today.year, _today.month - 1);

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 1, 1),
);

DashboardSnapshot _snapshot({
  List<Budget> budgets = const [],
  List<TransactionRecord> transactions = const [],
}) {
  return DashboardSnapshot(
    accounts: [_cash],
    people: const [],
    investments: const [],
    budgets: budgets,
    transactions: [
      TransactionRecord(
        id: 'pay',
        type: 'income',
        amount: 50000,
        toAccountId: _cash.id,
        category: 'Salary',
        occurredAt: _today,
        createdAt: _today,
      ),
      ...transactions,
    ],
  );
}

Budget _budget(DateTime month, String category, double amount) {
  return Budget(
    id: '$category-${month.year}-${month.month}',
    month: month,
    category: category,
    amount: amount,
    createdAt: month,
    updatedAt: month,
  );
}

TransactionRecord _expense(
  String id,
  double amount,
  DateTime at,
  String category,
) {
  return TransactionRecord(
    id: id,
    type: 'expense',
    amount: amount,
    fromAccountId: _cash.id,
    category: category,
    occurredAt: at,
    createdAt: at,
  );
}
