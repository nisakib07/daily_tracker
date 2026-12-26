import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../data/cached_money_data_source.dart';
import '../../data/money_repository.dart';
import '../../data/recurring.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'recurring_rule_form.dart';

/// Opens the list of recurring entries. Returns whether anything changed.
Future<bool> showRecurringScreen({
  required BuildContext context,
  required DashboardSnapshot snapshot,
  required MoneyDataSource dataSource,
  DateTime Function()? clock,
}) async {
  final changed = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (context) => RecurringScreen(
        snapshot: snapshot,
        dataSource: dataSource,
        clock: clock,
      ),
    ),
  );
  return changed ?? false;
}

/// The writes [source] can do for recurring entries: itself when it can,
/// else the server directly.
RecurringDataSource recurringWriterFor(MoneyDataSource source) {
  return source is RecurringDataSource
      ? source as RecurringDataSource
      : MoneyRepository(Supabase.instance.client);
}

/// Rent, bills, DPS and salary set up once: the list, with add, edit,
/// pause and delete.
class RecurringScreen extends StatefulWidget {
  const RecurringScreen({
    super.key,
    required this.snapshot,
    required this.dataSource,
    this.clock,
  });

  final DashboardSnapshot snapshot;
  final MoneyDataSource dataSource;
  final DateTime Function()? clock;

  @override
  State<RecurringScreen> createState() => _RecurringScreenState();
}

class _RecurringScreenState extends State<RecurringScreen> {
  late DashboardSnapshot _snapshot = widget.snapshot;
  StreamSubscription<DashboardSnapshot>? _updates;
  String? _busyId;
  String? _error;
  bool _changed = false;

  DateTime get _now => widget.clock?.call() ?? DateTime.now();

  RecurringDataSource get _writer => recurringWriterFor(widget.dataSource);

  @override
  void initState() {
    super.initState();
    final source = widget.dataSource;
    if (source is CachedMoneyDataSource) {
      _updates = source.snapshots.listen((snapshot) {
        if (mounted) setState(() => _snapshot = snapshot);
      });
    }
  }

  @override
  void dispose() {
    _updates?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final snapshot = await widget.dataSource.fetchDashboard();
      if (mounted) setState(() => _snapshot = snapshot);
    } catch (_) {
      // The list stays as it was; the dashboard shows the sync problem.
    }
  }

  Future<void> _openForm({RecurringRuleState? state}) async {
    final rule = state?.rule;
    final handled = rule == null
        ? false
        : _snapshot.recurringOccurrences.any((item) => item.ruleId == rule.id);
    final saved = await showRecurringRuleForm(
      context: context,
      accounts: _snapshot.activeAccountBalances,
      dataSource: _writer,
      rule: rule,
      anyHandled: handled,
      clock: widget.clock,
    );
    if (saved == null) return;
    _changed = true;
    await _reload();
  }

  Future<void> _run(String ruleId, Future<void> Function() change) async {
    setState(() {
      _busyId = ruleId;
      _error = null;
    });
    try {
      await change();
      _changed = true;
      await _reload();
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      final message = friendlyErrorMessage(error);
      setState(() => _error = 'Could not save. $message');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _setPaused(RecurringRuleState state, bool paused) {
    final rule = state.rule;
    final today = dateOnly(_now);
    final updated = paused
        ? rule.copyWith(pausedAt: _now)
        : rule.copyWith(
            clearPausedAt: true,
            activeFrom: recurringActiveFrom(
              rule: rule,
              today: today,
              resumed: true,
            ),
          );
    return _run(rule.id, () => _writer.updateRecurringRule(updated));
  }

  Future<void> _delete(RecurringRuleState state) async {
    final rule = state.rule;
    final confirmed = await showAppDestructiveConfirmation(
      context: context,
      title: 'Delete ${rule.title}?',
      message:
          'It stops repeating. Entries it already added stay in History; '
          'delete them there if you need to.',
      confirmLabel: 'Delete',
    );
    if (!confirmed || !mounted) return;
    await _run(rule.id, () => _writer.deleteRecurringRule(rule.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final horizontal = MediaQuery.sizeOf(context).width < 360 ? 12.0 : 20.0;
    final available = _snapshot.recurringAvailable;
    final today = dateOnly(_now);
    final overview = _snapshot.recurringOverview(today);
    final accountNames = {
      for (final account in _snapshot.accounts) account.id: account.name,
    };

    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Recurring')),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                key: const ValueKey('recurring-list'),
                padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 24),
                children: [
                  Text(
                    'Rent, bills, DPS or salary: set them up once. '
                    '"Remind me" ones show on the dashboard on the day, to '
                    'add or skip in one tap. "Add automatically" ones are '
                    'added for you.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!available) ...[
                    AppInlineNotice(
                      key: const ValueKey('recurring-needs-update'),
                      icon: Icons.system_update_alt,
                      message: needsMigration010,
                      color: context.palette.amber,
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton.icon(
                    key: const ValueKey('recurring-add'),
                    onPressed: available ? () => _openForm() : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Add recurring entry'),
                  ),
                  const SizedBox(height: 12),
                  if (_error != null) ...[
                    AppInlineNotice(
                      key: const ValueKey('recurring-error'),
                      icon: Icons.error_outline,
                      message: _error!,
                      color: context.palette.rose,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (overview.rules.isEmpty)
                    const AppEmptyState(
                      icon: Icons.event_repeat,
                      title: 'Nothing repeats yet',
                      message:
                          'Add rent, a bill or your salary here, or open a '
                          'saved entry and tap Repeat this.',
                      compact: true,
                    )
                  else
                    for (final state in overview.rules) ...[
                      _RecurringRuleTile(
                        key: ValueKey('recurring-rule-${state.rule.id}'),
                        state: state,
                        today: today,
                        accountNames: accountNames,
                        busy: _busyId == state.rule.id,
                        enabled: available && _busyId == null,
                        onEdit: () => _openForm(state: state),
                        onPause: () => _setPaused(state, true),
                        onResume: () => _setPaused(state, false),
                        onDelete: () => _delete(state),
                      ),
                      const SizedBox(height: 10),
                    ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color recurringTypeColor(String type, AppPalette palette) {
  return switch (type) {
    'income' => palette.emerald,
    'transfer' => palette.cyan,
    _ => palette.rose,
  };
}

IconData recurringTypeIcon(String type) {
  return switch (type) {
    'income' => Icons.south_west,
    'transfer' => Icons.swap_horiz,
    _ => Icons.north_east,
  };
}

/// "From bKash", "To Cash" or "bKash to Cash".
String recurringAccountsText(
  RecurringRule rule,
  Map<String, String> accountNames,
) {
  String name(String? id) => accountNames[id] ?? 'a deleted account';
  return switch (rule.type) {
    'income' => 'To ${name(rule.toAccountId)}',
    'transfer' => '${name(rule.fromAccountId)} to ${name(rule.toAccountId)}',
    _ => 'From ${name(rule.fromAccountId)}',
  };
}

class _RecurringRuleTile extends StatelessWidget {
  const _RecurringRuleTile({
    super.key,
    required this.state,
    required this.today,
    required this.accountNames,
    required this.busy,
    required this.enabled,
    required this.onEdit,
    required this.onPause,
    required this.onResume,
    required this.onDelete,
  });

  final RecurringRuleState state;
  final DateTime today;
  final Map<String, String> accountNames;
  final bool busy;
  final bool enabled;
  final VoidCallback onEdit;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onDelete;

  String get _status {
    final next = state.nextDate;
    return switch (state.block) {
      RecurringBlock.archivedAccount =>
        'Paused: ${state.blockingAccountName ?? 'its account'} is archived. '
            'Restore the account to resume.',
      RecurringBlock.missingAccount =>
        'Paused: an account it uses was deleted. Edit it to choose another.',
      RecurringBlock.paused => 'Paused',
      RecurringBlock.none when next == null => 'Ended',
      RecurringBlock.none when !next!.isAfter(today) =>
        'Due ${recurringDateLabel(next, today).toLowerCase()}',
      RecurringBlock.none => 'Next: ${recurringDateLabel(next!, today)}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = state.rule;
    final palette = context.palette;
    final color = recurringTypeColor(rule.type, palette);
    final dimmed = !state.runs;
    final statusColor = switch (state.block) {
      RecurringBlock.archivedAccount ||
      RecurringBlock.missingAccount => palette.amber,
      RecurringBlock.paused => theme.colorScheme.onSurfaceVariant,
      RecurringBlock.none =>
        state.ended ? theme.colorScheme.onSurfaceVariant : color,
    };
    final details = [
      describeRecurringSchedule(rule),
      recurringAccountsText(rule, accountNames),
      if (describeRecurringEnd(rule) case final end when end.isNotEmpty) end,
    ].join(' · ');

    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: enabled && state.block != RecurringBlock.archivedAccount
            ? onEdit
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Opacity(
                opacity: dimmed ? 0.5 : 1,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(recurringTypeIcon(rule.type), color: color),
                ),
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
                            rule.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatMoney(rule.amount),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: dimmed ? null : color,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      details,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _Badge(
                          icon: rule.mode == RecurringMode.auto
                              ? Icons.bolt_outlined
                              : Icons.notifications_active_outlined,
                          label: rule.mode == RecurringMode.auto
                              ? 'Adds itself'
                              : 'Reminds you',
                        ),
                        if (rule.pending)
                          const _Badge(
                            icon: Icons.cloud_upload_outlined,
                            label: 'Waiting to sync',
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _status,
                      key: ValueKey('recurring-status-${rule.id}'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                PopupMenuButton<String>(
                  key: ValueKey('recurring-menu-${rule.id}'),
                  enabled: enabled,
                  tooltip: 'More',
                  onSelected: (value) {
                    switch (value) {
                      case 'edit':
                        onEdit();
                      case 'pause':
                        onPause();
                      case 'resume':
                        onResume();
                      case 'delete':
                        onDelete();
                    }
                  },
                  itemBuilder: (context) => [
                    if (state.block != RecurringBlock.archivedAccount)
                      const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    if (rule.paused)
                      PopupMenuItem(
                        value: 'resume',
                        enabled: state.block != RecurringBlock.archivedAccount,
                        child: const Text('Resume'),
                      )
                    else if (!state.ended)
                      const PopupMenuItem(value: 'pause', child: Text('Pause')),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
