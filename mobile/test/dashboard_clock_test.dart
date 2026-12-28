import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The app is opened late at night, sent to the background, and resumed the
// next morning. The selected day and month should move on with the clock.
void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('the Activity day follows the clock past midnight ($label)', (
      tester,
    ) async {
      final today = DateTime.now();
      var now = DateTime(today.year, today.month, today.day - 1, 23);
      final transactions = [
        _tx('snack', DateTime(today.year, today.month, today.day - 1, 22)),
        _tx('breakfast', DateTime(today.year, today.month, today.day, 7)),
      ];
      await _pumpDashboard(tester, size, transactions, clock: () => now);
      await _openActivity(tester);

      const snack = ValueKey('transaction-swipe-snack');
      const breakfast = ValueKey('transaction-swipe-breakfast');
      await _scrollTo(tester, find.byKey(snack));
      expect(find.byKey(breakfast), findsNothing);

      // 08:30 the next morning.
      now = DateTime(today.year, today.month, today.day, 8, 30);
      await _leaveAndReturn(tester);

      await _scrollTo(tester, find.byKey(breakfast));
      expect(find.byKey(snack), findsNothing);
      expect(find.text("Today's Activity"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('this month on Home moves into a new month ($label)', (
      tester,
    ) async {
      var now = DateTime(2026, 11, 30, 23);
      final transactions = [
        _tx('rent', DateTime(2026, 11, 30, 9)),
        _tx('coffee', DateTime(2026, 12, 1, 7)),
      ];
      await _pumpDashboard(tester, size, transactions, clock: () => now);

      final month = find.byKey(const ValueKey('home-month-period'));
      expect(tester.widget<Text>(month).data, 'Nov 2026');
      // The month's details, opened from the strip, show the same month.
      final details = find.byKey(const ValueKey('home-month-details-toggle'));
      await _scrollTo(tester, details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('November 2026'));
      expect(find.text('December 2026'), findsNothing);

      now = DateTime(2026, 12, 1, 8);
      await _leaveAndReturn(tester);

      await _scrollTo(tester, find.text('December 2026'));
      expect(find.text('November 2026'), findsNothing);
      tester.state<ScrollableState>(_dashboardScrollable()).position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(month).data, 'Dec 2026');

      // Activity opens on the new day.
      await _openActivity(tester);
      const coffee = ValueKey('transaction-swipe-coffee');
      const rent = ValueKey('transaction-swipe-rent');
      await _scrollTo(tester, find.byKey(coffee));
      expect(find.byKey(rent), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a day picked by hand stays picked after midnight ($label)', (
      tester,
    ) async {
      final today = DateTime.now();
      var now = DateTime(today.year, today.month, today.day - 1, 23);
      final transactions = [
        _tx('lunch', DateTime(today.year, today.month, today.day - 2, 13)),
        _tx('snack', DateTime(today.year, today.month, today.day - 1, 22)),
      ];
      await _pumpDashboard(tester, size, transactions, clock: () => now);
      await _openActivity(tester);

      // Step back from yesterday to the day before.
      final previous = find.byTooltip('Previous day');
      await _scrollTo(tester, previous);
      await tester.tap(previous);
      await tester.pumpAndSettle();
      const lunch = ValueKey('transaction-swipe-lunch');
      await _scrollTo(tester, find.byKey(lunch));

      now = DateTime(today.year, today.month, today.day, 8, 30);
      await _leaveAndReturn(tester);

      await _scrollTo(tester, find.byKey(lunch));
      const snack = ValueKey('transaction-swipe-snack');
      expect(find.byKey(snack), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Money Out opens on the picked day ($label)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final today = DateTime.now();
      final yesterday = DateTime(today.year, today.month, today.day - 1);
      final transactions = [
        _tx('snack', DateTime(today.year, today.month, today.day, 9)),
      ];
      await _pumpDashboard(tester, size, transactions, clock: DateTime.now);
      await _openActivity(tester);

      final previous = find.byTooltip('Previous day');
      await _scrollTo(tester, previous);
      await tester.tap(previous);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Quick actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Money Out'));
      await tester.pumpAndSettle();

      final day = DateFormat('MMM d, yyyy').format(yesterday);
      expect(find.text(day), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pumpDashboard(
  WidgetTester tester,
  Size size,
  List<TransactionRecord> transactions, {
  required DateTime Function() clock,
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
    transactions: transactions,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: DashboardScreen(
        user: _user,
        snapshotLoader: () async => snapshot,
        clock: clock,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _leaveAndReturn(WidgetTester tester) async {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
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

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'night-owl@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 1, 1),
);

TransactionRecord _tx(String id, DateTime date) {
  return TransactionRecord(
    id: id,
    type: 'expense',
    amount: 250,
    fromAccountId: _cash.id,
    category: 'Food',
    occurredAt: date,
    createdAt: date,
  );
}

/// Home shows only the latest few entries; the day and month pickers are on
/// the Activity page.
Future<void> _openActivity(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('dashboard-tab-activity')));
  await tester.pumpAndSettle();
}
