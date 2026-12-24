import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/app_config.dart';
import 'core/app_logger.dart';
import 'data/export_file_sharer.dart';
import 'data/secure_session_storage.dart';
import 'features/app/money_master_app.dart';

void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        AppLogger.error(
          'Unhandled Flutter framework error',
          details.exception,
          details.stack ?? StackTrace.current,
        );
      };

      PlatformDispatcher.instance.onError = (error, stackTrace) {
        AppLogger.error('Unhandled platform error', error, stackTrace);
        return true;
      };

      if (AppConfig.hasSupabaseConfig) {
        await Supabase.initialize(
          url: AppConfig.supabaseUrl,
          publishableKey: AppConfig.supabaseAnonKey,
          authOptions: FlutterAuthClientOptions(
            // The session (with its refresh token) goes to the Keystore or
            // Keychain, not plain preferences. The web preview keeps
            // supabase_flutter's default browser storage.
            localStorage: kIsWeb
                ? null
                : SecureSessionStorage(
                    persistSessionKey: supabaseSessionKey(
                      AppConfig.supabaseUrl,
                    ),
                  ),
          ),
        );
      }

      runApp(const ProviderScope(child: MoneyMasterApp()));

      // An export the share sheet was still holding when the app closed.
      unawaited(ExportFileSharer.removeLeftovers());
    },
    (error, stackTrace) {
      AppLogger.error('Unhandled asynchronous error', error, stackTrace);
    },
  );
}
