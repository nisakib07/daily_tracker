import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'privacy_screen.dart';

const _appLockEnabledPrefsKey = 'dmt_app_lock_enabled';
const _unlockAfterSignInPrefsKey = 'dmt_app_lock_unlock_after_sign_in';

class AppLockSettings {
  const AppLockSettings({
    required this.loaded,
    required this.enabled,
    required this.isSupported,
    this.unlockAfterSignIn = false,
  });

  /// True once the saved preference has finished loading from disk.
  final bool loaded;
  final bool enabled;

  /// Whether this device has a biometric or device-credential lock the
  /// feature can rely on at all.
  final bool isSupported;

  /// Set when someone signed out from the lock screen without unlocking:
  /// the next sign-in on this phone has to be unlocked too. Otherwise
  /// "Sign out instead" and a password saved on the phone got past the
  /// lock.
  final bool unlockAfterSignIn;

  AppLockSettings copyWith({
    bool? loaded,
    bool? enabled,
    bool? isSupported,
    bool? unlockAfterSignIn,
  }) {
    return AppLockSettings(
      loaded: loaded ?? this.loaded,
      enabled: enabled ?? this.enabled,
      isSupported: isSupported ?? this.isSupported,
      unlockAfterSignIn: unlockAfterSignIn ?? this.unlockAfterSignIn,
    );
  }
}

class AppLockController extends Notifier<AppLockSettings> {
  final LocalAuthentication _auth = LocalAuthentication();

  @override
  AppLockSettings build() {
    unawaited(_restore());
    // Default to unsupported until _restore() confirms otherwise, so the
    // Settings toggle can't briefly appear enabled on a device that turns
    // out not to have a usable biometric/device-credential lock.
    return const AppLockSettings(
      loaded: false,
      enabled: false,
      isSupported: false,
    );
  }

  Future<void> _restore() async {
    bool supported;
    try {
      supported = await _auth.isDeviceSupported();
    } catch (_) {
      supported = false;
    }

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getBool(_appLockEnabledPrefsKey) ?? false;
    state = AppLockSettings(
      loaded: true,
      // A phone whose screen lock was removed can't unlock the app, so the
      // lock is off there (which is also the way back in).
      enabled: saved && supported,
      isSupported: supported,
      unlockAfterSignIn: prefs.getBool(_unlockAfterSignInPrefsKey) ?? false,
    );
    unawaited(PrivacyScreen.setAppLockOn(state.enabled));
  }

  Future<void> setEnabled(bool enabled) async {
    state = state.copyWith(
      enabled: enabled,
      unlockAfterSignIn: enabled ? null : false,
    );
    unawaited(PrivacyScreen.setAppLockOn(enabled));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_appLockEnabledPrefsKey, enabled);
    if (!enabled) await prefs.remove(_unlockAfterSignInPrefsKey);
  }

  /// Called before signing out from the lock screen.
  Future<void> requireUnlockAfterSignIn() async {
    state = state.copyWith(unlockAfterSignIn: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_unlockAfterSignInPrefsKey, true);
  }

  /// Called after every successful unlock.
  Future<void> unlocked() async {
    if (!state.unlockAfterSignIn) return;
    state = state.copyWith(unlockAfterSignIn: false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_unlockAfterSignInPrefsKey);
  }

  Future<bool> authenticate() async {
    try {
      return await _auth.authenticate(
        localizedReason: 'Unlock Money Master',
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }
}

final appLockProvider = NotifierProvider<AppLockController, AppLockSettings>(
  AppLockController.new,
);
