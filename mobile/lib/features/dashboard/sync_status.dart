part of 'dashboard_screen.dart';

enum _SyncState { synced, offline, unsynced, failed }

/// Where this phone's copy stands against the server, for the icon in the
/// top bar.
class _SyncStatus {
  const _SyncStatus(this.state, {this.count = 0, this.lastSyncedAt});

  /// Failed changes come first, since they need the user; then changes
  /// still waiting to be sent; then whether the last download failed.
  factory _SyncStatus.of(CachedMoneyDataSource source) {
    final syncedAt = source.lastSyncedAt;
    final failed = source.failedMutationCount;
    if (failed > 0) {
      return _SyncStatus(
        _SyncState.failed,
        count: failed,
        lastSyncedAt: syncedAt,
      );
    }
    final pending = source.pendingMutationCount;
    if (pending > 0) {
      return _SyncStatus(
        _SyncState.unsynced,
        count: pending,
        lastSyncedAt: syncedAt,
      );
    }
    if (source.lastSyncError != null) {
      return _SyncStatus(_SyncState.offline, lastSyncedAt: syncedAt);
    }
    return _SyncStatus(_SyncState.synced, lastSyncedAt: syncedAt);
  }

  final _SyncState state;

  /// Changes that failed or are waiting, for those states.
  final int count;
  final DateTime? lastSyncedAt;

  String get changes => '$count change${count == 1 ? '' : 's'}';

  /// What the icon's tooltip and screen readers say.
  String get label => switch (state) {
    _SyncState.failed => '$changes could not be saved',
    _SyncState.unsynced => '$changes waiting to sync',
    _SyncState.offline => 'Offline: showing saved data',
    _SyncState.synced => 'All changes synced',
  };

  IconData get icon => switch (state) {
    _SyncState.failed => Icons.sync_problem,
    _SyncState.unsynced => Icons.cloud_upload_outlined,
    _SyncState.offline => Icons.cloud_off_outlined,
    _SyncState.synced => Icons.cloud_done_outlined,
  };

  Color color(AppPalette palette) => switch (state) {
    _SyncState.failed => palette.rose,
    _SyncState.unsynced => palette.amber,
    _SyncState.offline => palette.textMuted,
    _SyncState.synced => palette.emerald,
  };
}

/// The sync icon in the top bar: synced, offline, how many changes are
/// waiting, or that some failed. It replaces the notices that used to push
/// the dashboard down.
class _SyncStatusButton extends StatelessWidget {
  const _SyncStatusButton({
    required this.status,
    required this.onPressed,
    this.dense = false,
  });

  final _SyncStatus status;
  final VoidCallback onPressed;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = status.color(palette);
    return IconButton(
      key: const ValueKey('sync-status-button'),
      tooltip: status.label,
      onPressed: onPressed,
      visualDensity: dense ? VisualDensity.compact : null,
      icon: Badge(
        isLabelVisible: status.count > 0,
        backgroundColor: color,
        textColor: palette.onAccent,
        label: Text('${status.count}'),
        child: Icon(status.icon, color: color),
      ),
    );
  }
}

/// What the sync icon means, with a button to sync now. Failed changes go
/// straight to their review screen instead.
class _SyncStatusSheet extends StatelessWidget {
  const _SyncStatusSheet({required this.status, required this.now});

  final _SyncStatus status;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final theme = Theme.of(context);
    final synced = _lastSyncedLabel(status.lastSyncedAt, now);
    final String title;
    final String message;
    final String action;
    switch (status.state) {
      case _SyncState.unsynced:
        final verb = status.count == 1 ? 'is' : 'are';
        title = 'Waiting to sync';
        message =
            '${status.changes} $verb saved on this phone and will be sent to '
            'the server when the connection is back. $synced';
        action = 'Sync now';
      case _SyncState.offline:
        title = 'Offline';
        message =
            "The server couldn't be reached, so you're seeing the data saved "
            'on this phone. Changes you make are kept and sync when the '
            'connection is back. $synced';
        action = 'Try again';
      case _SyncState.synced || _SyncState.failed:
        title = 'All synced';
        message = 'Everything you added is saved on the server. $synced';
        action = 'Refresh now';
    }
    final color = status.color(palette);

    return SingleChildScrollView(
      key: const ValueKey('sync-status-sheet'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(status.icon, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(message, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 18),
          FilledButton.icon(
            key: const ValueKey('sync-status-action'),
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.sync_rounded),
            label: Text(action),
          ),
        ],
      ),
    );
  }
}

/// "Last synced today at 9:41 AM."
String _lastSyncedLabel(DateTime? at, DateTime now) {
  if (at == null) return 'It has not synced on this phone yet.';
  final local = _localDate(at);
  final time = DateFormat.jm().format(local);
  if (_isSameDay(local, now)) return 'Last synced today at $time.';
  return 'Last synced ${formatShortDate(local)} at $time.';
}
