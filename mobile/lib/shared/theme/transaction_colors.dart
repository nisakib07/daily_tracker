import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/money_models.dart';
import 'app_theme.dart';

/// Colour for a transaction's amount: rose when money leaves you, emerald
/// when it comes in, cyan for transfers between your own accounts, in the
/// current theme's [palette]. Every list that shows transactions uses
/// this, so the same transaction looks the same everywhere.
Color transactionColor(TransactionRecord transaction, AppPalette palette) {
  if (transaction.isExpenseLike) return palette.rose;
  if (transaction.isIncomeLike) return palette.emerald;
  return palette.cyan;
}

/// The amount with its sign, as Activity shows it: "-৳500" for money that
/// left you, "৳500" for money that came in.
String transactionAmountText(TransactionRecord transaction) =>
    formatMoney(transaction.signedAmount);
