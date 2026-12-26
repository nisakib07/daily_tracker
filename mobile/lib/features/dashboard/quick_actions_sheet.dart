part of 'dashboard_screen.dart';

class _QuickActionsSheet extends StatelessWidget {
  const _QuickActionsSheet({
    required this.onIncome,
    required this.onExpense,
    required this.onTransfer,
    required this.onInvestment,
  });

  final VoidCallback onIncome;
  final VoidCallback onExpense;
  final VoidCallback onTransfer;
  final VoidCallback onInvestment;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      widthFactor: 1,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Material(
          color: Colors.transparent,
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.nebula,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border.all(color: AppTheme.glassBorderStrong),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.neonEmerald.withValues(alpha: 0.12),
                  blurRadius: 40,
                  offset: const Offset(0, -12),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              // Scrolls when even the full height is too short (a phone
              // held sideways).
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: AppTheme.glassBorderStrong,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    _SheetActionButton(
                      label: 'Money In',
                      icon: Icons.south_west,
                      color: AppTheme.neonEmerald,
                      onPressed: onIncome,
                    ),
                    const SizedBox(height: 10),
                    _SheetActionButton(
                      label: 'Money Out',
                      icon: Icons.north_east,
                      color: AppTheme.neonRose,
                      onPressed: onExpense,
                    ),
                    const SizedBox(height: 10),
                    _SheetActionButton(
                      label: 'Transfer',
                      icon: Icons.swap_horiz,
                      color: AppTheme.neonCyan,
                      onPressed: onTransfer,
                    ),
                    const SizedBox(height: 10),
                    _SheetActionButton(
                      label: 'New Investment',
                      icon: Icons.trending_up,
                      color: AppTheme.neonAmber,
                      onPressed: onInvestment,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetActionButton extends StatelessWidget {
  const _SheetActionButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      child: Material(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withValues(alpha: 0.34)),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: color, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: AppTheme.textOnDark,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: color, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
