import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_logger.dart';
import '../../data/cached_money_data_source.dart';
import '../../data/export_file_sharer.dart';
import '../../data/preferences_sync.dart';

/// The signed-in user's data source. AuthGate keeps it here so the lock
/// screen, which sits above every page, can sign out the same way the
/// dashboard does.
class SignedInData {
  SignedInData._();

  static CachedMoneyDataSource? current;
}

/// The warning to show before signing out when changes haven't synced, or
/// null when everything has.
String? unsyncedSignOutWarning({required int pending, required int failed}) {
  final total = pending + failed;
  if (total == 0) return null;
  String changes(int count) => '$count change${count == 1 ? '' : 's'}';
  final them = total == 1 ? 'it' : 'them';
  return [
    if (pending == 1)
      "1 change hasn't reached the server yet."
    else if (pending > 1)
      "${changes(pending)} haven't reached the server yet.",
    if (failed > 0) "${changes(failed)} couldn't be saved.",
    'Signing out deletes $them from this phone.',
    failed > 0
        ? 'To keep $them, cancel, then sync or retry $them under Unsaved '
              'changes.'
        : 'To keep $them, cancel and let $them sync first.',
  ].join(' ');
}

/// Signs out and removes the user's data from this phone: the downloaded
/// snapshot, changes waiting to sync (and failed ones), the copy of
/// categories and quick-add shortcuts if the account has it, and any export
/// file left in the temporary folder. Device settings (theme, app lock,
/// daily reminder) stay.
///
/// Unsynced changes are deleted with the rest, so callers ask first. Only
/// signing out on purpose does this: a session that ends by itself (an
/// expired refresh token) keeps everything for the next sign-in.
Future<void> signOutAndClearPhone({
  CachedMoneyDataSource? dataSource,
  Future<void> Function()? signOut,
}) async {
  try {
    await dataSource?.discardLocalData();
  } catch (error, stackTrace) {
    // Never keeps anyone signed in.
    AppLogger.error('Could not delete data on sign-out', error, stackTrace);
  }
  try {
    await PreferencesSync.instance.forgetSyncedCopy();
  } catch (error, stackTrace) {
    AppLogger.error('Could not delete preferences', error, stackTrace);
  }
  // Files in the temporary folder: deleted alongside, without holding up
  // the sign-out (and again at the next launch if this doesn't finish).
  unawaited(ExportFileSharer.removeLeftovers());
  await (signOut ?? Supabase.instance.client.auth.signOut)();
}
