import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Deleting an investment deletes its transactions, which moves account
// balances. The confirmation says by how much.
void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('deleting a closed investment lowers balances ($label)', (
      tester,
    ) async {
      // ৳100,000 in, ৳120,000 back: the ৳120,000 that came back goes too.
      await _openDeleteDialog(tester, size, _snapshot(returned: 120000));

      expect(
        find.textContaining('This deletes Fixed deposit and all of its'),
        findsOneWidget,
      );
      expect(
        find.textContaining('will go down by ৳20,000 in total.'),
        findsOneWidget,
      );
      await _cancel(tester);
    });

    testWidgets('deleting an active investment raises balances ($label)', (
      tester,
    ) async {
      // ৳100,000 in, nothing back yet: it reappears in the accounts.
      await _openDeleteDialog(tester, size, _snapshot(returned: 0));

      expect(
        find.textContaining('will go up by ৳100,000 in total.'),
        findsOneWidget,
      );
      await _cancel(tester);
    });
  }
}

Future<void> _openDeleteDialog(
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
  await tester.pumpAndSettle();

  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    await tester.tap(find.text('Invest').last);
  } else {
    final tab = find.byKey(const ValueKey('dashboard-tab-investments'));
    await _scrollTo(tester, tab);
    await tester.tap(tab);
  }
  await tester.pumpAndSettle();

  // Not .first: that throws while the row hasn't been built yet (below the
  // fold on a small phone) instead of letting the scroll find it.
  final menu = find.byTooltip('Investment actions');
  await _scrollTo(tester, menu);
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Delete').last);
  await tester.pumpAndSettle();
  expect(find.text('Delete Investment?'), findsOneWidget);
}

Future<void> _cancel(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
  await tester.pumpAndSettle();
  expect(find.text('Delete Investment?'), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    260,
    scrollable: _dashboardScrollable(),
  );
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

DashboardSnapshot _snapshot({required double returned}) {
  final investment = Investment(
    id: 'deposit',
    name: 'Fixed deposit',
    status: returned > 0 ? 'closed' : 'active',
    createdAt: _now,
  );
  return DashboardSnapshot(
    accounts: [_cash],
    people: const [],
    investments: [investment],
    budgets: const [],
    transactions: [
      TransactionRecord(
        id: 'deposit-in',
        type: 'invest',
        amount: 100000,
        fromAccountId: _cash.id,
        investmentId: investment.id,
        occurredAt: _now,
        createdAt: _now,
      ),
      if (returned > 0)
        TransactionRecord(
          id: 'deposit-back',
          type: 'invest_return',
          amount: returned,
          toAccountId: _cash.id,
          investmentId: investment.id,
          occurredAt: _now,
          createdAt: _now,
        ),
    ],
  );
}
