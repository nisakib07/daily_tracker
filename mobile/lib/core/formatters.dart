import 'package:intl/intl.dart';

final NumberFormat _moneyFormat = NumberFormat.decimalPattern('en_US');
final NumberFormat _paisaFormat = NumberFormat('#,##0.00', 'en_US');

/// Formats Taka, showing paisa only when there are any: ৳250, ৳18.50,
/// ৳1,234.56. Rounding to whole Taka used to hide fees and make balances
/// disagree with the bank or bKash. Works in whole paisa, so floating-point
/// leftovers (0.1 + 0.2) never show and a tiny negative never prints "-0".
/// A negative amount puts the sign before the Taka sign (-৳250), the same
/// way the screens that add their own sign write it.
String formatMoney(num value) {
  final paisa = (value * 100).round();
  final sign = paisa < 0 ? '-' : '';
  final whole = paisa.abs();
  if (whole % 100 == 0) {
    return '$sign৳${_moneyFormat.format(whole ~/ 100)}';
  }
  return '$sign৳${_paisaFormat.format(whole / 100)}';
}

final NumberFormat _compactFormat = NumberFormat.compact(locale: 'en_US');

/// Short Taka for chart scales: ৳850, ৳12K, ৳1.2M.
String formatCompactMoney(num value) {
  final sign = value < 0 ? '-' : '';
  return '$sign৳${_compactFormat.format(value.abs())}';
}

String formatShortDate(DateTime value) {
  return DateFormat('MMM d').format(value);
}

String formatMonth(DateTime value) {
  return DateFormat('MMMM yyyy').format(value);
}

/// "Dec 1, 2026".
String formatLongDate(DateTime value) {
  return DateFormat('MMM d, yyyy').format(value);
}
