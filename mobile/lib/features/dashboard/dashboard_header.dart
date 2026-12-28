part of 'dashboard_screen.dart';

/// The MT tick box. Off, it's a small pill beside Home's greeting. While
/// Mimi time is on it becomes a highlighted strip, since every new expense
/// goes to Mimi until it's ticked off again.
class _MimiTimeToggle extends StatelessWidget {
  const _MimiTimeToggle({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final color = context.palette.violet;
    final theme = Theme.of(context);
    if (!on) {
      return Material(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        child: InkWell(
          key: const ValueKey('mimi-time-toggle'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => onChanged(true),
          child: MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    value: false,
                    activeColor: color,
                    onChanged: (value) => onChanged(value ?? false),
                  ),
                  Text(
                    'MT',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Mimi time',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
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
    return Material(
      color: color.withValues(alpha: 0.16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: color.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        key: const ValueKey('mimi-time-toggle'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => onChanged(false),
        child: MergeSemantics(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
            child: Row(
              children: [
                Checkbox(
                  value: true,
                  activeColor: color,
                  onChanged: (value) => onChanged(value ?? false),
                ),
                Text(
                  'MT',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: color,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Mimi time is on: new expenses go to Mimi',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(Icons.favorite, color: color, size: 18),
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
    final emerald = context.palette.emerald;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: emerald.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: emerald.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: emerald.withValues(alpha: 0.2),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(Icons.system_update_alt_rounded, color: emerald, size: 20),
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
                    color: emerald,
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
            style: TextButton.styleFrom(foregroundColor: emerald),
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
    required this.showRefresh,
    required this.syncButton,
    required this.onRefresh,
    required this.onAnalytics,
    required this.onRecurring,
    required this.onSettings,
    required this.onSignOut,
  });

  final String? email;
  final bool compact;

  /// Whether Refresh has its own button; otherwise it's in the menu (and
  /// pull-to-refresh), leaving room for the title on a narrow phone.
  final bool showRefresh;

  /// The sync status icon; null when the data isn't kept on this phone.
  final Widget? syncButton;
  final VoidCallback onRefresh;
  final VoidCallback onAnalytics;
  final VoidCallback onRecurring;
  final VoidCallback onSettings;
  final VoidCallback onSignOut;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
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
                        color: palette.emerald.withValues(alpha: 0.45),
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
                ?syncButton,
                if (showRefresh)
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                IconButton(
                  tooltip: 'Analytics',
                  onPressed: onAnalytics,
                  visualDensity: compact ? VisualDensity.compact : null,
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
                    if (!showRefresh)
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
