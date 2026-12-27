import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/app_update_checker.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/features/settings/settings_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The update banner used to be decided once, when the dashboard opened. A
// release published while the app sat in the background was never offered
// until the app was swiped away and opened again.

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('coming back to the app offers a release published meanwhile', (
    tester,
  ) async {
    final harness = _Harness(DateTime(2026, 12, 27, 10));
    await harness.pump(tester, const Size(390, 844));

    expect(harness.checks, 1);
    expect(find.text('Update available'), findsNothing);

    // A release comes out while the app is in the background.
    harness.latest = 121;

    // Back within half an hour of the last check: GitHub isn't asked again.
    harness.now = harness.now.add(const Duration(minutes: 5));
    await _leaveAndComeBack(tester);
    expect(harness.checks, 1);
    expect(find.text('Update available'), findsNothing);

    // Later than that, it is, and the banner shows.
    harness.now = harness.now.add(const Duration(minutes: 31));
    await _leaveAndComeBack(tester);
    expect(harness.checks, 2);
    expect(find.text('Update available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a dismissed build stays dismissed; a newer one is offered', (
    tester,
  ) async {
    final harness = _Harness(DateTime(2026, 12, 27, 10))..latest = 121;
    await harness.pump(tester, const Size(390, 844));
    expect(find.text('Update available'), findsOneWidget);

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Update available'), findsNothing);

    // The same build again: still dismissed.
    harness.now = harness.now.add(const Duration(minutes: 31));
    await _leaveAndComeBack(tester);
    expect(harness.checks, 2);
    expect(find.text('Update available'), findsNothing);

    // A newer build: offered.
    harness.latest = 122;
    harness.now = harness.now.add(const Duration(minutes: 31));
    await _leaveAndComeBack(tester);
    expect(harness.checks, 3);
    expect(find.text('Update available'), findsOneWidget);
  });

  testWidgets('a failed check keeps the banner already shown', (tester) async {
    final harness = _Harness(DateTime(2026, 12, 27, 10))..latest = 121;
    await harness.pump(tester, const Size(390, 844));
    expect(find.text('Update available'), findsOneWidget);

    // Offline: the checker reports nothing.
    harness.offline = true;
    harness.now = harness.now.add(const Duration(minutes: 31));
    await _leaveAndComeBack(tester);
    expect(harness.checks, 2);
    expect(find.text('Update available'), findsOneWidget);
  });

  testWidgets('refreshing by hand checks again after a minute', (
    tester,
  ) async {
    final harness = _Harness(DateTime(2026, 12, 27, 10));
    await harness.pump(tester, const Size(1440, 900));
    expect(harness.checks, 1);

    harness.latest = 121;

    // Straight after opening: no second request.
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(harness.checks, 1);
    expect(find.text('Update available'), findsNothing);

    harness.now = harness.now.add(const Duration(minutes: 2));
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(harness.checks, 2);
    expect(find.text('Update available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings shows which build this is', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SettingsSheet(email: 'someone@example.com'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.byKey(const ValueKey('settings-build-number'));
    await tester.scrollUntilVisible(
      label,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings-scroll-view')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();

    // Tests aren't built by CI, so there's no build number: the label says
    // so instead of showing "Build 0".
    expect(currentAppBuildNumber, 0);
    expect(find.text('Money Master · Development build'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _Harness {
  _Harness(this.now);

  DateTime now;

  /// The newest release on GitHub; null while there's none newer.
  int? latest;
  bool offline = false;
  int checks = 0;

  Future<AppUpdateInfo?> _check() async {
    checks++;
    final build = latest;
    if (offline || build == null) return null;
    return AppUpdateInfo(
      buildNumber: build,
      downloadUrl: 'https://example.com/build-$build/app-release.apk',
    );
  }

  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: DashboardScreen(
          user: _user,
          snapshotLoader: () async => _snapshot,
          updateChecker: _check,
          clock: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _leaveAndComeBack(WidgetTester tester) async {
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

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'someone@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _snapshot = DashboardSnapshot(
  accounts: [
    Account(
      id: 'cash',
      name: 'Cash',
      type: 'cash',
      createdAt: DateTime(2026, 1, 1),
    ),
  ],
  people: const [],
  investments: const [],
  transactions: const [],
  budgets: const [],
);
