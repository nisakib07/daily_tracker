import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/app_lock_controller.dart';
import 'package:money_master/features/auth/app_lock_gate.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppLock extends AppLockController {
  _FakeAppLock({required this.enabled});

  final bool enabled;
  bool unlockSucceeds = false;
  int prompts = 0;

  /// Runs while the prompt is up, like the system's PIN screen opening.
  Future<void> Function()? whilePrompting;

  @override
  AppLockSettings build() {
    return AppLockSettings(loaded: true, enabled: enabled, isSupported: true);
  }

  @override
  Future<bool> authenticate() async {
    prompts++;
    await whilePrompting?.call();
    return unlockSucceeds;
  }
}

class _Clock {
  DateTime now = DateTime(2026, 12, 24, 10);

  void advance(Duration duration) => now = now.add(duration);
}

class _Harness {
  const _Harness(this.lock, this.session, this.navigatorKey, this.clock);

  final _FakeAppLock lock;
  final ValueNotifier<bool> session;
  final GlobalKey<NavigatorState> navigatorKey;
  final _Clock clock;
}

const _lockedTitle = 'Money Master is locked';

/// Builds the app the way MoneyMasterApp does: the lock wraps the Navigator.
Future<_Harness> _pumpApp(
  WidgetTester tester, {
  required bool signedIn,
  bool enabled = true,
  bool unlockSucceeds = false,
  ({int pending, int failed}) unsynced = (pending: 0, failed: 0),
}) async {
  final lock = _FakeAppLock(enabled: enabled)..unlockSucceeds = unlockSucceeds;
  final session = ValueNotifier<bool>(signedIn);
  final navigatorKey = GlobalKey<NavigatorState>();
  final clock = _Clock();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appLockProvider.overrideWith(() => lock)],
      child: MaterialApp(
        theme: AppTheme.dark(),
        navigatorKey: navigatorKey,
        builder: (context, child) => AppLockGate(
          navigatorKey: navigatorKey,
          signedIn: session,
          clock: () => clock.now,
          signOut: () async => session.value = false,
          unsyncedChanges: () => unsynced,
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                const Text('Balances'),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const Scaffold(body: Text('Analytics details')),
                    ),
                  ),
                  child: const Text('Open analytics'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Harness(lock, session, navigatorKey, clock);
}

void _sendToBackground(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void _bringBack(WidgetTester tester) {
  for (final state in const [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

/// Leaves the app for [away] (longer than the grace period by default).
Future<void> _leaveAndReturn(
  WidgetTester tester,
  _Harness app, {
  Duration away = const Duration(minutes: 2),
}) async {
  _sendToBackground(tester);
  app.clock.advance(away);
  _bringBack(tester);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('locks on cold start and hides the app until unlocked', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: true);

    expect(find.text(_lockedTitle), findsOneWidget);
    expect(find.text('Balances'), findsNothing);
    expect(app.lock.prompts, 1);

    app.lock.unlockSucceeds = true;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    expect(find.text(_lockedTitle), findsNothing);
    expect(find.text('Balances'), findsOneWidget);
  });

  testWidgets('returning to the app covers screens opened on top', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: true, unlockSucceeds: true);
    expect(find.text('Balances'), findsOneWidget);

    await tester.tap(find.text('Open analytics'));
    await tester.pumpAndSettle();
    expect(find.text('Analytics details'), findsOneWidget);

    app.lock.unlockSucceeds = false;
    await _leaveAndReturn(tester, app);

    // The lock used to live inside the first page, so this pushed screen
    // stayed visible above it.
    expect(find.text(_lockedTitle), findsOneWidget);
    expect(find.text('Analytics details'), findsNothing);

    app.lock.unlockSucceeds = true;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    // The screen the user had open is still there after unlocking.
    expect(find.text('Analytics details'), findsOneWidget);
  });

  testWidgets('a quick trip to another app does not lock it again', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: true, unlockSucceeds: true);
    expect(app.lock.prompts, 1);

    await _leaveAndReturn(tester, app, away: const Duration(seconds: 40));

    expect(find.text(_lockedTitle), findsNothing);
    expect(find.text('Balances'), findsOneWidget);
    expect(app.lock.prompts, 1);

    // Longer than the grace period locks it.
    await _leaveAndReturn(tester, app, away: AppLockGate.gracePeriod);
    expect(app.lock.prompts, 2);
  });

  testWidgets('a clock set back while away counts as away too long', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: true, unlockSucceeds: true);
    app.lock.unlockSucceeds = false;

    await _leaveAndReturn(tester, app, away: const Duration(hours: -1));

    expect(find.text(_lockedTitle), findsOneWidget);
  });

  testWidgets('the PIN screen opened by the unlock prompt does not lock the '
      'app again once unlocked', (tester) async {
    final app = await _pumpApp(tester, signedIn: true);
    expect(app.lock.prompts, 1);

    // The system's PIN screen covers the app while the user types, and
    // here the unlock result arrives before the app is shown again.
    app.lock
      ..unlockSucceeds = true
      ..whilePrompting = () async {
        _sendToBackground(tester);
        app.clock.advance(const Duration(minutes: 3));
      };
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    _bringBack(tester);
    await tester.pumpAndSettle();

    expect(find.text(_lockedTitle), findsNothing);
    expect(find.text('Balances'), findsOneWidget);
    // It used to lock and ask again here, over and over.
    expect(app.lock.prompts, 2);
  });

  testWidgets('signing in does not ask to unlock straight away', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: false);
    expect(find.text('Balances'), findsOneWidget);
    expect(find.text(_lockedTitle), findsNothing);

    app.session.value = true;
    await tester.pumpAndSettle();

    expect(find.text(_lockedTitle), findsNothing);
    expect(find.text('Balances'), findsOneWidget);
    expect(app.lock.prompts, 0);

    // It still locks the next time the app comes back from the background.
    await _leaveAndReturn(tester, app);
    expect(find.text(_lockedTitle), findsOneWidget);
  });

  testWidgets('"Sign out instead" then signing in still has to be unlocked', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: true);
    expect(find.text(_lockedTitle), findsOneWidget);

    await tester.tap(find.text('Sign out instead'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    expect(find.textContaining('still has to be unlocked'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(app.session.value, isFalse);
    expect(find.text(_lockedTitle), findsNothing);
    expect(find.text('Balances'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('dmt_app_lock_unlock_after_sign_in'), isTrue);

    // Signing in again (a password saved on the phone is enough for that)
    // doesn't open the app without the fingerprint or screen lock.
    final promptsBefore = app.lock.prompts;
    app.session.value = true;
    await tester.pumpAndSettle();
    expect(find.text(_lockedTitle), findsOneWidget);
    expect(find.text('Balances'), findsNothing);
    expect(app.lock.prompts, promptsBefore + 1);

    app.lock.unlockSucceeds = true;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Balances'), findsOneWidget);
    expect(prefs.getBool('dmt_app_lock_unlock_after_sign_in'), isNull);

    // From then on a sign-in is trusted again.
    app.session.value = false;
    await tester.pumpAndSettle();
    app.session.value = true;
    await tester.pumpAndSettle();
    expect(find.text(_lockedTitle), findsNothing);
  });

  testWidgets('signing out from the lock screen names unsynced changes and '
      'can be cancelled', (tester) async {
    final app = await _pumpApp(
      tester,
      signedIn: true,
      unsynced: (pending: 2, failed: 0),
    );

    await tester.tap(find.text('Sign out instead'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining("2 changes haven't reached the server yet."),
      findsOneWidget,
    );
    expect(
      find.textContaining('Signing out deletes them from this phone.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text(_lockedTitle), findsOneWidget);
    expect(app.session.value, isTrue);
  });

  testWidgets('signing out closes every screen and removes the lock', (
    tester,
  ) async {
    final app = await _pumpApp(tester, signedIn: true, unlockSucceeds: true);
    await tester.tap(find.text('Open analytics'));
    await tester.pumpAndSettle();

    app.lock.unlockSucceeds = false;
    await _leaveAndReturn(tester, app);
    expect(find.text(_lockedTitle), findsOneWidget);

    app.session.value = false;
    await tester.pumpAndSettle();

    expect(find.text(_lockedTitle), findsNothing);
    expect(find.text('Analytics details'), findsNothing);
    expect(find.text('Balances'), findsOneWidget);
    expect(app.navigatorKey.currentState!.canPop(), isFalse);
  });

  testWidgets('does nothing while app lock is off', (tester) async {
    final app = await _pumpApp(tester, signedIn: true, enabled: false);
    expect(find.text('Balances'), findsOneWidget);

    await _leaveAndReturn(tester, app);

    expect(find.text(_lockedTitle), findsNothing);
    expect(app.lock.prompts, 0);
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    testWidgets('lock screen fits at ${size.width.toInt()}x'
        '${size.height.toInt()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pumpApp(tester, signedIn: true);

      expect(find.text(_lockedTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lock screen sign-out question fits at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pumpApp(
        tester,
        signedIn: true,
        unsynced: (pending: 3, failed: 1),
      );
      await tester.tap(find.text('Sign out instead'));
      await tester.pumpAndSettle();

      expect(find.text('Sign out?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final signOut = find.text('Sign out');
      await tester.ensureVisible(signOut);
      await tester.pumpAndSettle();
      expect(signOut.hitTestable(), findsOneWidget);
    });
  }
}
