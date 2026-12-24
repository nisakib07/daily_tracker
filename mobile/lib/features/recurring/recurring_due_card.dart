import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../data/recurring.dart';
import '../../shared/theme/app_theme.dart';
import 'recurring_screen.dart';

/// How many due items show before "Show more".
const _shownAtFirst = 4;

/// The dashboard's Due card: recurring entries to add or skip today or
/// overdue, a one-time summary of the ones added automatically, and a
/// question when too many automatic ones are waiting to add them unasked.
class RecurringDueCard extends StatefulWidget {
  const RecurringDueCard({
    super.key,
    required this.reminders,
    required this.today,
    required this.busyKeys,
    required this.onAdd,
    required this.onEdit,
    required this.onSkip,
    required this.onManage,
    this.added = const [],
    this.onDismissAdded,
    this.backlog = const [],
    this.onAddBacklog,
    this.onSkipBacklog,
  });

  /// Remind-mode dates due today or before, oldest first.
  final List<RecurringDue> reminders;
  final DateTime today;

  /// Items being saved right now ([RecurringDue.key]).
  final Set<String> busyKeys;
  final ValueChanged<RecurringDue> onAdd;
  final ValueChanged<RecurringDue> onEdit;
  final ValueChanged<RecurringDue> onSkip;
  final VoidCallback onManage;

  /// "Rent ৳15,000" for each entry added automatically since the app
  /// opened.
  final List<String> added;
  final VoidCallback? onDismissAdded;

  /// Automatic entries held back until the user says to add them.
  final List<RecurringDue> backlog;
  final VoidCallback? onAddBacklog;
  final VoidCallback? onSkipBacklog;

  /// Whether there's anything to show.
  static bool hasContent({
    required List<RecurringDue> reminders,
    required List<String> added,
    required List<RecurringDue> backlog,
  }) {
    return reminders.isNotEmpty || added.isNotEmpty || backlog.isNotEmpty;
  }

  @override
  State<RecurringDueCard> createState() => _RecurringDueCardState();
}

class _RecurringDueCardState extends State<RecurringDueCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reminders = widget.reminders;
    final shown = _expanded || reminders.length <= _shownAtFirst
        ? reminders
        : reminders.take(_shownAtFirst).toList();
    final hidden = reminders.length - shown.length;
    final backlogBusy = widget.backlog.any(
      (item) => widget.busyKeys.contains(item.key),
    );

    return Container(
      key: const ValueKey('recurring-due-card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.92,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.neonAmber.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.event_repeat,
                size: 20,
                color: AppTheme.neonAmber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  reminders.isEmpty ? 'Recurring' : 'Due',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('recurring-due-manage'),
                onPressed: widget.onManage,
                child: const Text('Manage'),
              ),
            ],
          ),
          if (widget.added.isNotEmpty)
            _AddedSummary(
              added: widget.added,
              onDismiss: widget.onDismissAdded,
            ),
          if (widget.backlog.isNotEmpty)
            _BacklogQuestion(
              backlog: widget.backlog,
              busy: backlogBusy,
              onAdd: widget.onAddBacklog,
              onSkip: widget.onSkipBacklog,
            ),
          for (final item in shown)
            _DueRow(
              key: ValueKey('recurring-due-${item.key}'),
              item: item,
              today: widget.today,
              busy: widget.busyKeys.contains(item.key),
              onAdd: () => widget.onAdd(item),
              onEdit: () => widget.onEdit(item),
              onSkip: () => widget.onSkip(item),
            ),
          if (hidden > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('recurring-due-more'),
                onPressed: () => setState(() => _expanded = true),
                child: Text('Show $hidden more'),
              ),
            ),
        ],
      ),
    );
  }
}

class _AddedSummary extends StatelessWidget {
  const _AddedSummary({required this.added, this.onDismiss});

  final List<String> added;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listed = added.take(3).join(', ');
    final more = added.length > 3 ? ' and ${added.length - 3} more' : '';
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              Icons.check_circle_outline,
              size: 18,
              color: AppTheme.neonEmerald,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Added: $listed$more',
              key: const ValueKey('recurring-added-summary'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              key: const ValueKey('recurring-added-dismiss'),
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
            ),
        ],
      ),
    );
  }
}

class _BacklogQuestion extends StatelessWidget {
  const _BacklogQuestion({
    required this.backlog,
    required this.busy,
    this.onAdd,
    this.onSkip,
  });

  final List<RecurringDue> backlog;
  final bool busy;
  final VoidCallback? onAdd;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var total = 0.0;
    for (final item in backlog) {
      total += item.rule.amount;
    }
    final since = formatShortDate(backlog.first.date);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6, right: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${backlog.length} automatic entries are waiting, since $since '
            '(${formatMoney(total)} in all). Add them with their own dates?',
            key: const ValueKey('recurring-backlog-question'),
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                key: const ValueKey('recurring-backlog-skip'),
                onPressed: busy ? null : onSkip,
                child: const Text('Skip all'),
              ),
              FilledButton.tonal(
                key: const ValueKey('recurring-backlog-add'),
                onPressed: busy ? null : onAdd,
                child: const Text('Add all'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DueRow extends StatelessWidget {
  const _DueRow({
    super.key,
    required this.item,
    required this.today,
    required this.busy,
    required this.onAdd,
    required this.onEdit,
    required this.onSkip,
  });

  final RecurringDue item;
  final DateTime today;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onEdit;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = item.rule;
    final color = recurringTypeColor(rule.type);
    final overdue = item.date.isBefore(today);
    final when = recurringDateLabel(item.date, today);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(recurringTypeIcon(rule.type), size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${rule.title} ${formatMoney(rule.amount)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  overdue ? 'Overdue · $when' : when,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: overdue
                        ? AppTheme.neonAmber
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else ...[
            IconButton(
              key: ValueKey('recurring-due-edit-${item.key}'),
              tooltip: 'Change, then add',
              visualDensity: VisualDensity.compact,
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
            ),
            TextButton(
              key: ValueKey('recurring-due-skip-${item.key}'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
              ),
              onPressed: onSkip,
              child: const Text('Skip'),
            ),
            const SizedBox(width: 4),
            FilledButton.tonal(
              key: ValueKey('recurring-due-add-${item.key}'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: const Size(0, 36),
              ),
              onPressed: onAdd,
              child: const Text('Add'),
            ),
          ],
        ],
      ),
    );
  }
}
