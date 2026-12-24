// Reconciling an account: the user types the balance their bKash, bank or
// wallet app shows, and the difference from the balance Money Master shows
// is saved as a Balance Adjustment (neither income nor spending).
//
// It's sent as an ordinary update_account change, so it syncs, queues
// offline and shows at once like the account form's other adjustments, and
// needs nothing new on the server. There's no column to mark it, so its
// note does: "Reconciled to ৳4,230", then " · " and any note the user
// added (TransactionRecord.reconcileNotePrefix).

import '../core/formatters.dart';
import '../models/money_models.dart';

/// The app's balance against the real one, in whole paisa.
class Reconciliation {
  factory Reconciliation({
    required double appBalance,
    required double realBalance,
  }) {
    // Whole paisa, so floating-point leftovers in a balance summed from
    // many transactions (0.1 + 0.2) never make a difference of their own.
    final app = (appBalance * 100).round();
    final real = (realBalance * 100).round();
    return Reconciliation._(app / 100, real / 100, (real - app) / 100);
  }

  const Reconciliation._(this.appBalance, this.realBalance, this.difference);

  /// The balance Money Master shows, changes waiting to sync included.
  final double appBalance;

  /// The balance the user typed.
  final double realBalance;

  /// What gets added (above 0) or taken off (below 0).
  final double difference;

  /// Already the same: there's nothing to save.
  bool get matches => difference == 0;

  bool get addsMoney => difference > 0;

  /// The adjustment to save, always positive ([addsMoney] says which way).
  double get adjustmentAmount => difference.abs();

  /// "+৳120 will be added", "৳80 will be taken off", or that it matches.
  String get summary {
    if (matches) return 'Already matches. Nothing will be saved.';
    if (addsMoney) return '+${formatMoney(difference)} will be added';
    return '${formatMoney(-difference)} will be taken off';
  }
}

/// The note saved with a reconcile adjustment.
String reconcileNote({required double realBalance, String? note}) {
  final base =
      '${TransactionRecord.reconcileNotePrefix}${formatMoney(realBalance)}';
  final extra = note?.trim() ?? '';
  return extra.isEmpty ? base : '$base$_separator$extra';
}

const _separator = ' · ';

/// The real balance (as it was written, "৳4,230") and the user's own note
/// in a reconcile adjustment's [note]; null when it isn't one.
({String realBalance, String? note})? reconcileNoteParts(String? note) {
  const prefix = TransactionRecord.reconcileNotePrefix;
  if (note == null || !note.startsWith(prefix)) return null;
  final rest = note.substring(prefix.length);
  final split = rest.indexOf(_separator);
  if (split < 0) return (realBalance: rest.trim(), note: null);
  final extra = rest.substring(split + _separator.length).trim();
  return (
    realBalance: rest.substring(0, split).trim(),
    note: extra.isEmpty ? null : extra,
  );
}

/// When [accountId] was last reconciled with a difference (a check that
/// already matched saves nothing, so it leaves no trace), or null.
DateTime? lastReconciledAt(
  Iterable<TransactionRecord> transactions,
  String accountId,
) {
  DateTime? latest;
  for (final transaction in transactions) {
    if (!transaction.isReconcileAdjustment) continue;
    if (transaction.toAccountId != accountId &&
        transaction.fromAccountId != accountId) {
      continue;
    }
    final date = transaction.displayDate;
    if (latest == null || date.isAfter(latest)) latest = date;
  }
  return latest;
}

/// "Last reconciled Dec 24" ("Dec 24, 2025" in another year).
String lastReconciledLabel(DateTime date, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final local = date.toLocal();
  final day = local.year == today.year
      ? formatShortDate(local)
      : '${formatShortDate(local)}, ${local.year}';
  return 'Last reconciled $day';
}
