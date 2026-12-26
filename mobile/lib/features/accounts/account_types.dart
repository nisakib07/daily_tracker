import 'package:material_ui/material_ui.dart';

import '../../shared/theme/app_theme.dart';

/// The kinds of account that can be added, in the order they're offered.
/// Bank needs migration 006 (scripts/006_manage_accounts.sql).
const accountTypes = ['cash', 'wallet', 'card', 'bank'];

String accountTypeLabel(String type) {
  return switch (type) {
    'cash' => 'Cash',
    'wallet' => 'Mobile wallet',
    'card' => 'Card',
    'bank' => 'Bank',
    _ => type,
  };
}

/// What the type is for, as a hint under its label.
String accountTypeExample(String type) {
  return switch (type) {
    'cash' => 'Money in hand',
    'wallet' => 'bKash, Nagad, Rocket',
    'card' => 'Debit or credit card',
    'bank' => 'Savings or current account',
    _ => '',
  };
}

/// The accent for an account of [type], in the current theme's [palette].
Color accountTypeColor(String type, AppPalette palette) {
  return switch (type) {
    'cash' => palette.emerald,
    'wallet' => palette.cyan,
    'card' => palette.amber,
    _ => palette.violet,
  };
}

IconData accountTypeIcon(String type) {
  return switch (type) {
    'cash' => Icons.payments_outlined,
    'wallet' => Icons.account_balance_wallet_outlined,
    'card' => Icons.credit_card,
    _ => Icons.account_balance_outlined,
  };
}
