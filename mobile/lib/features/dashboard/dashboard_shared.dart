part of 'dashboard_screen.dart';

/// Animates a money figure counting from its previous value to [value]
/// whenever it changes, without replaying on unrelated rebuilds.
class _AnimatedMoney extends StatefulWidget {
  const _AnimatedMoney({required this.value, this.style});

  final double value;
  final TextStyle? style;

  @override
  State<_AnimatedMoney> createState() => _AnimatedMoneyState();
}

class _AnimatedMoneyState extends State<_AnimatedMoney>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    duration: const Duration(milliseconds: 900),
    vsync: this,
  );
  late Animation<double> _animation;
  late double _previousValue;

  @override
  void initState() {
    super.initState();
    _previousValue = widget.value;
    _animation = _buildAnimation(0, widget.value);
    _controller.forward(from: 0);
  }

  Animation<double> _buildAnimation(double begin, double end) {
    return Tween<double>(
      begin: begin,
      end: end,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
  }

  @override
  void didUpdateWidget(covariant _AnimatedMoney oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _previousValue) {
      _animation = _buildAnimation(_previousValue, widget.value);
      _previousValue = widget.value;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, _) {
        return Text(
          formatMoney(_animation.value),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        );
      },
    );
  }
}

/// A money figure as wide as its parent that shrinks to fit instead of
/// being cut off with an ellipsis. It keeps the phone's text size while
/// there's room for it.
class _FittedMoney extends StatelessWidget {
  const _FittedMoney({
    super.key,
    required this.value,
    this.style,
    this.alignment = Alignment.centerLeft,
  });

  final double value;
  final TextStyle? style;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignment,
        child: _AnimatedMoney(value: value, style: style),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.actionLabel, this.trailing});

  final String title;
  final String? actionLabel;

  /// Shown after the count, such as an Add button.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final emerald = context.palette.emerald;
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
          ),
        ),
        if (actionLabel != null)
          Container(
            constraints: const BoxConstraints(minWidth: 26, minHeight: 24),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: emerald.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: emerald.withValues(alpha: 0.3)),
            ),
            child: Text(
              actionLabel!,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: emerald,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        if (trailing != null) ...[const SizedBox(width: 4), trailing!],
      ],
    );
  }
}

DateTime _localDate(DateTime value) {
  return value.isUtc ? value.toLocal() : value;
}

DateTime _dateOnly(DateTime value) {
  final local = _localDate(value);
  return DateTime(local.year, local.month, local.day);
}

DateTime _monthOnly(DateTime value) {
  final local = _localDate(value);
  return DateTime(local.year, local.month);
}

DateTime _previousMonth(DateTime month) {
  return DateTime(month.year, month.month - 1);
}

bool _isSameDay(DateTime a, DateTime b) {
  final first = _dateOnly(a);
  final second = _dateOnly(b);
  return first.year == second.year &&
      first.month == second.month &&
      first.day == second.day;
}

bool _isSameMonth(DateTime a, DateTime b) {
  final first = _monthOnly(a);
  final second = _monthOnly(b);
  return first.year == second.year && first.month == second.month;
}

String _activityGroupTitle(DateTime date) {
  final today = _dateOnly(DateTime.now());
  final day = _dateOnly(date);
  final diff = today.difference(day).inDays;

  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return DateFormat('EEEE').format(day);
}

String _transactionTypeLabel(String type) {
  return switch (type) {
    'income' => 'Income',
    'expense' => 'Expense',
    'transfer' => 'Transfer',
    'lend' => 'Loan Given',
    'borrow' => 'Borrowed',
    'repay' => 'Loan Repaid',
    'receive' => 'Loan Received',
    'invest' => 'Investment',
    'invest_return' => 'Investment Return',
    _ => type,
  };
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      icon: icon,
      title: title,
      message: subtitle,
      compact: true,
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth > 1120
            ? 1120.0
            : constraints.maxWidth;
        final horizontal = constraints.maxWidth < 360 ? 12.0 : 20.0;
        final columns = width >= 760
            ? 3
            : width >= 480
            ? 2
            : 1;

        return Semantics(
          label: 'Loading dashboard',
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              key: const ValueKey('dashboard-loading-skeleton'),
              width: width,
              height: constraints.maxHeight,
              child: ListView(
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 32),
                children: [
                  const AppSkeletonBox(height: 170),
                  const SizedBox(height: 14),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: 3,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      mainAxisExtent: 92,
                    ),
                    itemBuilder: (context, index) {
                      return const AppSkeletonBox(height: 92);
                    },
                  ),
                  const SizedBox(height: 14),
                  const AppSkeletonBox(height: 178),
                  const SizedBox(height: 14),
                  const AppSkeletonBox(height: 220),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: AppErrorPanel(
            key: const ValueKey('dashboard-error-state'),
            title: 'Could not load dashboard',
            message: 'Check your connection, then try loading your data again.',
            onRetry: () {
              onRetry();
            },
          ),
        ),
      ),
    );
  }
}
