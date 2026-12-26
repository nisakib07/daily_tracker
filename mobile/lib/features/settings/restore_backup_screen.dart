import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/error_messages.dart';
import '../../data/backup_restore.dart';
import '../../data/cached_money_data_source.dart';
import '../../data/preferences_sync.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';

/// Opens the restore page for [backup] (already read and checked). Returns
/// true when anything was added, so Settings reloads what it shows.
Future<bool> showRestoreBackupScreen({
  required BuildContext context,
  required BackupContents backup,
  required String fileName,
  required CachedMoneyDataSource dataSource,
  required String userId,
}) async {
  final restored = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => RestoreBackupScreen(
        backup: backup,
        fileName: fileName,
        dataSource: dataSource,
        userId: userId,
      ),
    ),
  );
  return restored ?? false;
}

/// Compares a backup with what's saved, shows what restoring it would add,
/// asks, then adds it with progress. See backup_restore.dart: only what's
/// missing is added, matched by id, and nothing saved is changed or
/// deleted.
class RestoreBackupScreen extends StatefulWidget {
  const RestoreBackupScreen({
    super.key,
    required this.backup,
    required this.fileName,
    required this.dataSource,
    required this.userId,
    this.preferences,
  });

  final BackupContents backup;
  final String fileName;
  final CachedMoneyDataSource dataSource;
  final String userId;

  /// Where categories and shortcuts are added; [PreferencesSync.instance]
  /// unless a test gives another.
  final PreferencesSync? preferences;

  @override
  State<RestoreBackupScreen> createState() => _RestoreBackupScreenState();
}

enum _Stage {
  checking,
  offline,
  checkFailed,
  preview,
  restoring,
  finished,
  stopped,
}

class _RestoreBackupScreenState extends State<RestoreBackupScreen> {
  _Stage _stage = _Stage.checking;
  RestorePlan? _plan;
  RestoreProgress? _progress;
  String? _error;

  /// Everything this page added, over every try.
  RestoreCounts _added = const RestoreCounts();
  bool _addedPreferences = false;

  /// Transactions the server couldn't add on the last try.
  int _leftOut = 0;

  PreferencesSync get _preferences =>
      widget.preferences ?? PreferencesSync.instance;

  bool get _addedAnything => _added.total > 0 || _addedPreferences;

  @override
  void initState() {
    super.initState();
    _check();
  }

  /// Compares the backup with the server's data, fetched now: restoring
  /// needs a connection, and counting against an old copy would be wrong.
  Future<void> _check() async {
    setState(() {
      _stage = _Stage.checking;
      _error = null;
    });
    try {
      final saved = await widget.dataSource.snapshotForExport();
      if (!mounted) return;
      if (!saved.fresh) {
        setState(() => _stage = _Stage.offline);
        return;
      }
      final phone = await _preferences.phoneCopy();
      final plan = planRestore(
        widget.backup,
        saved.snapshot,
        userId: widget.userId,
        phonePreferences: phone,
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _stage = _Stage.preview;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.checkFailed;
        _error = friendlyErrorMessage(error);
      });
    }
  }

  Future<void> _restore() async {
    final plan = _plan;
    if (plan == null || plan.nothingToAdd) return;
    final confirmed = await showAppConfirmation(
      context: context,
      title: 'Restore this backup?',
      message:
          'This adds ${_whatIsAdded(plan)} from the backup. Nothing already '
          'in the app is changed or deleted.',
      confirmLabel: 'Restore',
      icon: Icons.settings_backup_restore,
      color: context.palette.cyan,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _stage = _Stage.restoring;
      _progress = null;
      _leftOut = 0;
    });
    try {
      if (plan.rowsToAdd > 0) {
        final added = await widget.dataSource.restoreBackup(
          plan,
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
        );
        _added += added;
        _leftOut = added.transactionsLeftOut;
      }
    } on RestoreStoppedException catch (stopped) {
      _added += stopped.added;
      if (!mounted) return;
      setState(() {
        _stage = _Stage.stopped;
        _error = friendlyErrorMessage(stopped.cause);
      });
      return;
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.stopped;
        _error = friendlyErrorMessage(error);
      });
      return;
    }

    if (!plan.preferences.isEmpty) {
      try {
        if (await _preferences.addFromBackup(plan.backup.preferences)) {
          _addedPreferences = true;
        }
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _stage = _Stage.stopped;
          _error =
              'Categories and shortcuts were not added. '
              '${friendlyErrorMessage(error)}';
        });
        return;
      }
    }
    if (mounted) setState(() => _stage = _Stage.finished);
  }

  void _close() => Navigator.of(context).pop(_addedAnything);

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final accent = context.palette.cyan;
    final Widget content = switch (_stage) {
      _Stage.checking => const _Checking(),
      _Stage.offline => AppErrorPanel(
        title: "You're offline",
        message:
            'Restoring adds the backup to your account, so it needs a '
            'connection. Connect to the internet, then try again.',
        onRetry: _check,
      ),
      _Stage.checkFailed => AppErrorPanel(
        title: 'Could not check the backup',
        message: _error ?? 'Something went wrong.',
        onRetry: _check,
      ),
      _Stage.preview => _Preview(plan: plan!, fileName: widget.fileName),
      _Stage.restoring => _Progress(progress: _progress, plan: plan!),
      _Stage.finished => _Finished(
        added: _added,
        addedPreferences: _addedPreferences,
        leftOut: _leftOut,
      ),
      _Stage.stopped => _Stopped(added: _added, error: _error),
    };

    final Widget? actions = switch (_stage) {
      _Stage.preview when plan!.nothingToAdd => _SingleAction(
        key: const ValueKey('restore-done'),
        label: 'Done',
        onPressed: _close,
      ),
      _Stage.preview || _Stage.restoring => AppFormActionBar(
        accent: accent,
        saveLabel: _restoreLabel(plan!),
        isSaving: _stage == _Stage.restoring,
        onCancel: _close,
        onSave: _restore,
      ),
      _Stage.finished => _SingleAction(
        key: const ValueKey('restore-done'),
        label: 'Done',
        onPressed: _close,
      ),
      _Stage.stopped => _SingleAction(
        key: const ValueKey('restore-try-again'),
        label: 'Try again',
        icon: Icons.refresh,
        onPressed: _check,
      ),
      _ => null,
    };

    return AppFormPage(
      title: 'Restore from backup',
      accent: accent,
      isSaving: _stage == _Stage.restoring,
      closeResult: _addedAnything,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              key: const ValueKey('restore-scroll-view'),
              padding: appFormContentPadding(context),
              children: [
                AppFormHeader(
                  title: 'Restore from backup',
                  subtitle: _backupDate(widget.backup.exportedAt),
                  icon: Icons.settings_backup_restore,
                  color: accent,
                ),
                const SizedBox(height: 16),
                content,
              ],
            ),
          ),
          ?actions,
        ],
      ),
    );
  }
}

String _backupDate(DateTime? exportedAt) {
  if (exportedAt == null) return 'Backup date unknown';
  return 'Backup of ${DateFormat('d MMM yyyy, h:mm a').format(exportedAt)}';
}

String _restoreLabel(RestorePlan plan) {
  final rows = plan.rowsToAdd;
  if (rows == 0) return 'Restore';
  return 'Restore ${formatCount(rows)} ${rows == 1 ? 'item' : 'items'}';
}

/// "34 transactions, 2 people and 1 category".
String _whatIsAdded(RestorePlan plan) {
  final parts = [
    for (final table in BackupTable.values)
      if (plan.adding(table) > 0) table.count(plan.adding(table)),
    ?plan.preferences.summary,
  ];
  if (parts.length == 1) return parts.single;
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

class _Checking extends StatelessWidget {
  const _Checking();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(
            'Comparing the backup with your data...',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.plan, required this.fileName});

  final RestorePlan plan;
  final String fileName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final preferences = plan.preferences.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          fileName,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 12),
        _Panel(
          children: [
            for (final table in BackupTable.values)
              _CountRow(
                key: ValueKey('restore-count-${table.name}'),
                title: table.title,
                adding: plan.adding(table),
                detail:
                    '${formatCount(plan.inBackup(table))} in the backup · '
                    '${formatCount(plan.saved(table))} already here',
              ),
            if (plan.backup.preferences.isNotEmpty)
              _CountRow(
                key: const ValueKey('restore-count-preferences'),
                title: 'Categories and shortcuts',
                adding: plan.preferences.isEmpty ? 0 : null,
                detail: preferences == null
                    ? 'All already on this phone'
                    : '$preferences to add',
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (plan.nothingToAdd) ...[
          AppInlineNotice(
            key: const ValueKey('restore-nothing-to-add'),
            icon: Icons.check_circle_outline,
            color: context.palette.emerald,
            message:
                'Everything in this backup is already in the app. There is '
                'nothing to add.',
          ),
          const SizedBox(height: 10),
        ],
        if (plan.fromAnotherAccount) ...[
          AppInlineNotice(
            key: const ValueKey('restore-other-account'),
            icon: Icons.person_outline,
            color: context.palette.amber,
            message:
                'This backup was made in a different account. Anything still '
                'saved in that account will not be added to this one.',
          ),
          const SizedBox(height: 10),
        ],
        if (plan.transactionsMissingLinks > 0) ...[
          AppInlineNotice(
            key: const ValueKey('restore-missing-links'),
            icon: Icons.link_off,
            color: context.palette.amber,
            message: _missingLinksNotice(plan.transactionsMissingLinks),
          ),
          const SizedBox(height: 10),
        ],
        if (plan.accountNamesInUse.isNotEmpty) ...[
          AppInlineNotice(
            key: const ValueKey('restore-same-names'),
            icon: Icons.account_balance_wallet_outlined,
            message: _sameNamesNotice(plan.accountNamesInUse),
          ),
          const SizedBox(height: 10),
        ],
        if (plan.preferences.hiddenCategories > 0) ...[
          const AppInlineNotice(
            key: ValueKey('restore-hidden-categories'),
            icon: Icons.label_off_outlined,
            message:
                'Built-in categories you had removed when you made the '
                'backup are removed again. Restore defaults in Settings '
                'brings them back.',
          ),
          const SizedBox(height: 10),
        ],
        if (!plan.nothingToAdd)
          Text(
            'Only what is missing is added, keeping its original date. '
            'Nothing already in the app is changed or deleted, so restoring '
            'this file again adds nothing new.',
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
      ],
    );
  }
}

String _missingLinksNotice(int count) {
  final transactions = BackupTable.transactions.count(count);
  return count == 1
      ? '$transactions in the backup uses an account, person or investment '
            'that is in neither the backup nor the app. It will be left out.'
      : '$transactions in the backup use an account, person or investment '
            'that is in neither the backup nor the app. They will be left '
            'out.';
}

/// For accounts to add whose names are taken (a new sign-up's Cash, bKash
/// and Card, say): both are kept, each with its own history.
String _sameNamesNotice(List<String> names) {
  final quoted = [for (final name in names) '"$name"'];
  if (quoted.length == 1) {
    return 'You already have an account named ${quoted.single}. The '
        "backup's one is added as well, with its own history. You can "
        "archive the one you don't need.";
  }
  final listed =
      '${quoted.sublist(0, quoted.length - 1).join(', ')} and ${quoted.last}';
  return 'You already have accounts named $listed. The '
      "backup's ones are added as well, each with its own history. You can "
      "archive the ones you don't need.";
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0)
              Divider(height: 1, color: theme.colorScheme.outlineVariant),
            children[index],
          ],
        ],
      ),
    );
  }
}

class _CountRow extends StatelessWidget {
  const _CountRow({
    super.key,
    required this.title,
    required this.adding,
    required this.detail,
  });

  final String title;

  /// How many will be added; null for "some" (categories and shortcuts,
  /// described in [detail]).
  final int? adding;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = adding;
    final hasNew = count == null || count > 0;
    final label = count == null
        ? 'To add'
        : count == 0
        ? 'Nothing new'
        : '${formatCount(count)} new';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w900,
              color: hasNew
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.progress, required this.plan});

  final RestoreProgress? progress;
  final RestorePlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = progress;
    final total = current?.total ?? plan.rowsToAdd;
    final done = current?.done ?? 0;
    final what = current == null
        ? 'Starting...'
        : done >= total
        ? 'Finishing...'
        : 'Adding ${current.table.plural}...';
    return _Panel(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                what,
                key: const ValueKey('restore-progress-label'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: total == 0 ? null : done / total,
                semanticsLabel: 'Restoring',
                semanticsValue: '${formatCount(done)} of ${formatCount(total)}',
              ),
              const SizedBox(height: 8),
              Text(
                '${formatCount(done)} of ${formatCount(total)}',
                key: const ValueKey('restore-progress-count'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Text(
                'Keep Money Master open until it finishes. If it stops, '
                'restoring again adds only what is still missing.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Finished extends StatelessWidget {
  const _Finished({
    required this.added,
    required this.addedPreferences,
    required this.leftOut,
  });

  final RestoreCounts added;
  final bool addedPreferences;
  final int leftOut;

  @override
  Widget build(BuildContext context) {
    final rows = added.summary;
    final parts = [
      if (rows != null) 'Added $rows.',
      if (addedPreferences) 'Added categories and quick-add shortcuts.',
    ];
    final message = parts.isEmpty
        ? 'Nothing new was added: it was all saved already.'
        : parts.join(' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppEmptyState(
          key: const ValueKey('restore-finished'),
          icon: Icons.check_circle_outline,
          color: context.palette.emerald,
          title: 'Restore finished',
          message: message,
          compact: true,
        ),
        if (leftOut > 0) ...[
          const SizedBox(height: 12),
          AppInlineNotice(
            key: const ValueKey('restore-left-out'),
            icon: Icons.link_off,
            color: context.palette.amber,
            message:
                '${BackupTable.transactions.count(leftOut)} could not be '
                'added: an account, person or investment '
                '${leftOut == 1 ? 'it uses' : 'they use'} belongs to another '
                'account.',
          ),
        ],
      ],
    );
  }
}

class _Stopped extends StatelessWidget {
  const _Stopped({required this.added, required this.error});

  final RestoreCounts added;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final rows = added.summary;
    return AppEmptyState(
      key: const ValueKey('restore-stopped'),
      icon: Icons.cloud_off_outlined,
      color: context.palette.rose,
      title: 'Restore stopped',
      message: [
        ?error,
        rows == null ? 'Nothing was added yet.' : 'Added so far: $rows.',
        'Try again to add the rest: only what is still missing is added.',
      ].join(' '),
      compact: true,
    );
  }
}

/// One full-width button where the form's Cancel/Save bar would be.
class _SingleAction extends StatelessWidget {
  const _SingleAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon = Icons.check,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 360;
    final accent = context.palette.cyan;
    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 18,
        12,
        compact ? 12 : 18,
        compact ? 12 : 18,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: appFormLabelColor(accent),
        ),
        icon: Icon(icon),
        label: Text(label),
      ),
    );
  }
}
