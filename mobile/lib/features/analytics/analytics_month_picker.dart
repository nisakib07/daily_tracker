part of 'analytics_sheet.dart';

/// The month Analytics reports on: previous and next arrows around the
/// month's name, which opens [_showMonthPicker]. The month is Analytics'
/// own; Activity, the Monthly snapshot and Budget keep theirs.
class _MonthBar extends StatelessWidget {
  const _MonthBar({
    required this.month,
    required this.earliest,
    required this.latest,
    required this.onChanged,
    required this.onPick,
  });

  /// The month shown.
  final DateTime month;

  /// The first month the arrows go back to: the earliest with entries.
  final DateTime earliest;

  /// The current month. Nothing after it can be picked.
  final DateTime latest;
  final ValueChanged<DateTime> onChanged;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final canGoBack = month.isAfter(earliest);
    final canGoForward = month.isBefore(latest);
    final name = formatMonth(month);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.92),
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('analytics-previous-month'),
                  tooltip: 'Previous month',
                  onPressed: canGoBack
                      ? () => onChanged(addMonths(month, -1))
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: TextButton.icon(
                      key: const ValueKey('analytics-month-button'),
                      onPressed: onPick,
                      icon: const Icon(Icons.calendar_month_outlined, size: 18),
                      label: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        semanticsLabel: 'Showing $name. Pick another month',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('analytics-next-month'),
                  tooltip: 'Next month',
                  onPressed: canGoForward
                      ? () => onChanged(addMonths(month, 1))
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lets the user pick a month from [earliest] to [latest] that has entries
/// ([hasData]). [latest], the current month, can always be picked.
Future<DateTime?> _showMonthPicker({
  required BuildContext context,
  required DateTime selected,
  required DateTime earliest,
  required DateTime latest,
  required bool Function(DateTime month) hasData,
}) {
  return showDialog<DateTime>(
    context: context,
    builder: (context) => _MonthPickerDialog(
      selected: selected,
      earliest: earliest,
      latest: latest,
      hasData: hasData,
    ),
  );
}

class _MonthPickerDialog extends StatelessWidget {
  const _MonthPickerDialog({
    required this.selected,
    required this.earliest,
    required this.latest,
    required this.hasData,
  });

  final DateTime selected;
  final DateTime earliest;
  final DateTime latest;
  final bool Function(DateTime month) hasData;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Dialog(
      key: const ValueKey('analytics-month-picker'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 2),
              child: Text(
                'Pick a month',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text('Months with entries can be picked.', style: muted),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                children: [
                  for (var year = latest.year; year >= earliest.year; year--)
                    _YearOfMonths(
                      year: year,
                      selected: selected,
                      earliest: earliest,
                      latest: latest,
                      hasData: hasData,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _YearOfMonths extends StatelessWidget {
  const _YearOfMonths({
    required this.year,
    required this.selected,
    required this.earliest,
    required this.latest,
    required this.hasData,
  });

  final int year;
  final DateTime selected;
  final DateTime earliest;
  final DateTime latest;
  final bool Function(DateTime month) hasData;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Text(
              '$year',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 260 ? 4 : 3;
              const gap = 6.0;
              final free = constraints.maxWidth - gap * (columns - 1);
              final width = (free / columns).floorToDouble();
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (var number = 1; number <= 12; number++)
                    SizedBox(
                      width: width,
                      height: 40,
                      child: _monthChoice(context, DateTime(year, number)),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _monthChoice(BuildContext context, DateTime month) {
    final name = formatMonth(month);
    final isSelected = isSameMonth(month, selected);
    final inRange = !month.isBefore(earliest) && !month.isAfter(latest);
    final enabled = inRange && (hasData(month) || isSameMonth(month, latest));
    var spoken = name;
    if (isSelected) {
      spoken = '$name, shown now';
    } else if (!enabled) {
      spoken = '$name, no entries';
    }
    final label = Text(DateFormat('MMM').format(month), semanticsLabel: spoken);
    final key = ValueKey(
      'analytics-pick-month-${DateFormat('yyyy-MM').format(month)}',
    );
    void pick() => Navigator.of(context).pop(month);
    const padding = EdgeInsets.zero;
    const size = Size.zero;

    if (isSelected) {
      return FilledButton(
        key: key,
        style: FilledButton.styleFrom(padding: padding, minimumSize: size),
        onPressed: pick,
        child: label,
      );
    }
    if (enabled) {
      return OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(padding: padding, minimumSize: size),
        onPressed: pick,
        child: label,
      );
    }
    return TextButton(
      key: key,
      style: TextButton.styleFrom(padding: padding, minimumSize: size),
      onPressed: null,
      child: label,
    );
  }
}
