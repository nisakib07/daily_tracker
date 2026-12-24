part of 'analytics_sheet.dart';

/// What the money chart in Trends shows.
enum _TrendMetric { incomeAndSpending, saved }

/// Income, spending and savings for the months up to the picked month, and
/// one category's spending over the same months.
class _TrendsCard extends StatefulWidget {
  const _TrendsCard({
    required this.history,
    required this.month,
    required this.now,
    required this.monthCount,
    required this.onMonthCountChanged,
    required this.category,
    required this.onCategoryChanged,
  });

  final MonthlyHistory history;

  /// The month picked on Analytics: the trend's last month.
  final DateTime month;
  final DateTime now;

  /// How many months the trend covers: 6 or 12.
  final int monthCount;
  final ValueChanged<int> onMonthCountChanged;

  /// The category whose trend is shown. Null shows the picked month's
  /// biggest.
  final String? category;
  final ValueChanged<String> onCategoryChanged;

  @override
  State<_TrendsCard> createState() => _TrendsCardState();
}

class _TrendsCardState extends State<_TrendsCard> {
  var _metric = _TrendMetric.incomeAndSpending;

  /// The month whose numbers are read out, after tapping its bars. Null
  /// reads out the picked month.
  DateTime? _focused;

  @override
  void didUpdateWidget(_TrendsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameMonth(oldWidget.month, widget.month) ||
        oldWidget.monthCount != widget.monthCount ||
        !identical(oldWidget.history, widget.history)) {
      _focused = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final colors = _TrendColors.of(context);
    final months = widget.history.monthsEnding(widget.month, widget.monthCount);
    final focused = _focused ?? widget.month;
    var index = months.indexWhere((item) => isSameMonth(item.month, focused));
    if (index < 0) index = months.length - 1;
    final totals = months[index];
    final comparison = MonthComparison.of(
      widget.history,
      totals.month,
      now: widget.now,
    );
    final inProgressMonth = monthOf(widget.now);
    final showsInProgress = months.any(
      (item) => isSameMonth(item.month, inProgressMonth),
    );
    final categories = MonthlyHistory.categoriesIn(months);
    final category = _categoryFor(categories, months.last);
    if (category != null && !categories.contains(category)) {
      categories.add(category);
    }
    void focus(int bar) => setState(() => _focused = months[bar].month);
    final List<_TrendSeries> moneySeries;
    final List<(String, Color)> legend;
    if (_metric == _TrendMetric.saved) {
      moneySeries = [
        _TrendSeries(
          color: colors.income,
          negativeColor: colors.spending,
          values: [for (final item in months) item.saved],
        ),
      ];
      legend = [('Saved', colors.income), ('Shortfall', colors.spending)];
    } else {
      moneySeries = [
        _TrendSeries(
          color: colors.income,
          values: [for (final item in months) item.income],
        ),
        _TrendSeries(
          color: colors.spending,
          values: [for (final item in months) item.expense],
        ),
      ];
      legend = [('Income', colors.income), ('Spending', colors.spending)];
    }

    return Card(
      key: const ValueKey('analytics-trends-card'),
      elevation: 10,
      shadowColor: AppTheme.neonViolet.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.stacked_bar_chart,
              title: 'Trends',
              subtitle:
                  '${widget.monthCount} months to ${formatMonth(widget.month)}',
              color: AppTheme.neonViolet,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SegmentedButton<int>(
                  key: const ValueKey('analytics-trend-months'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 6, label: Text('6 months')),
                    ButtonSegment(value: 12, label: Text('12 months')),
                  ],
                  selected: {widget.monthCount},
                  onSelectionChanged: (value) {
                    widget.onMonthCountChanged(value.first);
                  },
                ),
                SegmentedButton<_TrendMetric>(
                  key: const ValueKey('analytics-trend-metric'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: _TrendMetric.incomeAndSpending,
                      label: Text('In & out'),
                    ),
                    ButtonSegment(
                      value: _TrendMetric.saved,
                      label: Text('Saved'),
                    ),
                  ],
                  selected: {_metric},
                  onSelectionChanged: (value) {
                    setState(() => _metric = value.first);
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            _TrendReadout(
              totals: totals,
              comparison: comparison,
              inProgress: isSameMonth(totals.month, inProgressMonth),
              colors: colors,
            ),
            const SizedBox(height: 10),
            _TrendLegend(items: legend),
            const SizedBox(height: 8),
            _TrendBarChart(
              key: const ValueKey('analytics-money-trend-chart'),
              barKeyPrefix: 'analytics-money-bar',
              months: [for (final item in months) item.month],
              series: moneySeries,
              selectedIndex: index,
              inProgressMonth: inProgressMonth,
              onSelect: focus,
              semanticLabelFor: (bar) {
                return _moneyTrendLabel(months[bar], inProgressMonth);
              },
            ),
            if (showsInProgress) ...[
              const SizedBox(height: 6),
              Text(
                '${DateFormat('MMMM').format(inProgressMonth)} is still in '
                'progress, so its bars are lighter.',
                style: muted,
              ),
            ],
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Text(
              'Category trend',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 6),
            if (category == null)
              const AppInlineNotice(
                icon: Icons.receipt_long_outlined,
                message: 'No spending in these months yet.',
                color: AppTheme.neonRose,
              )
            else ...[
              DropdownButton<String>(
                key: const ValueKey('analytics-trend-category'),
                value: category,
                isExpanded: true,
                items: [
                  for (final item in categories)
                    DropdownMenuItem(
                      value: item,
                      child: Text(item, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) widget.onCategoryChanged(value);
                },
              ),
              const SizedBox(height: 8),
              _CategoryReadout(
                category: category,
                totals: totals,
                comparison: comparison,
                inProgress: isSameMonth(totals.month, inProgressMonth),
              ),
              const SizedBox(height: 10),
              _TrendBarChart(
                key: const ValueKey('analytics-category-trend-chart'),
                barKeyPrefix: 'analytics-category-bar',
                months: [for (final item in months) item.month],
                series: [
                  _TrendSeries(
                    color: AppTheme.colorForLabel(category),
                    values: [
                      for (final item in months) item.spentIn(category),
                    ],
                  ),
                ],
                selectedIndex: index,
                inProgressMonth: inProgressMonth,
                onSelect: focus,
                semanticLabelFor: (bar) {
                  return _categoryTrendLabel(
                    category,
                    months[bar],
                    inProgressMonth,
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The chosen category, or the picked month's biggest, or the biggest of
  /// all the months shown.
  String? _categoryFor(List<String> categories, MonthTotals picked) {
    final chosen = widget.category;
    if (chosen != null) return chosen;
    final inPicked = MonthlyHistory.categoriesIn([picked]);
    if (inPicked.isNotEmpty) return inPicked.first;
    return categories.isEmpty ? null : categories.first;
  }
}

/// What a screen reader says for one month of the money chart.
String _moneyTrendLabel(MonthTotals totals, DateTime inProgressMonth) {
  final soFar = isSameMonth(totals.month, inProgressMonth) ? ' so far' : '';
  final saved = totals.saved >= 0
      ? 'saved ${formatMoney(totals.saved)}'
      : 'shortfall ${formatMoney(-totals.saved)}';
  return '${formatMonth(totals.month)}$soFar: '
      'income ${formatMoney(totals.income)}, '
      'spending ${formatMoney(totals.expense)}, $saved';
}

/// What a screen reader says for one month of the category chart.
String _categoryTrendLabel(
  String category,
  MonthTotals totals,
  DateTime inProgressMonth,
) {
  final soFar = isSameMonth(totals.month, inProgressMonth) ? ' so far' : '';
  final spent = formatMoney(totals.spentIn(category));
  return '$category in ${formatMonth(totals.month)}$soFar: $spent';
}

/// Income and spending colours: the app's green and red for money in and
/// out, in the neon shades on the dark theme.
class _TrendColors {
  const _TrendColors(this.income, this.spending);

  factory _TrendColors.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return dark
        ? const _TrendColors(AppTheme.neonEmerald, AppTheme.neonRose)
        : const _TrendColors(AppTheme.emerald, AppTheme.rose);
  }

  final Color income;
  final Color spending;
}

class _TrendReadout extends StatelessWidget {
  const _TrendReadout({
    required this.totals,
    required this.comparison,
    required this.inProgress,
    required this.colors,
  });

  final MonthTotals totals;
  final MonthComparison comparison;
  final bool inProgress;
  final _TrendColors colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saved = totals.saved;
    final name = formatMonth(totals.month);
    final spendingChange = comparison.spendingChange;
    final incomeChange = comparison.incomeChange;
    final changes = [
      if (incomeChange != null) 'Income $incomeChange',
      if (spendingChange != null) 'Spending $spendingChange',
    ];

    return Column(
      key: const ValueKey('analytics-trend-readout'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          inProgress ? '$name so far' : name,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _ReadoutValue(
              label: 'Income',
              value: formatMoney(totals.income),
              color: colors.income,
            ),
            _ReadoutValue(
              label: 'Spending',
              value: formatMoney(totals.expense),
              color: colors.spending,
            ),
            _ReadoutValue(
              label: saved >= 0 ? 'Saved' : 'Shortfall',
              value: formatMoney(saved.abs()),
              color: saved >= 0 ? colors.income : colors.spending,
            ),
          ],
        ),
        if (changes.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            changes.join(' · '),
            key: const ValueKey('analytics-trend-change'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _CategoryReadout extends StatelessWidget {
  const _CategoryReadout({
    required this.category,
    required this.totals,
    required this.comparison,
    required this.inProgress,
  });

  final String category;
  final MonthTotals totals;
  final MonthComparison comparison;
  final bool inProgress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = formatMonth(totals.month);
    final change = comparison.categoryChange(category);

    return Column(
      key: const ValueKey('analytics-category-readout'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$category in $name${inProgress ? ' so far' : ''}: '
          '${formatMoney(totals.spentIn(category))}',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
        if (change != null)
          Text(
            '$category $change',
            key: const ValueKey('analytics-category-change'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

class _ReadoutValue extends StatelessWidget {
  const _ReadoutValue({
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

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Swatch(color: color),
        const SizedBox(width: 6),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

class _TrendLegend extends StatelessWidget {
  const _TrendLegend({required this.items});

  final List<(String, Color)> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ExcludeSemantics(
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        children: [
          for (final (label, color) in items)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Swatch(color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}

/// One set of bars: a value per month. Negative values (a shortfall) are
/// drawn below the zero line in [negativeColor].
class _TrendSeries {
  const _TrendSeries({
    required this.color,
    required this.values,
    this.negativeColor,
  });

  final Color color;
  final Color? negativeColor;
  final List<double> values;
}

/// A bar chart of [series] over [months], drawn with a [CustomPainter].
/// Each month is also a tap target with a screen-reader label giving its
/// numbers, so the chart can be read without seeing it.
class _TrendBarChart extends StatelessWidget {
  const _TrendBarChart({
    super.key,
    required this.barKeyPrefix,
    required this.months,
    required this.series,
    required this.selectedIndex,
    required this.inProgressMonth,
    required this.onSelect,
    required this.semanticLabelFor,
  });

  /// Each month's tap target is keyed '<prefix>-yyyy-MM'.
  final String barKeyPrefix;
  final List<DateTime> months;
  final List<_TrendSeries> series;
  final int selectedIndex;
  final DateTime inProgressMonth;
  final ValueChanged<int> onSelect;
  final String Function(int index) semanticLabelFor;

  static const double _height = 132;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final axisStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final selectedStyle = axisStyle?.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w900,
    );
    var top = 0.0;
    var bottom = 0.0;
    for (final item in series) {
      for (final value in item.values) {
        top = math.max(top, value);
        bottom = math.min(bottom, value);
      }
    }
    final inProgressIndex = months.indexWhere(
      (month) => isSameMonth(month, inProgressMonth),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            formatCompactMoney(top),
            textAlign: TextAlign.right,
            style: axisStyle,
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: _height,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _TrendBarsPainter(
                    series: series,
                    top: top,
                    bottom: bottom,
                    selectedIndex: selectedIndex,
                    fadedIndex: inProgressIndex,
                    gridColor: scheme.outlineVariant,
                    axisColor: scheme.outline,
                    highlightColor: scheme.onSurface.withValues(alpha: 0.07),
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  children: [
                    for (var index = 0; index < months.length; index++)
                      Expanded(
                        child: Semantics(
                          key: ValueKey(
                            '$barKeyPrefix-'
                            '${DateFormat('yyyy-MM').format(months[index])}',
                          ),
                          container: true,
                          button: true,
                          selected: index == selectedIndex,
                          label: semanticLabelFor(index),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onSelect(index),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (bottom < 0)
          ExcludeSemantics(
            child: Text(
              formatCompactMoney(bottom),
              textAlign: TextAlign.right,
              style: axisStyle,
            ),
          ),
        const SizedBox(height: 4),
        ExcludeSemantics(
          child: Row(
            children: [
              for (var index = 0; index < months.length; index++)
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        DateFormat('MMM').format(months[index]),
                        maxLines: 1,
                        style: index == selectedIndex
                            ? selectedStyle
                            : axisStyle,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TrendBarsPainter extends CustomPainter {
  _TrendBarsPainter({
    required this.series,
    required this.top,
    required this.bottom,
    required this.selectedIndex,
    required this.fadedIndex,
    required this.gridColor,
    required this.axisColor,
    required this.highlightColor,
  });

  final List<_TrendSeries> series;

  /// The largest value (0 or more) and the smallest (0 or less).
  final double top;
  final double bottom;
  final int selectedIndex;

  /// The month still in progress, drawn lighter; -1 for none.
  final int fadedIndex;
  final Color gridColor;
  final Color axisColor;
  final Color highlightColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (series.isEmpty || size.isEmpty) return;
    final count = series.first.values.length;
    if (count == 0) return;
    final range = top - bottom;
    final scale = range <= 0 ? 0.0 : size.height / range;
    final baseline = range <= 0 ? size.height : top * scale;
    final groupWidth = size.width / count;

    if (selectedIndex >= 0 && selectedIndex < count) {
      final band = Rect.fromLTWH(
        groupWidth * selectedIndex + 1,
        0,
        groupWidth - 2,
        size.height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(band, const Radius.circular(6)),
        Paint()..color = highlightColor,
      );
    }

    // Hairlines (stroke width 0): the grid stays in the background.
    final grid = Paint()..color = gridColor;
    canvas.drawLine(const Offset(0, 0.5), Offset(size.width, 0.5), grid);
    if (bottom < 0) {
      final y = size.height - 0.5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final axis = Paint()..color = axisColor;
    canvas.drawLine(Offset(0, baseline), Offset(size.width, baseline), axis);

    const gap = 2.0;
    final bars = series.length;
    final room = groupWidth * 0.72 - gap * (bars - 1);
    final barWidth = (room / bars).clamp(2.0, 18.0).toDouble();
    final groupBars = barWidth * bars + gap * (bars - 1);
    for (var index = 0; index < count; index++) {
      var left = groupWidth * index + (groupWidth - groupBars) / 2;
      for (final item in series) {
        final value = index < item.values.length ? item.values[index] : 0.0;
        if (value.abs() > 0.005 && scale > 0) {
          final height = math.max(value.abs() * scale, 1.5);
          final radius = Radius.circular(
            math.min(4.0, math.min(barWidth / 2, height)),
          );
          var color = value < 0 ? item.negativeColor ?? item.color : item.color;
          if (index == fadedIndex) {
            color = color.withValues(alpha: color.a * 0.5);
          }
          final RRect bar;
          if (value >= 0) {
            bar = RRect.fromRectAndCorners(
              Rect.fromLTWH(left, baseline - height, barWidth, height),
              topLeft: radius,
              topRight: radius,
            );
          } else {
            bar = RRect.fromRectAndCorners(
              Rect.fromLTWH(left, baseline, barWidth, height),
              bottomLeft: radius,
              bottomRight: radius,
            );
          }
          canvas.drawRRect(bar, Paint()..color = color);
        }
        left += barWidth + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_TrendBarsPainter oldDelegate) {
    return !identical(oldDelegate.series, series) ||
        oldDelegate.top != top ||
        oldDelegate.bottom != bottom ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.fadedIndex != fadedIndex ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.axisColor != axisColor ||
        oldDelegate.highlightColor != highlightColor;
  }
}
