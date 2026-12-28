import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Budgets: Food ৳5,000 and Transport ৳2,000. Rent has no budget. Income
// this month is ৳20,000.
void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('unbudgeted rent does not push Total Progress over ($label)', (
      tester,
    ) async {
      // Food ৳4,000 and Transport ৳1,500 are inside their budgets.
      await _pumpDashboard(tester, size, _snapshot(food: 4000));
      await tester.pumpAndSettle();
      await _openTab(tester, 'dashboard-tab-budget');

      final percent = find.byKey(const ValueKey('budget-total-percent'));
      await _scrollTo(tester, percent);
      // ৳5,500 of ৳7,000 is 79%, not "100%, Over ৳13,500".
      expect(tester.widget<Text>(percent).data, '79%');
      expect(find.text('Spent ৳5,500 of ৳7,000'), findsOneWidget);
      expect(find.text('Remaining ৳1,500'), findsOneWidget);
      expect(find.textContaining('Over ৳'), findsNothing);
      final unbudgeted = find.byKey(
        const ValueKey('budget-unbudgeted-spending'),
      );
      expect(tester.widget<Text>(unbudgeted).data, 'Outside budgets: ৳15,000');
      expect(tester.takeException(), isNull);
    });

    testWidgets('an overspent budget shows its real percentage ($label)', (
      tester,
    ) async {
      // Food: ৳12,500 against ৳5,000.
      await _pumpDashboard(tester, size, _snapshot(food: 12500));
      await tester.pumpAndSettle();
      await _openTab(tester, 'dashboard-tab-budget');

      final percent = find.byKey(const ValueKey('budget-total-percent'));
      await _scrollTo(tester, percent);
      // ৳14,000 spent in budgeted categories against ৳7,000.
      expect(tester.widget<Text>(percent).data, '200%');
      expect(find.text('Over ৳7,000'), findsOneWidget);

      await _scrollTo(tester, find.text('250%'));
      expect(find.text('250%'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      // Only the bar is capped.
      final foodCard = find.ancestor(
        of: find.text('250%'),
        matching: find.byType(Card),
      );
      final foodBar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: foodCard.first,
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      expect(foodBar.value, 1.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a negative savings rate shows as negative, in rose ($label)', (
      tester,
    ) async {
      // ৳29,000 spent against ৳20,000 of income: -45%, not a green 0%.
      await _pumpDashboard(tester, size, _snapshot(food: 12500));
      await tester.pumpAndSettle();

      await _openMonthDetails(tester);
      final rate = find.byKey(const ValueKey('monthly-savings-rate'));
      await _scrollTo(tester, rate);
      final text = tester.widget<Text>(rate);
      expect(text.data, '-45%');
      expect(text.style?.color, AppPalette.light.rose);
      expect(find.text('Savings rate (overspent)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a positive savings rate stays emerald', (tester) async {
    // No rent: ৳20,000 in, ৳4,500 on food and ৳1,500 on transport.
    await _pumpDashboard(
      tester,
      const Size(900, 2600),
      _snapshot(food: 4500, rent: 0),
    );
    await tester.pumpAndSettle();

    await _openMonthDetails(tester);
    final rate = find.byKey(const ValueKey('monthly-savings-rate'));
    await _scrollTo(tester, rate);
    final text = tester.widget<Text>(rate);
    expect(text.data, '70%');
    expect(text.style?.color, AppPalette.light.emerald);
    expect(find.text('Savings rate'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpDashboard(
  WidgetTester tester,
  Size size,
  DashboardSnapshot snapshot,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: DashboardScreen(user: _user, snapshotLoader: () async => snapshot),
    ),
  );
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
  email: 'budgeter@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

DashboardSnapshot _snapshot({required double food, double rent = 15000}) {
  final month = DateTime(_now.year, _now.month);
  return DashboardSnapshot(
    accounts: [_cash],
    people: const [],
    investments: const [],
    budgets: [_budget('Food', 5000, month), _budget('Transport', 2000, month)],
    transactions: [
      _tx(id: 'salary', type: 'income', amount: 20000, category: 'Salary'),
      _tx(id: 'food', type: 'expense', amount: food, category: 'Food'),
      _tx(id: 'bus', type: 'expense', amount: 1500, category: 'Transport'),
      if (rent > 0)
        _tx(id: 'rent', type: 'expense', amount: rent, category: 'Rent'),
    ],
  );
}

Budget _budget(String category, double amount, DateTime month) {
  return Budget(
    id: 'budget-$category',
    month: month,
    category: category,
    amount: amount,
    createdAt: _now,
    updatedAt: _now,
  );
}

TransactionRecord _tx({
  required String id,
  required String type,
  required double amount,
  required String category,
}) {
  final income = type == 'income';
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: income ? null : _cash.id,
    toAccountId: income ? _cash.id : null,
    category: category,
    occurredAt: _now,
    createdAt: _now,
  );
}

/// The savings rate is in this month's details, opened from Home's strip.
Future<void> _openMonthDetails(WidgetTester tester) async {
  final details = find.byKey(const ValueKey('home-month-details-toggle'));
  await tester.ensureVisible(details);
  await tester.pumpAndSettle();
  await tester.tap(details);
  await tester.pumpAndSettle();
}
