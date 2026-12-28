part of 'dashboard_screen.dart';

/// "Good evening, sakib" over the date: the first line of Home, with the
/// Mimi-time box at its end.
class _HomeGreeting extends StatelessWidget {
  const _HomeGreeting({required this.email, required this.now});

  final String? email;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final greeting = now.hour < 12
        ? 'Good morning'
        : now.hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final rawName = email?.split('@').first.trim();
    final displayName = rawName == null || rawName.isEmpty ? 'there' : rawName;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$greeting, $displayName',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          DateFormat('EEEE, MMM d').format(now),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Income and spending in one period.
typedef _PeriodTotals = ({double income, double spent});

/// Today's and this month's income and spending, each under its period
/// ("Today", "Dec 2026"), in one card. The month half opens the month's
/// details: opening balance, net, savings rate and other months.
class _TodayMonthStrip extends StatelessWidget {
  const _TodayMonthStrip({
    required this.month,
    required this.today,
    required this.thisMonth,
    required this.detailsOpen,
    required this.onToggleDetails,
  });

  final DateTime month;
  final _PeriodTotals today;
  final _PeriodTotals thisMonth;
  final bool detailsOpen;
  final VoidCallback onToggleDetails;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scaler = MediaQuery.textScalerOf(context);
    return Card(
      key: const ValueKey('home-period-strip'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 10,
      shadowColor: palette.cyan.withValues(alpha: 0.3),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final todayPart = _PeriodFigures(
            keyPrefix: 'home-today',
            period: 'Today',
            icon: Icons.today_outlined,
            totals: today,
          );
          final monthPart = Semantics(
            hint: detailsOpen ? 'Hide month details' : 'Show month details',
            child: InkWell(
              key: const ValueKey('home-month-details-toggle'),
              onTap: onToggleDetails,
              child: _PeriodFigures(
                keyPrefix: 'home-month',
                period: DateFormat('MMM yyyy').format(month),
                icon: Icons.calendar_month_outlined,
                totals: thisMonth,
                trailing: Icon(
                  detailsOpen
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          );

          // Side by side while each half has room for its figures; one
          // above the other with large text on a small phone.
          if (constraints.maxWidth < scaler.scale(260)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [todayPart, const Divider(height: 1), monthPart],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: todayPart),
                const VerticalDivider(width: 1),
                Expanded(child: monthPart),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// One period of the strip: its name, then money in and money out.
class _PeriodFigures extends StatelessWidget {
  const _PeriodFigures({
    required this.keyPrefix,
    required this.period,
    required this.icon,
    required this.totals,
    this.trailing,
  });

  final String keyPrefix;
  final String period;
  final IconData icon;
  final _PeriodTotals totals;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: palette.cyan),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  period,
                  key: ValueKey('$keyPrefix-period'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          _FlowLine(
            key: ValueKey('$keyPrefix-income'),
            label: 'Income',
            value: totals.income,
            color: palette.emerald,
            icon: Icons.south_west,
          ),
          const SizedBox(height: 4),
          _FlowLine(
            key: ValueKey('$keyPrefix-spent'),
            label: 'Spent',
            value: totals.spent,
            color: palette.rose,
            icon: Icons.north_east,
          ),
        ],
      ),
    );
  }
}

class _FlowLine extends StatelessWidget {
  const _FlowLine({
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
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _FittedMoney(
            value: value,
            alignment: Alignment.centerRight,
            style: theme.textTheme.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ],
    );
  }
}

/// The latest few entries, grouped by day, with the same rows and swipe
/// actions as the Activity page. "See all" opens that page.
class _RecentActivity extends StatelessWidget {
  const _RecentActivity({
    required this.snapshot,
    required this.onSeeAll,
    required this.onEdit,
    required this.onDelete,
  });

  /// How many entries Home shows.
  static const count = 8;

  final DashboardSnapshot snapshot;
  final VoidCallback onSeeAll;
  final ValueChanged<TransactionRecord> onEdit;
  final ValueChanged<TransactionRecord> onDelete;

  @override
  Widget build(BuildContext context) {
    final accountName = _ActivitySearchIndex.of(snapshot).accountName;
    final groups = <_TransactionGroup>[];
    for (final transaction in _latestTransactions(snapshot, count)) {
      final day = _dateOnly(transaction.displayDate);
      if (groups.isNotEmpty && groups.last.date == day) {
        groups.last.items.add(transaction);
      } else {
        groups.add(_TransactionGroup(date: day, items: [transaction]));
      }
    }

    return Column(
      key: const ValueKey('home-recent-activity'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          title: 'Recent activity',
          trailing: TextButton(
            key: const ValueKey('home-see-all'),
            onPressed: onSeeAll,
            child: const Text('See all'),
          ),
        ),
        const SizedBox(height: 8),
        if (groups.isEmpty)
          const _EmptyCard(
            icon: Icons.receipt_long_outlined,
            title: 'No activity yet',
            subtitle: 'What you add with the + button shows here.',
          )
        else
          for (final group in groups) ...[
            _ActivityGroupHeader(group: group),
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (index, transaction) in group.items.indexed) ...[
                    if (index > 0) const Divider(height: 1, indent: 66),
                    _TransactionTile(
                      transaction: transaction,
                      accountName: accountName,
                      onEdit: transaction.existsOnServer ? onEdit : null,
                      onDelete: transaction.existsOnServer ? onDelete : null,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
      ],
    );
  }
}

final Expando<Map<String, _PeriodTotals>> _periodTotalsKept = Expando(
  'period totals',
);

/// Income and spending from [start] up to [end], kept per snapshot so a
/// rebuild doesn't add up the whole history again. Balance adjustments are
/// neither, as in the month's figures elsewhere.
_PeriodTotals _periodTotals(
  DashboardSnapshot snapshot,
  DateTime start,
  DateTime end,
) {
  final kept = _periodTotalsKept[snapshot] ??= {};
  return kept['$start|$end'] ??= _sumPeriod(snapshot.transactions, start, end);
}

_PeriodTotals _sumPeriod(
  List<TransactionRecord> transactions,
  DateTime start,
  DateTime end,
) {
  var income = 0.0;
  var spent = 0.0;
  for (final transaction in transactions) {
    final date = _localDate(transaction.displayDate);
    if (date.isBefore(start) || !date.isBefore(end)) continue;
    if (transaction.countsAsIncome) income += transaction.amount;
    if (transaction.countsAsExpense) spent += transaction.amount;
  }
  return (income: income, spent: spent);
}

final Expando<List<TransactionRecord>> _latestKept = Expando(
  'latest transactions',
);

/// The [count] newest entries of [snapshot], newest first. Kept per
/// snapshot, and found in one pass instead of sorting the whole history.
List<TransactionRecord> _latestTransactions(
  DashboardSnapshot snapshot,
  int count,
) {
  return _latestKept[snapshot] ??= _findLatest(snapshot.transactions, count);
}

List<TransactionRecord> _findLatest(
  List<TransactionRecord> transactions,
  int count,
) {
  final latest = <TransactionRecord>[];
  for (final transaction in transactions) {
    final date = _localDate(transaction.displayDate);
    var at = latest.length;
    while (at > 0 && date.isAfter(_localDate(latest[at - 1].displayDate))) {
      at--;
    }
    if (at >= count) continue;
    latest.insert(at, transaction);
    if (latest.length > count) latest.removeLast();
  }
  return latest;
}
