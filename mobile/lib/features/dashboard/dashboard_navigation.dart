part of 'dashboard_screen.dart';

class _DashboardTabBar extends StatelessWidget {
  const _DashboardTabBar({required this.activeTab, required this.onChanged});

  final DashboardTab activeTab;
  final ValueChanged<DashboardTab> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.nebula,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          _TabButton(
            key: const ValueKey('dashboard-tab-activity'),
            label: 'Activity',
            icon: Icons.list_alt,
            active: activeTab == DashboardTab.activity,
            onTap: () => onChanged(DashboardTab.activity),
          ),
          _TabButton(
            key: const ValueKey('dashboard-tab-ledger'),
            label: 'Ledger',
            icon: Icons.menu_book,
            active: activeTab == DashboardTab.ledger,
            onTap: () => onChanged(DashboardTab.ledger),
          ),
          _TabButton(
            key: const ValueKey('dashboard-tab-budget'),
            label: 'Budget',
            icon: Icons.bar_chart_rounded,
            active: activeTab == DashboardTab.budget,
            onTap: () => onChanged(DashboardTab.budget),
          ),
          _TabButton(
            key: const ValueKey('dashboard-tab-investments'),
            label: 'Invest',
            icon: Icons.trending_up,
            active: activeTab == DashboardTab.investments,
            onTap: () => onChanged(DashboardTab.investments),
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
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTheme.glassBorder)),
      ),
      child: NavigationBar(
        selectedIndex: activeTab.index,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) {
          onChanged(DashboardTab.values[index]);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(
              Icons.receipt_long_outlined,
              key: ValueKey('dashboard-tab-activity'),
            ),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Activity',
          ),
          NavigationDestination(
            icon: Icon(
              Icons.people_alt_outlined,
              key: ValueKey('dashboard-tab-ledger'),
            ),
            selectedIcon: Icon(Icons.people_alt_rounded),
            label: 'Ledger',
          ),
          NavigationDestination(
            icon: Icon(
              Icons.donut_small_outlined,
              key: ValueKey('dashboard-tab-budget'),
            ),
            selectedIcon: Icon(Icons.donut_small_rounded),
            label: 'Budget',
          ),
          NavigationDestination(
            icon: Icon(
              Icons.trending_up_rounded,
              key: ValueKey('dashboard-tab-investments'),
            ),
            selectedIcon: Icon(Icons.show_chart_rounded),
            label: 'Invest',
          ),
        ],
      ),
    );
  }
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
            height: 48,
            decoration: BoxDecoration(
              gradient: active
                  ? const LinearGradient(
                      colors: [AppTheme.neonEmerald, AppTheme.neonCyan],
                    )
                  : null,
              borderRadius: BorderRadius.circular(12),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: AppTheme.neonEmerald.withValues(alpha: 0.35),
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
                      ? const Color(0xFF04231A)
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: active
                          ? const Color(0xFF04231A)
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
