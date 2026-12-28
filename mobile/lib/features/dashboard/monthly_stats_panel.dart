part of 'dashboard_screen.dart';

class _MonthlyStatsPanel extends StatelessWidget {
  const _MonthlyStatsPanel({
    super.key,
    required this.snapshot,
    required this.selectedMonth,
    required this.today,
    required this.onPrevious,
    required this.onNext,
  });

  final DashboardSnapshot snapshot;
  final DateTime selectedMonth;

  /// From the dashboard's clock, so Next stops at this month.
  final DateTime today;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final monthStart = DateTime(selectedMonth.year, selectedMonth.month);
    final monthTransactions = snapshot.transactions.where((transaction) {
      final date = transaction.displayDate;
      return date.year == selectedMonth.year &&
          date.month == selectedMonth.month;
    }).toList();

    // Balance adjustments aren't money earned or spent, so they're left out
    // here. They still count in the opening balance below.
    final income = monthTransactions
        .where((transaction) => transaction.countsAsIncome)
        .fold<double>(0, (total, transaction) => total + transaction.amount);
    final expense = monthTransactions
        .where((transaction) => transaction.countsAsExpense)
        .fold<double>(0, (total, transaction) => total + transaction.amount);
    final net = income - expense;
    // Not capped at 0: spending more than came in shows as a negative rate
    // in rose, where it used to read as a green 0%.
    final savingsRate = income > 0 ? (net / income) * 100 : 0.0;
    final overspent = net < 0;
    final palette = context.palette;
    final savingsColor = overspent ? palette.rose : palette.emerald;

    // Cash carried forward from before this month: unlike income/expense
    // above, this includes loan and investment cash flows since it tracks
    // actual cash in hand, not just income/spending.
    const positiveTypes = {'income', 'borrow', 'receive', 'invest_return'};
    const negativeTypes = {'expense', 'lend', 'repay', 'invest'};
    final openingBalance = snapshot.transactions
        .where((transaction) => transaction.displayDate.isBefore(monthStart))
        .fold<double>(0, (total, transaction) {
          if (positiveTypes.contains(transaction.type)) {
            return total + transaction.amount;
          }
          if (negativeTypes.contains(transaction.type)) {
            return total - transaction.amount;
          }
          return total;
        });

    final nowMonth = DateTime(today.year, today.month);
    final isCurrentMonth =
        selectedMonth.year == nowMonth.year &&
        selectedMonth.month == nowMonth.month;

    return Card(
      elevation: 10,
      shadowColor: palette.cyan.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: palette.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.calendar_month_outlined,
                    color: palette.cyan,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Monthly snapshot',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        formatMonth(selectedMonth),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Previous month',
                  onPressed: onPrevious,
                  icon: const Icon(Icons.chevron_left),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    maximumSize: const Size(48, 48),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Next month',
                  onPressed: isCurrentMonth ? null : onNext,
                  icon: const Icon(Icons.chevron_right),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    maximumSize: const Size(48, 48),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Opening Balance',
                    value: openingBalance,
                    color: palette.violet,
                    icon: Icons.account_balance_wallet_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    key: const ValueKey('monthly-stat-income'),
                    label: 'Income',
                    value: income,
                    color: palette.emerald,
                    icon: Icons.trending_up,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    key: const ValueKey('monthly-stat-expense'),
                    label: 'Expense',
                    value: expense,
                    color: palette.rose,
                    icon: Icons.trending_down,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'Net',
                    value: net,
                    color: net >= 0 ? palette.cyan : palette.amber,
                    icon: Icons.account_balance,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: Text(
                    overspent ? 'Savings rate (overspent)' : 'Savings rate',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  income > 0 ? '${savingsRate.round()}%' : '-',
                  key: const ValueKey('monthly-savings-rate'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: savingsColor,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: _barValue(savingsRate / 100),
                minHeight: 7,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(savingsColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final double value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _AnimatedMoney(
              value: value,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
