import '../core/formatters.dart';
import '../models/money_models.dart';

/// The budgets set for [month], by category (amounts above 0 only).
Map<String, double> budgetsForMonth(Iterable<Budget> budgets, DateTime month) {
  return {
    for (final budget in budgets)
      if (budget.month.year == month.year &&
          budget.month.month == month.month &&
          budget.category.trim().isNotEmpty &&
          budget.amount > 0)
        budget.category.trim(): budget.amount,
  };
}

/// What was spent in [category] during [month]. Balance adjustments aren't
/// spending, so they don't count, as on the Budget tab.
double spentInCategory(
  Iterable<TransactionRecord> transactions,
  String category,
  DateTime month,
) {
  final wanted = category.trim();
  var total = 0.0;
  for (final transaction in transactions) {
    if (!transaction.countsAsExpense) continue;
    final date = transaction.displayDate;
    if (date.year != month.year || date.month != month.month) continue;
    if ((transaction.category ?? '').trim() != wanted) continue;
    total += transaction.amount;
  }
  return total;
}

/// A warning when an expense of [amount] in [category] on [date] takes the
/// category over its budget for that month, or when it's already over.
/// Null when the category has no budget or stays within it.
String? budgetWarning({
  required Iterable<Budget> budgets,
  required Iterable<TransactionRecord> transactions,
  required String? category,
  required DateTime date,
  required double? amount,
}) {
  if (category == null) return null;
  final month = DateTime(date.year, date.month);
  final budget = budgetsForMonth(budgets, month)[category.trim()];
  if (budget == null) return null;
  final spent = spentInCategory(transactions, category, month);
  final adding = amount != null && amount > 0 ? amount : 0.0;
  final after = spent + adding;
  if (after <= budget + 0.005) return null;
  final monthName = formatMonth(month);
  final over = formatMoney(after - budget);
  if (spent > budget + 0.005) {
    return '$category is already ${formatMoney(spent - budget)} over its '
        '${formatMoney(budget)} budget for $monthName.'
        '${adding > 0 ? ' This makes it $over over.' : ''}';
  }
  return 'This takes $category $over over its ${formatMoney(budget)} budget '
      'for $monthName (${formatMoney(spent)} spent so far).';
}
