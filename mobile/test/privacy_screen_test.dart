import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/core/app_lock_controller.dart';
import 'package:money_master/core/privacy_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Object?> sent;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PrivacyScreen.channel, (call) async {
          expect(call.method, 'setAppLockOn');
          sent.add((call.arguments as Map)['on']);
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PrivacyScreen.channel, null);
  });

  test('Android hears whether app lock is on, so it can hide the '
      'recent-apps preview only then', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(appLockProvider);
    for (var i = 0; i < 100 && !container.read(appLockProvider).loaded; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(container.read(appLockProvider).loaded, isTrue);
    // Saved off (and this test device has no screen lock).
    expect(sent, [false]);

    await container.read(appLockProvider.notifier).setEnabled(true);
    await container.read(appLockProvider.notifier).setEnabled(false);
    await Future<void>.delayed(Duration.zero);

    expect(sent, [false, true, false]);
  });

  test('other platforms are left alone', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    await PrivacyScreen.setAppLockOn(true);

    expect(sent, isEmpty);
  });
}
