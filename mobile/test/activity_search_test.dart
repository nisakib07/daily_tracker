import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/formatters.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The Activity tab opens on today, but a search looks through all history:
// "when did I last pay the electricity bill?"
void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('search covers all history, grouped by month ($label)', (
      tester,
    ) async {
      await _pumpDashboard(tester, size);
      await _search(tester, 'electricity');

      expect(find.text('Search results'), findsOneWidget);
      // Both bills, the refund and the balance adjustment match.
      expect(find.text('4 matches'), findsOneWidget);
      // The adjustment isn't money earned, so it stays out of the totals.
      _expectValue('activity-search-money-in', '+৳300');
      _expectValue('activity-search-money-out', '-৳2,700');

      for (final month in [_monthsAgo(1), _monthsAgo(2), _monthsAgo(4)]) {
        await _scrollTo(tester, find.text(formatMonth(month)));
        expect(find.text(formatMonth(month)), findsOneWidget);
      }
      await _scrollTo(tester, find.byKey(_swipeKey('bill-august')));
      expect(find.byKey(_swipeKey('bill-october')), findsOneWidget);
      expect(find.byKey(_swipeKey('groceries')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('search still respects the type filter ($label)', (
      tester,
    ) async {
      await _pumpDashboard(tester, size);
      final expenseChip = find.widgetWithText(ChoiceChip, 'Expense');
      await _scrollTo(tester, expenseChip);
      await tester.tap(expenseChip);
      await tester.pumpAndSettle();
      await _search(tester, 'electricity');

      expect(find.text('2 matches'), findsOneWidget);
      _expectValue('activity-search-money-in', '+৳0');
      _expectValue('activity-search-money-out', '-৳2,700');
      expect(find.byKey(_swipeKey('refund')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty search says it searched all history ($label)', (
      tester,
    ) async {
      await _pumpDashboard(tester, size);
      await _search(tester, 'doctor');

      await _scrollTo(tester, find.text('No activity found'));
      expect(
        find.text('Nothing in your history matches this search.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('activity-search-money-in')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('without a search the cash flow card covers only today', (
    tester,
  ) async {
    await _pumpDashboard(tester, const Size(900, 2600));

    expect(find.text("Today's Activity"), findsOneWidget);
    _expectValue('activity-money-out', '-৳800');
    expect(find.byKey(_swipeKey('groceries')), findsOneWidget);
    expect(find.byKey(_swipeKey('bill-october')), findsNothing);

    // Searching leaves the cash flow card on today.
    await _search(tester, 'electricity');
    _expectValue('activity-money-out', '-৳800');
    expect(tester.takeException(), isNull);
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
  await tester.pumpAndSettle();
  // Home shows only the latest few; these are about the Activity page.
  await tester.tap(find.byKey(const ValueKey('dashboard-tab-activity')));
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String query) async {
  final field = find.widgetWithText(TextField, 'Search all history');
  await _scrollTo(tester, field);
  await tester.enterText(field, query);
  await tester.pumpAndSettle();
}

void _expectValue(String key, String value) {
  expect(
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(value)),
    findsOneWidget,
  );
}

ValueKey<String> _swipeKey(String id) => ValueKey('transaction-swipe-$id');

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

DateTime _monthsAgo(int months) => DateTime(_now.year, _now.month - months);

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'searcher@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

final _snapshot = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: const [],
  budgets: const [],
  transactions: [
    _tx('groceries', 'expense', 800, _now, 'Food', 'Groceries'),
    _tx(
      'recount',
      'income',
      5000,
      _day(1, 12),
      TransactionRecord.balanceAdjustmentCategory,
      'Electricity deposit counted again',
    ),
    _tx('refund', 'income', 300, _day(2, 20), 'Refund', 'Electricity refund'),
    _tx('bill-october', 'expense', 1500, _day(2, 6), 'Bills', 'Electricity'),
    _tx('bill-august', 'expense', 1200, _day(4, 5), 'Bills', 'Electricity'),
  ],
);

DateTime _day(int monthsAgo, int day) {
  return DateTime(_now.year, _now.month - monthsAgo, day, 10);
}

TransactionRecord _tx(
  String id,
  String type,
  double amount,
  DateTime date,
  String category,
  String note,
) {
  final income = type == 'income';
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: income ? null : _cash.id,
    toAccountId: income ? _cash.id : null,
    category: category,
    note: note,
    occurredAt: date,
    createdAt: date,
  );
}
