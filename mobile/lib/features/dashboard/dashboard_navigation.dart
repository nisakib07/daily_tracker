part of 'dashboard_screen.dart';

/// The pages on a wide screen, as a bar above them. Phones use
/// [_MobileDashboardNav] at the bottom instead.
class _DashboardTabBar extends StatelessWidget {
  const _DashboardTabBar({required this.activeTab, required this.onChanged});

  final DashboardTab activeTab;
  final ValueChanged<DashboardTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      key: const ValueKey('dashboard-tab-bar'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          for (final tab in DashboardTab.values)
            _TabButton(
              key: ValueKey(_tabKey(tab)),
              label: _tabLabel(tab),
              icon: _tabIcon(tab, selected: tab == activeTab),
              active: tab == activeTab,
              onTap: () => onChanged(tab),
            ),
        ],
      ),
    );
  }
}

class _MobileDashboardNav extends StatelessWidget {
  const _MobileDashboardNav({required this.activeTab, required this.onChanged});

  final DashboardTab activeTab;
  final ValueChanged<DashboardTab> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.border)),
      ),
      child: NavigationBar(
        selectedIndex: activeTab.index,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) {
          onChanged(DashboardTab.values[index]);
        },
        destinations: [
          for (final tab in DashboardTab.values)
            NavigationDestination(
              icon: Icon(
                _tabIcon(tab, selected: false),
                key: ValueKey(_tabKey(tab)),
              ),
              selectedIcon: Icon(_tabIcon(tab, selected: true)),
              label: _tabLabel(tab),
            ),
        ],
      ),
    );
  }
}

/// The key tests and screen readers find a page's button by.
String _tabKey(DashboardTab tab) {
  return switch (tab) {
    DashboardTab.home => 'dashboard-tab-home',
    DashboardTab.activity => 'dashboard-tab-activity',
    DashboardTab.ledger => 'dashboard-tab-ledger',
    DashboardTab.budget => 'dashboard-tab-budget',
    DashboardTab.investments => 'dashboard-tab-investments',
  };
}

String _tabLabel(DashboardTab tab) {
  return switch (tab) {
    DashboardTab.home => 'Home',
    DashboardTab.activity => 'Activity',
    DashboardTab.ledger => 'Ledger',
    DashboardTab.budget => 'Budget',
    DashboardTab.investments => 'Invest',
  };
}

IconData _tabIcon(DashboardTab tab, {required bool selected}) {
  return switch (tab) {
    DashboardTab.home => selected ? Icons.home_rounded : Icons.home_outlined,
    DashboardTab.activity =>
      selected ? Icons.receipt_long_rounded : Icons.receipt_long_outlined,
    DashboardTab.ledger =>
      selected ? Icons.people_alt_rounded : Icons.people_alt_outlined,
    DashboardTab.budget =>
      selected ? Icons.donut_small_rounded : Icons.donut_small_outlined,
    DashboardTab.investments =>
      selected ? Icons.show_chart_rounded : Icons.trending_up_rounded,
  };
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            // At least 48 high, and taller with large text instead of
            // cutting the label off.
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              gradient: active
                  ? LinearGradient(colors: [palette.emerald, palette.cyan])
                  : null,
              borderRadius: BorderRadius.circular(12),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: palette.emerald.withValues(alpha: 0.35),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: active
                      ? palette.onAccent
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: active
                          ? palette.onAccent
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: active ? FontWeight.w900 : FontWeight.w700,
                    ),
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

/// Fades a page in when another one is picked, so the switch doesn't look
/// like a jump. The first page shows without a fade.
class _PageFadeIn extends StatefulWidget {
  const _PageFadeIn({required this.tab, required this.child});

  final DashboardTab tab;
  final Widget child;

  @override
  State<_PageFadeIn> createState() => _PageFadeInState();
}

class _PageFadeInState extends State<_PageFadeIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(_PageFadeIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != widget.tab) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}

/// One page of the dashboard: its own scroll view, which keeps its place
/// while another page is open, and its own pull-to-refresh.
class _DashboardPage extends StatelessWidget {
  const _DashboardPage({
    super.key,
    required this.onRefresh,
    required this.padding,
    required this.slivers,
  });

  final Future<void> Function() onRefresh;
  final EdgeInsets padding;
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        // Every page's scroll view has this key. Only the page on screen is
        // found by it: the others are offstage in the IndexedStack.
        key: const ValueKey('dashboard-scroll-view'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        // A short page can still be pulled down to refresh.
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverMainAxisGroup(slivers: slivers),
          ),
        ],
      ),
    );
  }
}
