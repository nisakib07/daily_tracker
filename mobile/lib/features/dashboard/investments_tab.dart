part of 'dashboard_screen.dart';

class _InvestmentsTab extends StatelessWidget {
  const _InvestmentsTab({
    required this.snapshot,
    required this.onNewInvestment,
    required this.onAddFunds,
    required this.onRecordReturn,
    required this.onEdit,
    required this.onSetStatus,
    required this.onDelete,
    required this.onOpen,
    required this.onUpdateValue,
  });

  final DashboardSnapshot snapshot;
  final VoidCallback onNewInvestment;
  final ValueChanged<Investment> onAddFunds;
  final ValueChanged<Investment> onRecordReturn;
  final ValueChanged<Investment> onEdit;
  final void Function(Investment investment, bool active) onSetStatus;
  final ValueChanged<Investment> onDelete;
  final ValueChanged<Investment> onOpen;
  final ValueChanged<Investment> onUpdateValue;

  @override
  Widget build(BuildContext context) {
    final cards = _investmentCards(snapshot);
    final summary = _InvestmentPortfolioSummary.fromCards(cards);

    if (snapshot.investments.isEmpty) {
      return _EmptyInvestmentState(onNewInvestment: onNewInvestment);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorkspaceHeader(
          title: 'Investments',
          meta: '${summary.activeCount} active',
          icon: Icons.trending_up_rounded,
          color: AppTheme.neonCyan,
        ),
        const SizedBox(height: 14),
        _InvestmentSummaryCard(summary: summary),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: onNewInvestment,
            icon: const Icon(Icons.add),
            label: const Text('New Investment'),
          ),
        ),
        const SizedBox(height: 14),
        _SectionTitle(
          title: 'Investments',
          actionLabel: '${snapshot.investments.length}',
        ),
        const SizedBox(height: 10),
        ...cards.map(
          (card) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _InvestmentTile(
              card: card,
              onAddFunds: () => onAddFunds(card.investment),
              onRecordReturn: () => onRecordReturn(card.investment),
              onEdit: () => onEdit(card.investment),
              onReopen: () => onSetStatus(card.investment, true),
              onClose: () => onSetStatus(card.investment, false),
              onDelete: () => onDelete(card.investment),
              onOpen: () => onOpen(card.investment),
              onUpdateValue: () => onUpdateValue(card.investment),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyInvestmentState extends StatelessWidget {
  const _EmptyInvestmentState({required this.onNewInvestment});

  final VoidCallback onNewInvestment;

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      key: const ValueKey('investments-empty-state'),
      icon: Icons.trending_up,
      title: 'No investments yet',
      message:
          'Track invested capital and returned money without mixing it into income or expenses.',
      color: AppTheme.neonCyan,
      actionLabel: 'Add First Investment',
      onAction: onNewInvestment,
    );
  }
}

class _InvestmentSummaryCard extends StatelessWidget {
  const _InvestmentSummaryCard({required this.summary});

  final _InvestmentPortfolioSummary summary;

  @override
  Widget build(BuildContext context) {
    // Profit or loss only exists once an investment is closed. Until then
    // the headline is the money still invested, never a loss.
    final realized = summary.closedCount > 0;
    final profit = summary.realizedProfitLoss >= 0;
    final color = realized
        ? (profit ? AppTheme.neonEmerald : AppTheme.neonRose)
        : AppTheme.neonCyan;
    final plural = summary.closedCount == 1 ? '' : 's';
    final closed = '${summary.closedCount} closed investment$plural';
    final stillInvested = formatMoney(summary.stillInvested);
    final note = !realized
        ? 'Profit or loss shows once an investment is closed.'
        : summary.activeCount > 0
        ? 'From $closed. $stillInvested is still invested.'
        : 'From $closed.';
    final realizedAmount = formatMoney(summary.realizedProfitLoss.abs());
    final headline = realized
        ? '${profit ? '+' : '-'}$realizedAmount'
        : stillInvested;
    final roiValue = summary.realizedRoi.toStringAsFixed(1);
    final roiLabel = '${profit ? '+' : ''}$roiValue% ROI';

    return Card(
      key: const ValueKey('investment-summary-card'),
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.analytics_outlined, color: AppTheme.neonCyan),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Investment Portfolio',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: AppTheme.neonCyan,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              realized ? 'REALIZED PROFIT / LOSS' : 'STILL INVESTED',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      headline,
                      key: const ValueKey('investment-summary-headline'),
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(color: color, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                if (realized && summary.realizedInvested > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      roiLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              note,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _InvestmentMetric(
                    label: 'Invested',
                    value: formatMoney(summary.totalInvested),
                    color: AppTheme.neonViolet,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _InvestmentMetric(
                    label: 'Returns',
                    value: formatMoney(summary.totalReturns),
                    color: AppTheme.neonEmerald,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InvestmentMetric extends StatelessWidget {
  const _InvestmentMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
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
    );
  }
}

class _InvestmentTile extends StatelessWidget {
  const _InvestmentTile({
    required this.card,
    required this.onAddFunds,
    required this.onRecordReturn,
    required this.onEdit,
    required this.onReopen,
    required this.onClose,
    required this.onDelete,
    required this.onOpen,
    required this.onUpdateValue,
  });

  final _InvestmentCardData card;
  final VoidCallback onAddFunds;
  final VoidCallback onRecordReturn;
  final VoidCallback onEdit;
  final VoidCallback onReopen;
  final VoidCallback onClose;
  final VoidCallback onDelete;

  /// Opens its page (history, current value and every action).
  final VoidCallback onOpen;
  final VoidCallback onUpdateValue;

  @override
  Widget build(BuildContext context) {
    final active = card.active;
    final profit = card.profitLoss >= 0;
    final estimate = card.estimate;
    final accent = active
        ? AppTheme.neonCyan
        : profit
        ? AppTheme.neonEmerald
        : AppTheme.neonRose;
    // An active investment's money is still invested, not lost, so it shows
    // what's still in and what has come back instead of a profit or loss.
    // With a current value typed in, that value shows instead, and the
    // footnote gives the estimate it makes, dated.
    final thirdLabel = !active
        ? 'P/L'
        : estimate != null
        ? 'Value'
        : 'Still invested';
    final thirdValue = !active
        ? '${profit ? '+' : '-'}${formatMoney(card.profitLoss.abs())}'
        : estimate != null
        ? formatMoney(estimate.value)
        : formatMoney(card.stillInvested);
    final thirdColor = active
        ? AppTheme.neonViolet
        : profit
        ? AppTheme.neonEmerald
        : AppTheme.neonRose;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final String footnote;
    final Color footnoteColor;
    if (estimate != null) {
      final kind = estimate.gain ? 'profit' : 'loss';
      footnote =
          'Estimated $kind ${formatEstimate(estimate)} as of '
          '${formatShortDate(estimate.asOf)}';
      footnoteColor = estimate.gain ? AppTheme.neonEmerald : AppTheme.neonRose;
    } else if (card.totalInvested <= 0) {
      footnote = 'No funds yet';
      footnoteColor = muted;
    } else if (active) {
      final returned = (card.totalReturns / card.totalInvested) * 100;
      footnote = '${returned.toStringAsFixed(1)}% returned so far';
      footnoteColor = muted;
    } else {
      footnote = '${profit ? '+' : ''}${card.roi.toStringAsFixed(1)}% ROI';
      footnoteColor = profit ? AppTheme.neonEmerald : AppTheme.neonRose;
    }

    return Card(
      key: ValueKey('investment-card-${card.investment.id}'),
      elevation: 10,
      shadowColor: accent.withValues(alpha: 0.3),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        hint: 'Open for its history and current value.',
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.trending_up, color: accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  card.investment.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w900),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _InvestmentStatusBadge(
                                label: card.investment.status,
                                color: active
                                    ? AppTheme.neonCyan
                                    : Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                          if (card.investment.description != null)
                            Text(
                              card.investment.description!,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Investment actions',
                      icon: const Icon(Icons.more_vert),
                      onSelected: (value) {
                        switch (value) {
                          case 'edit':
                            onEdit();
                          case 'value':
                            onUpdateValue();
                          case 'reopen':
                            onReopen();
                          case 'close':
                            onClose();
                          case 'delete':
                            onDelete();
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 18),
                              SizedBox(width: 8),
                              Text('Edit details'),
                            ],
                          ),
                        ),
                        if (active)
                          const PopupMenuItem(
                            value: 'value',
                            child: Row(
                              children: [
                                Icon(Icons.query_stats, size: 18),
                                SizedBox(width: 8),
                                Text('Update value'),
                              ],
                            ),
                          ),
                        PopupMenuItem(
                          value: active ? 'close' : 'reopen',
                          child: Row(
                            children: [
                              Icon(
                                active ? Icons.lock_outline : Icons.lock_open,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Text(active ? 'Close' : 'Reopen'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(
                                Icons.delete_outline,
                                color: AppTheme.neonRose,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Delete',
                                style: TextStyle(color: AppTheme.neonRose),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _MiniInvestmentValue(
                        label: 'Invested',
                        value: formatMoney(card.totalInvested),
                        color: AppTheme.neonCyan,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _MiniInvestmentValue(
                        label: 'Returns',
                        value: formatMoney(card.totalReturns),
                        color: AppTheme.neonEmerald,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _MiniInvestmentValue(
                        label: thirdLabel,
                        value: thirdValue,
                        color: thirdColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    footnote,
                    key: ValueKey('investment-footnote-${card.investment.id}'),
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: footnoteColor,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (active)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onAddFunds,
                          icon: const Icon(Icons.add),
                          label: const Text('Add Funds'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: onRecordReturn,
                          icon: const Icon(Icons.call_received),
                          label: const Text('Return'),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Closed investment',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                      TextButton.icon(
                        key: ValueKey(
                          'investment-reopen-${card.investment.id}',
                        ),
                        onPressed: onReopen,
                        icon: const Icon(Icons.lock_open, size: 16),
                        label: const Text('Reopen'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InvestmentStatusBadge extends StatelessWidget {
  const _InvestmentStatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w900,
          fontSize: 10,
        ),
      ),
    );
  }
}

class _MiniInvestmentValue extends StatelessWidget {
  const _MiniInvestmentValue({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

/// The Investments tab's headline figures. Money in an active investment is
/// still invested, not lost (there's no current value to compare with), so
/// profit/loss and ROI come from closed investments only.
class _InvestmentPortfolioSummary {
  const _InvestmentPortfolioSummary({
    required this.activeCount,
    required this.closedCount,
    required this.totalInvested,
    required this.totalReturns,
    required this.stillInvested,
    required this.realizedInvested,
    required this.realizedProfitLoss,
    required this.realizedRoi,
  });

  final int activeCount;
  final int closedCount;
  final double totalInvested;
  final double totalReturns;

  /// Put into active investments and not back yet.
  final double stillInvested;

  /// Put into the closed investments.
  final double realizedInvested;

  /// Returned minus invested, over the closed investments.
  final double realizedProfitLoss;
  final double realizedRoi;

  factory _InvestmentPortfolioSummary.fromCards(
    List<_InvestmentCardData> cards,
  ) {
    var activeCount = 0;
    var closedCount = 0;
    var totalInvested = 0.0;
    var totalReturns = 0.0;
    var stillInvested = 0.0;
    var closedInvested = 0.0;
    var closedReturns = 0.0;
    for (final card in cards) {
      totalInvested += card.totalInvested;
      totalReturns += card.totalReturns;
      if (card.active) {
        activeCount++;
        stillInvested += card.stillInvested;
      } else {
        closedCount++;
        closedInvested += card.totalInvested;
        closedReturns += card.totalReturns;
      }
    }
    final realized = closedReturns - closedInvested;

    return _InvestmentPortfolioSummary(
      activeCount: activeCount,
      closedCount: closedCount,
      totalInvested: totalInvested,
      totalReturns: totalReturns,
      stillInvested: stillInvested,
      realizedInvested: closedInvested,
      realizedProfitLoss: realized,
      realizedRoi: closedInvested > 0 ? (realized / closedInvested) * 100 : 0,
    );
  }
}

/// An investment card's figures, from [InvestmentSummary] (which the
/// detail screen uses too, so both always agree).
class _InvestmentCardData {
  const _InvestmentCardData(this.summary);

  final InvestmentSummary summary;

  Investment get investment => summary.investment;

  double get totalInvested => summary.totalInvested;

  double get totalReturns => summary.totalReturned;

  bool get active => summary.active;

  /// Put in and not back yet. For an active investment this is money still
  /// invested, not a loss.
  double get stillInvested => summary.stillInvested;

  /// Returned minus invested. Only a real profit or loss once the
  /// investment is closed.
  double get profitLoss => summary.profitLoss;

  double get roi => summary.roi;

  /// Against the current value typed in, for an active investment that
  /// has one.
  InvestmentEstimate? get estimate => summary.estimate;
}

List<_InvestmentCardData> _investmentCards(DashboardSnapshot snapshot) {
  final cards = snapshot.investments.map((investment) {
    return _InvestmentCardData(
      InvestmentSummary.of(investment, snapshot.transactions),
    );
  }).toList();

  cards.sort((a, b) {
    final aActive = a.investment.status == 'active';
    final bActive = b.investment.status == 'active';
    if (aActive != bActive) return aActive ? -1 : 1;
    return b.investment.createdAt.compareTo(a.investment.createdAt);
  });

  return cards;
}
