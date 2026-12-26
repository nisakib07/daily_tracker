import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../data/investment_summary.dart';
import '../../data/money_repository.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/theme/transaction_colors.dart';
import '../../shared/widgets/app_state_widgets.dart';

/// What the detail screen's buttons do. The dashboard passes the same
/// actions the Invest tab uses, so the forms, confirmations and messages
/// are the same in both places. Each completes once its form or dialog is
/// closed and anything it saved is saved.
class InvestmentDetailActions {
  const InvestmentDetailActions({
    required this.addFunds,
    required this.recordReturn,
    required this.updateValue,
    required this.editDetails,
    required this.setStatus,
    required this.delete,
    required this.editEntry,
    required this.deleteEntry,
  });

  final Future<void> Function(Investment investment) addFunds;
  final Future<void> Function(Investment investment) recordReturn;
  final Future<void> Function(Investment investment) updateValue;
  final Future<void> Function(Investment investment) editDetails;

  /// Reopens it ([active] true) or closes it.
  final Future<void> Function(Investment investment, bool active) setStatus;

  /// Deletes it with its entries, after asking. True when it was deleted.
  final Future<bool> Function(Investment investment) delete;
  final Future<void> Function(TransactionRecord entry) editEntry;
  final Future<void> Function(TransactionRecord entry) deleteEntry;
}

/// Opens one investment's page: its figures, current value, dates and full
/// history, with every action for it.
Future<void> showInvestmentDetailScreen({
  required BuildContext context,
  required String investmentId,
  required DashboardSnapshot snapshot,
  required InvestmentDetailActions actions,
  Stream<DashboardSnapshot>? updates,
  Future<DashboardSnapshot> Function()? latest,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => InvestmentDetailScreen(
        investmentId: investmentId,
        snapshot: snapshot,
        actions: actions,
        updates: updates,
        latest: latest,
      ),
    ),
  );
}

/// One investment in full. It follows [updates] (the cached data's
/// snapshots), and after each action asks [latest] for the data the
/// dashboard now has, so what it shows is never older than the dashboard.
class InvestmentDetailScreen extends StatefulWidget {
  const InvestmentDetailScreen({
    super.key,
    required this.investmentId,
    required this.snapshot,
    required this.actions,
    this.updates,
    this.latest,
  });

  final String investmentId;
  final DashboardSnapshot snapshot;
  final InvestmentDetailActions actions;
  final Stream<DashboardSnapshot>? updates;
  final Future<DashboardSnapshot> Function()? latest;

  @override
  State<InvestmentDetailScreen> createState() => _InvestmentDetailScreenState();
}

class _InvestmentDetailScreenState extends State<InvestmentDetailScreen> {
  late DashboardSnapshot _snapshot = widget.snapshot;
  StreamSubscription<DashboardSnapshot>? _subscription;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.updates?.listen((snapshot) {
      if (mounted) setState(() => _snapshot = snapshot);
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Investment? get _investment {
    for (final investment in _snapshot.investments) {
      if (investment.id == widget.investmentId) return investment;
    }
    return null;
  }

  /// Runs [action], one at a time, then shows the latest data. While one
  /// runs (its form or confirmation is open, or it's saving) the page's
  /// buttons are off, so the same form can't open twice. There's no
  /// progress bar: most of that time is the user reading a dialog.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      final latest = widget.latest;
      if (latest != null) {
        final next = await latest();
        if (mounted) setState(() => _snapshot = next);
      }
    } catch (_) {
      // The action said what went wrong; the page keeps what it shows.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Investment investment) async {
    if (_busy) return;
    setState(() => _busy = true);
    var deleted = false;
    try {
      deleted = await widget.actions.delete(investment);
    } catch (_) {
      // Said by the action.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || !deleted) return;
    Navigator.of(context).pop();
  }

  void _onMenu(_DetailAction action, Investment investment) {
    final actions = widget.actions;
    switch (action) {
      case _DetailAction.edit:
        _run(() => actions.editDetails(investment));
      case _DetailAction.value:
        _run(() => actions.updateValue(investment));
      case _DetailAction.close:
        _run(() => actions.setStatus(investment, false));
      case _DetailAction.reopen:
        _run(() => actions.setStatus(investment, true));
      case _DetailAction.delete:
        _delete(investment);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final investment = _investment;
    final horizontal = MediaQuery.sizeOf(context).width < 360 ? 12.0 : 20.0;
    if (investment == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Investment')),
        body: Padding(
          padding: EdgeInsets.all(horizontal),
          child: Align(
            alignment: Alignment.topCenter,
            child: AppEmptyState(
              key: const ValueKey('investment-detail-gone'),
              icon: Icons.trending_up,
              title: 'This investment is gone',
              message: 'It was deleted, on this phone or another device.',
              color: palette.cyan,
            ),
          ),
        ),
      );
    }

    final summary = InvestmentSummary.of(investment, _snapshot.transactions);
    final accountNames = {
      for (final account in _snapshot.accounts) account.id: account.name,
    };
    final actions = widget.actions;
    final active = summary.active;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          investment.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          PopupMenuButton<_DetailAction>(
            key: const ValueKey('investment-detail-menu'),
            tooltip: 'Investment actions',
            icon: const Icon(Icons.more_vert),
            enabled: !_busy,
            onSelected: (action) => _onMenu(action, investment),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: _DetailAction.edit,
                child: _MenuRow(
                  icon: Icons.edit_outlined,
                  label: 'Edit details',
                ),
              ),
              if (active)
                const PopupMenuItem(
                  value: _DetailAction.value,
                  child: _MenuRow(
                    icon: Icons.query_stats,
                    label: 'Update value',
                  ),
                ),
              PopupMenuItem(
                value: active ? _DetailAction.close : _DetailAction.reopen,
                child: _MenuRow(
                  icon: active ? Icons.lock_outline : Icons.lock_open,
                  label: active ? 'Close' : 'Reopen',
                ),
              ),
              PopupMenuItem(
                value: _DetailAction.delete,
                child: _MenuRow(
                  icon: Icons.delete_outline,
                  label: 'Delete',
                  color: palette.rose,
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              key: const ValueKey('investment-detail-list'),
              padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 28),
              children: [
                _DetailHeader(summary: summary),
                const SizedBox(height: 12),
                _DetailFigures(summary: summary),
                if (active) ...[
                  const SizedBox(height: 12),
                  _CurrentValueCard(
                    summary: summary,
                    onUpdate: _busy
                        ? null
                        : () => _run(() => actions.updateValue(investment)),
                  ),
                ],
                const SizedBox(height: 12),
                _DetailDates(summary: summary),
                const SizedBox(height: 12),
                _DetailButtons(
                  active: active,
                  onAddFunds: _busy
                      ? null
                      : () => _run(() => actions.addFunds(investment)),
                  onRecordReturn: _busy
                      ? null
                      : () => _run(() => actions.recordReturn(investment)),
                  onReopen: _busy
                      ? null
                      : () => _run(() => actions.setStatus(investment, true)),
                ),
                const SizedBox(height: 20),
                _HistoryTitle(count: summary.history.length),
                const SizedBox(height: 8),
                if (summary.history.isEmpty)
                  AppEmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'No entries yet',
                    message:
                        'Money put in, added later or paid back shows here.',
                    color: palette.cyan,
                    compact: true,
                  )
                else
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (
                          var index = 0;
                          index < summary.history.length;
                          index++
                        ) ...[
                          _HistoryEntryTile(
                            entry: summary.history[index],
                            title: summary.entryTitle(summary.history[index]),
                            accountNames: accountNames,
                            onEdit: _busy
                                ? null
                                : (entry) =>
                                      _run(() => actions.editEntry(entry)),
                            onDelete: _busy
                                ? null
                                : (entry) =>
                                      _run(() => actions.deleteEntry(entry)),
                          ),
                          if (index < summary.history.length - 1)
                            const Divider(height: 1, indent: 62),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _DetailAction { edit, value, close, reopen, delete }

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Text(label, style: color == null ? null : TextStyle(color: color)),
      ],
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader({required this.summary});

  final InvestmentSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cyan = context.palette.cyan;
    final investment = summary.investment;
    final active = summary.active;
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = active ? cyan : muted;
    final description = investment.description?.trim() ?? '';

    return Card(
      key: const ValueKey('investment-detail-header'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: cyan.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.trending_up, color: cyan),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    investment.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                active ? 'ACTIVE' : 'CLOSED',
                key: const ValueKey('investment-detail-status'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Put in, got back, and still invested (active) or the real profit or
/// loss (closed).
class _DetailFigures extends StatelessWidget {
  const _DetailFigures({required this.summary});

  final InvestmentSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = summary.active;
    final gain = (summary.profitLoss * 100).round() >= 0;
    final resultColor = gain ? palette.emerald : palette.rose;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _Figure(
                    label: 'Put in',
                    value: formatMoney(summary.totalInvested),
                    color: palette.cyan,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Figure(
                    label: 'Got back',
                    value: formatMoney(summary.totalReturned),
                    color: palette.emerald,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: active
                      ? _Figure(
                          label: 'Still invested',
                          value: formatMoney(summary.stillInvested),
                          color: palette.violet,
                        )
                      : _Figure(
                          label: 'Profit / loss',
                          value: formatSignedMoney(summary.profitLoss),
                          color: resultColor,
                        ),
                ),
              ],
            ),
            if (!active && summary.totalInvested > 0) ...[
              const SizedBox(height: 8),
              Text(
                '${formatSignedPercent(summary.roi)} ROI. Final, since it is '
                'closed.',
                key: const ValueKey('investment-detail-roi'),
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: resultColor,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ] else if (active && summary.totalInvested > 0) ...[
              const SizedBox(height: 8),
              Text(
                'Profit or loss is final once it is closed.',
                textAlign: TextAlign.end,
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

class _Figure extends StatelessWidget {
  const _Figure({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: theme.textTheme.titleSmall?.copyWith(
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

/// What it's worth and the estimate that gives, or a prompt to add a value.
class _CurrentValueCard extends StatelessWidget {
  const _CurrentValueCard({required this.summary, required this.onUpdate});

  final InvestmentSummary summary;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final muted = theme.colorScheme.onSurfaceVariant;
    final estimate = summary.estimate;

    final button = estimate == null
        ? FilledButton.icon(
            key: const ValueKey('investment-detail-update-value'),
            onPressed: onUpdate,
            icon: const Icon(Icons.add),
            label: const Text('Add current value'),
          )
        : OutlinedButton.icon(
            key: const ValueKey('investment-detail-update-value'),
            onPressed: onUpdate,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Update value'),
          );

    final children = <Widget>[
      Row(
        children: [
          Icon(Icons.query_stats, color: palette.cyan, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              estimate == null ? 'CURRENT VALUE' : 'CURRENT VALUE · ESTIMATE',
              style: theme.textTheme.labelSmall?.copyWith(
                color: muted,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
    ];

    if (estimate == null) {
      children.addAll([
        Text(
          "Not set. Add what it's worth today (a DPS or share balance) to "
          'see an estimated profit or loss.',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: button),
      ]);
    } else {
      final color = estimate.gain ? palette.emerald : palette.rose;
      final day = formatLongDate(estimate.asOf);
      final later = estimate.laterEntries;
      children.addAll([
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            formatMoney(estimate.value),
            key: const ValueKey('investment-detail-value'),
            style: theme.textTheme.headlineSmall?.copyWith(
              color: palette.cyan,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        Text(
          'as of $day',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 10),
        Text(
          'Estimated ${estimate.gain ? 'profit' : 'loss'}',
          style: theme.textTheme.labelMedium?.copyWith(color: muted),
        ),
        Text(
          formatEstimate(estimate),
          key: const ValueKey('investment-detail-estimate'),
          style: theme.textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Compared with ${formatMoney(estimate.netPutIn)} put in by $day '
          "(minus returns). An estimate only: it doesn't change any account "
          'balance.',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        if (later > 0) ...[
          const SizedBox(height: 10),
          AppInlineNotice(
            key: const ValueKey('investment-detail-later-entries'),
            icon: Icons.update,
            message: later == 1
                ? "1 entry after $day isn't counted. Update the value to "
                      'include it.'
                : "$later entries after $day aren't counted. Update the "
                      'value to include them.',
            color: palette.amber,
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: button),
      ]);
    }

    return Card(
      key: const ValueKey('investment-detail-value-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

class _DetailDates extends StatelessWidget {
  const _DetailDates({required this.summary});

  final InvestmentSummary summary;

  @override
  Widget build(BuildContext context) {
    final firstFunded = summary.firstFunded;
    final lastReturn = summary.lastReturn;
    final rows = <(String, String)>[
      (
        'First funded',
        firstFunded == null ? 'No money in yet' : formatLongDate(firstFunded),
      ),
      if (summary.active && lastReturn != null)
        ('Last return', formatLongDate(lastReturn)),
      if (!summary.active)
        (
          'Closed',
          lastReturn == null
              ? 'No return recorded'
              : 'With the return of ${formatLongDate(lastReturn)}',
        ),
    ];
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('investment-detail-dates'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      flex: 2,
                      child: Text(
                        value,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DetailButtons extends StatelessWidget {
  const _DetailButtons({
    required this.active,
    required this.onAddFunds,
    required this.onRecordReturn,
    required this.onReopen,
  });

  final bool active;
  final VoidCallback? onAddFunds;
  final VoidCallback? onRecordReturn;
  final VoidCallback? onReopen;

  @override
  Widget build(BuildContext context) {
    if (!active) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const ValueKey('investment-detail-reopen'),
          onPressed: onReopen,
          icon: const Icon(Icons.lock_open),
          label: const Text('Reopen to add money or returns'),
        ),
      );
    }
    final addFunds = OutlinedButton.icon(
      key: const ValueKey('investment-detail-add-funds'),
      onPressed: onAddFunds,
      icon: const Icon(Icons.add),
      label: const Text('Add funds'),
    );
    final recordReturn = FilledButton.icon(
      key: const ValueKey('investment-detail-record-return'),
      onPressed: onRecordReturn,
      icon: const Icon(Icons.call_received),
      label: const Text('Record return'),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Side by side, the labels don't fit a small phone.
        if (constraints.maxWidth < 360) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [addFunds, const SizedBox(height: 8), recordReturn],
          );
        }
        return Row(
          children: [
            Expanded(child: addFunds),
            const SizedBox(width: 10),
            Expanded(child: recordReturn),
          ],
        );
      },
    );
  }
}

class _HistoryTitle extends StatelessWidget {
  const _HistoryTitle({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            'History',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        Text(
          count == 1 ? '1 entry' : '$count entries',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// One invest, add-funds or return entry. Tap to edit it; the bin deletes
/// it (through the same confirmation as Activity). One that hasn't synced
/// yet can't be changed until it has.
class _HistoryEntryTile extends StatelessWidget {
  const _HistoryEntryTile({
    required this.entry,
    required this.title,
    required this.accountNames,
    required this.onEdit,
    required this.onDelete,
  });

  final TransactionRecord entry;
  final String title;
  final Map<String, String> accountNames;
  final ValueChanged<TransactionRecord>? onEdit;
  final ValueChanged<TransactionRecord>? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final muted = theme.colorScheme.onSurfaceVariant;
    final color = transactionColor(entry, palette);
    final amount = transactionAmountText(entry);
    final isReturn = entry.type == 'invest_return';
    final accountId = isReturn ? entry.toAccountId : entry.fromAccountId;
    final account = accountNames[accountId] ?? 'an account';
    final where = isReturn ? 'to $account' : 'from $account';
    final date = formatLongDate(entry.displayDate);
    final note = entry.note?.trim() ?? '';
    final canChange = entry.existsOnServer;
    final edit = canChange ? onEdit : null;
    final delete = canChange ? onDelete : null;

    return Semantics(
      button: edit != null,
      label:
          '$title, $amount, $date, $where${note.isEmpty ? '' : ', $note'}'
          '${entry.pending ? ', waiting to sync' : ''}',
      hint: edit != null ? 'Open to edit.' : null,
      child: InkWell(
        key: ValueKey('investment-entry-${entry.id}'),
        onTap: edit == null ? null : () => edit(entry),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  isReturn ? Icons.call_received : Icons.trending_up,
                  color: color,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          amount,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: color,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '$date · $where',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                    if (note.isNotEmpty)
                      Text(
                        note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    if (entry.pending)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'Waiting to sync',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: palette.amber,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (delete != null)
                IconButton(
                  key: ValueKey('investment-entry-delete-${entry.id}'),
                  tooltip: 'Delete entry',
                  onPressed: () => delete(entry),
                  icon: const Icon(Icons.delete_outline),
                  color: palette.rose,
                )
              else
                const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );
  }
}
