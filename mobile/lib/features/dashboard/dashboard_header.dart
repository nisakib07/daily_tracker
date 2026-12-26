part of 'dashboard_screen.dart';

/// The MT tick box. While Mimi time is on it becomes a highlighted strip,
/// since every new expense goes to Mimi until it's ticked off again.
class _MimiTimeToggle extends StatelessWidget {
  const _MimiTimeToggle({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    const color = AppTheme.neonViolet;
    final theme = Theme.of(context);
    return Material(
      color: on
          ? color.withValues(alpha: 0.16)
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: on
              ? color.withValues(alpha: 0.6)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: InkWell(
        key: const ValueKey('mimi-time-toggle'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => onChanged(!on),
        child: MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
            child: Row(
              children: [
                Checkbox(
                  value: on,
                  activeColor: color,
                  onChanged: (value) => onChanged(value ?? false),
                ),
                Text(
                  'MT',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: on ? color : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    on
                        ? 'Mimi time is on: new expenses go to Mimi'
                        : 'Mimi time',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: on
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: on ? FontWeight.w700 : null,
                    ),
                  ),
                ),
                if (on) const Icon(Icons.favorite, color: color, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({required this.onUpdate, required this.onDismiss});

  final VoidCallback onUpdate;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppTheme.neonEmerald.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.neonEmerald.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: AppTheme.neonEmerald.withValues(alpha: 0.2),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.system_update_alt_rounded,
            color: AppTheme.neonEmerald,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Update available',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: AppTheme.neonEmerald,
                  ),
                ),
                Text(
                  'A newer build is ready to install.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onUpdate,
            style: TextButton.styleFrom(foregroundColor: AppTheme.neonEmerald),
            child: const Text('Update'),
          ),
          IconButton(
            tooltip: 'Dismiss',
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _DashboardTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _DashboardTopBar({
    required this.email,
    required this.compact,
    required this.onRefresh,
    required this.onAnalytics,
    required this.onRecurring,
    required this.onSettings,
    required this.onSignOut,
  });

  final String? email;
  final bool compact;
  final VoidCallback onRefresh;
  final VoidCallback onAnalytics;
  final VoidCallback onRecurring;
  final VoidCallback onSettings;
  final VoidCallback onSignOut;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      title: Center(
        child: ConstrainedBox(
          key: const ValueKey('dashboard-topbar-content'),
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20),
            child: Row(
              children: [
                Container(
                  width: compact ? 36 : 40,
                  height: compact ? 36 : 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.neonEmerald.withValues(alpha: 0.45),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: Image.asset('assets/icon/icon_mark.png'),
                  ),
                ),
                SizedBox(width: compact ? 9 : 12),
                Expanded(
                  child: Text(
                    'Money Master',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (!compact)
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                IconButton(
                  tooltip: 'Analytics',
                  onPressed: onAnalytics,
                  icon: const Icon(Icons.bar_chart_rounded),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Account',
                  icon: const Icon(Icons.person_outline_rounded),
                  onSelected: (value) {
                    if (value == 'refresh') onRefresh();
                    if (value == 'recurring') onRecurring();
                    if (value == 'settings') onSettings();
                    if (value == 'sign-out') onSignOut();
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem<String>(
                      enabled: false,
                      child: SizedBox(
                        width: 220,
                        child: Text(
                          email ?? 'Signed in',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const PopupMenuDivider(),
                    if (compact)
                      const PopupMenuItem(
                        value: 'refresh',
                        child: Row(
                          children: [
                            Icon(Icons.refresh_rounded),
                            SizedBox(width: 10),
                            Text('Refresh'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      key: ValueKey('menu-recurring'),
                      value: 'recurring',
                      child: Row(
                        children: [
                          Icon(Icons.event_repeat),
                          SizedBox(width: 10),
                          Text('Recurring'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'settings',
                      child: Row(
                        children: [
                          Icon(Icons.settings_outlined),
                          SizedBox(width: 10),
                          Text('Settings'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'sign-out',
                      child: Row(
                        children: [
                          Icon(Icons.logout_rounded),
                          SizedBox(width: 10),
                          Text('Sign out'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
