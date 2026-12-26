import 'package:material_ui/material_ui.dart';

import '../../core/amount_input.dart';
import '../../core/formatters.dart';
import '../../data/money_repository.dart';
import '../theme/app_theme.dart';
import 'app_state_widgets.dart';

/// A warning when spending [amount] from [account] would take out more than
/// it holds, or null when it fits. [alreadyTaken] is money this entry
/// already took from the account (the saved amount, when editing), which
/// is given back before comparing.
///
/// Only a warning: an account can really go below zero (a cash count that
/// was off, a card), so saving is never blocked.
String? overspendWarning({
  required AccountBalance? account,
  required double? amount,
  double alreadyTaken = 0,
}) {
  if (account == null || amount == null || amount <= 0) return null;
  final available = account.balance + alreadyTaken;
  final after = available - amount;
  if (after > -0.005) return null;
  final name = account.account.name;
  if (available <= 0.005) {
    return '$name has ${formatMoney(available)}, so this leaves it at '
        '${formatMoney(after)}. You can still save it.';
  }
  return 'This is ${formatMoney(-after)} more than $name has '
      '(${formatMoney(available)}). You can still save it.';
}

/// Shows [overspendWarning] for the amount typed in [controller], updating
/// as it changes.
class OverspendNotice extends StatelessWidget {
  const OverspendNotice({
    super.key,
    required this.controller,
    required this.account,
    this.alreadyTaken = 0,
  });

  final TextEditingController controller;
  final AccountBalance? account;
  final double alreadyTaken;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final warning = overspendWarning(
          account: account,
          amount: parseAmount(value.text),
          alreadyTaken: alreadyTaken,
        );
        if (warning == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: AppInlineNotice(
            key: const ValueKey('overspend-notice'),
            icon: Icons.warning_amber_rounded,
            message: warning,
            color: context.palette.amber,
          ),
        );
      },
    );
  }
}

/// The entry in [accounts] with [accountId], if any.
AccountBalance? accountBalanceById(
  List<AccountBalance> accounts,
  String? accountId,
) {
  if (accountId == null) return null;
  for (final item in accounts) {
    if (item.account.id == accountId) return item;
  }
  return null;
}
