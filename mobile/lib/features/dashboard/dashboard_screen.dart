import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_logger.dart';
import '../../core/date_times.dart';
import '../../core/error_messages.dart';
import '../../core/formatters.dart';
import '../../core/mimi_time.dart';
import '../../core/person_labels.dart';
import '../../data/app_update_checker.dart';
import '../../data/budget_status.dart';
import '../../data/cached_money_data_source.dart';
import '../../data/category_store.dart';
import '../../data/investment_summary.dart';
import '../../data/money_repository.dart';
import '../../data/reconcile.dart';
import '../../data/recurring.dart';
import '../../models/money_models.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/theme/transaction_colors.dart';
import '../../shared/widgets/app_dialogs.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_messages.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/aurora_background.dart';
import '../accounts/account_create_sheet.dart';
import '../accounts/account_edit_sheet.dart';
import '../accounts/account_types.dart';
import '../accounts/archived_accounts_screen.dart';
import '../analytics/analytics_sheet.dart';
import '../auth/sign_out.dart';
import '../budget/budget_entry_sheet.dart';
import '../investments/investment_detail_screen.dart';
import '../investments/investment_entry_sheets.dart';
import '../people/people_entry_sheets.dart';
import '../recurring/recurring_due_card.dart';
import '../recurring/recurring_entry_form.dart';
import '../recurring/recurring_rule_form.dart';
import '../recurring/recurring_screen.dart';
import '../settings/settings_sheet.dart';
import '../sync/unsynced_changes_screen.dart';
import '../transactions/transaction_entry_sheet.dart';

part 'activity_tab.dart';
part 'budget_tab.dart';
part 'dashboard_header.dart';
part 'dashboard_navigation.dart';
part 'dashboard_overview.dart';
part 'dashboard_shared.dart';
part 'dashboard_tab_content.dart';
part 'home_page.dart';
part 'investments_tab.dart';
part 'ledger_tab.dart';
part 'monthly_stats_panel.dart';
part 'quick_actions_sheet.dart';
part 'sync_status.dart';
part 'transaction_tile.dart';

/// The dashboard's pages, in the order of the bottom bar.
enum DashboardTab { home, activity, ledger, budget, investments }

enum ActivityMode { daily, monthly }

enum _QuickAction { income, expense, transfer, investment }

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.user,
    this.snapshotLoader,
    this.dataSource,
    this.updateChecker,
    this.signOut,
    this.clock,
  });

  final User user;
  final Future<DashboardSnapshot> Function()? snapshotLoader;
  final MoneyDataSource? dataSource;

  /// Defaults to asking GitHub Releases through [AppUpdateChecker].
  final Future<AppUpdateInfo?> Function()? updateChecker;

  /// Defaults to signing out of Supabase.
  final Future<void> Function()? signOut;

  /// Defaults to [DateTime.now]. Tests pass their own clock to cross
  /// midnight without waiting for it.
  final DateTime Function()? clock;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  late Future<DashboardSnapshot> _snapshotFuture;
  StreamSubscription<DashboardSnapshot>? _cacheSubscription;
  StreamSubscription<int>? _cacheStatusSubscription;
  final TextEditingController _activitySearchController =
      TextEditingController();
  bool _isMutating = false;
  DashboardTab _activeTab = DashboardTab.home;

  /// Each page as last built. Only the page on screen is built again when
  /// the dashboard rebuilds; the others keep their widgets (and so their
  /// scroll position) and are brought up to date when opened again. A page
  /// not opened yet isn't built at all.
  final Map<DashboardTab, Widget> _builtPages = {};

  /// Whether Home shows this month's details under the strip.
  bool _monthDetailsOpen = false;
  ActivityMode _activityMode = ActivityMode.daily;
  String _typeFilter = 'all';
  String _activityAccountFilter = 'all';
  String _activitySearchQuery = '';
  int _activityVisibleLimit = 100;
  // Null means "follow the clock": today, or this month. They're only set
  // when someone picks another day or month, so an app left open past
  // midnight or month end moves on with the date instead of staying on
  // yesterday.
  DateTime? _pinnedDay;
  DateTime? _pinnedActivityMonth;
  DateTime? _pinnedMonth;
  AppUpdateInfo? _updateInfo;

  // The update check runs when the dashboard opens, and again when the app
  // comes back from the background or is refreshed by hand, so a release
  // published while the app sat open is still offered. These keep it from
  // asking GitHub more than needed, and keep a dismissed build dismissed.
  DateTime? _lastUpdateCheck;
  bool _checkingForUpdate = false;
  int? _dismissedUpdateBuild;

  // Recurring entries (scripts/010_recurring.sql). Dates being added or
  // skipped right now; automatic dates already tried since the app opened,
  // so one that fails isn't retried on every rebuild; what was added
  // automatically, for the Due card's summary; and whether the user said
  // to add a long backlog of automatic entries.
  final Set<String> _recurringBusy = {};
  final Set<String> _recurringTried = {};
  List<String> _recurringAdded = const [];
  bool _recurringBacklogApproved = false;
  bool _recurringCatchingUp = false;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  DateTime get _selectedDay => _pinnedDay ?? _dateOnly(_now());

  DateTime get _selectedActivityMonth =>
      _pinnedActivityMonth ?? _monthOnly(_now());

  DateTime get _selectedMonth => _pinnedMonth ?? _monthOnly(_now());

  /// Pins [day], or follows the clock again when it's today.
  void _selectDay(DateTime day) {
    final date = _dateOnly(day);
    _pinnedDay = _isSameDay(date, _now()) ? null : date;
  }

  /// Pins [month] for the Monthly snapshot and Budget, or follows the clock
  /// again when it's this month.
  void _selectMonth(DateTime month) {
    final first = _monthOnly(month);
    _pinnedMonth = _isSameMonth(first, _now()) ? null : first;
  }

  /// Moves the Activity month only. The Monthly snapshot and Budget keep
  /// their own month: browsing old Activity used to move them silently, so
  /// the dashboard showed last month's totals without saying so.
  void _selectActivityMonth(DateTime month) {
    final first = _monthOnly(month);
    _pinnedActivityMonth = _isSameMonth(first, _now()) ? null : first;
  }

  void _changeMonth(int months) {
    final next = DateTime(_selectedMonth.year, _selectedMonth.month + months);
    if (next.isAfter(_monthOnly(_now()))) return;
    setState(() => _selectMonth(next));
  }

  MoneyDataSource get _dataSource =>
      widget.dataSource ?? MoneyRepository(Supabase.instance.client);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _snapshotFuture = _load();
    final dataSource = widget.dataSource;
    if (dataSource is CachedMoneyDataSource) {
      _cacheSubscription = dataSource.snapshots.listen((snapshot) {
        if (!mounted) return;
        setState(() {
          _snapshotFuture = Future<DashboardSnapshot>.value(snapshot);
        });
      });
      _cacheStatusSubscription = dataSource.statusChanges.listen((_) {
        if (mounted) setState(() {});
      });
    }
    _checkForUpdate();
    unawaited(MimiTime.instance.load());
  }

  /// How long after one update check coming back to the app checks again.
  static const _updateRecheckAfterResume = Duration(minutes: 30);

  /// How long after one update check a refresh by hand checks again.
  static const _updateRecheckAfterRefresh = Duration(minutes: 1);

  /// Asks for a newer release, unless one check is already running or the
  /// last one was less than [minInterval] ago. A failed check (offline)
  /// leaves any banner already shown as it is, and a build the user
  /// dismissed isn't offered again until a newer one comes out.
  Future<void> _checkForUpdate({Duration minInterval = Duration.zero}) async {
    if (_checkingForUpdate) return;
    final now = _now();
    final last = _lastUpdateCheck;
    if (last != null && now.difference(last) < minInterval) return;
    _checkingForUpdate = true;
    _lastUpdateCheck = now;
    try {
      final info =
          await (widget.updateChecker?.call() ??
              AppUpdateChecker().checkForUpdate());
      if (!mounted || info == null) return;
      if (info.buildNumber == _dismissedUpdateBuild) return;
      setState(() => _updateInfo = info);
    } catch (_) {
      // A background check that fails just shows nothing new.
    } finally {
      _checkingForUpdate = false;
    }
  }

  void _dismissUpdate() {
    setState(() {
      _dismissedUpdateBuild = _updateInfo?.buildNumber;
      _updateInfo = null;
    });
  }

  /// A refresh by hand: downloads the data again and asks for a newer
  /// release too.
  Future<void> _refreshByHand() {
    unawaited(_checkForUpdate(minInterval: _updateRecheckAfterRefresh));
    return _refresh(forceRemote: true);
  }

  Future<void> _launchUpdate(String url) async {
    final uri = Uri.parse(url);
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      _showSnack('Could not open the download link.');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cacheSubscription?.cancel();
    _cacheStatusSubscription?.cancel();
    _activitySearchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Today and this month are read from the clock when building, so
    // rebuild in case the date changed while the app was in the background.
    setState(() {});
    final dataSource = widget.dataSource;
    if (dataSource is CachedMoneyDataSource && dataSource.hasStaleData) {
      unawaited(_refresh());
    }
    unawaited(_checkForUpdate(minInterval: _updateRecheckAfterResume));
  }

  Future<DashboardSnapshot> _load() {
    return widget.snapshotLoader?.call() ?? _dataSource.fetchDashboard();
  }

  Future<void> _refresh({bool forceRemote = false}) async {
    if (!mounted) return;
    final cachedDataSource = widget.dataSource;
    final hasCachedSnapshot =
        cachedDataSource is CachedMoneyDataSource &&
        cachedDataSource.snapshot != null;
    final nextSnapshot =
        forceRemote && cachedDataSource is CachedMoneyDataSource
        ? cachedDataSource.refresh()
        : _load();

    if (!hasCachedSnapshot) {
      setState(() {
        _snapshotFuture = nextSnapshot;
      });
    }

    try {
      await nextSnapshot;
    } catch (_) {
      // FutureBuilder presents the retry state.
    }
  }

  /// Confirms a saved change straight away. The cache already shows it, so
  /// the full refresh runs in the background instead of freezing the
  /// dashboard until the whole history has downloaded again.
  void _refreshAfterMutation(String message) {
    if (!mounted) return;
    _showSavedSnack(message);
    unawaited(_refresh());
  }

  Future<void> _signOut() async {
    // Signing out removes this account's data from the phone, changes that
    // haven't synced included, so those are named first.
    final dataSource = widget.dataSource;
    final cached = dataSource is CachedMoneyDataSource ? dataSource : null;
    if (cached != null) {
      final message = unsyncedSignOutWarning(
        pending: cached.pendingMutationCount,
        failed: cached.failedMutationCount,
      );
      if (message != null) {
        final confirmed = await showAppDestructiveConfirmation(
          context: context,
          title: 'Sign out with unsynced changes?',
          message: message,
          confirmLabel: 'Sign out and delete',
          icon: Icons.cloud_off_outlined,
        );
        if (!confirmed) return;
      }
    }
    await signOutAndClearPhone(dataSource: cached, signOut: widget.signOut);
  }

  Future<void> _showEntrySheet(
    TransactionEntryKind kind,
    DashboardSnapshot snapshot,
  ) async {
    final saved = await showTransactionEntrySheet(
      context: context,
      kind: kind,
      accounts: snapshot.activeAccountBalances,
      dataSource: widget.dataSource,
      // A day picked on the dashboard (null while it follows today, so a
      // new entry keeps the current time).
      initialDate: _pinnedDay,
      // To warn when an expense takes its category over budget.
      budgets: snapshot.budgets,
      transactions: snapshot.transactions,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Transaction saved');
  }

  /// Opens an account's form; with [reconcile], ready to type the balance
  /// its bank or wallet app shows.
  Future<void> _showAccountSheet(
    DashboardSnapshot snapshot,
    AccountBalance accountBalance, {
    bool reconcile = false,
  }) async {
    final active = snapshot.activeAccountBalances;
    final dataSource = widget.dataSource;
    final result = await showAccountEditSheet(
      context: context,
      accountBalance: accountBalance,
      isOnlyActiveAccount:
          active.length == 1 &&
          active.first.account.id == accountBalance.account.id,
      dataSource: dataSource,
      // The balance a real one is compared with follows what the app
      // shows, so a refresh landing while the form is open is counted.
      snapshots: dataSource is CachedMoneyDataSource
          ? dataSource.snapshots
          : null,
      lastReconciledAt: lastReconciledAt(
        snapshot.transactions,
        accountBalance.account.id,
      ),
      startReconciling: reconcile,
    );

    if (!mounted || result == null) return;
    final name = accountBalance.account.name;
    if (result == AccountEditResult.alreadyMatched) {
      _showSnack('$name already matches. Nothing was saved.');
      return;
    }
    _refreshAfterMutation(switch (result) {
      AccountEditResult.saved => 'Account updated',
      AccountEditResult.archived => '$name archived',
      AccountEditResult.restored => '$name restored',
      AccountEditResult.reconciled => '$name reconciled',
      AccountEditResult.alreadyMatched => '$name already matches',
    });
  }

  Future<void> _showAddAccount(DashboardSnapshot snapshot) async {
    final saved = await showAccountCreateSheet(
      context: context,
      existingNames: [for (final account in snapshot.accounts) account.name],
      dataSource: widget.dataSource,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Account added');
  }

  Future<void> _showArchivedAccounts(DashboardSnapshot snapshot) {
    return showArchivedAccountsScreen(
      context: context,
      accounts: [
        for (final item in snapshot.accountBalances)
          if (item.account.archived) item,
      ],
      onRestored: (item) {
        _refreshAfterMutation('${item.account.name} restored');
      },
      dataSource: widget.dataSource,
    );
  }

  Future<void> _showAnalytics() async {
    try {
      final snapshot = await _snapshotFuture;
      if (!mounted) return;
      await showAnalyticsSheet(context: context, snapshot: snapshot);
    } catch (_) {
      if (!mounted) return;
      _showSnack('Analytics will open after dashboard data loads.');
    }
  }

  Future<void> _showSettings() async {
    var accounts = const <AccountBalance>[];
    try {
      accounts = (await _snapshotFuture).activeAccountBalances;
    } catch (_) {
      // Settings still opens without accounts; the quick-add section just
      // shows its "add an account first" notice in that case.
    }
    if (!mounted) return;
    final dataSource = widget.dataSource;
    await showSettingsSheet(
      context: context,
      email: widget.user.email,
      accounts: accounts,
      userId: widget.user.id,
      dataSource: dataSource is CachedMoneyDataSource ? dataSource : null,
    );
  }

  /// Everyone in the ledger, for forms that point out a name that's taken.
  Future<List<Person>> _knownPeople() async {
    try {
      return (await _snapshotFuture).people;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _showPersonSheet() async {
    final people = await _knownPeople();
    if (!mounted) return;
    final saved = await showPersonEntrySheet(
      context,
      dataSource: widget.dataSource,
      people: people,
    );
    if (!mounted || saved != true) return;
    _refreshAfterMutation('Person added');
  }

  Future<void> _showPersonEditSheet(Person person) async {
    final people = await _knownPeople();
    if (!mounted) return;
    final saved = await showPersonEditSheet(
      context: context,
      person: person,
      dataSource: widget.dataSource,
      people: people,
    );
    if (!mounted || saved != true) return;
    _refreshAfterMutation('Person updated');
  }

  Future<void> _showPersonHistorySheet(
    Person person,
    DashboardSnapshot snapshot,
  ) async {
    await showPersonHistorySheet(
      context: context,
      person: person,
      transactions: snapshot.transactions,
      people: snapshot.people,
    );
  }

  /// What [person] owes on net in the snapshot on screen: positive when they
  /// owe you, negative when you owe them.
  Future<double> _outstandingBalance(Person person) async {
    try {
      final snapshot = await _snapshotFuture;
      for (final entry in snapshot.ledgerEntries) {
        if (entry.person.id == person.id) return entry.netBalance;
      }
    } catch (_) {
      // No data on screen yet; treat as settled.
    }
    return 0;
  }

  Future<void> _deletePerson(Person person) async {
    // Deleting a person unlinks their loan transactions (people FK is
    // "on delete set null"), so an unsettled balance silently disappears
    // from the ledger. Say so, with the amount, before it happens.
    final balance = await _outstandingBalance(person);
    if (!mounted) return;
    final owed = balance.abs() >= 0.005;
    final amount = formatMoney(balance.abs());
    final confirmed = await showAppDestructiveConfirmation(
      context: context,
      title: 'Delete Person?',
      message: owed
          ? '${balance > 0 ? '${person.name} still owes you $amount' : 'You still owe ${person.name} $amount'}. '
                'Deleting them removes this from your ledger totals, and their '
                'loan transactions stay in Activity without a name. If it has '
                'been settled, record the repayment instead.'
          : 'Remove ${person.name} from the ledger? Their existing transactions will remain in Activity.',
      confirmLabel: owed ? 'Delete anyway' : 'Delete Person',
      icon: Icons.person_remove_outlined,
    );

    if (!mounted || !confirmed) return;

    setState(() => _isMutating = true);
    try {
      await _dataSource.deletePerson(person.id);
      if (!mounted) return;
      _refreshAfterMutation('Person deleted');
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not delete person. Please try again.');
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _showLoanSheet(
    LoanAction action,
    DashboardSnapshot snapshot, {
    String? personId,
  }) async {
    final saved = await showLoanEntrySheet(
      context: context,
      action: action,
      accounts: snapshot.activeAccountBalances,
      people: snapshot.people,
      initialPersonId: personId,
      transactions: snapshot.transactions,
      dataSource: widget.dataSource,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Loan entry saved');
  }

  Future<void> _showEditTransactionSheet(
    DashboardSnapshot snapshot,
    TransactionRecord transaction,
  ) async {
    final saved = await showEditTransactionSheet(
      context: context,
      transaction: transaction,
      accounts: snapshot.accountsForEditing(transaction),
      people: snapshot.people,
      dataSource: widget.dataSource,
      onRepeat: snapshot.recurringAvailable
          ? (formContext) => _repeatTransaction(formContext, transaction)
          : null,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Transaction updated');
  }

  /// Repeat this, from a saved entry's form: a recurring entry like it,
  /// from its next date on. Returns what the form says once it's saved.
  Future<String?> _repeatTransaction(
    BuildContext formContext,
    TransactionRecord transaction,
  ) async {
    DashboardSnapshot snapshot;
    try {
      snapshot = await _snapshotFuture;
    } catch (_) {
      return null;
    }
    if (!formContext.mounted) return null;
    final rule = await showRecurringRuleForm(
      context: formContext,
      accounts: snapshot.activeAccountBalances,
      dataSource: _recurringWriter,
      template: recurringTemplateFrom(transaction, today: _now()),
      clock: widget.clock,
    );
    if (rule == null) return null;
    unawaited(_refresh());
    final next = recurringNextDate(rule, from: rule.activeFrom);
    final when = next == null
        ? ''
        : ' Next: ${recurringDateLabel(next, _now())}.';
    return 'Repeats ${describeRecurringSchedule(rule).toLowerCase()}.$when '
        'Manage it from Recurring in the account menu.';
  }

  RecurringDataSource get _recurringWriter => recurringWriterFor(_dataSource);

  Future<void> _showRecurring(DashboardSnapshot snapshot) async {
    final changed = await showRecurringScreen(
      context: context,
      snapshot: snapshot,
      dataSource: _dataSource,
      clock: widget.clock,
    );
    if (!mounted || !changed) return;
    unawaited(_refresh());
  }

  Future<void> _showRecurringFromMenu() async {
    DashboardSnapshot snapshot;
    try {
      snapshot = await _snapshotFuture;
    } catch (_) {
      if (!mounted) return;
      _showSnack('Your data is still loading. Try again in a moment.');
      return;
    }
    if (!mounted) return;
    await _showRecurring(snapshot);
  }

  /// Adds the automatic recurring entries that are due, unless too many are
  /// waiting (the Due card asks first then). Waits for a current snapshot
  /// when one is on its way, so entries another phone already added aren't
  /// counted as new; adding one twice is impossible either way, since each
  /// date's entry has a fixed id.
  void _catchUpRecurring(DashboardSnapshot data, RecurringOverview overview) {
    if (_recurringCatchingUp || !data.recurringAvailable) return;
    if (overview.automatic.isEmpty) return;
    final source = widget.dataSource;
    if (source is CachedMoneyDataSource &&
        source.hasStaleData &&
        source.lastSyncError == null) {
      return;
    }
    if (overview.hasBacklog && !_recurringBacklogApproved) return;
    final due = [
      for (final item in overview.automatic)
        if (!_recurringTried.contains(item.key)) item,
    ];
    if (due.isEmpty) return;
    _recurringCatchingUp = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _addAutomatic(due));
  }

  Future<void> _addAutomatic(List<RecurringDue> due) async {
    final added = <String>[];
    try {
      for (final item in due) {
        if (!mounted) return;
        if (!_recurringTried.add(item.key)) continue;
        try {
          await _recurringWriter.addRecurringEntry(
            RecurringEntry.of(item.rule, item.date, now: _now()),
          );
          added.add(recurringEntryLabel(item.rule, item.rule.amount));
        } catch (error, stackTrace) {
          // Tried again the next time the app opens.
          AppLogger.error('Could not add a recurring entry', error, stackTrace);
          break;
        }
      }
    } finally {
      _recurringCatchingUp = false;
    }
    if (!mounted || added.isEmpty) return;
    setState(() => _recurringAdded = [..._recurringAdded, ...added]);
    unawaited(_refresh());
  }

  Future<void> _changeRecurring(
    RecurringDue item,
    Future<void> Function() change,
    String message,
  ) async {
    if (_recurringBusy.contains(item.key)) return;
    setState(() => _recurringBusy.add(item.key));
    try {
      await change();
      if (!mounted) return;
      _refreshAfterMutation(message);
    } catch (error) {
      if (!mounted) return;
      _showSnack('Could not save. ${friendlyErrorMessage(error)}');
    } finally {
      if (mounted) setState(() => _recurringBusy.remove(item.key));
    }
  }

  Future<void> _addRecurring(RecurringDue item) {
    return _changeRecurring(
      item,
      () => _recurringWriter.addRecurringEntry(
        RecurringEntry.of(item.rule, item.date, now: _now()),
      ),
      'Added ${recurringEntryLabel(item.rule, item.rule.amount)}',
    );
  }

  Future<void> _skipRecurring(RecurringDue item) {
    return _changeRecurring(
      item,
      () => _recurringWriter.skipRecurringDate(
        ruleId: item.rule.id,
        date: item.date,
      ),
      'Skipped ${item.rule.title} for ${formatShortDate(item.date)}',
    );
  }

  Future<void> _editRecurring(DashboardSnapshot data, RecurringDue item) async {
    final entry = await showRecurringEntryForm(
      context: context,
      due: item,
      accounts: data.activeAccountBalances,
      dataSource: _recurringWriter,
      clock: widget.clock,
    );
    if (!mounted || entry == null) return;
    _refreshAfterMutation(
      'Added ${recurringEntryLabel(item.rule, entry.amount)}',
    );
  }

  /// Skips every automatic entry held back as too many to add unasked.
  Future<void> _skipRecurringBacklog(List<RecurringDue> backlog) async {
    final keys = [for (final item in backlog) item.key];
    // Marked first, so they aren't added while the skips are saved.
    _recurringTried.addAll(keys);
    setState(() => _recurringBusy.addAll(keys));
    var skipped = 0;
    try {
      for (final item in backlog) {
        await _recurringWriter.skipRecurringDate(
          ruleId: item.rule.id,
          date: item.date,
        );
        skipped++;
      }
    } catch (error) {
      if (mounted) {
        _showSnack('Could not skip them all. ${friendlyErrorMessage(error)}');
      }
    } finally {
      if (mounted) setState(() => _recurringBusy.removeAll(keys));
    }
    if (!mounted || skipped == 0) return;
    _refreshAfterMutation('Skipped $skipped entries');
  }

  Future<void> _showBudgetSheet(DashboardSnapshot snapshot) async {
    final budgetRows = _budgetRowsForMonth(snapshot, _selectedMonth);
    final existingBudgets = {
      for (final budget in snapshot.budgets.where((budget) {
        return _isSameMonth(budget.month, _selectedMonth);
      }))
        budget.category: budget.amount,
    };

    final saved = await showBudgetEntrySheet(
      context: context,
      month: _selectedMonth,
      categories: budgetRows.map((row) => row.category).toList(),
      existingBudgets: existingBudgets,
      previousMonthBudgets: budgetsForMonth(
        snapshot.budgets,
        _previousMonth(_selectedMonth),
      ),
      transactions: snapshot.transactions,
      dataSource: widget.dataSource,
      fixedCategories: {
        for (final state in snapshot.recurringOverview(_now()).rules)
          if (state.runs && state.rule.type == 'expense') ?state.rule.category,
      },
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Budgets updated');
  }

  /// Gives the month on the Budget tab the budgets of the month before, in
  /// one tap. Offered only while the month has none of its own, so nothing
  /// is overwritten.
  Future<void> _copyLastMonthBudgets(DashboardSnapshot snapshot) async {
    final month = _selectedMonth;
    final previous = budgetsForMonth(snapshot.budgets, _previousMonth(month));
    if (previous.isEmpty ||
        budgetsForMonth(snapshot.budgets, month).isNotEmpty) {
      return;
    }

    setState(() => _isMutating = true);
    try {
      await _dataSource.saveBudgetChanges(month: month, changes: previous);
      if (!mounted) return;
      final count = previous.length;
      _refreshAfterMutation(
        'Copied $count budget${count == 1 ? '' : 's'} from '
        '${formatMonth(_previousMonth(month))}',
      );
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not copy the budgets. Please try again.');
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _showInvestmentEditSheet(Investment investment) async {
    final saved = await showInvestmentEditSheet(
      context: context,
      investment: investment,
      dataSource: widget.dataSource,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Investment updated');
  }

  /// Reopens a closed investment, or closes an active one (asking first,
  /// since its profit or loss then counts as final).
  Future<void> _setInvestmentStatus(
    Investment investment, {
    required bool active,
  }) async {
    final name = investment.name;
    if (!active) {
      final confirmed = await showAppConfirmation(
        context: context,
        title: 'Close $name?',
        message:
            'Its profit or loss becomes final and it moves to your closed '
            'investments. No money moves. You can reopen it later from its '
            'menu.',
        confirmLabel: 'Close investment',
        icon: Icons.lock_outline,
      );
      if (!mounted || !confirmed) return;
    }

    setState(() => _isMutating = true);
    try {
      await _dataSource.updateInvestment(
        investmentId: investment.id,
        status: active ? 'active' : 'closed',
      );
      if (!mounted) return;
      _refreshAfterMutation(active ? '$name reopened' : '$name closed');
    } catch (_) {
      if (!mounted) return;
      _showSnack(
        'Could not ${active ? 'reopen' : 'close'} $name. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _showInvestmentSheet(DashboardSnapshot snapshot) async {
    final saved = await showInvestmentEntrySheet(
      context: context,
      accounts: snapshot.activeAccountBalances,
      dataSource: widget.dataSource,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Investment created');
  }

  Future<void> _showInvestmentFundsSheet(
    DashboardSnapshot snapshot,
    Investment investment,
  ) async {
    final saved = await showInvestmentFundsSheet(
      context: context,
      investment: investment,
      accounts: snapshot.activeAccountBalances,
      dataSource: widget.dataSource,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Investment funds added');
  }

  Future<void> _showInvestmentReturnSheet(
    DashboardSnapshot snapshot, {
    Investment? investment,
  }) async {
    final activeInvestments = snapshot.investments
        .where((item) => item.status == 'active')
        .toList();
    final saved = await showInvestmentReturnSheet(
      context: context,
      investments: activeInvestments,
      accounts: snapshot.activeAccountBalances,
      selectedInvestment: investment,
      dataSource: widget.dataSource,
    );

    if (!mounted || saved != true) return;
    _refreshAfterMutation('Investment return recorded');
  }

  /// What an investment is worth today: a form, then the estimate shows on
  /// its card and its page. Never moves money.
  Future<void> _showInvestmentValueSheet(
    DashboardSnapshot snapshot,
    Investment investment,
  ) async {
    final current = await _currentSnapshot(snapshot);
    if (!mounted) return;
    final latest = _investmentIn(current, investment);
    final change = await showInvestmentValueSheet(
      context: context,
      summary: InvestmentSummary.of(latest, current.transactions),
      dataSource: investmentValueWriterFor(_dataSource),
      clock: widget.clock,
    );
    if (!mounted || change == null) return;
    _refreshAfterMutation(
      change == InvestmentValueChange.removed
          ? 'Value of ${latest.name} removed'
          : 'Value of ${latest.name} updated',
    );
  }

  /// One investment's page. Its buttons use the same forms and
  /// confirmations as the Invest tab; each gets the data on screen now, so
  /// an edit made a moment ago on the page is never undone by an older copy.
  Future<void> _showInvestmentDetail(
    DashboardSnapshot snapshot,
    Investment investment,
  ) {
    final source = widget.dataSource;
    return showInvestmentDetailScreen(
      context: context,
      investmentId: investment.id,
      snapshot: snapshot,
      updates: source is CachedMoneyDataSource ? source.snapshots : null,
      latest: () => _currentSnapshot(snapshot),
      actions: InvestmentDetailActions(
        addFunds: (item) async {
          final current = await _currentSnapshot(snapshot);
          if (!mounted) return;
          await _showInvestmentFundsSheet(
            current,
            _investmentIn(current, item),
          );
        },
        recordReturn: (item) async {
          final current = await _currentSnapshot(snapshot);
          if (!mounted) return;
          await _showInvestmentReturnSheet(
            current,
            investment: _investmentIn(current, item),
          );
        },
        updateValue: (item) => _showInvestmentValueSheet(snapshot, item),
        editDetails: (item) async {
          final current = await _currentSnapshot(snapshot);
          if (!mounted) return;
          await _showInvestmentEditSheet(_investmentIn(current, item));
        },
        setStatus: (item, active) async {
          final current = await _currentSnapshot(snapshot);
          if (!mounted) return;
          await _setInvestmentStatus(
            _investmentIn(current, item),
            active: active,
          );
        },
        delete: (item) async {
          final current = await _currentSnapshot(snapshot);
          if (!mounted) return false;
          return _deleteInvestment(_investmentIn(current, item), current);
        },
        editEntry: (entry) async {
          final current = await _currentSnapshot(snapshot);
          if (!mounted) return;
          await _showEditTransactionSheet(current, entry);
        },
        deleteEntry: _deleteTransaction,
      ),
    );
  }

  /// The data on screen now, or [fallback] while there's none.
  Future<DashboardSnapshot> _currentSnapshot(DashboardSnapshot fallback) async {
    try {
      return await _snapshotFuture;
    } catch (_) {
      return fallback;
    }
  }

  /// [investment] as [snapshot] has it (renamed or closed since), or as it
  /// was when it's no longer there.
  Investment _investmentIn(DashboardSnapshot snapshot, Investment investment) {
    for (final item in snapshot.investments) {
      if (item.id == investment.id) return item;
    }
    return investment;
  }

  /// Deletes [investment] and its entries after asking. True when it was
  /// deleted.
  Future<bool> _deleteInvestment(
    Investment investment,
    DashboardSnapshot snapshot,
  ) async {
    // Deleting an investment deletes its transactions too: money put in goes
    // back to the accounts it came from, and returns paid out disappear from
    // them. Say by how much before it happens.
    var invested = 0.0;
    var returned = 0.0;
    for (final transaction in snapshot.transactions) {
      if (transaction.investmentId != investment.id) continue;
      if (transaction.type == 'invest') invested += transaction.amount;
      if (transaction.type == 'invest_return') returned += transaction.amount;
    }
    final change = invested - returned;
    final amount = formatMoney(change.abs());
    final effect = change.abs() < 0.005
        ? "Account balances won't change."
        : change > 0
        ? 'Account balances will go up by $amount in total.'
        : 'Account balances will go down by $amount in total.';
    final name = investment.name;
    final confirmed = await showAppDestructiveConfirmation(
      context: context,
      title: 'Delete Investment?',
      message: 'This deletes $name and all of its transactions. $effect',
      confirmLabel: 'Delete Investment',
      icon: Icons.trending_down,
    );

    if (!mounted || !confirmed) return false;

    setState(() => _isMutating = true);
    try {
      await _dataSource.deleteInvestment(investment.id);
      if (!mounted) return true;
      _refreshAfterMutation('Investment deleted');
      return true;
    } catch (_) {
      if (!mounted) return false;
      _showSnack('Could not delete investment. Please try again.');
      return false;
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  Future<void> _pickActivityDay() async {
    final today = _dateOnly(_now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDay.isAfter(today) ? today : _selectedDay,
      firstDate: earliestPickableDate,
      lastDate: today,
    );

    if (!mounted || picked == null) return;
    setState(() {
      _selectDay(picked);
      _activityVisibleLimit = 100;
    });
  }

  Future<void> _pickActivityMonth() async {
    final nowMonth = _monthOnly(_now());
    final picked = await showDatePicker(
      context: context,
      helpText: 'Pick a month',
      initialDate: _selectedActivityMonth.isAfter(nowMonth)
          ? nowMonth
          : _selectedActivityMonth,
      firstDate: earliestPickableDate,
      lastDate: DateTime(nowMonth.year, nowMonth.month + 1, 0),
    );

    if (!mounted || picked == null) return;
    setState(() {
      _selectActivityMonth(picked);
      _activityVisibleLimit = 100;
    });
  }

  void _changeActivityDay(int days) {
    final today = _dateOnly(_now());
    final day = _selectedDay;
    final next = DateTime(day.year, day.month, day.day + days);
    if (next.isAfter(today)) return;
    setState(() {
      _selectDay(next);
      _activityVisibleLimit = 100;
    });
  }

  void _changeActivityMonth(int months) {
    final nowMonth = _monthOnly(_now());
    final next = DateTime(
      _selectedActivityMonth.year,
      _selectedActivityMonth.month + months,
    );
    if (next.isAfter(nowMonth)) return;
    setState(() {
      _selectActivityMonth(next);
      _activityVisibleLimit = 100;
    });
  }

  Future<void> _deleteTransaction(TransactionRecord transaction) async {
    // Deleting the return that closed an investment undoes the closing too:
    // it used to leave the investment closed with no way to reopen it.
    Investment? closed;
    try {
      closed = (await _snapshotFuture).investmentClosedBy(transaction);
    } catch (_) {
      // No data on screen yet; delete as usual.
    }
    if (!mounted) return;
    final reopen = closed;
    final confirmed = reopen == null
        ? await showAppDestructiveConfirmation(
            context: context,
            title: 'Delete Transaction?',
            message:
                'Remove this transaction? The affected account balance will update immediately.',
            confirmLabel: 'Delete Transaction',
          )
        : await showAppDestructiveConfirmation(
            context: context,
            title: 'Delete Return?',
            message:
                'This ${formatMoney(transaction.amount)} return closed '
                '${reopen.name}. Deleting it takes the money back out of its '
                'account and reopens ${reopen.name}.',
            confirmLabel: 'Delete and reopen',
          );

    if (!mounted || !confirmed) return;

    setState(() => _isMutating = true);
    try {
      await _dataSource.deleteTransaction(transaction.id);
      if (reopen == null) {
        _refreshAfterMutation('Transaction deleted');
        return;
      }
      try {
        await _dataSource.updateInvestment(
          investmentId: reopen.id,
          status: 'active',
        );
        _refreshAfterMutation('Return deleted and ${reopen.name} reopened');
      } catch (_) {
        _refreshAfterMutation(
          'Return deleted. Reopen ${reopen.name} from its menu on the '
          'Investments tab',
        );
      }
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not delete transaction. Refresh and try again.');
    } finally {
      if (mounted) setState(() => _isMutating = false);
    }
  }

  /// Confirms a change, and says so when it was kept on this phone to sync
  /// later because the server couldn't be reached.
  void _showSavedSnack(String message) {
    final dataSource = widget.dataSource;
    final queued =
        dataSource is CachedMoneyDataSource && dataSource.lastMutationQueued;
    _showSnack(
      queued
          ? '$message on this phone. It will sync when you are back online.'
          : message,
    );
  }

  void _showSnack(String message) => showAppMessage(context, message);

  void _changeTab(DashboardTab tab) {
    if (tab == _activeTab) return;
    setState(() => _activeTab = tab);
  }

  /// The sync icon's tap: failed changes open their review; otherwise a
  /// short explanation with a button to sync now.
  Future<void> _showSyncStatus(CachedMoneyDataSource source) async {
    final status = _SyncStatus.of(source);
    if (status.state == _SyncState.failed) {
      DashboardSnapshot? snapshot;
      try {
        snapshot = await _snapshotFuture;
      } catch (_) {
        // The review still opens; it names accounts without the data.
      }
      if (!mounted) return;
      await showUnsyncedChangesScreen(
        context: context,
        dataSource: source,
        snapshot: snapshot,
      );
      return;
    }
    final syncNow = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _SyncStatusSheet(status: status, now: _now()),
    );
    if (!mounted || syncNow != true) return;
    await _refreshByHand();
  }

  @override
  Widget build(BuildContext context) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final compact = viewportWidth < 360;
    final wide = viewportWidth >= 760;
    final contentPadding = compact
        ? 12.0
        : wide
        ? 24.0
        : 16.0;
    final fabRightInset = viewportWidth > 1120
        ? (viewportWidth - 1120) / 2
        : 0.0;
    final cached = widget.dataSource;

    return Scaffold(
      appBar: _DashboardTopBar(
        email: widget.user.email,
        compact: compact,
        showRefresh: viewportWidth >= 400,
        syncButton: cached is CachedMoneyDataSource
            ? _SyncStatusButton(
                status: _SyncStatus.of(cached),
                dense: compact,
                onPressed: () => _showSyncStatus(cached),
              )
            : null,
        onRefresh: () {
          _refreshByHand();
        },
        onAnalytics: _showAnalytics,
        onRecurring: _showRecurringFromMenu,
        onSettings: _showSettings,
        onSignOut: _signOut,
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: AuroraBackground()),
          Positioned.fill(
            child: AbsorbPointer(
              absorbing: _isMutating,
              child: FutureBuilder<DashboardSnapshot>(
                future: _snapshotFuture,
                builder: (context, snapshot) {
                  // Once we have data once, keep showing it through later
                  // background refreshes instead of flashing back to a
                  // loading placeholder while the new future settles.
                  if (!snapshot.hasData) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const _LoadingState();
                    }
                    if (snapshot.hasError) {
                      return _ErrorState(onRetry: _refresh);
                    }
                  }

                  final data = snapshot.requireData;
                  final recurring = data.recurringOverview(_now());
                  _catchUpRecurring(data, recurring);
                  final backlog =
                      recurring.hasBacklog && !_recurringBacklogApproved
                      ? recurring.automatic
                      : const <RecurringDue>[];
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final contentWidth = constraints.maxWidth > 1120
                          ? 1120.0
                          : constraints.maxWidth;
                      return Align(
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          key: const ValueKey('dashboard-content'),
                          width: contentWidth,
                          height: constraints.maxHeight,
                          child: _dashboardPages(
                            context,
                            data,
                            recurring: recurring,
                            backlog: backlog,
                            wide: wide,
                            contentPadding: contentPadding,
                            twoColumns: contentWidth >= 960,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
          if (_isMutating)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Semantics(
                label: 'Updating dashboard',
                child: const LinearProgressIndicator(
                  key: ValueKey('dashboard-mutation-progress'),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FutureBuilder<DashboardSnapshot>(
        future: _snapshotFuture,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const SizedBox.shrink();
          final data = snapshot.requireData;
          return Padding(
            padding: EdgeInsets.only(right: fabRightInset),
            child: FloatingActionButton(
              tooltip: 'Quick actions',
              onPressed: () => _showQuickActions(context, data),
              child: const Icon(Icons.add),
            ),
          );
        },
      ),
      bottomNavigationBar: wide
          ? null
          : _MobileDashboardNav(activeTab: _activeTab, onChanged: _changeTab),
    );
  }

  /// The pages: Home, Activity, Ledger, Budget and Invest, each with its
  /// own scroll view, kept alive in an [IndexedStack] so each one stays
  /// where it was scrolled while another is open. A wide screen has the
  /// page bar above them; a phone has it at the bottom.
  ///
  /// The pages are kept by the stack, not by PageStorage: a PageStorageKey
  /// on a page made every scroller inside it (the account row, the search
  /// box) share the page's saved offset, so the account row came back
  /// swiped to its end after Home was scrolled down and up again.
  Widget _dashboardPages(
    BuildContext context,
    DashboardSnapshot data, {
    required RecurringOverview recurring,
    required List<RecurringDue> backlog,
    required bool wide,
    required double contentPadding,
    required bool twoColumns,
  }) {
    // The bottom leaves room for the Quick actions button (56 + its 16
    // margin), so it doesn't cover the last row's amount and menu.
    final padding = EdgeInsets.fromLTRB(
      contentPadding,
      wide ? 20 : 16,
      contentPadding,
      wide ? 112 : 96,
    );
    final pages = [
      for (final tab in DashboardTab.values)
        if (tab == _activeTab)
          _builtPages[tab] = _DashboardPage(
            key: ValueKey('dashboard-page-${tab.name}'),
            onRefresh: _refreshByHand,
            padding: padding,
            slivers: _pageSlivers(
              tab,
              data,
              recurring: recurring,
              backlog: backlog,
              twoColumns: twoColumns,
            ),
          )
        else
          _builtPages[tab] ?? const SizedBox.shrink(),
    ];
    final stack = _PageFadeIn(
      tab: _activeTab,
      child: IndexedStack(
        index: _activeTab.index,
        sizing: StackFit.expand,
        children: pages,
      ),
    );
    return Column(
      children: [
        if (wide)
          Padding(
            padding: EdgeInsets.fromLTRB(contentPadding, 16, contentPadding, 0),
            child: _DashboardTabBar(
              activeTab: _activeTab,
              onChanged: _changeTab,
            ),
          ),
        // In this Column on phones too, so the pages, and where each one
        // is scrolled, carry over when the screen turns wide or narrow.
        Expanded(child: stack),
      ],
    );
  }

  List<Widget> _pageSlivers(
    DashboardTab tab,
    DashboardSnapshot data, {
    required RecurringOverview recurring,
    required List<RecurringDue> backlog,
    required bool twoColumns,
  }) {
    return switch (tab) {
      DashboardTab.home => _homeSlivers(
        data,
        recurring: recurring,
        backlog: backlog,
        twoColumns: twoColumns,
      ),
      DashboardTab.activity => [
        _ActivityTab(
          snapshot: data,
          view: _activityView(),
          actions: _activityActions(data),
        ),
      ],
      DashboardTab.ledger => [
        _TabBox(child: _ledgerTab(data, _ledgerActions(data))),
      ],
      DashboardTab.budget => [
        _TabBox(child: _budgetTab(data, _budgetActions(data))),
      ],
      DashboardTab.investments => [
        _TabBox(child: _investmentsTab(data, _investmentActions(data))),
      ],
    };
  }

  Widget _ledgerTab(DashboardSnapshot data, _LedgerActions actions) {
    return _LedgerTab(
      snapshot: data,
      onAddPerson: actions.onAddPerson,
      onLoanAction: actions.onLoanAction,
      onViewPerson: actions.onViewPerson,
      onEditPerson: actions.onEditPerson,
      onDeletePerson: actions.onDeletePerson,
    );
  }

  Widget _budgetTab(DashboardSnapshot data, _BudgetActions actions) {
    return _BudgetTab(
      snapshot: data,
      selectedMonth: _selectedMonth,
      onPreviousMonth: actions.onPreviousMonth,
      onNextMonth: actions.onNextMonth,
      onSetBudgets: actions.onSetBudgets,
      onCopyLastMonth: actions.onCopyLastMonth,
    );
  }

  Widget _investmentsTab(DashboardSnapshot data, _InvestmentActions actions) {
    return _InvestmentsTab(
      snapshot: data,
      onNewInvestment: actions.onNewInvestment,
      onAddFunds: actions.onAddFunds,
      onRecordReturn: actions.onRecordReturn,
      onEdit: actions.onEdit,
      onSetStatus: actions.onSetStatus,
      onDelete: actions.onDelete,
      onOpen: actions.onOpen,
      onUpdateValue: actions.onUpdateValue,
    );
  }

  /// Home, top to bottom: notices that apply now, the greeting with the
  /// Mimi-time box, the balance card with the accounts, today's and this
  /// month's figures (with the month's details under them when opened),
  /// then the latest entries. A wide screen puts the entries beside the
  /// cards instead of under them.
  List<Widget> _homeSlivers(
    DashboardSnapshot data, {
    required RecurringOverview recurring,
    required List<RecurringDue> backlog,
    required bool twoColumns,
  }) {
    final now = _now();
    final today = _dateOnly(now);
    final month = _monthOnly(now);
    final balance = _BalanceCard(
      snapshot: data,
      onEditAccount: (item) {
        _showAccountSheet(data, item);
      },
      onReconcileAccount: (item) {
        _showAccountSheet(data, item, reconcile: true);
      },
      onAddAccount: () => _showAddAccount(data),
      onShowArchived: () {
        _showArchivedAccounts(data);
      },
    );
    final strip = _TodayMonthStrip(
      month: month,
      today: _periodTotals(
        data,
        today,
        DateTime(today.year, today.month, today.day + 1),
      ),
      thisMonth: _periodTotals(
        data,
        month,
        DateTime(month.year, month.month + 1),
      ),
      detailsOpen: _monthDetailsOpen,
      onToggleDetails: () {
        setState(() => _monthDetailsOpen = !_monthDetailsOpen);
      },
    );
    final cards = <Widget>[
      balance,
      const SizedBox(height: 14),
      strip,
      if (_monthDetailsOpen) ...[
        const SizedBox(height: 10),
        _MonthlyStatsPanel(
          key: const ValueKey('home-month-details'),
          snapshot: data,
          selectedMonth: _selectedMonth,
          today: now,
          onPrevious: () => _changeMonth(-1),
          onNext: () => _changeMonth(1),
        ),
      ],
    ];
    final recent = _RecentActivity(
      snapshot: data,
      onSeeAll: () => _changeTab(DashboardTab.activity),
      onEdit: (transaction) {
        _showEditTransactionSheet(data, transaction);
      },
      onDelete: _deleteTransaction,
    );

    return [
      SliverList.list(
        children: [
          ..._homeNotices(
            context,
            data,
            recurring: recurring,
            backlog: backlog,
          ),
          ValueListenableBuilder<bool>(
            valueListenable: MimiTime.instance.enabled,
            builder: (context, on, _) {
              if (on) {
                return _MimiTimeToggle(
                  on: true,
                  onChanged: MimiTime.instance.setEnabled,
                );
              }
              return LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    Expanded(
                      child: _HomeGreeting(email: widget.user.email, now: now),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.6,
                      ),
                      child: _MimiTimeToggle(
                        on: false,
                        onChanged: MimiTime.instance.setEnabled,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          if (twoColumns)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: cards,
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(flex: 6, child: recent),
              ],
            )
          else ...[
            ...cards,
            const SizedBox(height: 20),
            recent,
          ],
        ],
      ),
    ];
  }

  /// Home's notices, shown only while they apply: a newer build to
  /// install, changes the server refused (the one sync notice left; the
  /// rest is the icon in the top bar), and recurring entries that are due.
  List<Widget> _homeNotices(
    BuildContext context,
    DashboardSnapshot data, {
    required RecurringOverview recurring,
    required List<RecurringDue> backlog,
  }) {
    final cachedDataSource = widget.dataSource;
    return [
      if (_updateInfo case final update?) ...[
        _UpdateBanner(
          onUpdate: () => _launchUpdate(update.downloadUrl),
          onDismiss: _dismissUpdate,
        ),
        const SizedBox(height: 12),
      ],
      if (cachedDataSource is CachedMoneyDataSource &&
          cachedDataSource.failedMutationCount > 0) ...[
        AppInlineNotice(
          icon: Icons.error_outline,
          color: context.palette.rose,
          message:
              '${cachedDataSource.failedMutationCount} change${cachedDataSource.failedMutationCount == 1 ? '' : 's'} could not be saved.',
          actionLabel: 'Review',
          onAction: () => showUnsyncedChangesScreen(
            context: context,
            dataSource: cachedDataSource,
            snapshot: data,
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (RecurringDueCard.hasContent(
        reminders: recurring.reminders,
        added: _recurringAdded,
        backlog: backlog,
      )) ...[
        RecurringDueCard(
          reminders: recurring.reminders,
          today: _dateOnly(_now()),
          busyKeys: _recurringBusy,
          onAdd: _addRecurring,
          onEdit: (item) => _editRecurring(data, item),
          onSkip: _skipRecurring,
          onManage: () => _showRecurring(data),
          added: _recurringAdded,
          onDismissAdded: () => setState(() => _recurringAdded = const []),
          backlog: backlog,
          onAddBacklog: () => setState(() => _recurringBacklogApproved = true),
          onSkipBacklog: () => _skipRecurringBacklog(backlog),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }

  _ActivityView _activityView() {
    return _ActivityView(
      mode: _activityMode,
      selectedDay: _selectedDay,
      selectedMonth: _selectedActivityMonth,
      typeFilter: _typeFilter,
      accountFilter: _activityAccountFilter,
      searchController: _activitySearchController,
      searchQuery: _activitySearchQuery,
      visibleLimit: _activityVisibleLimit,
    );
  }

  _ActivityActions _activityActions(DashboardSnapshot data) {
    return _ActivityActions(
      onLoadMore: () => setState(() => _activityVisibleLimit += 100),
      onModeChanged: (value) => setState(() {
        _activityMode = value;
        _activityVisibleLimit = 100;
      }),
      onPreviousDay: () => _changeActivityDay(-1),
      onNextDay: () => _changeActivityDay(1),
      onPickDay: _pickActivityDay,
      onToday: () => setState(() {
        _pinnedDay = null;
        _activityVisibleLimit = 100;
      }),
      onPreviousMonth: () => _changeActivityMonth(-1),
      onNextMonth: () => _changeActivityMonth(1),
      onPickMonth: _pickActivityMonth,
      onTypeFilterChanged: (value) => setState(() {
        _typeFilter = value;
        _activityVisibleLimit = 100;
      }),
      onAccountFilterChanged: (value) {
        setState(() {
          _activityAccountFilter = value;
          _activityVisibleLimit = 100;
        });
      },
      onSearchChanged: (value) {
        setState(() {
          _activitySearchQuery = value;
          _activityVisibleLimit = 100;
        });
      },
      onClearSearch: () {
        _activitySearchController.clear();
        setState(() {
          _activitySearchQuery = '';
          _activityVisibleLimit = 100;
        });
      },
      onEditTransaction: (transaction) {
        _showEditTransactionSheet(data, transaction);
      },
      onDeleteTransaction: _deleteTransaction,
    );
  }

  _LedgerActions _ledgerActions(DashboardSnapshot data) {
    return _LedgerActions(
      onAddPerson: _showPersonSheet,
      onLoanAction: (action, personId) {
        _showLoanSheet(action, data, personId: personId);
      },
      onViewPerson: (person) {
        _showPersonHistorySheet(person, data);
      },
      onEditPerson: _showPersonEditSheet,
      onDeletePerson: _deletePerson,
    );
  }

  _BudgetActions _budgetActions(DashboardSnapshot data) {
    return _BudgetActions(
      onPreviousMonth: () => _changeMonth(-1),
      onNextMonth: () => _changeMonth(1),
      onSetBudgets: () => _showBudgetSheet(data),
      onCopyLastMonth: () => _copyLastMonthBudgets(data),
    );
  }

  _InvestmentActions _investmentActions(DashboardSnapshot data) {
    return _InvestmentActions(
      onNewInvestment: () => _showInvestmentSheet(data),
      onAddFunds: (investment) {
        _showInvestmentFundsSheet(data, investment);
      },
      onRecordReturn: (investment) {
        _showInvestmentReturnSheet(data, investment: investment);
      },
      onEdit: (investment) {
        _showInvestmentEditSheet(investment);
      },
      onSetStatus: (investment, active) {
        _setInvestmentStatus(investment, active: active);
      },
      onDelete: (investment) {
        _deleteInvestment(investment, data);
      },
      onOpen: (investment) {
        _showInvestmentDetail(data, investment);
      },
      onUpdateValue: (investment) {
        _showInvestmentValueSheet(data, investment);
      },
    );
  }

  Future<void> _showQuickActions(
    BuildContext sheetContext,
    DashboardSnapshot snapshot,
  ) async {
    final action = await showModalBottomSheet<_QuickAction>(
      context: sheetContext,
      useSafeArea: true,
      // Its own height, not the default cap of 9/16 of the screen, which
      // cut off New Investment on a 568pt-tall phone.
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _QuickActionsSheet(
          onIncome: () => Navigator.of(context).pop(_QuickAction.income),
          onExpense: () => Navigator.of(context).pop(_QuickAction.expense),
          onTransfer: () => Navigator.of(context).pop(_QuickAction.transfer),
          onInvestment: () =>
              Navigator.of(context).pop(_QuickAction.investment),
        );
      },
    );

    if (!mounted || action == null) return;

    switch (action) {
      case _QuickAction.income:
        await _showEntrySheet(TransactionEntryKind.income, snapshot);
      case _QuickAction.expense:
        await _showEntrySheet(TransactionEntryKind.expense, snapshot);
      case _QuickAction.transfer:
        await _showEntrySheet(TransactionEntryKind.transfer, snapshot);
      case _QuickAction.investment:
        await _showInvestmentSheet(snapshot);
    }
  }
}
