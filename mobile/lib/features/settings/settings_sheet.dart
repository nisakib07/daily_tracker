import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/amount_input.dart';
import '../../core/app_lock_controller.dart';
import '../../core/daily_reminder_controller.dart';
import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../core/theme_mode_controller.dart';
import '../../data/app_update_checker.dart';
import '../../data/backup_file_picker.dart';
import '../../data/backup_restore.dart';
import '../../data/cached_money_data_source.dart';
import '../../data/category_store.dart';
import '../../data/data_export.dart';
import '../../data/export_file_sharer.dart';
import '../../data/money_repository.dart';
import '../../data/quick_add_shortcut_store.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_messages.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/aurora_background.dart';
import '../recurring/recurring_screen.dart';
import 'restore_backup_screen.dart';

Future<void> showSettingsSheet({
  required BuildContext context,
  required String? email,
  List<AccountBalance> accounts = const [],
  String? userId,
  CachedMoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => SettingsSheet(
        email: email,
        accounts: accounts,
        userId: userId,
        dataSource: dataSource,
      ),
    ),
  );
}

/// Hands a file to the phone's share sheet (save to Files/Drive, email...).
typedef ShareFile = Future<void> Function(ExportFile file, String subject);

Future<void> _shareWithSystemSheet(ExportFile file, String subject) async {
  if (kIsWeb) {
    // The browser downloads it; nothing is written to a temporary folder.
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(file.bytes),
            mimeType: file.mimeType,
            name: file.name,
          ),
        ],
        fileNameOverrides: [file.name],
        subject: subject,
      ),
    );
    return;
  }
  // Shared from a named file of our own, deleted once the share sheet is
  // done with it (given only the bytes, share_plus kept its copy forever).
  await ExportFileSharer(
    share: (path, mimeType, subject) => SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, mimeType: mimeType)],
        subject: subject,
      ),
    ),
  ).share(file, subject);
}

/// Asks for a backup file to restore; null when the user cancels.
typedef PickBackupFile = Future<PickedBackupFile?> Function();

class SettingsSheet extends ConsumerStatefulWidget {
  const SettingsSheet({
    super.key,
    required this.email,
    this.accounts = const [],
    this.userId,
    this.dataSource,
    this.shareFile = _shareWithSystemSheet,
    this.pickBackupFile = pickBackupFileFromPhone,
  });

  final String? email;
  final List<AccountBalance> accounts;

  /// Needed for exports (the Your data section is hidden without both) and
  /// for renaming categories on saved transactions and budgets.
  final String? userId;
  final CachedMoneyDataSource? dataSource;
  final ShareFile shareFile;
  final PickBackupFile pickBackupFile;

  @override
  ConsumerState<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<SettingsSheet> {
  final _incomeController = TextEditingController();
  final _expenseController = TextEditingController();
  final _store = CategoryStore();
  final _quickAddStore = QuickAddShortcutStore();

  List<String> _incomeCategories = const [];
  List<String> _expenseCategories = const [];
  List<String> _hiddenIncome = const [];
  List<String> _hiddenExpense = const [];
  List<QuickAddShortcut> _quickAddShortcuts = const [];
  final Set<CategoryKind> _updatingKinds = {};
  bool _isUpdatingQuickAdd = false;
  _ExportKind? _exporting;
  bool _openingBackup = false;

  /// For quick-add shortcuts; a restore can bring back more.
  late List<AccountBalance> _accounts = widget.accounts;
  bool _isLoading = true;
  String? _error;
  String? _incomeInputError;
  String? _expenseInputError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _incomeController.dispose();
    _expenseController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final income = await _store.loadMerged(CategoryKind.income);
      final expense = await _store.loadMerged(CategoryKind.expense);
      final hiddenIncome = await _store.loadHidden(CategoryKind.income);
      final hiddenExpense = await _store.loadHidden(CategoryKind.expense);
      final quickAdd = await _quickAddStore.load();
      if (!mounted) return;
      setState(() {
        _incomeCategories = income;
        _expenseCategories = expense;
        _hiddenIncome = hiddenIncome;
        _hiddenExpense = hiddenExpense;
        _quickAddShortcuts = quickAdd;
        _isLoading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Could not load settings. ${friendlyErrorMessage(error)}';
      });
    }
  }

  Future<void> _addQuickAddShortcut({
    required String category,
    required String subCategory,
    required String accountId,
    double? amount,
  }) async {
    if (_isUpdatingQuickAdd) return;
    setState(() {
      _isUpdatingQuickAdd = true;
      _error = null;
    });

    try {
      await _quickAddStore.add(
        QuickAddShortcut(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          category: category,
          subCategory: subCategory,
          accountId: accountId,
          amount: amount,
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not save quick add shortcut. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isUpdatingQuickAdd = false);
    }
  }

  Future<void> _updateQuickAddShortcut(QuickAddShortcut shortcut) async {
    if (_isUpdatingQuickAdd) return;
    setState(() {
      _isUpdatingQuickAdd = true;
      _error = null;
    });

    try {
      await _quickAddStore.update(shortcut);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not update quick add shortcut. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isUpdatingQuickAdd = false);
    }
  }

  Future<void> _deleteQuickAddShortcut(QuickAddShortcut shortcut) async {
    if (_isUpdatingQuickAdd) return;
    final confirmed = await showAppDestructiveConfirmation(
      context: context,
      title: 'Delete Quick Add?',
      message:
          'Remove "${shortcut.subCategory}" from your quick add shortcuts?',
      confirmLabel: 'Delete Quick Add',
      icon: Icons.flash_off_outlined,
    );

    if (!mounted || !confirmed) return;
    setState(() {
      _isUpdatingQuickAdd = true;
      _error = null;
    });

    try {
      await _quickAddStore.delete(shortcut.id);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not delete quick add shortcut. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isUpdatingQuickAdd = false);
    }
  }

  Future<void> _add(CategoryKind kind) async {
    if (_updatingKinds.contains(kind)) return;
    final controller = kind == CategoryKind.income
        ? _incomeController
        : _expenseController;
    final category = controller.text.trim();
    if (category.isEmpty) return;

    final categories = kind == CategoryKind.income
        ? _incomeCategories
        : _expenseCategories;
    final exists = categories.any(
      (item) => item.toLowerCase() == category.toLowerCase(),
    );
    if (exists) {
      setState(() => _setInputError(kind, 'This category already exists.'));
      return;
    }

    setState(() {
      _updatingKinds.add(kind);
      _error = null;
    });

    try {
      await _store.addCustom(kind, category);
      if (!mounted) return;
      controller.clear();
      _setInputError(kind, null);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _error = 'Could not save category. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _updatingKinds.remove(kind));
    }
  }

  void _setInputError(CategoryKind kind, String? message) {
    if (kind == CategoryKind.income) {
      _incomeInputError = message;
    } else {
      _expenseInputError = message;
    }
  }

  Future<void> _delete(CategoryKind kind, String category) async {
    if (_updatingKinds.contains(kind)) return;
    final shortcuts = kind == CategoryKind.expense
        ? _quickAddShortcuts.where((item) => item.hasCategory(category)).length
        : 0;
    final shortcutNote = switch (shortcuts) {
      0 => '',
      1 => ' So does the quick add shortcut that uses it.',
      _ => ' So do the $shortcuts quick add shortcuts that use it.',
    };
    final confirmed = await showAppDestructiveConfirmation(
      context: context,
      title: 'Delete Category?',
      message:
          'Remove "$category" from the list? Transactions already saved '
          'with it keep it.$shortcutNote',
      confirmLabel: 'Delete Category',
      icon: Icons.label_off_outlined,
    );

    if (!mounted || !confirmed) return;
    setState(() {
      _updatingKinds.add(kind);
      _error = null;
    });

    try {
      await _store.deleteCategory(kind, category);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not delete category. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _updatingKinds.remove(kind));
    }
  }

  Future<void> _rename(CategoryKind kind, String category) async {
    if (_updatingKinds.contains(kind)) return;
    final source = widget.dataSource;
    final categories = kind == CategoryKind.income
        ? _incomeCategories
        : _expenseCategories;
    final renamed = await showDialog<String>(
      context: context,
      builder: (context) => _RenameCategoryDialog(
        category: category,
        taken: categories,
        renamesHistory: source != null,
      ),
    );
    if (renamed == null || renamed == category || !mounted) return;

    setState(() {
      _updatingKinds.add(kind);
      _error = null;
    });
    try {
      // Saved transactions and budgets first: the list only changes once
      // the server has the new name.
      await source?.renameCategory(kind: kind, from: category, to: renamed);
      await _store.renameCategory(kind, category, renamed);
      if (kind == CategoryKind.expense) {
        // Otherwise its shortcuts would keep filing under the old name.
        await _quickAddStore.renameCategory(category, renamed);
      }
      await _load();
      if (!mounted) return;
      showAppMessage(
        context,
        source == null
            ? 'Renamed "$category" to "$renamed".'
            : 'Renamed "$category" to "$renamed", including saved '
                  'transactions and budgets.',
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not rename category. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _updatingKinds.remove(kind));
    }
  }

  Future<void> _restoreDefaults(CategoryKind kind) async {
    if (_updatingKinds.contains(kind)) return;
    setState(() => _updatingKinds.add(kind));
    try {
      await _store.restoreDefaults(kind);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'Could not restore categories. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _updatingKinds.remove(kind));
    }
  }

  /// Asks which transactions a CSV export should cover.
  Future<ExportPeriod?> _pickExportPeriod() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('export-period-all'),
              leading: const Icon(Icons.all_inclusive),
              title: const Text('All transactions'),
              onTap: () => Navigator.of(context).pop('all'),
            ),
            ListTile(
              key: const ValueKey('export-period-month'),
              leading: const Icon(Icons.calendar_month_outlined),
              title: const Text('One month'),
              onTap: () => Navigator.of(context).pop('month'),
            ),
            ListTile(
              key: const ValueKey('export-period-range'),
              leading: const Icon(Icons.date_range_outlined),
              title: const Text('Date range'),
              onTap: () => Navigator.of(context).pop('range'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return null;
    final today = DateTime.now();
    switch (choice) {
      case 'all':
        return const ExportPeriod.all();
      case 'month':
        final picked = await showDatePicker(
          context: context,
          helpText: 'Pick any day in the month',
          initialDate: today,
          firstDate: earliestPickableDate,
          lastDate: today,
        );
        return picked == null ? null : ExportPeriod.month(picked);
      case 'range':
        // Two ordinary date pickers rather than showDateRangePicker: its
        // months are one long vertical list opened on this month, with no
        // arrows, so earlier months were easy to miss.
        final from = await showDatePicker(
          context: context,
          helpText: 'Export from',
          initialDate: DateTime(today.year, today.month),
          firstDate: earliestPickableDate,
          lastDate: today,
        );
        if (from == null || !mounted) return null;
        final until = await showDatePicker(
          context: context,
          helpText: 'Export until',
          initialDate: today,
          firstDate: from,
          lastDate: today,
        );
        return until == null ? null : ExportPeriod.range(from, until);
      default:
        return null;
    }
  }

  Future<void> _export(_ExportKind kind) async {
    final source = widget.dataSource;
    final userId = widget.userId;
    if (source == null || userId == null) return;
    var period = const ExportPeriod.all();
    if (kind == _ExportKind.csv) {
      final picked = await _pickExportPeriod();
      if (picked == null || !mounted) return;
      period = picked;
    }
    setState(() {
      _exporting = kind;
      _error = null;
    });
    try {
      final export = await source.snapshotForExport();
      final now = DateTime.now();
      final date = exportFileDate(now);
      final ExportFile file;
      if (kind == _ExportKind.backup) {
        file = ExportFile(
          name: 'money-master-backup-$date.json',
          mimeType: 'application/json',
          contents: backupJson(
            export.snapshot,
            userId: userId,
            exportedAt: now,
            customIncomeCategories: await _store.loadCustom(
              CategoryKind.income,
            ),
            customExpenseCategories: await _store.loadCustom(
              CategoryKind.expense,
            ),
            hiddenIncomeCategories: await _store.loadHidden(
              CategoryKind.income,
            ),
            hiddenExpenseCategories: await _store.loadHidden(
              CategoryKind.expense,
            ),
            quickAddShortcuts: [
              for (final shortcut in await _quickAddStore.load())
                shortcut.toJson(),
            ],
          ),
        );
      } else {
        final inPeriod = export.snapshot.transactions.where(
          (transaction) => period.includes(transaction.displayDate),
        );
        if (inPeriod.isEmpty) {
          if (mounted) {
            showAppMessage(
              context,
              'No transactions in ${period.description}.',
            );
          }
          return;
        }
        file = ExportFile(
          name: 'money-master-transactions-${period.fileLabel ?? date}.csv',
          mimeType: 'text/csv',
          contents: transactionsCsv(export.snapshot, period: period),
        );
      }
      await widget.shareFile(
        file,
        kind == _ExportKind.backup
            ? 'Money Master backup'
            : 'Money Master transactions',
      );
      if (!mounted) return;

      final pending = source.pendingMutationCount;
      final syncedAt = export.syncedAt;
      final notes = [
        if (!export.fresh && syncedAt != null)
          "You're offline, so this has your data as last synced on "
              '${DateFormat('d MMM, h:mm a').format(syncedAt)}.',
        if (pending > 0)
          '$pending change${pending == 1 ? '' : 's'} waiting to sync '
              '${pending == 1 ? 'is' : 'are'} not included yet.',
      ];
      if (notes.isNotEmpty) {
        showAppMessage(context, notes.join(' '));
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Could not export. ${friendlyErrorMessage(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  /// Opens the list of recurring entries (rent, bills, salary).
  Future<void> _openRecurring() async {
    final source = widget.dataSource;
    if (source == null) return;
    DashboardSnapshot snapshot;
    try {
      snapshot = source.snapshot ?? await source.fetchDashboard();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = friendlyErrorMessage(error));
      return;
    }
    if (!mounted) return;
    await showRecurringScreen(
      context: context,
      snapshot: snapshot,
      dataSource: source,
    );
  }

  /// Picks a backup file, checks it, and opens the restore page, which
  /// shows what restoring it would add before adding anything.
  Future<void> _restoreBackup() async {
    final source = widget.dataSource;
    final userId = widget.userId;
    if (source == null || userId == null || _openingBackup) return;
    setState(() {
      _openingBackup = true;
      _error = null;
    });
    PickedBackupFile? picked;
    BackupContents? backup;
    String? problem;
    try {
      picked = await widget.pickBackupFile();
      if (picked != null) backup = parseBackup(picked.contents);
    } on BackupFormatException catch (error) {
      problem = error.message;
    } catch (error) {
      problem = 'Could not open the file. ${friendlyErrorMessage(error)}';
    } finally {
      if (mounted) setState(() => _openingBackup = false);
    }
    if (!mounted) return;
    if (problem != null) {
      await _showCannotRestore(problem);
      return;
    }
    if (picked == null || backup == null) return;

    await showRestoreBackupScreen(
      context: context,
      backup: backup,
      fileName: picked.name,
      dataSource: source,
      userId: userId,
    );
    if (!mounted) return;
    // Categories, shortcuts and accounts may have come back.
    final snapshot = source.snapshot;
    if (snapshot != null) {
      setState(() => _accounts = snapshot.activeAccountBalances);
    }
    await _load();
  }

  Future<void> _showCannotRestore(String message) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('restore-file-problem'),
        icon: Icon(Icons.error_outline, color: context.palette.rose),
        title: const Text(
          "Can't restore this file",
          textAlign: TextAlign.center,
        ),
        content: Text(message, textAlign: TextAlign.center),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        title: const Text('Settings'),
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: AuroraBackground()),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final horizontal = constraints.maxWidth < 360 ? 12.0 : 18.0;
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    key: const ValueKey('settings-workspace'),
                    constraints: const BoxConstraints(maxWidth: 920),
                    child: ListView(
                      key: const ValueKey('settings-scroll-view'),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.fromLTRB(
                        horizontal,
                        14,
                        horizontal,
                        24,
                      ),
                      children: [
                        _SettingsHeader(email: widget.email),
                        const SizedBox(height: 14),
                        _AppearanceSection(
                          themeMode: ref.watch(themeModeProvider),
                          onChanged: (mode) => ref
                              .read(themeModeProvider.notifier)
                              .setThemeMode(mode),
                        ),
                        const SizedBox(height: 14),
                        const _SecuritySection(),
                        if (widget.dataSource != null) ...[
                          const SizedBox(height: 14),
                          _RecurringSection(onOpen: _openRecurring),
                        ],
                        if (widget.dataSource != null &&
                            widget.userId != null) ...[
                          const SizedBox(height: 14),
                          _DataExportSection(
                            exporting: _exporting,
                            onExport: _export,
                            openingBackup: _openingBackup,
                            onRestore: _restoreBackup,
                          ),
                        ],
                        if (_error != null && !_isLoading) ...[
                          const SizedBox(height: 12),
                          _SettingsError(message: _error!),
                        ],
                        const SizedBox(height: 18),
                        if (_isLoading)
                          const _SettingsLoadingState()
                        else ...[
                          LayoutBuilder(
                            builder: (context, sectionConstraints) {
                              final income = _CategorySettingsSection(
                                sectionKey: 'income',
                                title: 'Income Categories',
                                subtitle: 'Tap one to rename it',
                                icon: Icons.south_west,
                                color: context.palette.emerald,
                                controller: _incomeController,
                                categories: _incomeCategories,
                                emptyText:
                                    'No income categories. Add one or restore '
                                    'the defaults.',
                                hiddenCount: _hiddenIncome.length,
                                onRename: (category) =>
                                    _rename(CategoryKind.income, category),
                                onRestore: () =>
                                    _restoreDefaults(CategoryKind.income),
                                inputError: _incomeInputError,
                                isUpdating: _updatingKinds.contains(
                                  CategoryKind.income,
                                ),
                                onInputChanged: () {
                                  if (_incomeInputError == null) return;
                                  setState(() => _incomeInputError = null);
                                },
                                onAdd: () => _add(CategoryKind.income),
                                onDelete: (category) =>
                                    _delete(CategoryKind.income, category),
                              );
                              final expense = _CategorySettingsSection(
                                sectionKey: 'expense',
                                title: 'Expense Categories',
                                subtitle: 'Tap one to rename it',
                                icon: Icons.north_east,
                                color: context.palette.rose,
                                controller: _expenseController,
                                categories: _expenseCategories,
                                emptyText:
                                    'No expense categories. Add one or restore '
                                    'the defaults.',
                                hiddenCount: _hiddenExpense.length,
                                onRename: (category) =>
                                    _rename(CategoryKind.expense, category),
                                onRestore: () =>
                                    _restoreDefaults(CategoryKind.expense),
                                inputError: _expenseInputError,
                                isUpdating: _updatingKinds.contains(
                                  CategoryKind.expense,
                                ),
                                onInputChanged: () {
                                  if (_expenseInputError == null) return;
                                  setState(() => _expenseInputError = null);
                                },
                                onAdd: () => _add(CategoryKind.expense),
                                onDelete: (category) =>
                                    _delete(CategoryKind.expense, category),
                              );

                              if (sectionConstraints.maxWidth < 760) {
                                return Column(
                                  children: [
                                    income,
                                    const SizedBox(height: 14),
                                    expense,
                                  ],
                                );
                              }

                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: income),
                                  const SizedBox(width: 14),
                                  Expanded(child: expense),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 14),
                          _QuickAddSettingsSection(
                            accounts: _accounts,
                            categories: _expenseCategories,
                            shortcuts: _quickAddShortcuts,
                            isUpdating: _isUpdatingQuickAdd,
                            onAdd: _addQuickAddShortcut,
                            onUpdate: _updateQuickAddShortcut,
                            onDelete: _deleteQuickAddShortcut,
                          ),
                        ],
                        const SizedBox(height: 22),
                        const _BuildLabel(buildNumber: currentAppBuildNumber),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Which release of the app this is, the number the update banner compares
/// against GitHub's latest build-N release, so the user can tell whether
/// they already have an update.
class _BuildLabel extends StatelessWidget {
  const _BuildLabel({required this.buildNumber});

  /// 0 for a build made outside CI (see [currentAppBuildNumber]).
  final int buildNumber;

  @override
  Widget build(BuildContext context) {
    return Text(
      buildNumber > 0
          ? 'Money Master · Build $buildNumber'
          : 'Money Master · Development build',
      key: const ValueKey('settings-build-number'),
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

enum _ExportKind { csv, backup }

class _RecurringSection extends StatelessWidget {
  const _RecurringSection({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amber = context.palette.amber;
    return Card(
      elevation: 8,
      shadowColor: amber.withValues(alpha: 0.25),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.event_repeat, color: amber, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recurring entries',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    'Rent, bills, DPS and salary that repeat',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const ValueKey('settings-recurring'),
              onPressed: onOpen,
              child: const Text('Open'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DataExportSection extends StatelessWidget {
  const _DataExportSection({
    required this.exporting,
    required this.onExport,
    required this.openingBackup,
    required this.onRestore,
  });

  final _ExportKind? exporting;
  final ValueChanged<_ExportKind> onExport;

  /// While the file picker is open or the picked file is being checked.
  final bool openingBackup;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final busy = exporting != null || openingBackup;
    Widget button(_ExportKind kind, IconData icon, String label) {
      final running = exporting == kind;
      return OutlinedButton.icon(
        key: ValueKey('settings-export-${kind.name}'),
        onPressed: busy ? null : () => onExport(kind),
        icon: running
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon),
        label: Text(label),
      );
    }

    final cyan = context.palette.cyan;
    return Card(
      elevation: 8,
      shadowColor: cyan.withValues(alpha: 0.25),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.download_outlined, color: cyan, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your data',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Save a copy to Files or Drive, or restore one',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            button(
              _ExportKind.csv,
              Icons.table_chart_outlined,
              'Export transactions (CSV)',
            ),
            const SizedBox(height: 8),
            button(_ExportKind.backup, Icons.backup_outlined, 'Full backup'),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('settings-restore-backup'),
              onPressed: busy ? null : onRestore,
              icon: openingBackup
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.settings_backup_restore),
              label: const Text('Restore from backup'),
            ),
            const SizedBox(height: 10),
            Text(
              'The CSV opens in Excel or Google Sheets. The full backup has '
              'everything. Restoring one adds back whatever is missing from '
              'the app, and changes nothing already in it.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({required this.email});

  final String? email;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette.headerGradient,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.borderStrong),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [palette.violet, palette.cyan],
              ),
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: palette.violet.withValues(alpha: 0.4),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(Icons.tune, color: palette.onAccent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Personal categories',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: palette.foreground,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  email ?? 'Signed in',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: palette.subtleForeground(0.7),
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

class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({required this.themeMode, required this.onChanged});

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final cyan = context.palette.cyan;
    final icon = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: cyan.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.dark_mode_outlined, color: cyan, size: 18),
    );

    final labels = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Appearance',
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
        ),
        Text(
          'Choose dark or light for the whole app',
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    final toggle = SegmentedButton<ThemeMode>(
      key: const ValueKey('settings-theme-mode-toggle'),
      segments: const [
        ButtonSegment(
          value: ThemeMode.dark,
          icon: Icon(Icons.dark_mode_outlined, size: 16),
          label: Text('Dark'),
        ),
        ButtonSegment(
          value: ThemeMode.light,
          icon: Icon(Icons.light_mode_outlined, size: 16),
          label: Text('Light'),
        ),
      ],
      selected: {
        themeMode == ThemeMode.light ? ThemeMode.light : ThemeMode.dark,
      },
      onSelectionChanged: (selection) => onChanged(selection.first),
      showSelectedIcon: false,
    );

    return Card(
      elevation: 8,
      shadowColor: cyan.withValues(alpha: 0.25),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 360) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      icon,
                      const SizedBox(width: 10),
                      Expanded(child: labels),
                    ],
                  ),
                  const SizedBox(height: 12),
                  toggle,
                ],
              );
            }

            return Row(
              children: [
                icon,
                const SizedBox(width: 10),
                Expanded(child: labels),
                const SizedBox(width: 10),
                toggle,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SecuritySection extends ConsumerWidget {
  const _SecuritySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref.watch(appLockProvider);
    final reminder = ref.watch(dailyReminderProvider);
    final violet = context.palette.violet;

    return Card(
      elevation: 8,
      shadowColor: violet.withValues(alpha: 0.25),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: violet.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.shield_outlined, color: violet, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Security & Reminders',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Protect the app and remember to log daily',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _SecurityToggleRow(
              switchKey: const ValueKey('settings-app-lock-toggle'),
              icon: Icons.fingerprint,
              title: 'App lock',
              subtitle: lock.isSupported
                  ? 'Require your fingerprint, face, or PIN to open the app'
                  : 'No screen lock is set up on this device, so this is unavailable',
              value: lock.enabled,
              enabled: lock.isSupported,
              onChanged: (value) =>
                  ref.read(appLockProvider.notifier).setEnabled(value),
            ),
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 14),
            _SecurityToggleRow(
              switchKey: const ValueKey('settings-daily-reminder-toggle'),
              icon: Icons.notifications_active_outlined,
              title: 'Daily reminder',
              subtitle: reminder.enabled
                  ? 'Reminding you at ${reminder.time.format(context)} every day'
                  : "Get a nudge to log today's spending",
              value: reminder.enabled,
              enabled: true,
              onChanged: (value) async {
                final granted = await ref
                    .read(dailyReminderProvider.notifier)
                    .setEnabled(value);
                if (!granted && context.mounted) {
                  showAppMessage(
                    context,
                    'Notification permission was denied. Enable it in your phone settings to use reminders.',
                  );
                }
              },
            ),
            if (reminder.enabled) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey('settings-reminder-time-button'),
                  onPressed: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: reminder.time,
                    );
                    if (picked != null) {
                      await ref
                          .read(dailyReminderProvider.notifier)
                          .setTime(picked);
                    }
                  },
                  icon: const Icon(Icons.schedule, size: 18),
                  label: Text('Remind me at ${reminder.time.format(context)}'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SecurityToggleRow extends StatelessWidget {
  const _SecurityToggleRow({
    required this.switchKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final Key switchKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final color = enabled
        ? context.palette.violet
        : Theme.of(context).colorScheme.onSurfaceVariant;

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, color: color, size: 20),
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
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Switch(
          key: switchKey,
          value: value,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
    // A screen reader announces the row as one control, "App lock, <what it
    // does>, switch, off", instead of a bare switch with no name.
    return MergeSemantics(child: row);
  }
}

class _SettingsLoadingState extends StatelessWidget {
  const _SettingsLoadingState();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 760) {
          return const Column(
            children: [
              AppSkeletonBox(height: 210),
              SizedBox(height: 14),
              AppSkeletonBox(height: 210),
            ],
          );
        }

        return const Row(
          children: [
            Expanded(child: AppSkeletonBox(height: 210)),
            SizedBox(width: 14),
            Expanded(child: AppSkeletonBox(height: 210)),
          ],
        );
      },
    );
  }
}

class _SettingsError extends StatelessWidget {
  const _SettingsError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return AppInlineNotice(
      icon: Icons.error_outline,
      message: message,
      color: context.palette.rose,
    );
  }
}

class _CategorySettingsSection extends StatelessWidget {
  const _CategorySettingsSection({
    required this.sectionKey,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.controller,
    required this.categories,
    required this.emptyText,
    required this.inputError,
    required this.isUpdating,
    required this.onInputChanged,
    required this.onAdd,
    required this.onDelete,
    required this.onRename,
    required this.onRestore,
    this.hiddenCount = 0,
  });

  final String sectionKey;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final TextEditingController controller;
  final List<String> categories;
  final String emptyText;
  final String? inputError;
  final bool isUpdating;
  final VoidCallback onInputChanged;
  final VoidCallback onAdd;
  final ValueChanged<String> onDelete;
  final ValueChanged<String> onRename;
  final VoidCallback onRestore;

  /// Built-in categories that were removed; offers to restore them.
  final int hiddenCount;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: ValueKey('settings-$sectionKey-section'),
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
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
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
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
                Container(
                  constraints: const BoxConstraints(minWidth: 28),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${categories.length}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: ValueKey('settings-$sectionKey-input'),
                        controller: controller,
                        enabled: !isUpdating,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: 'New category',
                          prefixIcon: Icon(Icons.sell_outlined, color: color),
                          errorText: inputError,
                        ),
                        onChanged: (_) => onInputChanged(),
                        onSubmitted: (_) => onAdd(),
                      ),
                    ),
                    const SizedBox(width: 10),
                    IconButton.filledTonal(
                      key: ValueKey('settings-$sectionKey-add'),
                      tooltip: 'Add category',
                      onPressed: value.text.trim().isEmpty || isUpdating
                          ? null
                          : onAdd,
                      icon: isUpdating
                          ? Semantics(
                              label: 'Updating $title',
                              child: const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : const Icon(Icons.add),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            if (categories.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  emptyText,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: categories.map((category) {
                      final locked = CategoryStore.isLocked(category);
                      final chip = InputChip(
                        key: ValueKey('settings-$sectionKey-chip-$category'),
                        avatar: locked
                            ? const Icon(Icons.lock_outline, size: 16)
                            : null,
                        label: Text(
                          category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: locked || isUpdating
                            ? null
                            : () => onRename(category),
                        deleteIcon: const Icon(Icons.close, size: 16),
                        onDeleted: locked || isUpdating
                            ? null
                            : () => onDelete(category),
                      );
                      return ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth,
                        ),
                        child: locked
                            ? Tooltip(
                                message: 'Mimi time uses this category',
                                child: chip,
                              )
                            : chip,
                      );
                    }).toList(),
                  );
                },
              ),
            if (hiddenCount > 0) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: ValueKey('settings-$sectionKey-restore'),
                  onPressed: isUpdating ? null : onRestore,
                  icon: const Icon(Icons.restore, size: 18),
                  label: Text(
                    'Restore $hiddenCount removed '
                    'default${hiddenCount == 1 ? '' : 's'}',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks for a category's new name, refusing names already in use.
class _RenameCategoryDialog extends StatefulWidget {
  const _RenameCategoryDialog({
    required this.category,
    required this.taken,
    required this.renamesHistory,
  });

  final String category;
  final List<String> taken;

  /// Whether saved transactions and budgets are renamed too.
  final bool renamesHistory;

  @override
  State<_RenameCategoryDialog> createState() => _RenameCategoryDialogState();
}

class _RenameCategoryDialogState extends State<_RenameCategoryDialog> {
  late final _controller = TextEditingController(text: widget.category);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name');
      return;
    }
    final clash = widget.taken.any(
      (item) =>
          item.toLowerCase() == name.toLowerCase() &&
          item.toLowerCase() != widget.category.toLowerCase(),
    );
    if (clash) {
      setState(() => _error = 'That category already exists.');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename category'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('rename-category-input'),
            controller: _controller,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              labelText: 'New name',
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          if (widget.renamesHistory) ...[
            const SizedBox(height: 12),
            Text(
              'Transactions and budgets saved as "${widget.category}" will '
              'be renamed too. This needs an internet connection.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Rename')),
      ],
    );
  }
}

class _QuickAddSettingsSection extends StatefulWidget {
  const _QuickAddSettingsSection({
    required this.accounts,
    required this.categories,
    required this.shortcuts,
    required this.isUpdating,
    required this.onAdd,
    required this.onUpdate,
    required this.onDelete,
  });

  final List<AccountBalance> accounts;

  /// The expense category list, kept by the settings page so renaming or
  /// removing a category above shows here at once.
  final List<String> categories;
  final List<QuickAddShortcut> shortcuts;
  final bool isUpdating;
  final Future<void> Function({
    required String category,
    required String subCategory,
    required String accountId,
    double? amount,
  })
  onAdd;
  final Future<void> Function(QuickAddShortcut shortcut) onUpdate;
  final ValueChanged<QuickAddShortcut> onDelete;

  @override
  State<_QuickAddSettingsSection> createState() =>
      _QuickAddSettingsSectionState();
}

class _QuickAddSettingsSectionState extends State<_QuickAddSettingsSection> {
  Color get _color => context.palette.amber;

  final _subCategoryController = TextEditingController();
  final _amountController = TextEditingController();
  String? _category;
  String? _accountId;
  String? _formError;
  String? _editingId;

  bool get _isEditing => _editingId != null;

  /// The category list, plus the category of the shortcut being edited
  /// when it's no longer in it, so the dropdown can still show it.
  List<String> get _categories {
    final category = _category;
    if (category == null || widget.categories.contains(category)) {
      return widget.categories;
    }
    return [category, ...widget.categories];
  }

  String? get _firstCategory {
    return widget.categories.isEmpty ? null : widget.categories.first;
  }

  @override
  void initState() {
    super.initState();
    _accountId = widget.accounts.isEmpty
        ? null
        : widget.accounts.first.account.id;
    _category = _firstCategory;
  }

  @override
  void didUpdateWidget(covariant _QuickAddSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final stillValid = widget.accounts.any(
      (item) => item.account.id == _accountId,
    );
    if (!stillValid) {
      _accountId = widget.accounts.isEmpty
          ? null
          : widget.accounts.first.account.id;
    }
    // A category renamed or removed above: a new shortcut mustn't be saved
    // under a name that's no longer in the list.
    if (!_isEditing && !widget.categories.contains(_category)) {
      _category = _firstCategory;
    }
  }

  @override
  void dispose() {
    _subCategoryController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  void _startEdit(QuickAddShortcut shortcut) {
    setState(() {
      _editingId = shortcut.id;
      _formError = null;
      _subCategoryController.text = shortcut.subCategory;
      _amountController.text = shortcut.amount == null
          ? ''
          : _amountInputText(shortcut.amount!);
      _category = shortcut.category;
      _accountId =
          widget.accounts.any((item) => item.account.id == shortcut.accountId)
          ? shortcut.accountId
          : _accountId;
    });
  }

  void _cancelEdit() {
    setState(() {
      _editingId = null;
      _formError = null;
      _subCategoryController.clear();
      _amountController.clear();
      _category = _firstCategory;
      _accountId = widget.accounts.isEmpty
          ? null
          : widget.accounts.first.account.id;
    });
  }

  Future<void> _submit() async {
    final subCategory = _subCategoryController.text.trim();
    final category = _category;
    final accountId = _accountId;

    if (category == null || accountId == null || subCategory.isEmpty) {
      setState(
        () => _formError = 'Fill in account, category, and sub category.',
      );
      return;
    }

    double? amount;
    final amountText = _amountController.text.trim();
    if (amountText.isNotEmpty) {
      final problem = validateAmount(amountText);
      amount = parseAmount(amountText);
      if (problem != null || amount == null) {
        setState(
          () => _formError =
              'Amount: ${problem ?? 'Check the amount'}, or leave it blank.',
        );
        return;
      }
    }

    setState(() => _formError = null);
    final editingId = _editingId;
    if (editingId != null) {
      await widget.onUpdate(
        QuickAddShortcut(
          id: editingId,
          category: category,
          subCategory: subCategory,
          accountId: accountId,
          amount: amount,
        ),
      );
    } else {
      await widget.onAdd(
        category: category,
        subCategory: subCategory,
        accountId: accountId,
        amount: amount,
      );
    }
    if (!mounted) return;
    _editingId = null;
    _subCategoryController.clear();
    _amountController.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey('settings-quick-add-section'),
      elevation: 10,
      shadowColor: _color.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: _color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.bolt_outlined, color: _color, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Quick Add Shortcuts',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Buttons shown on the Add Expense form',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  constraints: const BoxConstraints(minWidth: 28),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${widget.shortcuts.length}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: _color,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (widget.accounts.isEmpty)
              AppInlineNotice(
                icon: Icons.account_balance_wallet_outlined,
                message:
                    'Add an account from the dashboard first to create quick add shortcuts.',
                color: context.palette.rose,
              )
            else ...[
              TextField(
                key: const ValueKey('settings-quick-add-subcategory-input'),
                controller: _subCategoryController,
                enabled: !widget.isUpdating,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Sub category',
                  hintText: 'e.g. Rickshaw, Movie tickets',
                  prefixIcon: Icon(Icons.label_outline),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('settings-quick-add-amount-input'),
                controller: _amountController,
                enabled: !widget.isUpdating,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  hintText: 'Optional',
                  prefixText: '৳ ',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: const ValueKey('settings-quick-add-account-dropdown'),
                initialValue: _accountId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'From account',
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                ),
                items: widget.accounts.map((item) {
                  return DropdownMenuItem(
                    value: item.account.id,
                    child: Text(
                      item.account.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
                onChanged: widget.isUpdating
                    ? null
                    : (value) => setState(() => _accountId = value),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: const ValueKey('settings-quick-add-category-dropdown'),
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  prefixIcon: Icon(Icons.sell_outlined),
                ),
                items: _categories.map((category) {
                  return DropdownMenuItem(
                    value: category,
                    child: Text(category, overflow: TextOverflow.ellipsis),
                  );
                }).toList(),
                onChanged: widget.isUpdating
                    ? null
                    : (value) => setState(() => _category = value),
              ),
              if (_formError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _formError!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_isEditing)
                    TextButton(
                      key: const ValueKey('settings-quick-add-cancel-edit'),
                      onPressed: widget.isUpdating ? null : _cancelEdit,
                      child: const Text('Cancel'),
                    ),
                  FilledButton.icon(
                    key: const ValueKey('settings-quick-add-submit'),
                    onPressed: widget.isUpdating || _categories.isEmpty
                        ? null
                        : _submit,
                    icon: widget.isUpdating
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(_isEditing ? Icons.check : Icons.add, size: 18),
                    label: Text(_isEditing ? 'Save changes' : 'Add shortcut'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (widget.shortcuts.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'No quick add shortcuts yet',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Column(
                  children: widget.shortcuts.map((shortcut) {
                    final match = widget.accounts.where(
                      (item) => item.account.id == shortcut.accountId,
                    );
                    final accountName = match.isEmpty
                        ? 'Unknown account'
                        : match.first.account.name;
                    final listed = widget.categories.any(shortcut.hasCategory);
                    final isEditingThis = _editingId == shortcut.id;
                    return Padding(
                      key: ValueKey('settings-quick-add-item-${shortcut.id}'),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                          border: isEditingThis
                              ? Border.all(color: _color.withValues(alpha: 0.5))
                              : null,
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.bolt_outlined, size: 18, color: _color),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    shortcut.subCategory,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    [
                                      listed
                                          ? shortcut.category
                                          : '${shortcut.category} (removed)',
                                      accountName,
                                      if (shortcut.amount != null)
                                        formatMoney(shortcut.amount!),
                                    ].join(' · '),
                                    overflow: TextOverflow.ellipsis,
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
                            IconButton(
                              key: ValueKey(
                                'settings-quick-add-edit-${shortcut.id}',
                              ),
                              tooltip: 'Edit',
                              onPressed: widget.isUpdating
                                  ? null
                                  : () => _startEdit(shortcut),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                            ),
                            IconButton(
                              key: ValueKey(
                                'settings-quick-add-delete-${shortcut.id}',
                              ),
                              tooltip: 'Delete',
                              onPressed: widget.isUpdating
                                  ? null
                                  : () => widget.onDelete(shortcut),
                              icon: const Icon(Icons.close, size: 18),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

String _amountInputText(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  return value.toString();
}
