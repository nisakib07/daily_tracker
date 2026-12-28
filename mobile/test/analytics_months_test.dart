import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/formatters.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/monthly_totals.dart';
import 'package:money_master/features/analytics/analytics_sheet.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Review 9.3: Analytics for any month, with trends. The data runs from July
// to December 2026 with nothing at all in September; "now" is 15 December.
void main() {
  group('MonthlyHistory', () {
    final history = MonthlyHistory.fromTransactions(_transactions);

    test('adds up real income and spending only', () {
      final november = history.totalsFor(DateTime(2026, 11));

      // The reconcile and other balance adjustments, the transfer, the loan
      // and the investment are none of these.
      expect(november.income, 50000);
      expect(november.expense, 21500);
      expect(november.saved, 28500);
      expect(november.entries, 5);
      // Mimi-time spending stays under Mimi.
      expect(november.spendingByCategory, {
        'Rent': 15000,
        'Food': 5900,
        'Mimi': 600,
      });
    });

    test('puts an entry in the local month it was made in', () {
      final local = MonthlyHistory.fromTransactions([
        _expense('late', 300, DateTime(2026, 12, 1, 0, 30), 'Food'),
        _expense('evening', 200, DateTime(2026, 11, 30, 23, 45), 'Food'),
      ]);

      expect(local.totalsFor(DateTime(2026, 12)).expense, 300);
      expect(local.totalsFor(DateTime(2026, 11)).expense, 200);
    });

    test('lists every month, with empty ones as zero', () {
      final months = history.monthsEnding(DateTime(2026, 12), 6);
      final numbers = [for (final month in months) month.month.month];

      expect(numbers, [7, 8, 9, 10, 11, 12]);
      expect(months[2].income, 0);
      expect(months[2].expense, 0);
      expect(months[2].isEmpty, isTrue);

      final acrossYears = history.monthsEnding(DateTime(2027, 2), 4);
      final starts = [for (final month in acrossYears) month.month];
      expect(starts, [
        DateTime(2026, 11),
        DateTime(2026, 12),
        DateTime(2027),
        DateTime(2027, 2),
      ]);
    });

    test('knows which months have entries', () {
      expect(history.firstMonth, DateTime(2026, 7));
      expect(history.hasData(DateTime(2026, 8, 20)), isTrue);
      expect(history.hasData(DateTime(2026, 9)), isFalse);
      expect(history.monthsWithData.length, 5);
    });

    test('ranks categories by what was spent', () {
      final months = history.monthsEnding(DateTime(2026, 11), 2);

      expect(MonthlyHistory.categoriesIn(months), ['Rent', 'Food', 'Mimi']);
    });
  });

  group('MonthComparison', () {
    final history = MonthlyHistory.fromTransactions(_transactions);

    test('a finished month is compared with all of the month before', () {
      final november = MonthComparison.of(
        history,
        DateTime(2026, 11),
        now: _now,
      );

      expect(november.versusLabel, 'Oct');
      expect(november.previousDays, isNull);
      expect(november.incomeChange, 'Same as Oct');
      expect(november.spendingChange, '+8% vs Oct');
      expect(november.categoryChange('Food'), '+18% vs Oct');
      expect(november.categoryChange('Mimi'), 'New vs Oct');
      expect(november.categoryChange('Travel'), isNull);
    });

    test('the month in progress is compared like for like', () {
      final december = MonthComparison.of(
        history,
        DateTime(2026, 12),
        now: _now,
      );

      // Only 1-15 November counts: the 20 November food isn't compared.
      expect(december.versusLabel, 'Nov 1–15');
      expect(december.previous.expense, 17900);
      expect(december.spendingChange, '+1% vs Nov 1–15');
      expect(december.categoryChange('Food'), '+3% vs Nov 1–15');
    });

    test('a shorter month before counts all its days', () {
      final march = MonthComparison.of(
        history,
        DateTime(2027, 3),
        now: DateTime(2027, 3, 31, 9),
      );

      expect(march.previousDays, 28);
      expect(march.versusLabel, 'Feb 1–28');
    });

    test('changes read as percentages', () {
      expect(changeVersus(0, 0, 'Nov'), isNull);
      expect(changeVersus(100, 0, 'Nov'), 'New vs Nov');
      expect(changeVersus(100, 100, 'Nov'), 'Same as Nov');
      expect(changeVersus(50, 100, 'Nov'), '-50% vs Nov');
      expect(changeVersus(118, 100, 'Nov'), '+18% vs Nov');
      expect(percentChange(10, 0), isNull);
    });
  });

  group('early in a month', () {
    bool offered(MonthlyHistory history, DateTime day) {
      return shouldSuggestPreviousMonth(history, day);
    }

    test('last month is offered while this one is nearly empty', () {
      // December has 3 entries: on the 2nd, that's nearly empty.
      final history = MonthlyHistory.fromTransactions(_transactions);
      expect(offered(history, DateTime(2026, 12, 2)), isTrue);
      expect(offered(history, DateTime(2026, 12, 7, 23)), isTrue);
      // After the first week it isn't offered any more.
      expect(offered(history, DateTime(2026, 12, 8)), isFalse);

      // With 5 entries already, the month has enough to show.
      final busy = MonthlyHistory.fromTransactions([
        ..._transactions,
        _expense('tea', 50, DateTime(2026, 12, 1, 16), 'Food'),
        _expense('bus', 30, DateTime(2026, 12, 1, 18), 'Transport'),
      ]);
      expect(offered(busy, DateTime(2026, 12, 2)), isFalse);

      // Nothing last month to offer.
      final first = MonthlyHistory.fromTransactions([
        _income('first', 100, DateTime(2027, 2, 1, 9)),
      ]);
      expect(offered(first, DateTime(2027, 2, 2)), isFalse);
    });
  });

  for (final (label, size) in _sizes) {
    testWidgets('arrows move Analytics to another month ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size);

      expect(_monthShown(), 'December 2026');
      expect(_arrow(tester, 'analytics-next-month').onPressed, isNull);

      await _tapKey(tester, 'analytics-previous-month');

      expect(_monthShown(), 'November 2026');
      final flow = find.byKey(const ValueKey('analytics-flow-card'));
      expect(_textIn(flow, '৳50,000'), findsOneWidget);
      expect(_textIn(flow, '৳21,500'), findsOneWidget);
      expect(
        _textIn(flow, 'Income Same as Oct · Spending +8% vs Oct'),
        findsOneWidget,
      );
      final categories = find.byKey(const ValueKey('analytics-category-card'));
      expect(_textIn(categories, 'Mimi'), findsOneWidget);
      expect(_textIn(categories, '+18% vs Oct'), findsOneWidget);
      expect(
        _textIn(categories, 'Top expense categories in November 2026'),
        findsOneWidget,
      );
      expect(find.text('Top spending: Rent'), findsOneWidget);
      expect(_arrow(tester, 'analytics-next-month').onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('any month with entries can be picked ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size);

      await _tapKey(tester, 'analytics-month-button');
      final picker = find.byKey(const ValueKey('analytics-month-picker'));
      expect(picker, findsOneWidget);
      final september = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('analytics-pick-month-2026-09')),
      );
      expect(september.onPressed, isNull);
      final june = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('analytics-pick-month-2026-06')),
      );
      expect(june.onPressed, isNull);
      expect(tester.takeException(), isNull);

      await _tapKey(tester, 'analytics-pick-month-2026-08');

      expect(picker, findsNothing);
      expect(_monthShown(), 'August 2026');
      final flow = find.byKey(const ValueKey('analytics-flow-card'));
      expect(_textIn(flow, '৳19,500'), findsOneWidget);

      // July is the earliest month with entries.
      await _tapKey(tester, 'analytics-previous-month');
      expect(_monthShown(), 'July 2026');
      expect(_arrow(tester, 'analytics-previous-month').onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty month shows zeros, not an error ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size, initialMonth: DateTime(2026, 9));

      expect(_monthShown(), 'September 2026');
      expect(find.text('Nothing recorded in September 2026'), findsOneWidget);
      expect(find.text('No expenses in September 2026.'), findsOneWidget);
      expect(find.text('No budgets set for September 2026.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('trends show six months, empty ones as zero ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size);
      final card = find.byKey(const ValueKey('analytics-trends-card'));

      expect(_textIn(card, '6 months to December 2026'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'September 2026: income ৳0, spending ৳0, saved ৳0',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'December 2026 so far: income ৳50,000, spending ৳18,000, '
          'saved ৳32,000',
        ),
        findsOneWidget,
      );
      final readout = find.byKey(const ValueKey('analytics-trend-readout'));
      expect(_textIn(readout, 'December 2026 so far'), findsOneWidget);
      const change = 'Income Same as Nov 1–15 · Spending +1% vs Nov 1–15';
      expect(_textIn(readout, change), findsOneWidget);

      await _tapKey(tester, 'analytics-money-bar-2026-11');

      expect(_textIn(readout, 'November 2026'), findsOneWidget);
      expect(_textIn(readout, '৳21,500'), findsOneWidget);
      expect(_textIn(readout, '৳28,500'), findsOneWidget);
      // Tapping a bar only reads it out: the month picked stays.
      expect(_monthShown(), 'December 2026');
      expect(tester.takeException(), isNull);
    });

    testWidgets('trends switch to 12 months and to savings ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size);
      final card = find.byKey(const ValueKey('analytics-trends-card'));

      await _tapIn(tester, 'analytics-trend-months', '12 months');
      expect(_textIn(card, '12 months to December 2026'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('analytics-money-bar-2026-01')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('January 2026: income ৳0, spending ৳0, saved ৳0'),
        findsOneWidget,
      );

      await _tapIn(tester, 'analytics-trend-metric', 'Saved');
      expect(_textIn(card, 'Shortfall'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a category trend can be picked ($label)', (tester) async {
      await _pumpAnalytics(tester, size);
      final readout = find.byKey(const ValueKey('analytics-category-readout'));

      // The picked month's biggest category comes first.
      expect(
        _textIn(readout, 'Rent in December 2026 so far: ৳15,000'),
        findsOneWidget,
      );

      await _tapKey(tester, 'analytics-trend-category');
      await tester.tap(find.text('Food').last);
      await tester.pumpAndSettle();

      expect(
        _textIn(readout, 'Food in December 2026 so far: ৳3,000'),
        findsOneWidget,
      );
      expect(_textIn(readout, 'Food +3% vs Nov 1–15'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Food in November 2026: ৳5,900'),
        findsOneWidget,
      );

      await _tapKey(tester, 'analytics-previous-month');
      expect(_textIn(readout, 'Food in November 2026: ৳5,900'), findsOneWidget);
      expect(_textIn(readout, 'Food +18% vs Oct'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('charts draw in dark mode ($label)', (tester) async {
      await _pumpAnalytics(tester, size, theme: AppTheme.dark());

      expect(
        find.byKey(const ValueKey('analytics-money-trend-chart')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('analytics-category-trend-chart')),
        findsOneWidget,
      );
      await _tapIn(tester, 'analytics-trend-metric', 'Saved');
      await _tapIn(tester, 'analytics-trend-months', '12 months');
      expect(tester.takeException(), isNull);
    });

    testWidgets('early in a month, last month is one tap away ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(
        tester,
        size,
        now: DateTime(2026, 12, 2, 10),
        transactions: [
          ..._transactions.where((item) => item.occurredAt.month != 12),
          _income('dec-salary', 50000, DateTime(2026, 12, 1, 9)),
        ],
      );
      final hint = find.byKey(const ValueKey('analytics-early-month-hint'));

      expect(_monthShown(), 'December 2026');
      expect(
        _textIn(hint, 'December has just started (1 entry so far).'),
        findsOneWidget,
      );

      await tester.tap(_textIn(hint, 'See November'));
      await tester.pumpAndSettle();

      expect(_monthShown(), 'November 2026');
      expect(hint, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no hint once the month is well under way ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size);

      expect(
        find.byKey(const ValueKey('analytics-early-month-hint')),
        findsNothing,
      );
    });

    testWidgets('the health score stays on the last full month ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size, initialMonth: DateTime(2026, 8));
      final month = find.byKey(const ValueKey('analytics-health-month'));
      final note = find.byKey(const ValueKey('analytics-health-note'));

      expect(tester.widget<Text>(month).data, 'For November 2026');
      expect(tester.widget<Text>(note).data, 'Always the last full month');

      await _tapKey(tester, 'analytics-month-button');
      await _tapKey(tester, 'analytics-pick-month-2026-11');

      expect(tester.widget<Text>(month).data, 'For November 2026');
      expect(note, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('budget against actual follows the month ($label)', (
      tester,
    ) async {
      await _pumpAnalytics(tester, size);
      final card = find.byKey(const ValueKey('analytics-budget-card'));

      expect(_textIn(card, '৳3,000 of ৳6,000'), findsOneWidget);
      expect(_textIn(card, 'December 2026 so far'), findsOneWidget);

      await _tapKey(tester, 'analytics-previous-month');

      expect(_textIn(card, '৳20,900 of ৳20,000'), findsOneWidget);
      expect(_textIn(card, '৳900 over'), findsOneWidget);
      // Mimi has no budget, so its spending is outside budgets.
      expect(_textIn(card, 'Outside budgets: ৳600'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Analytics month leaves the dashboard alone ($label)', (
      tester,
    ) async {
      final thisMonth = DateTime(DateTime.now().year, DateTime.now().month);
      final lastMonth = DateTime(thisMonth.year, thisMonth.month - 1);
      await _pumpDashboard(tester, size, thisMonth: thisMonth);

      await tester.tap(find.byTooltip('Analytics').first);
      await tester.pumpAndSettle();
      expect(_monthShown(), formatMonth(thisMonth));
      await _tapKey(tester, 'analytics-previous-month');
      expect(_monthShown(), formatMonth(lastMonth));

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('analytics-workspace')), findsNothing);

      // Opening Analytics again starts on this month.
      await tester.tap(find.byTooltip('Analytics').first);
      await tester.pumpAndSettle();
      expect(_monthShown(), formatMonth(thisMonth));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // The Monthly snapshot kept its own month.
      final details = find.byKey(const ValueKey('home-month-details-toggle'));
      await tester.ensureVisible(details);
      await tester.pumpAndSettle();
      await tester.tap(details);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Monthly snapshot'),
        260,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('dashboard-scroll-view')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text(formatMonth(thisMonth)), findsWidgets);
      expect(find.text(formatMonth(lastMonth)), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

const _sizes = [('320x568', Size(320, 568)), ('1440x900', Size(1440, 900))];

final _now = DateTime(2026, 12, 15, 12);

Future<void> _pumpAnalytics(
  WidgetTester tester,
  Size size, {
  DateTime? now,
  DateTime? initialMonth,
  List<TransactionRecord>? transactions,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: AnalyticsSheet(
        now: now ?? _now,
        initialMonth: initialMonth,
        snapshot: DashboardSnapshot(
          accounts: [_cash, _bkash],
          people: [_rahim],
          investments: const [],
          budgets: _budgets,
          transactions: transactions ?? _transactions,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpDashboard(
  WidgetTester tester,
  Size size, {
  required DateTime thisMonth,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final snapshot = DashboardSnapshot(
    accounts: [_cash],
    people: const [],
    investments: const [],
    budgets: const [],
    transactions: [
      _income('this-salary', 30000, thisMonth),
      _expense('this-food', 400, thisMonth, 'Food'),
      _income(
        'last-salary',
        30000,
        DateTime(thisMonth.year, thisMonth.month - 1, 10),
      ),
    ],
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: DashboardScreen(user: _user, snapshotLoader: () async => snapshot),
    ),
  );
  await tester.pumpAndSettle();
}

/// The month the Analytics month bar shows.
String? _monthShown() {
  final button = find.byKey(const ValueKey('analytics-month-button'));
  final text = find.descendant(of: button, matching: find.byType(Text));
  return (text.evaluate().single.widget as Text).data;
}

IconButton _arrow(WidgetTester tester, String key) {
  return tester.widget<IconButton>(find.byKey(ValueKey(key)));
}

Finder _textIn(Finder parent, String text) {
  return find.descendant(of: parent, matching: find.text(text));
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// Taps the segment labelled [text] of the segmented button keyed [key].
Future<void> _tapIn(WidgetTester tester, String key, String text) async {
  final target = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.text(text),
  );
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'months@example.com',
  createdAt: '2026-07-01T00:00:00.000Z',
);

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 7),
);

final _bkash = Account(
  id: 'bkash',
  name: 'bKash',
  type: 'wallet',
  createdAt: DateTime(2026, 7),
);

final _rahim = Person(id: 'rahim', name: 'Rahim', createdAt: DateTime(2026, 7));

final _budgets = [
  _budget('nov-food', DateTime(2026, 11), 'Food', 5000),
  _budget('nov-rent', DateTime(2026, 11), 'Rent', 15000),
  _budget('dec-food', DateTime(2026, 12), 'Food', 6000),
];

/// July to December 2026, nothing in September. Salary on the 1st, rent on
/// the 2nd; food grows 5,000 -> 5,900 from October to November (+18%).
final _transactions = [
  for (final month in [7, 8, 10, 11, 12]) ...[
    _income('salary-$month', 50000, DateTime(2026, month, 1, 9)),
    _expense('rent-$month', 15000, DateTime(2026, month, 2, 9), 'Rent'),
  ],
  _expense('food-7', 4000, DateTime(2026, 7, 12, 13), 'Food'),
  _expense('food-8', 4500, DateTime(2026, 8, 12, 13), 'Food'),
  _expense('food-10', 5000, DateTime(2026, 10, 12, 13), 'Food'),
  _expense('food-11a', 2900, DateTime(2026, 11, 10, 13), 'Food'),
  _expense('food-11b', 3000, DateTime(2026, 11, 20, 13), 'Food'),
  _expense('food-12', 3000, DateTime(2026, 12, 10, 13), 'Food'),
  // Mimi time: saved under Mimi, what it was for kept in the note.
  _expense(
    'mimi-11',
    600,
    DateTime(2026, 11, 18, 19),
    'Mimi',
    note: 'Food · lunch',
  ),
  // None of these is income or spending.
  _record(
    'reconcile-11',
    'income',
    20000,
    DateTime(2026, 11, 25, 9),
    to: _bkash.id,
    category: TransactionRecord.balanceAdjustmentCategory,
    note: '${TransactionRecord.reconcileNotePrefix}৳80,000',
  ),
  _record(
    'recount-11',
    'expense',
    1000,
    DateTime(2026, 11, 26, 9),
    from: _cash.id,
    category: TransactionRecord.balanceAdjustmentCategory,
  ),
  _record(
    'transfer-11',
    'transfer',
    3000,
    DateTime(2026, 11, 5, 9),
    from: _cash.id,
    to: _bkash.id,
  ),
  _record(
    'lend-11',
    'lend',
    2000,
    DateTime(2026, 11, 6, 9),
    from: _cash.id,
    person: _rahim.id,
  ),
];

Budget _budget(String id, DateTime month, String category, double amount) {
  return Budget(
    id: id,
    month: month,
    category: category,
    amount: amount,
    createdAt: month,
    updatedAt: month,
  );
}

TransactionRecord _income(String id, double amount, DateTime date) {
  return _record(id, 'income', amount, date, to: _cash.id, category: 'Salary');
}

TransactionRecord _expense(
  String id,
  double amount,
  DateTime date,
  String category, {
  String? note,
}) {
  return _record(
    id,
    'expense',
    amount,
    date,
    from: _cash.id,
    category: category,
    note: note,
  );
}

TransactionRecord _record(
  String id,
  String type,
  double amount,
  DateTime date, {
  String? from,
  String? to,
  String? person,
  String? category,
  String? note,
}) {
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: from,
    toAccountId: to,
    personId: person,
    category: category,
    note: note,
    occurredAt: date,
    createdAt: date,
  );
}
