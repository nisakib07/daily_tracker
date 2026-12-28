import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Scrolled to the end, the last row must sit above the Quick actions
// button, so its amount and menu can be read and tapped.
void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('the Quick actions button clears the last row ($label)', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: DashboardScreen(
            user: _user,
            snapshotLoader: () async => _snapshot,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dashboard-tab-activity')));
      await tester.pumpAndSettle();

      // Jump to the end a few times: the list's extent grows as rows near
      // the end are built.
      final scrollable = tester.state<ScrollableState>(_dashboardScrollable());
      for (var i = 0; i < 4; i++) {
        scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }

      // Rows are newest first, so the 00:00 entry is the last one.
      final lastRow = tester.getRect(
        find.byKey(const ValueKey('transaction-swipe-item-0')),
      );
      final button = tester.getRect(find.byType(FloatingActionButton));
      expect(lastRow.bottom, lessThanOrEqualTo(button.top));
      expect(tester.takeException(), isNull);
    });
  }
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
  email: 'scroller@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

final _snapshot = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: const [],
  budgets: const [],
  transactions: [
    for (var hour = 0; hour < 14; hour++)
      TransactionRecord(
        id: 'item-$hour',
        type: 'expense',
        amount: 100.0 + hour,
        fromAccountId: _cash.id,
        category: 'Food',
        note: 'Snack $hour',
        occurredAt: DateTime(_now.year, _now.month, _now.day, hour),
        createdAt: _now,
      ),
  ],
);
