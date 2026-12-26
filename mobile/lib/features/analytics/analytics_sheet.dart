import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../data/budget_advisor.dart';
import '../../data/budget_status.dart';
import '../../data/financial_health.dart';
import '../../data/money_repository.dart';
import '../../data/monthly_totals.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/aurora_background.dart';

part 'analytics_month_picker.dart';
part 'analytics_trends.dart';

Future<void> showAnalyticsSheet({
  required BuildContext context,
  required DashboardSnapshot snapshot,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => AnalyticsSheet(snapshot: snapshot),
    ),
  );
}

/// Analytics for any month (review 9.3): the month picked at the top,
/// trends for the months up to it, and how things stand now.
class AnalyticsSheet extends StatefulWidget {
  const AnalyticsSheet({
    super.key,
    required this.snapshot,
    this.now,
    this.initialMonth,
  });

  final DashboardSnapshot snapshot;

  /// The moment the report is for. Defaults to the current time; tests pin
  /// it to a given day of the month.
  final DateTime? now;

  /// The month to open on. Defaults to the current month.
  final DateTime? initialMonth;

  @override
  State<AnalyticsSheet> createState() => _AnalyticsSheetState();
}

class _AnalyticsSheetState extends State<AnalyticsSheet> {
  late DateTime _now;
  late MonthlyHistory _history;
  late _OverallAnalytics _overall;

  /// Each month's report, worked out the first time it's shown and kept
  /// until the data changes, so build() never goes through the history.
  final _reports = <DateTime, _AnalyticsData>{};

  /// The month Analytics shows. It's Analytics' own: Activity, the Monthly
  /// snapshot and Budget keep their own months (review 5.7).
  late DateTime _month;
  var _trendMonths = 6;
  String? _trendCategory;

  DateTime get _currentMonth => monthOf(_now);

  /// The earliest month the picker offers: the first with entries.
  DateTime get _earliestMonth {
    final first = _history.firstMonth;
    if (first == null || first.isAfter(_currentMonth)) return _currentMonth;
    return first;
  }

  @override
  void initState() {
    super.initState();
    _prepare();
    _month = _clampMonth(widget.initialMonth ?? _now);
  }

  @override
  void didUpdateWidget(AnalyticsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.snapshot, widget.snapshot) ||
        oldWidget.now != widget.now) {
      _prepare();
      _month = _clampMonth(_month);
    }
  }

  /// Works out what depends only on the data, once per data change.
  void _prepare() {
    _now = widget.now ?? DateTime.now();
    _history = MonthlyHistory.fromTransactions(widget.snapshot.transactions);
    _overall = _OverallAnalytics.fromSnapshot(widget.snapshot, now: _now);
    _reports.clear();
  }

  DateTime _clampMonth(DateTime month) {
    final first = monthOf(month);
    if (first.isAfter(_currentMonth)) return _currentMonth;
    if (first.isBefore(_earliestMonth)) return _earliestMonth;
    return first;
  }

  void _showMonth(DateTime month) {
    setState(() => _month = _clampMonth(month));
  }

  Future<void> _pickMonth() async {
    final picked = await _showMonthPicker(
      context: context,
      selected: _month,
      earliest: _earliestMonth,
      latest: _currentMonth,
      hasData: _history.hasData,
    );
    if (!mounted || picked == null) return;
    _showMonth(picked);
  }

  _AnalyticsData _reportFor(DateTime month) {
    final cached = _reports[month];
    if (cached != null) return cached;
    final report = _AnalyticsData.forMonth(
      history: _history,
      budgets: widget.snapshot.budgets,
      month: month,
      now: _now,
      investmentInsight: _overall.investmentInsight,
    );
    _reports[month] = report;
    return report;
  }

  @override
  Widget build(BuildContext context) {
    final report = _reportFor(_month);
    var showHint = false;
    if (isSameMonth(_month, _currentMonth)) {
      showHint = shouldSuggestPreviousMonth(_history, _now);
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        title: const Text('Analytics'),
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: AuroraBackground()),
          SafeArea(
            child: Column(
              children: [
                _MonthBar(
                  month: _month,
                  earliest: _earliestMonth,
                  latest: _currentMonth,
                  onChanged: _showMonth,
                  onPick: _pickMonth,
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final narrow = constraints.maxWidth < 360;
                      final horizontal = narrow ? 12.0 : 18.0;
                      return Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          key: const ValueKey('analytics-workspace'),
                          constraints: const BoxConstraints(maxWidth: 960),
                          child: ListView(
                            key: const ValueKey('analytics-scroll-view'),
                            padding: EdgeInsets.fromLTRB(
                              horizontal,
                              14,
                              horizontal,
                              24,
                            ),
                            children: [
                              const _AnalyticsHeader(),
                              if (showHint) ...[
                                const SizedBox(height: 12),
                                _earlyMonthHint(),
                              ],
                              const SizedBox(height: 18),
                              _AnalyticsReportLayout(
                                report: report,
                                overall: _overall,
                                trends: _TrendsCard(
                                  history: _history,
                                  month: _month,
                                  now: _now,
                                  monthCount: _trendMonths,
                                  onMonthCountChanged: (count) {
                                    setState(() => _trendMonths = count);
                                  },
                                  category: _trendCategory,
                                  onCategoryChanged: (category) {
                                    setState(() => _trendCategory = category);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// In the first days of a month there's almost nothing to report yet,
  /// so last month is offered one tap away.
  Widget _earlyMonthHint() {
    final previous = addMonths(_currentMonth, -1);
    final entries = _history.totalsFor(_currentMonth).entries;
    final soFar = entries == 0
        ? 'nothing entered yet'
        : '$entries ${entries == 1 ? 'entry' : 'entries'} so far';
    final month = DateFormat('MMMM').format(_currentMonth);
    return AppInlineNotice(
      key: const ValueKey('analytics-early-month-hint'),
      icon: Icons.event_note_outlined,
      message: '$month has just started ($soFar).',
      color: context.palette.cyan,
      actionLabel: 'See ${DateFormat('MMMM').format(previous)}',
      onAction: () => _showMonth(previous),
    );
  }
}

class _AnalyticsReportLayout extends StatelessWidget {
  const _AnalyticsReportLayout({
    required this.report,
    required this.overall,
    required this.trends,
  });

  final _AnalyticsData report;
  final _OverallAnalytics overall;
  final Widget trends;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final gap = wide ? 14.0 : 12.0;
        final flow = _MonthlyFlowCard(report: report);
        final budget = _BudgetVsActualCard(report: report);
        final insights = _InsightsCard(
          month: report.month,
          insights: report.insights,
        );
        final categories = _CategorySpendingCard(report: report);
        final heatmap = _SpendingHeatmapCard(report: report);
        const nowLabel = _SectionLabel(
          key: ValueKey('analytics-section-now'),
          title: 'Your money now',
          subtitle:
              'These don\'t change with the month picked above: '
              'they use today\'s balance and the latest months.',
        );
        final health = _HealthScoreCard(
          health: overall.health,
          pickedMonth: report.month,
        );
        final forecast = _CashFlowForecastCard(
          forecast: overall.cashFlowForecast,
        );
        final spendCuts = _SpendCutSuggestionsCard(
          suggestions: overall.spendCutSuggestions,
        );

        if (!wide) {
          return Column(
            children: [
              flow,
              SizedBox(height: gap),
              trends,
              SizedBox(height: gap),
              insights,
              SizedBox(height: gap),
              categories,
              SizedBox(height: gap),
              budget,
              SizedBox(height: gap),
              heatmap,
              const SizedBox(height: 22),
              nowLabel,
              const SizedBox(height: 10),
              health,
              SizedBox(height: gap),
              forecast,
              SizedBox(height: gap),
              spendCuts,
            ],
          );
        }

        return Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: flow),
                SizedBox(width: gap),
                Expanded(child: budget),
              ],
            ),
            SizedBox(height: gap),
            trends,
            SizedBox(height: gap),
            insights,
            SizedBox(height: gap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: categories),
                SizedBox(width: gap),
                Expanded(child: heatmap),
              ],
            ),
            const SizedBox(height: 26),
            nowLabel,
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: health),
                SizedBox(width: gap),
                Expanded(child: forecast),
              ],
            ),
            SizedBox(height: gap),
            spendCuts,
          ],
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _AnalyticsHeader extends StatelessWidget {
  const _AnalyticsHeader();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [palette.cyan, palette.violet],
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: palette.cyan.withValues(alpha: 0.4),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Icon(Icons.analytics_outlined, color: palette.onAccent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Financial overview',
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
              ),
              Text(
                'Any month, trends, health and cash flow',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The health score is always for the last full month, whatever month is
/// picked: its cushion part uses today's balance and debts, which an older
/// month's spending can't be scored against.
class _HealthScoreCard extends StatelessWidget {
  const _HealthScoreCard({required this.health, required this.pickedMonth});

  final FinancialHealth health;

  /// The month picked on Analytics, to say when the score is for another.
  final DateTime pickedMonth;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = _scoreColor(health.overall, palette);

    return Card(
      key: const ValueKey('analytics-health-card'),
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox.square(
                  dimension: 92,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: health.overall / 100,
                        strokeWidth: 9,
                        backgroundColor: color.withValues(alpha: 0.14),
                        valueColor: AlwaysStoppedAnimation(color),
                      ),
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${health.overall}',
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(
                                    color: color,
                                    fontWeight: FontWeight.w900,
                                  ),
                            ),
                            Text(
                              'Grade ${health.grade}',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Financial Health',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                      Text(
                        'For ${formatMonth(health.month)}',
                        key: const ValueKey('analytics-health-month'),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.cyan,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (!isSameMonth(health.month, pickedMonth))
                        Text(
                          'Always the last full month',
                          key: const ValueKey('analytics-health-note'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        health.message,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _ScoreBar(
              label: 'Savings Rate',
              icon: Icons.savings_outlined,
              color: palette.emerald,
              metric: health.savingsRate,
            ),
            const SizedBox(height: 10),
            _ScoreBar(
              label: 'Budget Adherence',
              icon: Icons.track_changes,
              color: palette.cyan,
              metric: health.budgetAdherence,
            ),
            const SizedBox(height: 10),
            _ScoreBar(
              label: 'Spending Consistency',
              icon: Icons.timeline,
              color: palette.rose,
              metric: health.spendingConsistency,
            ),
            const SizedBox(height: 10),
            _ScoreBar(
              label: 'Income Stability',
              icon: Icons.trending_up,
              color: palette.amber,
              metric: health.incomeStability,
            ),
            const SizedBox(height: 10),
            _ScoreBar(
              label: 'Financial Cushion',
              icon: Icons.shield_outlined,
              color: palette.cyan,
              metric: health.financialCushion,
            ),
          ],
        ),
      ),
    );
  }
}

class _ScoreBar extends StatelessWidget {
  const _ScoreBar({
    required this.label,
    required this.icon,
    required this.color,
    required this.metric,
  });

  final String label;
  final IconData icon;
  final Color color;
  final HealthMetricScore metric;

  @override
  Widget build(BuildContext context) {
    final insufficient = !metric.measured;
    final progress = insufficient || metric.maxScore == 0
        ? 0.0
        : metric.score / metric.maxScore;
    final iconColor = insufficient
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : color;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: iconColor),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              insufficient
                  ? metric.status
                  : '${metric.status} ${metric.score}/${metric.maxScore}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (insufficient)
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: DottedProgressPlaceholder(color: iconColor),
          )
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              minHeight: 7,
              value: progress.clamp(0, 1).toDouble(),
              backgroundColor: color.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
      ],
    );
  }
}

/// A muted, empty-looking bar for metrics that don't have enough data yet -
/// distinct from a real 0-score bar, which would otherwise look identical.
class DottedProgressPlaceholder extends StatelessWidget {
  const DottedProgressPlaceholder({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 7,
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }
}

class _MonthlyFlowCard extends StatelessWidget {
  const _MonthlyFlowCard({required this.report});

  final _AnalyticsData report;

  @override
  Widget build(BuildContext context) {
    final totals = report.totals;
    final saved = totals.saved;
    final savingRate = totals.income > 0 ? (saved / totals.income) * 100 : 0.0;
    final palette = context.palette;
    final savedColor = saved >= 0 ? palette.emerald : palette.rose;
    final incomeChange = report.comparison.incomeChange;
    final spendingChange = report.comparison.spendingChange;
    final changes = [
      if (incomeChange != null) 'Income $incomeChange',
      if (spendingChange != null) 'Spending $spendingChange',
    ];

    return Card(
      key: const ValueKey('analytics-flow-card'),
      elevation: 10,
      shadowColor: palette.cyan.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.waterfall_chart,
              title: 'Monthly Flow',
              subtitle: report.monthLabel,
              color: palette.cyan,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    label: 'Income',
                    value: formatMoney(totals.income),
                    color: palette.emerald,
                    icon: Icons.south_west,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MetricTile(
                    label: 'Expense',
                    value: formatMoney(totals.expense),
                    color: palette.rose,
                    icon: Icons.north_east,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _MetricTile(
                    label: saved >= 0 ? 'Saved' : 'Shortfall',
                    value: formatMoney(saved.abs()),
                    color: savedColor,
                    icon: saved >= 0
                        ? Icons.savings_outlined
                        : Icons.warning_amber_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MetricTile(
                    label: 'Savings Rate',
                    value: '${savingRate.toStringAsFixed(0)}%',
                    color: savedColor,
                    icon: Icons.percent,
                  ),
                ),
              ],
            ),
            if (changes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                changes.join(' · '),
                key: const ValueKey('analytics-flow-change'),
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

/// Budgets against what was spent in each budgeted category, for the
/// picked month.
class _BudgetVsActualCard extends StatelessWidget {
  const _BudgetVsActualCard({required this.report});

  final _AnalyticsData report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final budget = report.budget;
    final lines = budget.lines;
    final shown = lines.take(5).toList();
    final used = budget.planned > 0 ? budget.spent / budget.planned : 0.0;
    final palette = context.palette;

    return Card(
      key: const ValueKey('analytics-budget-card'),
      elevation: 10,
      shadowColor: palette.cyan.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.track_changes,
              title: 'Budget vs Actual',
              subtitle: report.monthLabel,
              color: palette.cyan,
            ),
            const SizedBox(height: 12),
            if (lines.isEmpty)
              AppInlineNotice(
                icon: Icons.track_changes,
                message: 'No budgets set for ${formatMonth(report.month)}.',
                color: palette.cyan,
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${formatMoney(budget.spent)} of '
                      '${formatMoney(budget.planned)}',
                      key: const ValueKey('analytics-budget-total'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  Text('${(used * 100).round()}%', style: muted),
                ],
              ),
              const SizedBox(height: 6),
              _BudgetBar(progress: used, color: palette.cyan),
              const SizedBox(height: 14),
              for (final line in shown)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _BudgetLineRow(line: line),
                ),
              if (lines.length > shown.length)
                Text(
                  '${lines.length - shown.length} more on the Budget tab',
                  style: muted,
                ),
              if (budget.outside > 0.005)
                Text(
                  'Outside budgets: ${formatMoney(budget.outside)}',
                  key: const ValueKey('analytics-budget-outside'),
                  style: muted,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BudgetLineRow extends StatelessWidget {
  const _BudgetLineRow({required this.line});

  final _BudgetLine line;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final color = palette.colorForLabel(line.category);
    final over = line.spent - line.planned;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            Expanded(
              child: Text(
                line.category,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Text(
              '${formatMoney(line.spent)} / ${formatMoney(line.planned)}',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _BudgetBar(
          progress: line.planned > 0 ? line.spent / line.planned : 0,
          color: over > 0.005 ? palette.rose : color,
        ),
        if (over > 0.005) ...[
          const SizedBox(height: 4),
          Text(
            '${formatMoney(over)} over',
            style: theme.textTheme.labelSmall?.copyWith(
              color: palette.rose,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ],
    );
  }
}

class _BudgetBar extends StatelessWidget {
  const _BudgetBar({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: LinearProgressIndicator(
        minHeight: 8,
        value: progress.clamp(0, 1).toDouble(),
        backgroundColor: color.withValues(alpha: 0.12),
        valueColor: AlwaysStoppedAnimation(color),
      ),
    );
  }
}

class _CashFlowForecastCard extends StatelessWidget {
  const _CashFlowForecastCard({required this.forecast});

  final _CashFlowForecast forecast;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = _forecastColor(forecast.status, palette);

    return Card(
      key: const ValueKey('analytics-forecast-card'),
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: _forecastIcon(forecast.status),
              title: 'Cash Flow Forecast',
              subtitle: forecast.status == _ForecastStatus.insufficientData
                  ? 'Not enough history yet'
                  : 'Based on the last ${forecast.daysOfHistory} days',
              color: color,
            ),
            const SizedBox(height: 12),
            Text(
              forecast.message,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (forecast.status != _ForecastStatus.insufficientData) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MetricTile(
                      label: 'Current balance',
                      value: formatMoney(forecast.currentBalance),
                      color: palette.cyan,
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MetricTile(
                      label: 'Daily net change',
                      value:
                          '${forecast.avgDailyNetChange >= 0 ? '+' : '-'}'
                          '${formatMoney(forecast.avgDailyNetChange.abs())}',
                      color: forecast.avgDailyNetChange >= 0
                          ? palette.emerald
                          : palette.rose,
                      icon: forecast.avgDailyNetChange >= 0
                          ? Icons.trending_up
                          : Icons.trending_down,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Color _forecastColor(_ForecastStatus status, AppPalette palette) {
  switch (status) {
    case _ForecastStatus.growing:
    case _ForecastStatus.stable:
      return palette.emerald;
    case _ForecastStatus.declining:
      return palette.amber;
    case _ForecastStatus.critical:
      return palette.rose;
    case _ForecastStatus.insufficientData:
      return palette.cyan;
  }
}

IconData _forecastIcon(_ForecastStatus status) {
  switch (status) {
    case _ForecastStatus.growing:
      return Icons.trending_up;
    case _ForecastStatus.stable:
      return Icons.trending_flat;
    case _ForecastStatus.declining:
      return Icons.query_stats;
    case _ForecastStatus.critical:
      return Icons.warning_amber_rounded;
    case _ForecastStatus.insufficientData:
      return Icons.hourglass_empty;
  }
}

class _InsightsCard extends StatelessWidget {
  const _InsightsCard({required this.month, required this.insights});

  final DateTime month;
  final List<_Insight> insights;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Card(
      key: const ValueKey('analytics-insights-card'),
      elevation: 10,
      shadowColor: palette.amber.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.auto_awesome,
              title: 'Smart Insights',
              subtitle: 'For ${formatMonth(month)}',
              color: palette.amber,
            ),
            const SizedBox(height: 12),
            if (insights.isEmpty)
              const _EmptyInsight()
            else
              ...insights.map(
                (insight) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _InsightTile(insight: insight),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InsightTile extends StatelessWidget {
  const _InsightTile({required this.insight});

  final _Insight insight;

  @override
  Widget build(BuildContext context) {
    final color = insight.color(context.palette);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.14)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(insight.icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  insight.title,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 2),
                Text(
                  insight.description,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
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

class _EmptyInsight extends StatelessWidget {
  const _EmptyInsight();

  @override
  Widget build(BuildContext context) {
    return AppInlineNotice(
      icon: Icons.auto_awesome_outlined,
      message: 'Add more transactions to unlock automatic insights.',
      color: context.palette.amber,
    );
  }
}

class _SpendCutSuggestionsCard extends StatelessWidget {
  const _SpendCutSuggestionsCard({required this.suggestions});

  final List<SpendCutSuggestion> suggestions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Card(
      key: const ValueKey('analytics-spend-cuts-card'),
      elevation: 10,
      shadowColor: palette.emerald.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.savings_outlined,
              title: 'Where You Could Save',
              subtitle: 'Based on this month and last',
              color: palette.emerald,
            ),
            const SizedBox(height: 12),
            if (suggestions.isEmpty)
              AppInlineNotice(
                icon: Icons.thumb_up_outlined,
                message:
                    'No obvious cuts to suggest — your spending looks steady.',
                color: palette.emerald,
              )
            else
              ...suggestions.map(
                (suggestion) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _SpendCutTile(
                    category: suggestion.category,
                    message: suggestion.message,
                    estimatedMonthlySaving: suggestion.estimatedMonthlySaving,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SpendCutTile extends StatelessWidget {
  const _SpendCutTile({
    required this.category,
    required this.message,
    required this.estimatedMonthlySaving,
  });

  final String category;
  final String message;
  final double estimatedMonthlySaving;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.emerald.withValues(alpha: 0.08),
        border: Border.all(color: palette.emerald.withValues(alpha: 0.14)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.trending_down, color: palette.emerald, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$category · save ~${formatMoney(estimatedMonthlySaving)}/mo',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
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

class _CategorySpendingCard extends StatelessWidget {
  const _CategorySpendingCard({required this.report});

  final _AnalyticsData report;

  @override
  Widget build(BuildContext context) {
    final rows = report.categoryRows;
    final maxAmount = rows.isEmpty
        ? 0.0
        : rows.first.amount == 0
        ? 1.0
        : rows.first.amount;
    final monthName = formatMonth(report.month);
    final palette = context.palette;

    return Card(
      key: const ValueKey('analytics-category-card'),
      elevation: 10,
      shadowColor: palette.rose.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.pie_chart_outline,
              title: 'Category Spending',
              subtitle: report.inProgress
                  ? 'Top expense categories this month'
                  : 'Top expense categories in $monthName',
              color: palette.rose,
            ),
            const SizedBox(height: 12),
            if (rows.isEmpty)
              AppInlineNotice(
                icon: Icons.receipt_long_outlined,
                message: report.inProgress
                    ? 'No expenses this month.'
                    : 'No expenses in $monthName.',
                color: palette.rose,
              )
            else
              for (final row in rows.take(6))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _CategoryBar(
                    row: row,
                    maxAmount: maxAmount,
                    change: report.comparison.categoryChange(row.category),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _CategoryBar extends StatelessWidget {
  const _CategoryBar({
    required this.row,
    required this.maxAmount,
    required this.change,
  });

  final _CategorySpend row;
  final double maxAmount;

  /// "+18% vs Nov": the change from the month before, if there's one.
  final String? change;

  @override
  Widget build(BuildContext context) {
    final progress = maxAmount <= 0 ? 0.0 : row.amount / maxAmount;
    final color = context.palette.colorForLabel(row.category);

    return Column(
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            Expanded(
              child: Text(
                row.category,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            Text(
              formatMoney(row.amount),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            minHeight: 8,
            value: progress.clamp(0, 1).toDouble(),
            backgroundColor: color.withValues(alpha: 0.1),
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
        if (change != null) ...[
          const SizedBox(height: 3),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              change!,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SpendingHeatmapCard extends StatelessWidget {
  const _SpendingHeatmapCard({required this.report});

  final _AnalyticsData report;

  @override
  Widget build(BuildContext context) {
    final analytics = report;
    final month = report.month;
    final firstDay = DateTime(month.year, month.month);
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final offset = firstDay.weekday % 7;
    final maxSpend = analytics.dailySpending.values.fold<double>(
      0,
      (max, value) => value > max ? value : max,
    );
    final palette = context.palette;

    return Card(
      key: const ValueKey('analytics-heatmap-card'),
      elevation: 10,
      shadowColor: palette.amber.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardTitle(
              icon: Icons.grid_view_rounded,
              title: 'Spending Heatmap',
              subtitle: formatMonth(month),
              color: palette.amber,
            ),
            const SizedBox(height: 12),
            Row(
              children: const [
                _DayLabel('S'),
                _DayLabel('M'),
                _DayLabel('T'),
                _DayLabel('W'),
                _DayLabel('T'),
                _DayLabel('F'),
                _DayLabel('S'),
              ],
            ),
            const SizedBox(height: 4),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: offset + days,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                crossAxisSpacing: 5,
                mainAxisSpacing: 5,
              ),
              itemBuilder: (context, index) {
                if (index < offset) return const SizedBox.shrink();
                final day = index - offset + 1;
                final date = DateTime(month.year, month.month, day);
                final dateKey = _dateKey(date);
                final amount = analytics.dailySpending[dateKey] ?? 0;
                return _HeatCell(
                  key: ValueKey('heatmap-cell-$dateKey'),
                  day: day,
                  amount: amount,
                  maxAmount: maxSpend,
                  isToday: _isSameDay(date, analytics.now),
                  onTap: () => _showDayDetailSheet(
                    context: context,
                    date: date,
                    transactions:
                        analytics.dailyTransactions[dateKey] ?? const [],
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Daily average',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  '${formatMoney(analytics.dailyAverage)}/day',
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w900),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showDayDetailSheet({
  required BuildContext context,
  required DateTime date,
  required List<TransactionRecord> transactions,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) =>
        _DayDetailSheet(date: date, transactions: transactions),
  );
}

class _DayDetailSheet extends StatelessWidget {
  const _DayDetailSheet({required this.date, required this.transactions});

  final DateTime date;
  final List<TransactionRecord> transactions;

  @override
  Widget build(BuildContext context) {
    final total = transactions.fold<double>(
      0,
      (sum, transaction) => sum + transaction.amount,
    );
    final palette = context.palette;

    return SafeArea(
      child: Container(
        key: const ValueKey('day-detail-sheet'),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: palette.borderStrong),
          boxShadow: [
            BoxShadow(
              color: palette.rose.withValues(alpha: 0.12),
              blurRadius: 36,
              offset: const Offset(0, -10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          DateFormat('EEEE, MMM d').format(date),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          transactions.isEmpty
                              ? 'No spending recorded'
                              : '${transactions.length} expense${transactions.length == 1 ? '' : 's'}',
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
                  Text(
                    formatMoney(total),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: palette.rose,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: transactions.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(18),
                      child: AppEmptyState(
                        icon: Icons.event_available_outlined,
                        title: 'Nothing spent this day',
                        message:
                            'Expenses recorded on this date will show up here.',
                        color: palette.emerald,
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 18),
                      itemCount: transactions.length,
                      separatorBuilder: (context, index) =>
                          const Divider(height: 1),
                      itemBuilder: (context, index) =>
                          _DayDetailTile(transaction: transactions[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayDetailTile extends StatelessWidget {
  const _DayDetailTile({required this.transaction});

  final TransactionRecord transaction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: palette.rose.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.north_east, color: palette.rose, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  transaction.category ?? 'Expense',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                if ((transaction.note ?? '').isNotEmpty)
                  Text(
                    transaction.note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            formatMoney(transaction.amount),
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: palette.rose,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _DayLabel extends StatelessWidget {
  const _DayLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _HeatCell extends StatelessWidget {
  const _HeatCell({
    super.key,
    required this.day,
    required this.amount,
    required this.maxAmount,
    required this.isToday,
    required this.onTap,
  });

  final int day;
  final double amount;
  final double maxAmount;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = _heatColor(amount, maxAmount, palette);
    return Tooltip(
      message: '$day: ${formatMoney(amount)}',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(6),
              border: isToday
                  ? Border.all(color: palette.emerald, width: 2)
                  : null,
            ),
            child: Text(
              '$day',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: amount > 0
                    ? Theme.of(context).colorScheme.onSurface
                    : Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: isToday ? FontWeight.w900 : FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: color, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              Text(
                subtitle,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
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
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 17),
          const SizedBox(width: 8),
          Expanded(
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
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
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

/// The report for one month: everything on Analytics that follows the
/// picked month.
class _AnalyticsData {
  const _AnalyticsData({
    required this.month,
    required this.now,
    required this.inProgress,
    required this.totals,
    required this.comparison,
    required this.insights,
    required this.categoryRows,
    required this.budget,
    required this.dailySpending,
    required this.dailyTransactions,
    required this.dailyAverage,
  });

  /// The first day of the month reported on.
  final DateTime month;

  /// The moment the report was worked out.
  final DateTime now;

  /// Whether [month] is the current month, still in progress.
  final bool inProgress;
  final MonthTotals totals;
  final MonthComparison comparison;
  final List<_Insight> insights;
  final List<_CategorySpend> categoryRows;
  final _BudgetVsActual budget;
  final Map<String, double> dailySpending;
  final Map<String, List<TransactionRecord>> dailyTransactions;
  final double dailyAverage;

  /// "December 2026 so far" for the month in progress, else the month.
  String get monthLabel {
    return inProgress ? '${formatMonth(month)} so far' : formatMonth(month);
  }

  factory _AnalyticsData.forMonth({
    required MonthlyHistory history,
    required List<Budget> budgets,
    required DateTime month,
    required DateTime now,
    required _Insight? investmentInsight,
  }) {
    final first = monthOf(month);
    final inProgress = isSameMonth(first, now);
    final totals = history.totalsFor(first);
    final comparison = MonthComparison.of(history, first, now: now);
    final entries = history.entriesIn(first);
    final categoryRows = [
      for (final item in totals.spendingByCategory.entries)
        _CategorySpend(category: item.key, amount: item.value),
    ];
    categoryRows.sort((a, b) => b.amount.compareTo(a.amount));
    final today = (now.isUtc ? now.toLocal() : now).day;
    final effectiveDays = inProgress ? today : daysInMonth(first);
    final dailyAverage = effectiveDays > 0
        ? totals.expense / effectiveDays
        : 0.0;
    final insights = _generateInsights(
      totals: totals,
      comparison: comparison,
      previousMonth: history.totalsFor(addMonths(first, -1)),
      categoryRows: categoryRows,
      inProgress: inProgress,
      now: now,
      investmentInsight: investmentInsight,
    );

    return _AnalyticsData(
      month: first,
      now: now,
      inProgress: inProgress,
      totals: totals,
      comparison: comparison,
      insights: insights,
      categoryRows: categoryRows,
      budget: _BudgetVsActual.of(budgets, totals),
      dailySpending: _dailySpending(entries),
      dailyTransactions: _dailyExpenseTransactions(entries),
      dailyAverage: dailyAverage,
    );
  }
}

/// What on Analytics doesn't follow the picked month: the health score
/// (the last full month), the forecast (from today's balance), spending
/// tips (this month against last) and investments (all time). Worked out
/// once per data change.
class _OverallAnalytics {
  const _OverallAnalytics({
    required this.health,
    required this.cashFlowForecast,
    required this.spendCutSuggestions,
    required this.investmentInsight,
  });

  factory _OverallAnalytics.fromSnapshot(
    DashboardSnapshot snapshot, {
    required DateTime now,
  }) {
    final balance = snapshot.totalBalance;
    return _OverallAnalytics(
      health: calculateFinancialHealth(
        transactions: snapshot.transactions,
        budgets: snapshot.budgets,
        currentBalance: balance,
        outstandingDebt: snapshot.totalToPay,
        now: now,
      ),
      cashFlowForecast: _calculateCashFlowForecast(
        transactions: snapshot.transactions,
        currentBalance: balance,
        now: now,
      ),
      spendCutSuggestions: suggestSpendingCuts(
        transactions: snapshot.transactions,
        now: now,
      ),
      investmentInsight: _investmentInsight(snapshot),
    );
  }

  final FinancialHealth health;
  final _CashFlowForecast cashFlowForecast;
  final List<SpendCutSuggestion> spendCutSuggestions;
  final _Insight? investmentInsight;
}

/// One budgeted category: its budget and what was spent in it.
class _BudgetLine {
  const _BudgetLine({
    required this.category,
    required this.planned,
    required this.spent,
  });

  final String category;
  final double planned;
  final double spent;
}

/// A month's budgets against its spending, as on the Budget tab: by the
/// category each expense was saved under (Mimi-time spending under Mimi).
class _BudgetVsActual {
  const _BudgetVsActual({
    required this.lines,
    required this.planned,
    required this.spent,
    required this.outside,
  });

  factory _BudgetVsActual.of(List<Budget> budgets, MonthTotals totals) {
    final lines = [
      for (final item in budgetsForMonth(budgets, totals.month).entries)
        _BudgetLine(
          category: item.key,
          planned: item.value,
          spent: totals.spentIn(item.key),
        ),
    ];
    // Most used first, so categories over budget lead.
    lines.sort((a, b) => (b.spent / b.planned).compareTo(a.spent / a.planned));
    final planned = lines.fold(0.0, (sum, line) => sum + line.planned);
    final spent = lines.fold(0.0, (sum, line) => sum + line.spent);
    final outside = totals.expense - spent;
    return _BudgetVsActual(
      lines: lines,
      planned: planned,
      spent: spent,
      outside: outside > 0 ? outside : 0.0,
    );
  }

  /// Budgeted categories, most used first.
  final List<_BudgetLine> lines;

  /// The month's budgets added up, and what was spent in their categories.
  final double planned;
  final double spent;

  /// Spending in categories without a budget.
  final double outside;
}

class _Insight {
  const _Insight({
    required this.title,
    required this.description,
    required this.icon,
    required this.color,
    required this.priority,
  });

  final String title;
  final String description;
  final IconData icon;

  /// The insight's colour in the theme's palette, picked when it's shown:
  /// insights are worked out once and kept (some in initState, before the
  /// theme can be read), so they can't hold one theme's colour.
  final Color Function(AppPalette palette) color;
  final double priority;
}

class _CategorySpend {
  const _CategorySpend({required this.category, required this.amount});

  final String category;
  final double amount;
}

enum _ForecastStatus { insufficientData, growing, stable, declining, critical }

class _CashFlowForecast {
  const _CashFlowForecast({
    required this.status,
    required this.currentBalance,
    required this.avgDailyNetChange,
    required this.daysOfHistory,
    required this.projectedDate,
    required this.daysRemaining,
    required this.message,
  });

  final _ForecastStatus status;
  final double currentBalance;
  final double avgDailyNetChange;
  final int daysOfHistory;
  final DateTime? projectedDate;
  final int? daysRemaining;
  final String message;
}

const _forecastWindowDays = 30;
const _forecastMinHistoryDays = 7;

/// Projects when the total balance will run out (or how it'll grow) based on
/// the trailing daily trend of real income minus real spending. Loans,
/// investments and balance adjustments are one-offs, not a daily trend:
/// counting them made one loan to a friend forecast running out of money,
/// and made borrowing look like growth. Transfers between own accounts
/// aren't income or spending either. Based on calculateCashFlowForecast in
/// the web app's lib/smart-insights.ts.
_CashFlowForecast _calculateCashFlowForecast({
  required List<TransactionRecord> transactions,
  required double currentBalance,
  required DateTime now,
}) {
  final windowStart = now.subtract(const Duration(days: _forecastWindowDays));

  DateTime? earliest;
  for (final transaction in transactions) {
    final date = transaction.displayDate;
    if (earliest == null || date.isBefore(earliest)) earliest = date;
  }

  final daysOfHistory = earliest == null
      ? 0
      : now.difference(earliest).inDays.clamp(0, _forecastWindowDays);

  if (daysOfHistory < _forecastMinHistoryDays) {
    return _CashFlowForecast(
      status: _ForecastStatus.insufficientData,
      currentBalance: currentBalance,
      avgDailyNetChange: 0,
      daysOfHistory: daysOfHistory,
      projectedDate: null,
      daysRemaining: null,
      message:
          'Keep logging transactions — we need at least a week of history '
          'to forecast your cash flow.',
    );
  }

  var netChange = 0.0;
  for (final transaction in transactions) {
    final date = transaction.displayDate;
    if (date.isBefore(windowStart) || date.isAfter(now)) continue;
    if (transaction.countsAsIncome) netChange += transaction.amount;
    if (transaction.countsAsExpense) netChange -= transaction.amount;
  }

  final avgDailyNetChange = netChange / daysOfHistory;
  // Real amounts almost never net to exactly zero, so under ৳1 a day either
  // way counts as steady.
  final steady = avgDailyNetChange.abs() < 1;

  if (steady || avgDailyNetChange > 0) {
    final projectedGrowth = avgDailyNetChange * 30;
    return _CashFlowForecast(
      status: steady ? _ForecastStatus.stable : _ForecastStatus.growing,
      currentBalance: currentBalance,
      avgDailyNetChange: avgDailyNetChange,
      daysOfHistory: daysOfHistory,
      projectedDate: null,
      daysRemaining: null,
      message: steady
          ? 'Your balance has held steady recently — income and spending '
                'are roughly matched.'
          : 'At this pace, your balance is on track to grow by '
                '~${formatMoney(projectedGrowth)} over the next 30 days.',
    );
  }

  final burnRate = -avgDailyNetChange;
  if (currentBalance <= 0) {
    return _CashFlowForecast(
      status: _ForecastStatus.critical,
      currentBalance: currentBalance,
      avgDailyNetChange: avgDailyNetChange,
      daysOfHistory: daysOfHistory,
      projectedDate: null,
      daysRemaining: 0,
      message:
          'Your balance is already at or below zero, and recent spending '
          'is outpacing income.',
    );
  }

  final daysRemaining = (currentBalance / burnRate).floor();
  final projectedDate = now.add(Duration(days: daysRemaining));

  if (daysRemaining > 180) {
    return _CashFlowForecast(
      status: _ForecastStatus.declining,
      currentBalance: currentBalance,
      avgDailyNetChange: avgDailyNetChange,
      daysOfHistory: daysOfHistory,
      projectedDate: projectedDate,
      daysRemaining: daysRemaining,
      message:
          'Spending is outpacing income slightly, but at this rate you '
          'have more than 6 months of runway — worth watching, not urgent.',
    );
  }

  return _CashFlowForecast(
    status: daysRemaining <= 14
        ? _ForecastStatus.critical
        : _ForecastStatus.declining,
    currentBalance: currentBalance,
    avgDailyNetChange: avgDailyNetChange,
    daysOfHistory: daysOfHistory,
    projectedDate: projectedDate,
    daysRemaining: daysRemaining,
    message:
        'At this rate, you will run low by ${formatShortDate(projectedDate)} '
        '(about $daysRemaining day${daysRemaining == 1 ? '' : 's'}) if '
        'nothing changes.',
  );
}

/// Smart Insights for one month. For the month in progress it compares the
/// month so far with the same days of last month; for a finished month,
/// the whole month with the whole month before.
List<_Insight> _generateInsights({
  required MonthTotals totals,
  required MonthComparison comparison,
  required MonthTotals previousMonth,
  required List<_CategorySpend> categoryRows,
  required bool inProgress,
  required DateTime now,
  required _Insight? investmentInsight,
}) {
  final insights = <_Insight>[];
  final monthName = formatMonth(totals.month);
  final income = totals.income;
  final expense = totals.expense;

  if (totals.isEmpty && inProgress) {
    insights.add(
      _Insight(
        title: 'Start tracking this month',
        description: 'Add transactions to see useful trends here.',
        icon: Icons.edit_note,
        color: (palette) => palette.cyan,
        priority: 10,
      ),
    );
  } else if (totals.isEmpty) {
    insights.add(
      _Insight(
        title: 'Nothing recorded in $monthName',
        description: 'No income or spending was entered that month.',
        icon: Icons.event_busy_outlined,
        color: (palette) => palette.cyan,
        priority: 10,
      ),
    );
  }

  if (categoryRows.isNotEmpty && expense > 0) {
    final top = categoryRows.first;
    final percent = ((top.amount / expense) * 100).round();
    final share = '$percent% of ${inProgress ? 'this month' : monthName}';
    insights.add(
      _Insight(
        title: 'Top spending: ${top.category}',
        description: "$share's spending, ${formatMoney(top.amount)}.",
        icon: Icons.pie_chart_outline,
        color: (palette) => palette.cyan,
        priority: 8,
      ),
    );
  }

  if (income > 0) {
    final savingsRate = ((income - expense) / income) * 100;
    if (savingsRate >= 20) {
      insights.add(
        _Insight(
          title: 'Saving ${savingsRate.round()}% of income',
          description: 'That is a healthy buffer for the month.',
          icon: Icons.check_circle_outline,
          color: (palette) => palette.emerald,
          priority: 9,
        ),
      );
    } else if (savingsRate < 0) {
      insights.add(
        _Insight(
          title: 'Spending more than earning',
          description: 'Shortfall is ${formatMoney((expense - income).abs())}.',
          icon: Icons.warning_amber_rounded,
          color: (palette) => palette.rose,
          priority: 10,
        ),
      );
    }
  }

  // Like for like while the month is in progress: the month so far against
  // the same days of last month (comparison.previous). Comparing a part
  // month with the whole of last month praised "Spending down" for most of
  // every month.
  final before = comparison.previous.expense;
  final days = comparison.previousDays;
  final String versus;
  if (days == null) {
    versus = 'in ${formatMonth(comparison.previousMonth)}';
  } else if (days == 1) {
    versus = 'on the 1st of last month';
  } else {
    versus = 'in the first $days days of last month';
  }

  var spendingDown = false;
  if (before > 0) {
    final change = ((expense - before) / before) * 100;
    if (change > 20) {
      final amount = formatMoney(expense - before);
      insights.add(
        _Insight(
          title: 'Spending up ${change.round()}%',
          description: '$amount more than $versus.',
          icon: Icons.trending_up,
          color: (palette) => palette.amber,
          priority: 7,
        ),
      );
    } else if (change < -20) {
      spendingDown = true;
      final amount = formatMoney(before - expense);
      insights.add(
        _Insight(
          title: 'Spending down ${change.abs().round()}%',
          description: '$amount less than $versus.',
          icon: Icons.trending_down,
          color: (palette) => palette.emerald,
          priority: 7,
        ),
      );
    }
  }

  if (investmentInsight != null) insights.add(investmentInsight);

  // Month-end projection, for the month in progress only: spent so far,
  // plus what last month spent in the days still to come. A daily rate from
  // this month alone exploded early on (rent on the 1st times 31 days).
  // Held back for the first week, and never shown next to "Spending down".
  final today = (now.isUtc ? now.toLocal() : now).day;
  final lastMonthExpense = previousMonth.expense;
  if (inProgress && !spendingDown && today >= 7 && lastMonthExpense > 0) {
    final projected = expense + (lastMonthExpense - before);
    if (projected > lastMonthExpense * 1.2) {
      insights.add(
        _Insight(
          title: 'Projected to exceed last month',
          description:
              'If the rest of the month goes like last month, spending '
              'will reach about ${formatMoney(projected)}.',
          icon: Icons.lightbulb_outline,
          color: (palette) => palette.amber,
          priority: 5,
        ),
      );
    }
  }

  insights.sort((a, b) => b.priority.compareTo(a.priority));
  return insights.take(4).toList();
}

/// Money in an active investment is still invested (there's no current
/// value to compare it with), so only closed investments have a profit or
/// loss; every active one used to read as a 100% loss. Ranked below the
/// month's spending signals so it doesn't take their slot every month.
_Insight? _investmentInsight(DashboardSnapshot snapshot) {
  final statusById = {
    for (final investment in snapshot.investments)
      investment.id: investment.status,
  };
  final investedById = <String, double>{};
  final returnedById = <String, double>{};
  for (final transaction in snapshot.transactions) {
    final id = transaction.investmentId;
    if (id == null) continue;
    if (transaction.type == 'invest') {
      investedById[id] = (investedById[id] ?? 0) + transaction.amount;
    } else if (transaction.type == 'invest_return') {
      returnedById[id] = (returnedById[id] ?? 0) + transaction.amount;
    }
  }

  var closedInvested = 0.0;
  var closedReturned = 0.0;
  var activeInvested = 0.0;
  var activeReturned = 0.0;
  var stillInvested = 0.0;
  for (final id in {...investedById.keys, ...returnedById.keys}) {
    final invested = investedById[id] ?? 0.0;
    final returned = returnedById[id] ?? 0.0;
    final status = statusById[id];
    if (status != null && status != 'active') {
      closedInvested += invested;
      closedReturned += returned;
    } else {
      activeInvested += invested;
      activeReturned += returned;
      if (invested > returned) stillInvested += invested - returned;
    }
  }

  if (closedInvested > 0 || closedReturned > 0) {
    final net = closedReturned - closedInvested;
    final roi = closedInvested > 0 ? (net / closedInvested) * 100 : 0.0;
    final result = net >= 0 ? 'Profit' : 'Loss';
    final amount = formatMoney(net.abs());
    final roiText = roi.toStringAsFixed(1);
    final closedNote = '$result $amount on closed ones, ROI $roiText%.';
    final still = formatMoney(stillInvested);
    return _Insight(
      title: 'Investment portfolio',
      description: stillInvested > 0
          ? '$closedNote $still is still invested.'
          : closedNote,
      icon: Icons.business_center_outlined,
      color: (palette) => net >= 0 ? palette.emerald : palette.cyan,
      priority: 6,
    );
  }
  if (activeInvested <= 0) return null;

  final investedText = formatMoney(activeInvested);
  final returnedText = formatMoney(activeReturned);
  return _Insight(
    title: 'Investment portfolio',
    description: 'Invested $investedText, $returnedText returned so far.',
    icon: Icons.business_center_outlined,
    color: (palette) => palette.cyan,
    priority: 6,
  );
}

Map<String, double> _dailySpending(List<TransactionRecord> transactions) {
  final spending = <String, double>{};
  for (final transaction in transactions) {
    if (!transaction.countsAsExpense) continue;
    final key = _dateKey(transaction.displayDate);
    spending[key] = (spending[key] ?? 0) + transaction.amount;
  }
  return spending;
}

Map<String, List<TransactionRecord>> _dailyExpenseTransactions(
  List<TransactionRecord> transactions,
) {
  final byDate = <String, List<TransactionRecord>>{};
  for (final transaction in transactions) {
    if (!transaction.countsAsExpense) continue;
    final key = _dateKey(transaction.displayDate);
    (byDate[key] ??= []).add(transaction);
  }
  for (final entries in byDate.values) {
    entries.sort((a, b) => b.displayDate.compareTo(a.displayDate));
  }
  return byDate;
}

Color _scoreColor(int score, AppPalette palette) {
  if (score >= 85) return palette.emerald;
  if (score >= 70) return palette.cyan;
  if (score >= 55) return palette.amber;
  return palette.rose;
}

Color _heatColor(double amount, double maxAmount, AppPalette palette) {
  if (amount <= 0 || maxAmount <= 0) {
    return palette.foreground.withValues(alpha: 0.06);
  }
  final ratio = amount / maxAmount;
  if (ratio < 0.2) return palette.emerald.withValues(alpha: 0.22);
  if (ratio < 0.4) return palette.amber.withValues(alpha: 0.25);
  if (ratio < 0.65) return palette.amber.withValues(alpha: 0.55);
  if (ratio < 0.85) return palette.rose.withValues(alpha: 0.45);
  return palette.rose.withValues(alpha: 0.72);
}

String _dateKey(DateTime value) {
  return DateFormat('yyyy-MM-dd').format(value);
}

bool _isSameDay(DateTime a, DateTime b) {
  final first = a.isUtc ? a.toLocal() : a;
  final second = b.isUtc ? b.toLocal() : b;
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}
