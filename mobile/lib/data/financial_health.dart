import '../core/formatters.dart';
import '../models/money_models.dart';

/// One part of the health score. [measured] is false when there isn't the
/// data to judge it; it's then left out of the overall score instead of
/// counting as a middling value.
class HealthMetricScore {
  const HealthMetricScore({
    required this.score,
    required this.maxScore,
    required this.status,
    required this.measured,
  });

  final int score;
  final int maxScore;
  final String status;
  final bool measured;
}

class FinancialHealth {
  const FinancialHealth({
    required this.month,
    required this.overall,
    required this.hasEnoughData,
    required this.grade,
    required this.message,
    required this.savingsRate,
    required this.budgetAdherence,
    required this.spendingConsistency,
    required this.incomeStability,
    required this.financialCushion,
  });

  /// The calendar month the score is about: the last complete one.
  final DateTime month;
  final int overall;
  final bool hasEnoughData;
  final String grade;
  final String message;
  final HealthMetricScore savingsRate;
  final HealthMetricScore budgetAdherence;
  final HealthMetricScore spendingConsistency;
  final HealthMetricScore incomeStability;
  final HealthMetricScore financialCushion;
}

/// A month needs at least this many income and spending entries before its
/// savings rate or spending says anything. One entry used to be enough for
/// a confident grade.
const minHealthTransactions = 5;

/// Works out the health score for the last complete calendar month before
/// [now], compared with the month before it.
///
/// Calendar months, because salary and rent are monthly. The rolling 30-day
/// windows this replaces held one salary on some days and none or two on
/// others, so the score jumped around month end. A finished month also
/// doesn't change from day to day, unlike the month in progress, where rent
/// paid on the 1st before the salary looks like a crisis.
///
/// [currentBalance] and [outstandingDebt] are today's, for the cushion.
/// Budgets are those of the scored month.
FinancialHealth calculateFinancialHealth({
  required List<TransactionRecord> transactions,
  required List<Budget> budgets,
  required double currentBalance,
  required double outstandingDebt,
  required DateTime now,
}) {
  final month = DateTime(now.year, now.month - 1);
  final priorMonth = DateTime(now.year, now.month - 2);
  bool inMonth(DateTime date, DateTime month) =>
      date.year == month.year && date.month == month.month;

  final monthTx = [
    for (final transaction in transactions)
      if ((transaction.countsAsIncome || transaction.countsAsExpense) &&
          inMonth(transaction.displayDate, month))
        transaction,
  ];
  final priorTx = [
    for (final transaction in transactions)
      if ((transaction.countsAsIncome || transaction.countsAsExpense) &&
          inMonth(transaction.displayDate, priorMonth))
        transaction,
  ];
  double income(List<TransactionRecord> items) => items
      .where((item) => item.countsAsIncome)
      .fold(0.0, (sum, item) => sum + item.amount);
  double expense(List<TransactionRecord> items) => items
      .where((item) => item.countsAsExpense)
      .fold(0.0, (sum, item) => sum + item.amount);

  final monthIncome = income(monthTx);
  final monthExpense = expense(monthTx);
  final priorIncome = income(priorTx);
  final priorExpense = expense(priorTx);
  final enoughThisMonth = monthTx.length >= minHealthTransactions;
  final enoughPriorMonth = priorTx.length >= minHealthTransactions;

  // 1. Savings rate (0-25). Spending with no income at all is the worst
  // case, not "Fair": it used to count as a 0% savings rate.
  final HealthMetricScore savings;
  if (!enoughThisMonth) {
    savings = const HealthMetricScore(
      score: 0,
      maxScore: 25,
      status: 'Not enough data',
      measured: false,
    );
  } else if (monthIncome <= 0) {
    savings = const HealthMetricScore(
      score: 0,
      maxScore: 25,
      status: 'No income',
      measured: true,
    );
  } else {
    final rate = (monthIncome - monthExpense) / monthIncome * 100;
    final (score, status) = rate >= 30
        ? (25, 'Excellent')
        : rate >= 20
        ? (21, 'Great')
        : rate >= 10
        ? (17, 'Good')
        : rate >= 0
        ? (12, 'Fair')
        : (4, 'Needs attention');
    savings = HealthMetricScore(
      score: score,
      maxScore: 25,
      status: status,
      measured: true,
    );
  }

  // 2. Budget adherence (0-20) over the scored month's budgets. With none,
  // it isn't measured: "No budgets" used to be worth 12 of 20.
  final monthBudgets = [
    for (final budget in budgets)
      if (inMonth(budget.month, month) && budget.amount > 0) budget,
  ];
  final HealthMetricScore budget;
  if (monthBudgets.isEmpty) {
    budget = const HealthMetricScore(
      score: 0,
      maxScore: 20,
      status: 'No budgets',
      measured: false,
    );
  } else {
    final spending = <String, double>{};
    for (final transaction in monthTx) {
      if (!transaction.countsAsExpense) continue;
      final category = (transaction.category ?? '').trim();
      spending[category] = (spending[category] ?? 0) + transaction.amount;
    }
    var adherenceTotal = 0.0;
    for (final item in monthBudgets) {
      final spent = spending[item.category.trim()] ?? 0;
      final adherence = (1 - (spent - item.amount) / item.amount) * 100;
      adherenceTotal += adherence.clamp(0, 100).toDouble();
    }
    final value = adherenceTotal / monthBudgets.length;
    var score = (value / 100 * 20).round();
    var status = value >= 90
        ? 'Excellent'
        : value >= 70
        ? 'Good'
        : value >= 50
        ? 'Fair'
        : 'Over budget';
    // Per-category adherence can look "Excellent" while overall spending
    // still blows past the total budget through unbudgeted categories.
    final cap = monthBudgets.fold(0.0, (sum, item) => sum + item.amount);
    if (monthExpense > cap * 1.2) {
      score = (score * 0.6).round();
      status = 'Overspending outside budgets';
    }
    budget = HealthMetricScore(
      score: score,
      maxScore: 20,
      status: status,
      measured: true,
    );
  }

  // 3. Spending consistency (0-20): the scored month against the one before.
  final HealthMetricScore consistency;
  if (!enoughThisMonth || !enoughPriorMonth || priorExpense <= 0) {
    consistency = const HealthMetricScore(
      score: 0,
      maxScore: 20,
      status: 'Not enough data',
      measured: false,
    );
  } else {
    final change = (monthExpense - priorExpense).abs() / priorExpense * 100;
    final (score, status) = change <= 10
        ? (20, 'Very stable')
        : change <= 20
        ? (16, 'Stable')
        : change <= 30
        ? (12, 'Moderate')
        : change <= 50
        ? (8, 'Variable')
        : (4, 'Volatile');
    consistency = HealthMetricScore(
      score: score,
      maxScore: 20,
      status: status,
      measured: true,
    );
  }

  // 4. Income stability (0-15).
  final HealthMetricScore incomeStability;
  if (!enoughThisMonth || !enoughPriorMonth || priorIncome <= 0) {
    incomeStability = const HealthMetricScore(
      score: 0,
      maxScore: 15,
      status: 'Not enough data',
      measured: false,
    );
  } else {
    final change = (monthIncome - priorIncome).abs() / priorIncome * 100;
    final (score, status) = change <= 5
        ? (15, 'Very stable')
        : change <= 15
        ? (11, 'Stable')
        : change <= 30
        ? (7, 'Moderate')
        : (4, 'Variable');
    incomeStability = HealthMetricScore(
      score: score,
      maxScore: 15,
      status: status,
      measured: true,
    );
  }

  // 5. Financial cushion (0-20): how many days of the scored month's
  // spending today's money (less what you owe people) would cover.
  final HealthMetricScore cushion;
  if (!enoughThisMonth || monthExpense <= 0) {
    cushion = const HealthMetricScore(
      score: 0,
      maxScore: 20,
      status: 'Not enough data',
      measured: false,
    );
  } else {
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final dailyExpense = monthExpense / daysInMonth;
    final net = currentBalance - outstandingDebt;
    final days = net / dailyExpense;
    final (score, status) = net <= 0
        ? (0, 'In the red')
        : days >= 90
        ? (20, 'Excellent')
        : days >= 60
        ? (16, 'Great')
        : days >= 30
        ? (12, 'Good')
        : days >= 14
        ? (8, 'Fair')
        : (4, 'Needs attention');
    cushion = HealthMetricScore(
      score: score,
      maxScore: 20,
      status: status,
      measured: true,
    );
  }

  final metrics = [savings, budget, consistency, incomeStability, cushion];
  final measured = metrics.where((metric) => metric.measured).toList();
  final measuredMax = measured.fold(0, (sum, metric) => sum + metric.maxScore);
  final overall = measuredMax > 0
      ? (measured.fold(0, (sum, metric) => sum + metric.score) /
                measuredMax *
                100)
            .round()
      : 0;
  // The savings rate needs a month with real activity, and at least one
  // more part has to be measurable, before a grade means anything.
  final hasEnoughData = savings.measured && measured.length >= 2;

  final grade = !hasEnoughData
      ? 'F'
      : overall >= 85
      ? 'A'
      : overall >= 70
      ? 'B'
      : overall >= 55
      ? 'C'
      : overall >= 40
      ? 'D'
      : 'F';
  final thisMonth = DateTime(now.year, now.month);
  final activeThisMonth =
      transactions
          .where(
            (item) =>
                (item.countsAsIncome || item.countsAsExpense) &&
                inMonth(item.displayDate, thisMonth),
          )
          .length >=
      minHealthTransactions;
  final message = !hasEnoughData
      ? activeThisMonth && !enoughThisMonth
            ? 'The score looks at a whole month. Yours starts once '
                  '${formatMonth(thisMonth)} is over.'
            : 'Add a few weeks of transactions to unlock a meaningful score.'
      : overall >= 85
      ? 'Outstanding. Your money habits look strong.'
      : overall >= 70
      ? 'Great job. Your finances are moving well.'
      : overall >= 55
      ? 'You are doing okay, with room to improve.'
      : overall >= 40
      ? 'Review your spending and budgets this month.'
      : 'Time to tighten the basics and track closely.';

  return FinancialHealth(
    month: month,
    overall: overall,
    hasEnoughData: hasEnoughData,
    grade: grade,
    message: message,
    savingsRate: savings,
    budgetAdherence: budget,
    spendingConsistency: consistency,
    incomeStability: incomeStability,
    financialCushion: cushion,
  );
}
