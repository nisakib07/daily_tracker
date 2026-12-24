import '../core/formatters.dart';
import '../core/mimi_time.dart';
import '../models/money_models.dart';
import 'category_store.dart';

/// A proposed monthly budget per category, computed purely from the user's
/// own transaction history - no external service, no network call.
class BudgetSuggestion {
  const BudgetSuggestion({
    required this.amounts,
    required this.summary,
    required this.hasEnoughData,
  });

  final Map<String, double> amounts;
  final String summary;
  final bool hasEnoughData;
}

/// A single, concrete place to trim spending, with an estimated monthly
/// saving attached.
class SpendCutSuggestion {
  const SpendCutSuggestion({
    required this.category,
    required this.message,
    required this.estimatedMonthlySaving,
  });

  final String category;
  final String message;
  final double estimatedMonthlySaving;
}

const _budgetWindowDays = 90;
const _budgetMinHistoryDays = 14;
const _targetSavingsRate = 0.2;

/// The trailing-90-day aggregation the local budget suggestion is built
/// from.
class BudgetHistorySummary {
  const BudgetHistorySummary({
    required this.hasEnoughData,
    required this.insufficientDataMessage,
    required this.daysOfHistory,
    required this.avgMonthlyIncome,
    required this.avgCategorySpending,
  });

  final bool hasEnoughData;
  final String insufficientDataMessage;
  final int daysOfHistory;
  final double avgMonthlyIncome;
  final Map<String, double> avgCategorySpending;
}

BudgetHistorySummary summarizeBudgetHistory({
  required List<TransactionRecord> transactions,
}) {
  final now = DateTime.now();
  final windowStart = now.subtract(const Duration(days: _budgetWindowDays));

  DateTime? earliest;
  for (final transaction in transactions) {
    final date = transaction.displayDate;
    if (earliest == null || date.isBefore(earliest)) earliest = date;
  }
  final daysOfHistory = earliest == null
      ? 0
      : now.difference(earliest).inDays.clamp(0, _budgetWindowDays);

  if (daysOfHistory < _budgetMinHistoryDays) {
    return BudgetHistorySummary(
      hasEnoughData: false,
      insufficientDataMessage:
          'Not enough history yet — add a few weeks of transactions before '
          'asking for a budget suggestion.',
      daysOfHistory: daysOfHistory,
      avgMonthlyIncome: 0,
      avgCategorySpending: const {},
    );
  }

  final income = <String, _Totals>{};
  final categorySpend = <String, _Totals>{};
  for (final transaction in transactions) {
    final date = transaction.displayDate;
    if (date.isBefore(windowStart) || date.isAfter(now)) continue;

    // Balance adjustments (how starting balances are entered) aren't income
    // or spending, so they'd inflate average income or suggest a budget
    // for "Balance Adjustment".
    if (transaction.countsAsIncome) {
      income
          .putIfAbsent(_normalizedCategory(transaction.category), _Totals.new)
          .add(transaction.amount);
    } else if (transaction.countsAsExpense) {
      categorySpend
          .putIfAbsent(_normalizedCategory(transaction.category), _Totals.new)
          .add(transaction.amount);
    }
  }

  final totalIncome = income.values.fold(0.0, (sum, item) => sum + item.total);
  if (totalIncome <= 0) {
    return BudgetHistorySummary(
      hasEnoughData: false,
      insufficientDataMessage:
          'No income recorded yet — log some income transactions first so '
          'we can suggest a budget.',
      daysOfHistory: daysOfHistory,
      avgMonthlyIncome: 0,
      avgCategorySpending: const {},
    );
  }

  // A month's worth of each category. From a month of history on, that's
  // the average per 30 days. With less, only categories paid often (food,
  // transport) are scaled up to a month: one paid once or twice (rent,
  // salary, a bill) is most likely monthly, and scaling it up counted rent
  // paid once in 15 days as twice the rent.
  double monthly(_Totals totals) {
    if (daysOfHistory >= 30) return totals.total / (daysOfHistory / 30.0);
    if (totals.count < _frequentPaymentCount) return totals.total;
    return totals.total * 30 / daysOfHistory;
  }

  return BudgetHistorySummary(
    hasEnoughData: true,
    insufficientDataMessage: '',
    daysOfHistory: daysOfHistory,
    avgMonthlyIncome: income.values.fold(0.0, (sum, item) {
      return sum + monthly(item);
    }),
    avgCategorySpending: {
      for (final entry in categorySpend.entries)
        entry.key: monthly(entry.value),
    },
  );
}

/// With under a month of history, a category paid at least this many times
/// is taken to be paid all month long.
const _frequentPaymentCount = 3;

class _Totals {
  double total = 0;
  int count = 0;

  void add(double amount) {
    total += amount;
    count++;
  }
}

/// Whether [category] is a fixed cost (rent, bills, school fees, a loan
/// instalment), which a budget suggestion keeps as it is rather than cut.
bool isFixedCostCategory(String category) {
  final words = category
      .toLowerCase()
      .split(RegExp('[^a-z]+'))
      .where((word) => word.isNotEmpty);
  return words.any(_fixedCostWords.contains);
}

const _fixedCostWords = {
  'rent',
  'bill',
  'bills',
  'utility',
  'utilities',
  'electricity',
  'gas',
  'water',
  'internet',
  'education',
  'tuition',
  'school',
  'emi',
  'installment',
  'instalment',
  'insurance',
  'dps',
};

/// The most a suggestion cuts one category, as a share of what's usually
/// spent on it.
const _maxCut = 0.5;

/// Proposes a monthly budget per category from the trailing 90 days of
/// transactions: average monthly spend per category, scaled down
/// proportionally (preserving the user's actual spending mix) if the total
/// would eat into a ~20% savings rate.
BudgetSuggestion suggestBudgets({
  required List<TransactionRecord> transactions,
}) {
  final history = summarizeBudgetHistory(transactions: transactions);
  if (!history.hasEnoughData) {
    return BudgetSuggestion(
      amounts: const {},
      summary: history.insufficientDataMessage,
      hasEnoughData: false,
    );
  }

  final avgCategorySpend = history.avgCategorySpending;
  final avgMonthlyIncome = history.avgMonthlyIncome;
  final totalAvgSpend = avgCategorySpend.values.fold(0.0, (a, b) => a + b);
  final targetSpend = avgMonthlyIncome * (1 - _targetSavingsRate);
  final savingsPercent = (_targetSavingsRate * 100).round();
  final basis = history.daysOfHistory < 30
      ? 'Based on ${history.daysOfHistory} days of history (less than a '
            'month, so bills paid once count as monthly) '
      : 'Based on the last ${history.daysOfHistory} days ';
  final incomeNote = '(avg ${formatMoney(avgMonthlyIncome)}/month income)';

  // Fixed costs (rent, bills) stay as they are: cutting the rent budget
  // doesn't make the rent smaller. Only the rest is scaled down.
  final fixed = {
    for (final entry in avgCategorySpend.entries)
      if (isFixedCostCategory(entry.key)) entry.key: entry.value,
  };
  final fixedTotal = fixed.values.fold(0.0, (a, b) => a + b);
  final flexibleTotal = totalAvgSpend - fixedTotal;

  Map<String, double> suggested;
  String summary;
  if (totalAvgSpend <= targetSpend) {
    suggested = avgCategorySpend;
    summary =
        '$basis$incomeNote, your current habits already keep you around a '
        '$savingsPercent% savings rate — these budgets match what you '
        'typically spend.';
  } else {
    final room = targetSpend - fixedTotal;
    final wantedScale = flexibleTotal > 0 ? room / flexibleTotal : 1.0;
    // Never more than half off any one category in one go.
    final scale = wantedScale.clamp(1 - _maxCut, 1.0).toDouble();
    suggested = {
      for (final entry in avgCategorySpend.entries)
        entry.key: fixed.containsKey(entry.key)
            ? entry.value
            : entry.value * scale,
    };
    final keptFixed = fixed.isEmpty
        ? ''
        : ' ${_listNames(fixed.keys)} ${fixed.length == 1 ? 'stays' : 'stay'} '
              'as ${fixed.length == 1 ? 'it is' : 'they are'}, since '
              '${fixed.length == 1 ? "it's a fixed cost" : 'they are fixed costs'}.';
    summary = wantedScale >= 1 - _maxCut
        ? '$basis$incomeNote, capping total spending at '
              '${formatMoney(targetSpend)} keeps you at a $savingsPercent% '
              'savings rate.$keptFixed'
        : '$basis$incomeNote, fixed costs take most of your income, so '
              'reaching a $savingsPercent% savings rate would mean cutting '
              'everything else by more than half. These budgets cut it by '
              'half.$keptFixed';
  }

  final rounded = {
    for (final entry in suggested.entries)
      if (entry.value > 0) entry.key: _roundToNearest(entry.value, 50),
  };

  return BudgetSuggestion(
    amounts: rounded,
    summary: summary,
    hasEnoughData: true,
  );
}

/// This-month vs last-month spending, used to derive spend-cut suggestions.
class SpendCutContext {
  const SpendCutContext({
    required this.thisMonthIncome,
    required this.thisMonthCategorySpending,
    required this.lastMonthCategorySpending,
  });

  final double thisMonthIncome;
  final Map<String, double> thisMonthCategorySpending;
  final Map<String, double> lastMonthCategorySpending;
}

/// [now] defaults to the current time; "this month" is its month.
SpendCutContext summarizeSpendCutContext({
  required List<TransactionRecord> transactions,
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  final thisMonth = DateTime(today.year, today.month);
  final lastMonth = DateTime(today.year, today.month - 1);

  final thisMonthTx = transactions
      .where((t) => _isSameMonth(t.displayDate, thisMonth))
      .toList();
  final lastMonthTx = transactions
      .where((t) => _isSameMonth(t.displayDate, lastMonth))
      .toList();
  final known = _knownExpenseCategories(transactions);

  return SpendCutContext(
    thisMonthIncome: _sumIncome(thisMonthTx),
    thisMonthCategorySpending: _categoryTotals(
      thisMonthTx,
      knownCategories: known,
    ),
    lastMonthCategorySpending: _categoryTotals(
      lastMonthTx,
      knownCategories: known,
    ),
  );
}

/// Looks for concrete places to cut spending using only data the app
/// already tracks: month-over-month category growth, and categories that
/// take up an unusually large share of this month's income.
List<SpendCutSuggestion> suggestSpendingCuts({
  required List<TransactionRecord> transactions,
  DateTime? now,
}) {
  final context = summarizeSpendCutContext(
    transactions: transactions,
    now: now,
  );
  final thisMonthIncome = context.thisMonthIncome;
  final thisMonthCategorySpend = context.thisMonthCategorySpending;
  final lastMonthCategorySpend = context.lastMonthCategorySpending;

  final candidates = <SpendCutSuggestion>[];

  for (final entry in thisMonthCategorySpend.entries) {
    final lastAmount = lastMonthCategorySpend[entry.key] ?? 0;
    if (lastAmount <= 0) continue;
    final change = entry.value - lastAmount;
    final changePercent = change / lastAmount;
    if (changePercent > 0.25 && change >= 200) {
      candidates.add(
        SpendCutSuggestion(
          category: entry.key,
          message:
              '${entry.key} spending is up ${(changePercent * 100).round()}% '
              'from last month (${formatMoney(lastAmount)} to '
              '${formatMoney(entry.value)}). Trimming back toward last '
              "month's level would save about ${formatMoney(change)}.",
          estimatedMonthlySaving: change,
        ),
      );
    }
  }

  const discretionaryBenchmarks = {
    'Shopping': 0.10,
    'Entertainment': 0.08,
    'Food': 0.15,
  };
  if (thisMonthIncome > 0) {
    for (final entry in thisMonthCategorySpend.entries) {
      final benchmark = discretionaryBenchmarks[entry.key];
      if (benchmark == null) continue;
      final share = entry.value / thisMonthIncome;
      if (share <= benchmark) continue;
      final over = entry.value - (thisMonthIncome * benchmark);
      if (over < 200) continue;
      candidates.add(
        SpendCutSuggestion(
          category: entry.key,
          message:
              '${entry.key} is ${(share * 100).round()}% of your income '
              'this month — above the typical ${(benchmark * 100).round()}% '
              'guideline. Bringing it down could free up about '
              '${formatMoney(over)}.',
          estimatedMonthlySaving: over,
        ),
      );
    }
  }

  final byCategory = <String, SpendCutSuggestion>{};
  for (final candidate in candidates) {
    final existing = byCategory[candidate.category];
    if (existing == null ||
        candidate.estimatedMonthlySaving > existing.estimatedMonthlySaving) {
      byCategory[candidate.category] = candidate;
    }
  }

  final result = byCategory.values.toList()
    ..sort(
      (a, b) => b.estimatedMonthlySaving.compareTo(a.estimatedMonthlySaving),
    );
  return result.take(3).toList();
}

String _normalizedCategory(String? category) {
  final trimmed = category?.trim() ?? '';
  return trimmed.isEmpty ? 'Uncategorized' : trimmed;
}

/// "Rent", "Rent and Bills", "Rent, Bills and School".
String _listNames(Iterable<String> names) {
  final list = names.toList();
  if (list.length <= 1) return list.join();
  return '${list.sublist(0, list.length - 1).join(', ')} and ${list.last}';
}

/// Expense totals per category. Mimi-time expenses are saved under Mimi
/// with what they were for at the start of the note ("Food · lunch"), so
/// they count under that category here: a Food tip used to miss all the
/// food bought during Mimi time. One without a known category stays Mimi.
Map<String, double> _categoryTotals(
  List<TransactionRecord> transactions, {
  required Set<String> knownCategories,
}) {
  final totals = <String, double>{};
  for (final transaction in transactions) {
    if (!transaction.countsAsExpense) continue;
    final category = spendingCategoryOf(
      transaction,
      knownCategories: knownCategories,
    );
    totals[category] = (totals[category] ?? 0) + transaction.amount;
  }
  return totals;
}

/// The category [transaction]'s spending belongs to for spending tips: its
/// own, or for a Mimi-time expense what it was for, when that's one of
/// [knownCategories] (compared ignoring case).
String spendingCategoryOf(
  TransactionRecord transaction, {
  required Set<String> knownCategories,
}) {
  final category = _normalizedCategory(transaction.category);
  if (category.toLowerCase() != mimiCategory.toLowerCase()) return category;
  final note = transaction.note?.trim() ?? '';
  final parts = MimiTime.split(note);
  // With no note typed, the note is just the category ("Food").
  final whatFor = parts.whatFor ?? note;
  for (final known in knownCategories) {
    if (known.toLowerCase() == whatFor.toLowerCase() &&
        known.toLowerCase() != mimiCategory.toLowerCase()) {
      return known;
    }
  }
  return category;
}

/// The expense categories spending tips recognise: the built-in ones and
/// any used by an expense outside Mimi time.
Set<String> _knownExpenseCategories(List<TransactionRecord> transactions) {
  return {
    ...defaultExpenseCategories,
    for (final transaction in transactions)
      if (transaction.countsAsExpense)
        _normalizedCategory(transaction.category),
  };
}

double _sumIncome(List<TransactionRecord> transactions) {
  return transactions
      .where((t) => t.countsAsIncome)
      .fold(0.0, (sum, t) => sum + t.amount);
}

bool _isSameMonth(DateTime date, DateTime month) {
  return date.year == month.year && date.month == month.month;
}

double _roundToNearest(double value, double step) {
  return (value / step).round() * step;
}
