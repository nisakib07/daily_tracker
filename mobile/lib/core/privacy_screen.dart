import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_logger.dart';

/// Keeps balances out of the recent-apps preview.
///
/// * Android 13+: the preview is always hidden (MainActivity calls
///   setRecentsScreenshotEnabled(false)); screenshots still work.
/// * Android 12 and older can only hide it by marking the window secure,
///   which also blocks screenshots, so that is done only while app lock is
///   on ([setAppLockOn]).
/// * iOS: AppDelegate covers the app whenever it isn't active, which
///   doesn't affect screenshots, so it needs nothing from here.
class PrivacyScreen {
  const PrivacyScreen._();

  static const channel = MethodChannel('money_master/privacy');

  static Future<void> setAppLockOn(bool on) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod<void>('setAppLockOn', {'on': on});
    } on MissingPluginException {
      // Tests, and any host without MainActivity's channel.
    } catch (error, stackTrace) {
      AppLogger.error('Could not update the privacy screen', error, stackTrace);
    }
  }
}
