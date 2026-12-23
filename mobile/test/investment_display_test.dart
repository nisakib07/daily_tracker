import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/analytics/analytics_sheet.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    testWidgets(
      'an active investment shows money still invested, not a loss '
      '(${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        await _pumpDashboard(tester, size, _activeOnly);
        await tester.pumpAndSettle();
        await _openTab(tester, 'dashboard-tab-investments');

        final headline = find.byKey(
          const ValueKey('investment-summary-headline'),
        );
        await _scrollTo(tester, headline);
        expect(find.text('STILL INVESTED'), findsOneWidget);
        expect(tester.widget<Text>(headline).data, '৳100,000');
        expect(
          find.text('Profit or loss shows once an investment is closed.'),
          findsOneWidget,
        );
        expect(find.textContaining('ROI'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('investment-summary-card')),
            matching: find.textContaining('-৳'),
          ),
          findsNothing,
        );

        await _scrollTo(tester, find.text('0.0% returned so far'));
        expect(find.text('Still invested'), findsOneWidget);
        expect(find.text('0.0% returned so far'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'profit and ROI come from closed investments only '
      '(${size.width.toInt()}x${size.height.toInt()})',
      (tester) async {
        await _pumpDashboard(tester, size, _mixed);
        await tester.pumpAndSettle();
        await _openTab(tester, 'dashboard-tab-investments');

        final headline = find.byKey(
          const ValueKey('investment-summary-headline'),
        );
        await _scrollTo(tester, headline);
        expect(find.text('REALIZED PROFIT / LOSS'), findsOneWidget);
        // Fixed deposit: ৳100,000 in, ৳120,000 back. The active ৳50,000
        // (৳5,000 back so far) isn't counted as a loss.
        expect(tester.widget<Text>(headline).data, '+৳20,000');
        expect(find.text('+20.0% ROI'), findsWidgets);
        expect(
          find.text('From 1 closed investment. ৳45,000 is still invested.'),
          findsOneWidget,
        );

        await _scrollTo(tester, find.text('10.0% returned so far'));
        expect(find.text('10.0% returned so far'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the investment insight never calls active capital a loss', (
    tester,
  ) async {
    await _pumpAnalytics(tester, _activeOnly);

    expect(find.text('Investment portfolio'), findsOneWidget);
    const expected = 'Invested ৳100,000, ৳0 returned so far.';
    expect(find.text(expected), findsOneWidget);
    expect(find.textContaining('Loss'), findsNothing);
    expect(find.textContaining('ROI'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the investment insight reports closed profit separately', (
    tester,
  ) async {
    await _pumpAnalytics(tester, _mixed);

    const expected =
        'Profit ৳20,000 on closed ones, ROI 20.0%. ৳45,000 is still invested.';
    expect(find.text(expected), findsOneWidget);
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

Future<void> _pumpAnalytics(
  WidgetTester tester,
  DashboardSnapshot snapshot,
) async {
  tester.view.physicalSize = const Size(1000, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: AnalyticsSheet(snapshot: snapshot),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTab(WidgetTester tester, String key) async {
  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    final label = switch (key) {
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
  email: 'investor@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

final _stocks = Investment(
  id: 'stocks',
  name: 'DSE stocks',
  status: 'active',
  createdAt: _now,
);

final _deposit = Investment(
  id: 'deposit',
  name: 'Fixed deposit',
  status: 'closed',
  createdAt: _now.subtract(const Duration(days: 400)),
);

final _activeOnly = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: [_stocks],
  budgets: const [],
  transactions: [
    _tx(id: 'stocks-in', type: 'invest', amount: 100000, investment: _stocks),
  ],
);

final _mixed = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: [_stocks, _deposit],
  budgets: const [],
  transactions: [
    _tx(id: 'stocks-in', type: 'invest', amount: 50000, investment: _stocks),
    _tx(
      id: 'stocks-back',
      type: 'invest_return',
      amount: 5000,
      investment: _stocks,
    ),
    _tx(id: 'deposit-in', type: 'invest', amount: 100000, investment: _deposit),
    _tx(
      id: 'deposit-back',
      type: 'invest_return',
      amount: 120000,
      investment: _deposit,
    ),
  ],
);

TransactionRecord _tx({
  required String id,
  required String type,
  required double amount,
  required Investment investment,
}) {
  final returned = type == 'invest_return';
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: returned ? null : _cash.id,
    toAccountId: returned ? _cash.id : null,
    investmentId: investment.id,
    occurredAt: _now,
    createdAt: _now,
  );
}
