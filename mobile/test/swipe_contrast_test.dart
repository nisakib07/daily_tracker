import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Swiping a transaction shows "Edit" on cyan and "Delete" on rose. White
// on those fills was 1.6:1 and 2.9:1; WCAG AA asks for 4.5:1.
void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('swipe labels are readable on their fills ($label)', (
      tester,
    ) async {
      await _pumpDashboard(tester, size);
      final tile = find.byKey(const ValueKey('transaction-swipe-lunch'));
      await tester.scrollUntilVisible(
        tile,
        260,
        scrollable: _dashboardScrollable(),
      );
      await tester.pumpAndSettle();

      await _expectReadable(
        tester,
        tile,
        drag: const Offset(-60, 0),
        label: 'Delete',
        icon: Icons.delete_outline,
        fill: AppPalette.light.rose,
      );
      await _expectReadable(
        tester,
        tile,
        drag: const Offset(60, 0),
        label: 'Edit',
        icon: Icons.edit_outlined,
        fill: AppPalette.light.cyan,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

/// Drags [tile] part of the way (not far enough to act), checks the
/// revealed label and icon, then drags it back.
Future<void> _expectReadable(
  WidgetTester tester,
  Finder tile, {
  required Offset drag,
  required String label,
  required IconData icon,
  required Color fill,
}) async {
  final gesture = await tester.startGesture(tester.getCenter(tile));
  // The first move only gets the drag past the touch slop: Dismissible
  // starts dragging from there, so it doesn't move the row.
  await gesture.moveBy(Offset(drag.dx.sign * 20, 0));
  await gesture.moveBy(drag);
  await tester.pump();

  final text = tester.widget<Text>(find.text(label));
  final textColor = text.style?.color;
  expect(textColor, isNotNull);
  expect(_contrast(textColor!, fill), greaterThanOrEqualTo(4.5));
  final iconColor = tester.widget<Icon>(find.byIcon(icon)).color;
  expect(iconColor, isNotNull);
  expect(_contrast(iconColor!, fill), greaterThanOrEqualTo(4.5));

  await gesture.moveBy(-drag);
  await gesture.up();
  await tester.pumpAndSettle();
}

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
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
  await tester.tap(find.byKey(const ValueKey('dashboard-tab-activity')));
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
  email: 'swiper@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

final _snapshot = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: const [],
  budgets: const [],
  transactions: [
    TransactionRecord(
      id: 'lunch',
      type: 'expense',
      amount: 350,
      fromAccountId: _cash.id,
      category: 'Food',
      note: 'Lunch',
      occurredAt: _now,
      createdAt: _now,
    ),
  ],
);
