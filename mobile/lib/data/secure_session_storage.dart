import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/app_logger.dart';
import 'secure_cache_store.dart';

/// The name supabase_flutter gives the session it saves for the project at
/// [supabaseUrl] (by default in plain SharedPreferences, under this key).
String supabaseSessionKey(String supabaseUrl) =>
    'sb-${Uri.parse(supabaseUrl).host.split('.').first}-auth-token';

/// Keeps the Supabase session (access and refresh token) in the platform's
/// secure storage (Android Keystore, iOS Keychain) instead of plain
/// SharedPreferences, where supabase_flutter puts it by default.
///
/// A session that an older version saved in SharedPreferences is moved over
/// on the first launch, so updating doesn't sign anyone out.
///
/// supabase_flutter reads the session while the app starts, and an error
/// there would stop the app from starting at all, so reading never throws:
/// a session that can't be read counts as signed out.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage({
    required this.persistSessionKey,
    SecureKeyStore? secureStore,
    Future<SharedPreferences> Function()? preferences,
  }) : _secureStore = secureStore ?? PlatformSecureKeyStore(),
       _preferences = preferences ?? SharedPreferences.getInstance;

  /// The same key supabase_flutter uses ([supabaseSessionKey]), for the
  /// old plain copy and in secure storage.
  final String persistSessionKey;
  final SecureKeyStore _secureStore;
  final Future<SharedPreferences> Function() _preferences;

  /// Set in SharedPreferences once this install has kept a session in
  /// secure storage. iOS keeps the Keychain when the app is deleted, so a
  /// session found there without this mark was left by an earlier install
  /// and isn't used.
  static const installMarkKey = 'dmt_secure_session_saved';

  String? _session;

  @override
  Future<void> initialize() async {
    SharedPreferences? prefs;
    String? plainCopy;
    try {
      prefs = await _preferences();
      plainCopy = prefs.getString(persistSessionKey);
    } catch (error, stackTrace) {
      AppLogger.error('Could not open preferences', error, stackTrace);
    }

    String? stored;
    try {
      stored = await _secureStore.read(persistSessionKey);
      if (stored != null &&
          prefs != null &&
          plainCopy == null &&
          prefs.getBool(installMarkKey) != true) {
        // Left in the Keychain by an earlier install of the app.
        await _secureStore.delete(persistSessionKey);
        stored = null;
      }
    } catch (error, stackTrace) {
      // A Keystore hiccup. Use the old copy for this launch if there is one
      // and leave it in place, so moving it is tried again next launch.
      AppLogger.error('Could not read the saved session', error, stackTrace);
      _session = plainCopy;
      return;
    }

    if (plainCopy != null && prefs != null) {
      // Saved by a version that kept the session in plain preferences.
      try {
        if (stored == null) {
          await _secureStore.write(persistSessionKey, plainCopy);
          stored = plainCopy;
        }
        await prefs.setBool(installMarkKey, true);
        await prefs.remove(persistSessionKey);
      } catch (error, stackTrace) {
        AppLogger.error('Could not move the saved session', error, stackTrace);
        _session = stored ?? plainCopy;
        return;
      }
    }
    _session = stored;
  }

  @override
  Future<bool> hasAccessToken() async => _session != null;

  @override
  Future<String?> accessToken() async => _session;

  @override
  Future<void> persistSession(String persistSessionString) async {
    _session = persistSessionString;
    // supabase_flutter catches and logs an error from here; the session
    // still works until the app is closed.
    await _secureStore.write(persistSessionKey, persistSessionString);
    final prefs = await _preferences();
    if (prefs.getBool(installMarkKey) != true) {
      await prefs.setBool(installMarkKey, true);
    }
    // Finishes a move that failed at startup.
    if (prefs.containsKey(persistSessionKey)) {
      await prefs.remove(persistSessionKey);
    }
  }

  @override
  Future<void> removePersistedSession() async {
    _session = null;
    Object? failure;
    StackTrace? failureStack;
    try {
      await _secureStore.delete(persistSessionKey);
    } catch (error, stackTrace) {
      failure = error;
      failureStack = stackTrace;
    }
    // Any old plain copy goes too, even if secure storage failed.
    final prefs = await _preferences();
    await prefs.remove(persistSessionKey);
    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  }
}
