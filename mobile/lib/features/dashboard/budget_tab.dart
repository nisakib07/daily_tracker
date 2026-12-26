part of 'dashboard_screen.dart';

class _BudgetTab extends StatelessWidget {
  const _BudgetTab({
    required this.snapshot,
    required this.selectedMonth,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onSetBudgets,
    required this.onCopyLastMonth,
  });

  final DashboardSnapshot snapshot;
  final DateTime selectedMonth;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onSetBudgets;
  final VoidCallback onCopyLastMonth;

  @override
  Widget build(BuildContext context) {
    final rows = _budgetRowsForMonth(snapshot, selectedMonth);
    final totals = _BudgetTotals.fromRows(rows);
    final overBudget = [
      for (final row in rows)
        if (row.budget > 0 && row.remaining < -0.005) row,
    ];
    // One tap to start a month with last month's budgets, while it has none.
    final lastMonth = _previousMonth(selectedMonth);
    final lastMonthBudgets = budgetsForMonth(snapshot.budgets, lastMonth);
    final canCopyLastMonth =
        lastMonthBudgets.isNotEmpty && totals.totalBudget <= 0;
    final atCurrentMonth = _isSameMonth(selectedMonth, DateTime.now());
    final palette = context.palette;
    final totalColor = totals.totalBudget <= 0
        ? palette.cyan
        : totals.remaining < 0
        ? palette.rose
        : totals.percent >= 0.8
        ? palette.amber
        : palette.emerald;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorkspaceHeader(
          title: 'Budget',
          meta: formatMonth(selectedMonth),
          icon: Icons.donut_small_outlined,
          color: palette.cyan,
        ),
        const SizedBox(height: 14),
        Card(
          elevation: 10,
          shadowColor: palette.cyan.withValues(alpha: 0.3),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton.outlined(
                      tooltip: 'Previous month',
                      onPressed: onPreviousMonth,
                      icon: const Icon(Icons.chevron_left),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: null,
                        icon: const Icon(
                          Icons.calendar_month_outlined,
                          size: 16,
                        ),
                        label: Text(
                          formatMonth(selectedMonth),
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Next month',
                      onPressed: atCurrentMonth ? null : onNextMonth,
                      icon: const Icon(Icons.chevron_right),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onSetBudgets,
                    icon: const Icon(Icons.tune),
                    label: const Text('Set Budgets'),
                  ),
                ),
                if (canCopyLastMonth) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const ValueKey('budget-copy-last-month'),
                      onPressed: onCopyLastMonth,
                      icon: const Icon(Icons.content_copy_outlined, size: 18),
                      label: Text(
                        'Copy ${formatMonth(lastMonth)} '
                        '(${formatMoney(lastMonthBudgets.values.fold(0.0, (a, b) => a + b))})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (overBudget.isNotEmpty) ...[
          const SizedBox(height: 12),
          AppInlineNotice(
            key: const ValueKey('budget-over-warning'),
            icon: Icons.warning_amber_rounded,
            color: palette.rose,
            message: overBudget.length == 1
                ? '${overBudget.single.category} is '
                      '${formatMoney(-overBudget.single.remaining)} over budget '
                      'for ${formatMonth(selectedMonth)}.'
                : '${overBudget.length} categories are over budget for '
                      '${formatMonth(selectedMonth)}: '
                      '${overBudget.map((row) => row.category).join(', ')}.',
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _BudgetSummaryTile(
                label: 'Budget',
                value: formatMoney(totals.totalBudget),
                color: palette.cyan,
                icon: Icons.account_balance_wallet_outlined,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _BudgetSummaryTile(
                label: 'Spent',
                value: formatMoney(totals.totalSpent),
                color: palette.rose,
                icon: Icons.north_east,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _BudgetTotalCard(totals: totals, color: totalColor),
        const SizedBox(height: 14),
        _SectionTitle(title: 'Category Budgets', actionLabel: '${rows.length}'),
        const SizedBox(height: 10),
        if (rows.isEmpty)
          const _EmptyCard(
            icon: Icons.bar_chart_rounded,
            title: 'No budgets yet',
            subtitle: 'Set a monthly budget or add expenses to see categories.',
          )
        else
          ...rows.map(
            (row) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _BudgetRowTile(row: row),
            ),
          ),
      ],
    );
  }
}

class _BudgetSummaryTile extends StatelessWidget {
  const _BudgetSummaryTile({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.16)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BudgetTotalCard extends StatelessWidget {
  const _BudgetTotalCard({required this.totals, required this.color});

  final _BudgetTotals totals;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final percentLabel = (totals.percent * 100).round();
    final status = totals.totalBudget <= 0
        ? 'No budget set'
        : totals.remaining >= 0
        ? 'Remaining ${formatMoney(totals.remaining)}'
        : 'Over ${formatMoney(totals.remaining.abs())}';
    final hasBudget = totals.totalBudget > 0;
    final budgeted = formatMoney(totals.budgetedSpent);
    final spent = hasBudget
        ? 'Spent $budgeted of ${formatMoney(totals.totalBudget)}'
        : 'Spent ${formatMoney(totals.totalSpent)}';

    return Card(
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total Progress',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Text(
                  hasBudget ? '$percentLabel%' : '-',
                  key: const ValueKey('budget-total-percent'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 9,
                value: hasBudget ? _barValue(totals.percent) : 0,
                backgroundColor: color.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    spent,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  status,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            if (hasBudget && totals.unbudgetedSpent > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Outside budgets: ${formatMoney(totals.unbudgetedSpent)}',
                key: const ValueKey('budget-unbudgeted-spending'),
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BudgetRowTile extends StatelessWidget {
  const _BudgetRowTile({required this.row});

  final _BudgetRowData row;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = row.budget <= 0
        ? palette.cyan
        : row.remaining < 0
        ? palette.rose
        : row.percent >= 0.8
        ? palette.amber
        : palette.emerald;
    final status = row.budget <= 0
        ? 'No budget'
        : row.remaining >= 0
        ? 'Remaining ${formatMoney(row.remaining)}'
        : 'Over ${formatMoney(row.remaining.abs())}';

    return Card(
      elevation: 8,
      shadowColor: color.withValues(alpha: 0.25),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.sell_outlined, color: color, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.category,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Spent ${formatMoney(row.spent)} / Budget ${formatMoney(row.budget)}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  row.budget > 0 ? '${(row.percent * 100).round()}%' : '-',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 8,
                value: row.budget > 0 ? _barValue(row.percent) : 0,
                backgroundColor: color.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                status,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BudgetRowData {
  const _BudgetRowData({
    required this.category,
    required this.budget,
    required this.spent,
    required this.remaining,
    required this.percent,
  });

  final String category;
  final double budget;
  final double spent;
  final double remaining;
  final double percent;
}

/// Total Progress compares spending in budgeted categories with the budget
/// total. Spending in categories without a budget used to count against it
/// too, so ৳15,000 of rent with no budget made Food and Transport look
/// over budget; it's now shown on its own line.
class _BudgetTotals {
  const _BudgetTotals({
    required this.totalBudget,
    required this.budgetedSpent,
    required this.unbudgetedSpent,
  });

  final double totalBudget;

  /// Spent in categories that have a budget.
  final double budgetedSpent;

  /// Spent in categories without a budget.
  final double unbudgetedSpent;

  /// Every expense in the month, budgeted or not.
  double get totalSpent => budgetedSpent + unbudgetedSpent;

  double get remaining => totalBudget - budgetedSpent;

  /// Not capped: 2.5 means 250% of the budget.
  double get percent => totalBudget > 0 ? budgetedSpent / totalBudget : 0;

  factory _BudgetTotals.fromRows(List<_BudgetRowData> rows) {
    var totalBudget = 0.0;
    var budgetedSpent = 0.0;
    var unbudgetedSpent = 0.0;
    for (final row in rows) {
      if (row.budget > 0) {
        totalBudget += row.budget;
        budgetedSpent += row.spent;
      } else {
        unbudgetedSpent += row.spent;
      }
    }

    return _BudgetTotals(
      totalBudget: totalBudget,
      budgetedSpent: budgetedSpent,
      unbudgetedSpent: unbudgetedSpent,
    );
  }
}

/// A progress bar can't fill past full, so only the bar is capped; labels
/// print the real percentage (an overspent budget reads 250%, not 100%).
double _barValue(double fraction) {
  if (fraction <= 0) return 0;
  return fraction > 1 ? 1.0 : fraction;
}

List<_BudgetRowData> _budgetRowsForMonth(
  DashboardSnapshot snapshot,
  DateTime month,
) {
  final budgetByCategory = <String, double>{};
  for (final budget in snapshot.budgets) {
    if (!_isSameMonth(budget.month, month)) continue;
    final category = budget.category.trim().isEmpty
        ? 'Uncategorized'
        : budget.category.trim();
    budgetByCategory[category] = budget.amount;
  }

  final spentByCategory = <String, double>{};
  for (final transaction in snapshot.transactions) {
    // A balance adjustment isn't spending, so it never shows as a budget row.
    if (!transaction.countsAsExpense) continue;
    if (!_isSameMonth(transaction.displayDate, month)) continue;

    final category = (transaction.category ?? '').trim().isEmpty
        ? 'Uncategorized'
        : transaction.category!.trim();
    spentByCategory[category] =
        (spentByCategory[category] ?? 0) + transaction.amount;
  }

  final categories = <String>{
    ...budgetByCategory.keys,
    ...spentByCategory.keys,
  }.toList()..sort((a, b) => a.compareTo(b));

  return categories.map((category) {
    final budget = budgetByCategory[category] ?? 0;
    final spent = spentByCategory[category] ?? 0;
    // Not capped, so an overspent category reads 250% rather than 100%.
    final percent = budget > 0 ? spent / budget : 0.0;

    return _BudgetRowData(
      category: category,
      budget: budget,
      spent: spent,
      remaining: budget - spent,
      percent: percent,
    );
  }).toList();
}
