import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/analytics/analytics_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';

// Smart Insights compare the month so far with the same days of last month,
// and the month-end projection waits for the first week.
void main() {
  testWidgets('on the 1st, rent paid both months is neither down nor over', (
    tester,
  ) async {
    // November: rent ৳15,000 on the 1st, then ৳500 a day. December so
    // far: just the rent. Comparing with the whole of November used to
    // say "Spending down 49%" and project ৳465,000 (15,000 x 31) at once.
    await _pumpAnalytics(
      tester,
      const Size(320, 568),
      now: DateTime(2026, 12, 1, 10),
      transactions: [
        _expense('nov-rent', 15000, DateTime(2026, 11, 1, 9), 'Rent'),
        for (var day = 2; day <= 30; day++)
          _expense('nov-food-$day', 500, DateTime(2026, 11, day, 9), 'Food'),
        _expense('dec-rent', 15000, DateTime(2026, 12, 1, 9), 'Rent'),
      ],
    );

    expect(find.text('Top spending: Rent'), findsOneWidget);
    expect(find.textContaining('Spending down'), findsNothing);
    expect(find.textContaining('Spending up'), findsNothing);
    expect(find.text('Projected to exceed last month'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on the 10th, less spending compares with the same 10 days', (
    tester,
  ) async {
    // November: ৳1,000 a day (৳10,000 by the 10th, ৳30,000 in all).
    // December: ৳300 a day, ৳3,000 by the 10th.
    await _pumpAnalytics(
      tester,
      const Size(320, 568),
      now: DateTime(2026, 12, 10, 20),
      transactions: [
        for (var day = 1; day <= 30; day++)
          _expense('nov-$day', 1000, DateTime(2026, 11, day, 9), 'Food'),
        for (var day = 1; day <= 10; day++)
          _expense('dec-$day', 300, DateTime(2026, 12, day, 9), 'Food'),
      ],
    );

    expect(find.text('Spending down 70%'), findsOneWidget);
    expect(
      find.text('৳7,000 less than in the first 10 days of last month.'),
      findsOneWidget,
    );
    expect(find.text('Projected to exceed last month'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on the 10th, more spending warns without a "down" insight', (
    tester,
  ) async {
    // December: ৳2,000 a day, ৳20,000 by the 10th, against ৳10,000 by the
    // 10th of November. If the rest goes like November (৳20,000 more), the
    // month ends near ৳40,000, over November's ৳30,000 by more than 20%.
    await _pumpAnalytics(
      tester,
      const Size(1440, 900),
      now: DateTime(2026, 12, 10, 20),
      transactions: [
        for (var day = 1; day <= 30; day++)
          _expense('nov-$day', 1000, DateTime(2026, 11, day, 9), 'Food'),
        for (var day = 1; day <= 10; day++)
          _expense('dec-$day', 2000, DateTime(2026, 12, day, 9), 'Food'),
      ],
    );

    expect(find.text('Spending up 100%'), findsOneWidget);
    expect(
      find.text('৳10,000 more than in the first 10 days of last month.'),
      findsOneWidget,
    );
    expect(find.text('Projected to exceed last month'), findsOneWidget);
    expect(
      find.textContaining('spending will reach about ৳40,000.'),
      findsOneWidget,
    );
    expect(find.textContaining('Spending down'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpAnalytics(
  WidgetTester tester,
  Size size, {
  required DateTime now,
  required List<TransactionRecord> transactions,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: AnalyticsSheet(
        now: now,
        snapshot: DashboardSnapshot(
          accounts: [_cash],
          people: const [],
          investments: const [],
          budgets: const [],
          transactions: transactions,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 1, 1),
);

TransactionRecord _expense(
  String id,
  double amount,
  DateTime date,
  String category,
) {
  return TransactionRecord(
    id: id,
    type: 'expense',
    amount: amount,
    fromAccountId: _cash.id,
    category: category,
    occurredAt: date,
    createdAt: date,
  );
}
