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

enum DashboardTab { activity, ledger, budget, investments }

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
  final GlobalKey _tabContentKey = GlobalKey();
  bool _isMutating = false;
  DashboardTab _activeTab = DashboardTab.activity;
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

  Future<void> _checkForUpdate() async {
    final info =
        await (widget.updateChecker?.call() ??
            AppUpdateChecker().checkForUpdate());
    if (!mounted || info == null) return;
    setState(() => _updateInfo = info);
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

  void _changeTab(DashboardTab tab, {bool reveal = false}) {
    setState(() => _activeTab = tab);
    if (!reveal) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tabContext = _tabContentKey.currentContext;
      if (!mounted || tabContext == null) return;
      Scrollable.ensureVisible(
        tabContext,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: 0.02,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cachedDataSource = widget.dataSource;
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

    return Scaffold(
      appBar: _DashboardTopBar(
        email: widget.user.email,
        compact: compact,
        onRefresh: () {
          _refresh(forceRemote: true);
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
                          child: RefreshIndicator(
                            onRefresh: () => _refresh(forceRemote: true),
                            child: ListView(
                              key: const ValueKey('dashboard-scroll-view'),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              // The bottom leaves room for the Quick actions
                              // button (56 + its 16 margin), so it doesn't
                              // cover the last row's amount and menu.
                              padding: EdgeInsets.fromLTRB(
                                contentPadding,
                                wide ? 24 : 16,
                                contentPadding,
                                wide ? 112 : 96,
                              ),
                              children: [
                                if (_updateInfo case final update?) ...[
                                  _UpdateBanner(
                                    onUpdate: () =>
                                        _launchUpdate(update.downloadUrl),
                                    onDismiss: () =>
                                        setState(() => _updateInfo = null),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (cachedDataSource is CachedMoneyDataSource &&
                                    cachedDataSource.failedMutationCount >
                                        0) ...[
                                  AppInlineNotice(
                                    icon: Icons.error_outline,
                                    color: AppTheme.neonRose,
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
                                if (cachedDataSource is CachedMoneyDataSource &&
                                    cachedDataSource.pendingMutationCount >
                                        0) ...[
                                  AppInlineNotice(
                                    icon: Icons.cloud_upload_outlined,
                                    message:
                                        '${cachedDataSource.pendingMutationCount} change${cachedDataSource.pendingMutationCount == 1 ? '' : 's'} waiting to sync.',
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (cachedDataSource is CachedMoneyDataSource &&
                                    cachedDataSource.lastSyncError != null) ...[
                                  const AppInlineNotice(
                                    icon: Icons.cloud_off_outlined,
                                    message:
                                        'Showing saved data. We will sync again when the connection returns.',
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
                                    onEdit: (item) =>
                                        _editRecurring(data, item),
                                    onSkip: _skipRecurring,
                                    onManage: () => _showRecurring(data),
                                    added: _recurringAdded,
                                    onDismissAdded: () => setState(
                                      () => _recurringAdded = const [],
                                    ),
                                    backlog: backlog,
                                    onAddBacklog: () => setState(
                                      () => _recurringBacklogApproved = true,
                                    ),
                                    onSkipBacklog: () =>
                                        _skipRecurringBacklog(backlog),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                ValueListenableBuilder<bool>(
                                  valueListenable: MimiTime.instance.enabled,
                                  builder: (context, on, _) => _MimiTimeToggle(
                                    on: on,
                                    onChanged: MimiTime.instance.setEnabled,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                _DashboardOverview(
                                  snapshot: data,
                                  email: widget.user.email,
                                  onEditAccount: (item) {
                                    _showAccountSheet(data, item);
                                  },
                                  onReconcileAccount: (item) {
                                    _showAccountSheet(
                                      data,
                                      item,
                                      reconcile: true,
                                    );
                                  },
                                  onAddAccount: () => _showAddAccount(data),
                                  onShowArchived: () {
                                    _showArchivedAccounts(data);
                                  },
                                ),
                                SizedBox(height: wide ? 20 : 16),
                                _MonthlyStatsPanel(
                                  snapshot: data,
                                  selectedMonth: _selectedMonth,
                                  onPrevious: () => _changeMonth(-1),
                                  onNext: () => _changeMonth(1),
                                ),
                                SizedBox(height: wide ? 20 : 16),
                                if (wide) ...[
                                  _DashboardTabBar(
                                    activeTab: _activeTab,
                                    onChanged: _changeTab,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                KeyedSubtree(
                                  key: _tabContentKey,
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 220),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    child: KeyedSubtree(
                                      key: ValueKey(_activeTab),
                                      child: _DashboardTabContent(
                                        activeTab: _activeTab,
                                        snapshot: data,
                                        activityMode: _activityMode,
                                        selectedDay: _selectedDay,
                                        selectedActivityMonth:
                                            _selectedActivityMonth,
                                        typeFilter: _typeFilter,
                                        activityAccountFilter:
                                            _activityAccountFilter,
                                        activitySearchController:
                                            _activitySearchController,
                                        activitySearchQuery:
                                            _activitySearchQuery,
                                        activityVisibleLimit:
                                            _activityVisibleLimit,
                                        onLoadMoreActivity: () => setState(
                                          () => _activityVisibleLimit += 100,
                                        ),
                                        onActivityModeChanged: (value) =>
                                            setState(() {
                                              _activityMode = value;
                                              _activityVisibleLimit = 100;
                                            }),
                                        onPreviousActivityDay: () =>
                                            _changeActivityDay(-1),
                                        onNextActivityDay: () =>
                                            _changeActivityDay(1),
                                        onPickActivityDay: _pickActivityDay,
                                        onTodayActivity: () => setState(() {
                                          _pinnedDay = null;
                                          _activityVisibleLimit = 100;
                                        }),
                                        onPreviousActivityMonth: () =>
                                            _changeActivityMonth(-1),
                                        onNextActivityMonth: () =>
                                            _changeActivityMonth(1),
                                        onPickActivityMonth: _pickActivityMonth,
                                        onTypeFilterChanged: (value) =>
                                            setState(() {
                                              _typeFilter = value;
                                              _activityVisibleLimit = 100;
                                            }),
                                        onActivityAccountFilterChanged:
                                            (value) {
                                              setState(() {
                                                _activityAccountFilter = value;
                                                _activityVisibleLimit = 100;
                                              });
                                            },
                                        onActivitySearchChanged: (value) {
                                          setState(() {
                                            _activitySearchQuery = value;
                                            _activityVisibleLimit = 100;
                                          });
                                        },
                                        onClearActivitySearch: () {
                                          _activitySearchController.clear();
                                          setState(() {
                                            _activitySearchQuery = '';
                                            _activityVisibleLimit = 100;
                                          });
                                        },
                                        onEditTransaction: (transaction) {
                                          _showEditTransactionSheet(
                                            data,
                                            transaction,
                                          );
                                        },
                                        onDeleteTransaction: _deleteTransaction,
                                        onAddPerson: _showPersonSheet,
                                        onLoanAction: (action, personId) {
                                          _showLoanSheet(
                                            action,
                                            data,
                                            personId: personId,
                                          );
                                        },
                                        onViewPerson: (person) {
                                          _showPersonHistorySheet(person, data);
                                        },
                                        onEditPerson: _showPersonEditSheet,
                                        onDeletePerson: _deletePerson,
                                        selectedBudgetMonth: _selectedMonth,
                                        onPreviousBudgetMonth: () =>
                                            _changeMonth(-1),
                                        onNextBudgetMonth: () =>
                                            _changeMonth(1),
                                        onOpenBudget: () =>
                                            _showBudgetSheet(data),
                                        onCopyLastMonthBudgets: () =>
                                            _copyLastMonthBudgets(data),
                                        onNewInvestment: () =>
                                            _showInvestmentSheet(data),
                                        onAddInvestmentFunds: (investment) {
                                          _showInvestmentFundsSheet(
                                            data,
                                            investment,
                                          );
                                        },
                                        onRecordInvestmentReturn: (investment) {
                                          _showInvestmentReturnSheet(
                                            data,
                                            investment: investment,
                                          );
                                        },
                                        onEditInvestment: (investment) {
                                          _showInvestmentEditSheet(investment);
                                        },
                                        onSetInvestmentStatus:
                                            (investment, active) {
                                              _setInvestmentStatus(
                                                investment,
                                                active: active,
                                              );
                                            },
                                        onDeleteInvestment: (investment) {
                                          _deleteInvestment(investment, data);
                                        },
                                        onOpenInvestment: (investment) {
                                          _showInvestmentDetail(
                                            data,
                                            investment,
                                          );
                                        },
                                        onUpdateInvestmentValue: (investment) {
                                          _showInvestmentValueSheet(
                                            data,
                                            investment,
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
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
          : _MobileDashboardNav(
              activeTab: _activeTab,
              onChanged: (tab) => _changeTab(tab, reveal: true),
            ),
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

class _DashboardOverview extends StatelessWidget {
  const _DashboardOverview({
    required this.snapshot,
    required this.email,
    required this.onEditAccount,
    required this.onReconcileAccount,
    required this.onAddAccount,
    required this.onShowArchived,
  });

  final DashboardSnapshot snapshot;
  final String? email;
  final ValueChanged<AccountBalance> onEditAccount;
  final ValueChanged<AccountBalance> onReconcileAccount;
  final VoidCallback onAddAccount;
  final VoidCallback onShowArchived;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        final shown = snapshot.shownAccountBalances;
        final archived = snapshot.accounts.where((item) => item.archived);
        final accounts = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SectionTitle(
              title: 'Your accounts',
              actionLabel: '${shown.length}',
              trailing: TextButton.icon(
                key: const ValueKey('add-account-button'),
                onPressed: onAddAccount,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add'),
              ),
            ),
            const SizedBox(height: 10),
            _AccountGrid(
              accounts: shown,
              onEdit: onEditAccount,
              onReconcile: onReconcileAccount,
              onAdd: onAddAccount,
            ),
            if (archived.isNotEmpty) ...[
              const SizedBox(height: 6),
              TextButton.icon(
                key: const ValueKey('archived-accounts-button'),
                onPressed: onShowArchived,
                icon: const Icon(Icons.archive_outlined),
                label: Text('Archived accounts (${archived.length})'),
              ),
            ],
          ],
        );

        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 352,
                child: _WelcomeBalanceCard(snapshot: snapshot, email: email),
              ),
              const SizedBox(width: 20),
              Expanded(child: accounts),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _WelcomeBalanceCard(snapshot: snapshot, email: email),
            const SizedBox(height: 18),
            accounts,
          ],
        );
      },
    );
  }
}

class _WelcomeBalanceCard extends StatelessWidget {
  const _WelcomeBalanceCard({required this.snapshot, required this.email});

  final DashboardSnapshot snapshot;
  final String? email;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final greeting = now.hour < 12
        ? 'Good morning'
        : now.hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final rawName = email?.split('@').first.trim();
    final displayName = rawName == null || rawName.isEmpty ? 'there' : rawName;

    return Container(
      constraints: const BoxConstraints(minHeight: 216),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F1A2E), Color(0xFF162447), Color(0xFF0D1220)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.glassBorderStrong),
        boxShadow: [
          BoxShadow(
            color: AppTheme.neonEmerald.withValues(alpha: 0.16),
            blurRadius: 40,
            spreadRadius: -6,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: AppTheme.neonViolet.withValues(alpha: 0.14),
            blurRadius: 36,
            spreadRadius: -10,
            offset: const Offset(-10, -6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$greeting, $displayName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      DateFormat('EEEE, MMM d').format(now),
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.58),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppTheme.neonEmerald.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.neonEmerald.withValues(alpha: 0.32),
                  ),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: AppTheme.neonEmerald,
                  size: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            'TOTAL BALANCE',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Colors.white.withValues(alpha: 0.58),
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: _AnimatedMoney(
                value: snapshot.totalBalance,
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Divider(color: Colors.white.withValues(alpha: 0.12), height: 1),
          const SizedBox(height: 15),
          Row(
            children: [
              Expanded(
                child: _HeaderMetric(
                  label: 'Money in',
                  value: snapshot.monthIncome,
                  color: AppTheme.neonEmerald,
                  icon: Icons.south_west,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HeaderMetric(
                  label: 'Money out',
                  value: snapshot.monthExpense,
                  color: AppTheme.neonRose,
                  icon: Icons.north_east,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeaderMetric extends StatelessWidget {
  const _HeaderMetric({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final double value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 16),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.56),
                  ),
                ),
                _AnimatedMoney(
                  value: value,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.actionLabel, this.trailing});

  final String title;
  final String? actionLabel;

  /// Shown after the count, such as an Add button.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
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
              color: AppTheme.neonEmerald.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: AppTheme.neonEmerald.withValues(alpha: 0.3),
              ),
            ),
            child: Text(
              actionLabel!,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppTheme.neonEmerald,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        if (trailing != null) ...[const SizedBox(width: 4), trailing!],
      ],
    );
  }
}

class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({
    required this.title,
    required this.meta,
    required this.icon,
    required this.color,
  });

  final String title;
  final String meta;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccountGrid extends StatelessWidget {
  const _AccountGrid({
    required this.accounts,
    required this.onEdit,
    required this.onReconcile,
    required this.onAdd,
  });

  final List<AccountBalance> accounts;
  final ValueChanged<AccountBalance> onEdit;
  final ValueChanged<AccountBalance> onReconcile;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    if (accounts.isEmpty) {
      return AppEmptyState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'No accounts found',
        message: 'Add cash, bKash, Nagad, a card or a bank account to start.',
        actionLabel: 'Add Account',
        onAction: onAdd,
        compact: true,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 520
            ? 3
            : constraints.maxWidth >= 320
            ? 2
            : 1;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: accounts.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            mainAxisExtent: columns == 1 ? 126 : 154,
          ),
          itemBuilder: (context, index) {
            return FadeSlideIn(
              index: index,
              child: _AccountCard(
                item: accounts[index],
                onEdit: onEdit,
                onReconcile: onReconcile,
              ),
            );
          },
        );
      },
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.item,
    required this.onEdit,
    required this.onReconcile,
  });

  final AccountBalance item;
  final ValueChanged<AccountBalance> onEdit;

  /// Opens the form ready to type the real balance (the card itself opens
  /// it for editing).
  final ValueChanged<AccountBalance> onReconcile;

  @override
  Widget build(BuildContext context) {
    final color = accountTypeColor(item.account.type);
    final icon = accountTypeIcon(item.account.type);

    return Semantics(
      button: true,
      label: 'Edit account ${item.account.name}',
      child: PressableScale(
        child: Container(
          key: ValueKey('account-card-${item.account.id}'),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppTheme.nebula,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: color.withValues(alpha: 0.28)),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.14),
                blurRadius: 22,
                spreadRadius: -6,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: InkWell(
            onTap: () => onEdit(item),
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [color, color.withValues(alpha: 0.2)],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 15, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(icon, color: color, size: 19),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.account.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                Text(
                                  [
                                    accountTypeLabel(item.account.type),
                                    // Shown only while it still holds money.
                                    if (item.account.archived) 'archived',
                                  ].join(' · ').toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                        letterSpacing: 0.6,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            key: ValueKey(
                              'account-reconcile-${item.account.id}',
                            ),
                            tooltip: 'Reconcile balance',
                            onPressed: () => onReconcile(item),
                            icon: const Icon(Icons.fact_check_outlined),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        'Available',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      _AnimatedMoney(
                        value: item.balance,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: item.balance < 0 ? AppTheme.neonRose : color,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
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

class _MonthlyStatsPanel extends StatelessWidget {
  const _MonthlyStatsPanel({
    required this.snapshot,
    required this.selectedMonth,
    required this.onPrevious,
    required this.onNext,
  });

  final DashboardSnapshot snapshot;
  final DateTime selectedMonth;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final monthStart = DateTime(selectedMonth.year, selectedMonth.month);
    final monthTransactions = snapshot.transactions.where((transaction) {
      final date = transaction.displayDate;
      return date.year == selectedMonth.year &&
          date.month == selectedMonth.month;
    }).toList();

    // Balance adjustments aren't money earned or spent, so they're left out
    // here. They still count in the opening balance below.
    final income = monthTransactions
        .where((transaction) => transaction.countsAsIncome)
        .fold<double>(0, (total, transaction) => total + transaction.amount);
    final expense = monthTransactions
        .where((transaction) => transaction.countsAsExpense)
        .fold<double>(0, (total, transaction) => total + transaction.amount);
    final net = income - expense;
    // Not capped at 0: spending more than came in shows as a negative rate
    // in rose, where it used to read as a green 0%.
    final savingsRate = income > 0 ? (net / income) * 100 : 0.0;
    final overspent = net < 0;
    final savingsColor = overspent ? AppTheme.neonRose : AppTheme.neonEmerald;

    // Cash carried forward from before this month: unlike income/expense
    // above, this includes loan and investment cash flows since it tracks
    // actual cash in hand, not just income/spending.
    const positiveTypes = {'income', 'borrow', 'receive', 'invest_return'};
    const negativeTypes = {'expense', 'lend', 'repay', 'invest'};
    final openingBalance = snapshot.transactions
        .where((transaction) => transaction.displayDate.isBefore(monthStart))
        .fold<double>(0, (total, transaction) {
          if (positiveTypes.contains(transaction.type)) {
            return total + transaction.amount;
          }
          if (negativeTypes.contains(transaction.type)) {
            return total - transaction.amount;
          }
          return total;
        });

    final nowMonth = DateTime(DateTime.now().year, DateTime.now().month);
    final isCurrentMonth =
        selectedMonth.year == nowMonth.year &&
        selectedMonth.month == nowMonth.month;

    return Card(
      elevation: 10,
      shadowColor: AppTheme.neonCyan.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppTheme.neonCyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.calendar_month_outlined,
                    color: AppTheme.neonCyan,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Monthly snapshot',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        formatMonth(selectedMonth),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Previous month',
                  onPressed: onPrevious,
                  icon: const Icon(Icons.chevron_left),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    maximumSize: const Size(48, 48),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Next month',
                  onPressed: isCurrentMonth ? null : onNext,
                  icon: const Icon(Icons.chevron_right),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    maximumSize: const Size(48, 48),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Opening Balance',
                    value: openingBalance,
                    color: AppTheme.neonViolet,
                    icon: Icons.account_balance_wallet_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    key: const ValueKey('monthly-stat-income'),
                    label: 'Income',
                    value: income,
                    color: AppTheme.neonEmerald,
                    icon: Icons.trending_up,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    key: const ValueKey('monthly-stat-expense'),
                    label: 'Expense',
                    value: expense,
                    color: AppTheme.neonRose,
                    icon: Icons.trending_down,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'Net',
                    value: net,
                    color: net >= 0 ? AppTheme.neonCyan : AppTheme.neonAmber,
                    icon: Icons.account_balance,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: Text(
                    overspent ? 'Savings rate (overspent)' : 'Savings rate',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  income > 0 ? '${savingsRate.round()}%' : '-',
                  key: const ValueKey('monthly-savings-rate'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: savingsColor,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: _barValue(savingsRate / 100),
                minHeight: 7,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(savingsColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final double value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _AnimatedMoney(
              value: value,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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

class _DashboardTabContent extends StatelessWidget {
  const _DashboardTabContent({
    required this.activeTab,
    required this.snapshot,
    required this.activityMode,
    required this.selectedDay,
    required this.selectedActivityMonth,
    required this.typeFilter,
    required this.activityAccountFilter,
    required this.activitySearchController,
    required this.activitySearchQuery,
    required this.activityVisibleLimit,
    required this.onLoadMoreActivity,
    required this.onActivityModeChanged,
    required this.onPreviousActivityDay,
    required this.onNextActivityDay,
    required this.onPickActivityDay,
    required this.onTodayActivity,
    required this.onPreviousActivityMonth,
    required this.onNextActivityMonth,
    required this.onPickActivityMonth,
    required this.onTypeFilterChanged,
    required this.onActivityAccountFilterChanged,
    required this.onActivitySearchChanged,
    required this.onClearActivitySearch,
    required this.onEditTransaction,
    required this.onDeleteTransaction,
    required this.onAddPerson,
    required this.onLoanAction,
    required this.onViewPerson,
    required this.onEditPerson,
    required this.onDeletePerson,
    required this.selectedBudgetMonth,
    required this.onPreviousBudgetMonth,
    required this.onNextBudgetMonth,
    required this.onOpenBudget,
    required this.onCopyLastMonthBudgets,
    required this.onNewInvestment,
    required this.onAddInvestmentFunds,
    required this.onRecordInvestmentReturn,
    required this.onEditInvestment,
    required this.onSetInvestmentStatus,
    required this.onDeleteInvestment,
    required this.onOpenInvestment,
    required this.onUpdateInvestmentValue,
  });

  final DashboardTab activeTab;
  final DashboardSnapshot snapshot;
  final ActivityMode activityMode;
  final DateTime selectedDay;
  final DateTime selectedActivityMonth;
  final String typeFilter;
  final String activityAccountFilter;
  final TextEditingController activitySearchController;
  final String activitySearchQuery;
  final int activityVisibleLimit;
  final VoidCallback onLoadMoreActivity;
  final ValueChanged<ActivityMode> onActivityModeChanged;
  final VoidCallback onPreviousActivityDay;
  final VoidCallback onNextActivityDay;
  final VoidCallback onPickActivityDay;
  final VoidCallback onTodayActivity;
  final VoidCallback onPreviousActivityMonth;
  final VoidCallback onNextActivityMonth;
  final VoidCallback onPickActivityMonth;
  final ValueChanged<String> onTypeFilterChanged;
  final ValueChanged<String> onActivityAccountFilterChanged;
  final ValueChanged<String> onActivitySearchChanged;
  final VoidCallback onClearActivitySearch;
  final ValueChanged<TransactionRecord> onEditTransaction;
  final ValueChanged<TransactionRecord> onDeleteTransaction;
  final VoidCallback onAddPerson;
  final void Function(LoanAction action, String? personId) onLoanAction;
  final ValueChanged<Person> onViewPerson;
  final ValueChanged<Person> onEditPerson;
  final ValueChanged<Person> onDeletePerson;
  final DateTime selectedBudgetMonth;
  final VoidCallback onPreviousBudgetMonth;
  final VoidCallback onNextBudgetMonth;
  final VoidCallback onOpenBudget;
  final VoidCallback onCopyLastMonthBudgets;
  final VoidCallback onNewInvestment;
  final ValueChanged<Investment> onAddInvestmentFunds;
  final ValueChanged<Investment> onRecordInvestmentReturn;
  final ValueChanged<Investment> onEditInvestment;
  final void Function(Investment investment, bool active) onSetInvestmentStatus;
  final ValueChanged<Investment> onDeleteInvestment;
  final ValueChanged<Investment> onOpenInvestment;
  final ValueChanged<Investment> onUpdateInvestmentValue;

  @override
  Widget build(BuildContext context) {
    return switch (activeTab) {
      DashboardTab.activity => _ActivityTab(
        snapshot: snapshot,
        mode: activityMode,
        selectedDay: selectedDay,
        selectedMonth: selectedActivityMonth,
        typeFilter: typeFilter,
        accountFilter: activityAccountFilter,
        searchController: activitySearchController,
        searchQuery: activitySearchQuery,
        visibleLimit: activityVisibleLimit,
        onLoadMore: onLoadMoreActivity,
        onModeChanged: onActivityModeChanged,
        onPreviousDay: onPreviousActivityDay,
        onNextDay: onNextActivityDay,
        onPickDay: onPickActivityDay,
        onToday: onTodayActivity,
        onPreviousMonth: onPreviousActivityMonth,
        onNextMonth: onNextActivityMonth,
        onPickMonth: onPickActivityMonth,
        onTypeFilterChanged: onTypeFilterChanged,
        onAccountFilterChanged: onActivityAccountFilterChanged,
        onSearchChanged: onActivitySearchChanged,
        onClearSearch: onClearActivitySearch,
        onEditTransaction: onEditTransaction,
        onDeleteTransaction: onDeleteTransaction,
      ),
      DashboardTab.ledger => _LedgerTab(
        snapshot: snapshot,
        onAddPerson: onAddPerson,
        onLoanAction: onLoanAction,
        onViewPerson: onViewPerson,
        onEditPerson: onEditPerson,
        onDeletePerson: onDeletePerson,
      ),
      DashboardTab.budget => _BudgetTab(
        snapshot: snapshot,
        selectedMonth: selectedBudgetMonth,
        onPreviousMonth: onPreviousBudgetMonth,
        onNextMonth: onNextBudgetMonth,
        onSetBudgets: onOpenBudget,
        onCopyLastMonth: onCopyLastMonthBudgets,
      ),
      DashboardTab.investments => _InvestmentsTab(
        snapshot: snapshot,
        onNewInvestment: onNewInvestment,
        onAddFunds: onAddInvestmentFunds,
        onRecordReturn: onRecordInvestmentReturn,
        onEdit: onEditInvestment,
        onSetStatus: onSetInvestmentStatus,
        onDelete: onDeleteInvestment,
        onOpen: onOpenInvestment,
        onUpdateValue: onUpdateInvestmentValue,
      ),
    };
  }
}

class _ActivityTab extends StatelessWidget {
  const _ActivityTab({
    required this.snapshot,
    required this.mode,
    required this.selectedDay,
    required this.selectedMonth,
    required this.typeFilter,
    required this.accountFilter,
    required this.searchController,
    required this.searchQuery,
    required this.visibleLimit,
    required this.onLoadMore,
    required this.onModeChanged,
    required this.onPreviousDay,
    required this.onNextDay,
    required this.onPickDay,
    required this.onToday,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onPickMonth,
    required this.onTypeFilterChanged,
    required this.onAccountFilterChanged,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onEditTransaction,
    required this.onDeleteTransaction,
  });

  final DashboardSnapshot snapshot;
  final ActivityMode mode;
  final DateTime selectedDay;
  final DateTime selectedMonth;
  final String typeFilter;
  final String accountFilter;
  final TextEditingController searchController;
  final String searchQuery;
  final int visibleLimit;
  final VoidCallback onLoadMore;
  final ValueChanged<ActivityMode> onModeChanged;
  final VoidCallback onPreviousDay;
  final VoidCallback onNextDay;
  final VoidCallback onPickDay;
  final VoidCallback onToday;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onPickMonth;
  final ValueChanged<String> onTypeFilterChanged;
  final ValueChanged<String> onAccountFilterChanged;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final ValueChanged<TransactionRecord> onEditTransaction;
  final ValueChanged<TransactionRecord> onDeleteTransaction;

  @override
  Widget build(BuildContext context) {
    final effectiveAccountFilter =
        snapshot.accounts.any((account) => account.id == accountFilter)
        ? accountFilter
        : 'all';
    final hasSearchQuery = searchQuery.trim().isNotEmpty;
    final hasAccountFilter = effectiveAccountFilter != 'all';
    final hasRefinement = hasSearchQuery || hasAccountFilter;
    const periodLabel = 'this period';
    // The cash flow card always covers the selected day or month.
    final periodFiltered = snapshot.transactions.where((transaction) {
      return _matchesSelectedPeriod(transaction) &&
          _matchesTypeFilter(transaction) &&
          _matchesAccountFilter(transaction, effectiveAccountFilter);
    }).toList();
    // A search looks through all history, not just the selected day or
    // month, so "when did I last pay the electricity bill?" works from the
    // default Today view. Results are grouped by month.
    final searchMatches = snapshot.transactions.where((transaction) {
      return hasSearchQuery &&
          _matchesTypeFilter(transaction) &&
          _matchesAccountFilter(transaction, effectiveAccountFilter) &&
          _matchesSearch(transaction);
    }).toList();
    final allFiltered = hasSearchQuery ? searchMatches : periodFiltered;
    final filtered = allFiltered.take(visibleLimit).toList();
    final hasMore = filtered.length < allFiltered.length;
    final groups = _groupTransactions(filtered, byMonth: hasSearchQuery);
    // The Income/Expense chips still list balance adjustments (they move
    // balances), but the totals leave them out: they aren't money earned or
    // spent.
    final moneyIn = _moneyIn(periodFiltered);
    final moneyOut = _moneyOut(periodFiltered);
    final periodTitle = switch (mode) {
      ActivityMode.daily =>
        _isSameDay(selectedDay, DateTime.now())
            ? "Today's Activity"
            : 'Activity on ${DateFormat('MMM d').format(selectedDay)}',
      ActivityMode.monthly => 'Activity in ${formatMonth(selectedMonth)}',
    };
    final title = hasSearchQuery ? 'Search results' : periodTitle;
    final emptyText = hasSearchQuery
        ? 'Nothing in your history matches this search.'
        : hasRefinement
        ? 'No transaction matches the selected filters in $periodLabel.'
        : 'Transactions matching $periodLabel will show here.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          elevation: 10,
          shadowColor: AppTheme.neonCyan.withValues(alpha: 0.3),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Cash flow',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    SizedBox(
                      width: 210,
                      child: _ActivityModeSwitcher(
                        mode: mode,
                        onChanged: onModeChanged,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _ActivityPeriodNavigator(
                  mode: mode,
                  selectedDay: selectedDay,
                  selectedMonth: selectedMonth,
                  onPreviousDay: onPreviousDay,
                  onNextDay: onNextDay,
                  onPickDay: onPickDay,
                  onToday: onToday,
                  onPreviousMonth: onPreviousMonth,
                  onNextMonth: onNextMonth,
                  onPickMonth: onPickMonth,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _ActivitySummaryCard(
                        key: const ValueKey('activity-money-in'),
                        label: 'Money in',
                        value: '+${formatMoney(moneyIn)}',
                        color: AppTheme.neonEmerald,
                        icon: Icons.south_west,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ActivitySummaryCard(
                        key: const ValueKey('activity-money-out'),
                        label: 'Money out',
                        value: '-${formatMoney(moneyOut)}',
                        color: AppTheme.neonRose,
                        icon: Icons.north_east,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final sideBySide = constraints.maxWidth >= 620;
            final search = _ActivitySearchField(
                  controller: searchController,
                  query: searchQuery,
                  onChanged: onSearchChanged,
                  onClear: onClearSearch,
                ),
                account = _ActivityAccountFilter(
                  accounts: snapshot.accounts,
                  value: effectiveAccountFilter,
                  onChanged: onAccountFilterChanged,
                );

            if (sideBySide) {
              return Row(
                children: [
                  Expanded(flex: 3, child: search),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: account),
                ],
              );
            }

            return Column(
              children: [search, const SizedBox(height: 10), account],
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 7, right: 10),
              child: Text(
                'Show',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _FilterChipButton(
                    label: 'All',
                    value: 'all',
                    activeValue: typeFilter,
                    onChanged: onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Income',
                    value: 'income',
                    activeValue: typeFilter,
                    color: AppTheme.neonEmerald,
                    onChanged: onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Expense',
                    value: 'expense',
                    activeValue: typeFilter,
                    color: AppTheme.neonRose,
                    onChanged: onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Transfer',
                    value: 'transfer',
                    activeValue: typeFilter,
                    color: AppTheme.neonCyan,
                    onChanged: onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Loans',
                    value: 'loans',
                    activeValue: typeFilter,
                    color: AppTheme.neonAmber,
                    onChanged: onTypeFilterChanged,
                  ),
                  _FilterChipButton(
                    label: 'Investments',
                    value: 'investments',
                    activeValue: typeFilter,
                    color: AppTheme.neonViolet,
                    onChanged: onTypeFilterChanged,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _SectionTitle(
          title: title,
          actionLabel: hasRefinement
              ? '${allFiltered.length} match${allFiltered.length == 1 ? '' : 'es'}'
              : hasMore
              ? '${filtered.length} of ${allFiltered.length}'
              : '${allFiltered.length}',
        ),
        const SizedBox(height: 10),
        if (hasSearchQuery && allFiltered.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: _ActivitySummaryCard(
                  key: const ValueKey('activity-search-money-in'),
                  label: 'Matches in',
                  value: '+${formatMoney(_moneyIn(searchMatches))}',
                  color: AppTheme.neonEmerald,
                  icon: Icons.south_west,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _ActivitySummaryCard(
                  key: const ValueKey('activity-search-money-out'),
                  label: 'Matches out',
                  value: '-${formatMoney(_moneyOut(searchMatches))}',
                  color: AppTheme.neonRose,
                  icon: Icons.north_east,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (allFiltered.isEmpty)
          _EmptyCard(
            icon: Icons.receipt_long_outlined,
            title: 'No activity found',
            subtitle: emptyText,
          )
        else
          ...groups.map(
            (group) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ActivityGroupHeader(group: group),
                  const SizedBox(height: 8),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (
                          var index = 0;
                          index < group.items.length;
                          index++
                        ) ...[
                          _TransactionTile(
                            transaction: group.items[index],
                            accountName: _accountName,
                            onEdit: group.items[index].existsOnServer
                                ? onEditTransaction
                                : null,
                            onDelete: group.items[index].existsOnServer
                                ? onDeleteTransaction
                                : null,
                          ),
                          if (index < group.items.length - 1)
                            const Divider(height: 1, indent: 66),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (hasMore) ...[
          const SizedBox(height: 4),
          Center(
            child: OutlinedButton.icon(
              onPressed: onLoadMore,
              icon: const Icon(Icons.expand_more),
              label: Text(
                'Load ${allFiltered.length - filtered.length > 100 ? 100 : allFiltered.length - filtered.length} older',
              ),
            ),
          ),
        ],
      ],
    );
  }

  bool _matchesSelectedPeriod(TransactionRecord transaction) {
    final transactionDate = _dateOnly(_localDate(transaction.displayDate));

    return switch (mode) {
      ActivityMode.daily => _isSameDay(transactionDate, selectedDay),
      ActivityMode.monthly => _isSameMonth(transactionDate, selectedMonth),
    };
  }

  // Each type belongs to exactly one filter. Income and Expense used to
  // include loans and investments too, so they didn't match the monthly
  // totals, which only count real income and spending.
  bool _matchesTypeFilter(TransactionRecord transaction) {
    return switch (typeFilter) {
      'income' => transaction.type == 'income',
      'expense' => transaction.type == 'expense',
      'transfer' => transaction.type == 'transfer',
      'investments' => const {
        'invest',
        'invest_return',
      }.contains(transaction.type),
      'loans' => const {
        'lend',
        'borrow',
        'repay',
        'receive',
      }.contains(transaction.type),
      _ => true,
    };
  }

  bool _matchesAccountFilter(
    TransactionRecord transaction,
    String selectedAccountId,
  ) {
    if (selectedAccountId == 'all') return true;
    return transaction.fromAccountId == selectedAccountId ||
        transaction.toAccountId == selectedAccountId;
  }

  bool _matchesSearch(TransactionRecord transaction) {
    final query = searchQuery.trim().toLowerCase();
    if (query.isEmpty) return true;

    final accountNames = <String>[
      if (transaction.fromAccountId != null)
        _accountName(transaction.fromAccountId!),
      if (transaction.toAccountId != null)
        _accountName(transaction.toAccountId!),
    ];
    final personName = transaction.personId == null
        ? null
        : _personName(transaction.personId!);
    final investmentName = transaction.investmentId == null
        ? null
        : _investmentName(transaction.investmentId!);
    final haystack = [
      transaction.type,
      _transactionTypeLabel(transaction.type),
      transaction.category,
      transaction.note,
      personName,
      investmentName,
      ...accountNames,
      transaction.amount.toStringAsFixed(0),
      transaction.amount.toStringAsFixed(2),
      formatMoney(transaction.amount),
      DateFormat('MMM d, yyyy').format(transaction.displayDate),
    ].whereType<String>().join(' ').toLowerCase();

    return query
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .every(haystack.contains);
  }

  String _accountName(String accountId) {
    for (final account in snapshot.accounts) {
      if (account.id == accountId) return account.name;
    }
    return '';
  }

  String _personName(String personId) {
    // With a label, two people with the same name don't look identical.
    return personLabels(snapshot.people)[personId] ?? '';
  }

  String _investmentName(String investmentId) {
    for (final investment in snapshot.investments) {
      if (investment.id == investmentId) return investment.name;
    }
    return '';
  }

  static double _moneyIn(List<TransactionRecord> transactions) {
    return transactions
        .where((transaction) => transaction.countsAsIncome)
        .fold<double>(0, (sum, transaction) => sum + transaction.amount);
  }

  static double _moneyOut(List<TransactionRecord> transactions) {
    return transactions
        .where((transaction) => transaction.countsAsExpense)
        .fold<double>(0, (sum, transaction) => sum + transaction.amount);
  }

  List<_TransactionGroup> _groupTransactions(
    List<TransactionRecord> transactions, {
    bool byMonth = false,
  }) {
    final sorted = [...transactions]
      ..sort(
        (a, b) =>
            _localDate(b.displayDate).compareTo(_localDate(a.displayDate)),
      );
    final byDay = <int, List<TransactionRecord>>{};

    for (final transaction in sorted) {
      final date = _localDate(transaction.displayDate);
      final day = byMonth ? _monthOnly(date) : _dateOnly(date);
      byDay.putIfAbsent(day.millisecondsSinceEpoch, () => []).add(transaction);
    }

    final groups =
        byDay.entries
            .map(
              (entry) => _TransactionGroup(
                date: DateTime.fromMillisecondsSinceEpoch(entry.key),
                items: entry.value,
                byMonth: byMonth,
              ),
            )
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));

    return groups;
  }
}

class _ActivityModeSwitcher extends StatelessWidget {
  const _ActivityModeSwitcher({required this.mode, required this.onChanged});

  final ActivityMode mode;
  final ValueChanged<ActivityMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 336;
        return SegmentedButton<ActivityMode>(
          key: const ValueKey('activity-mode-switcher'),
          showSelectedIcon: false,
          expandedInsets: EdgeInsets.zero,
          selected: {mode},
          onSelectionChanged: (selection) => onChanged(selection.first),
          style: ButtonStyle(
            visualDensity: VisualDensity.compact,
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            ),
            textStyle: WidgetStatePropertyAll(
              Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          segments: [
            ButtonSegment<ActivityMode>(
              value: ActivityMode.daily,
              icon: compact ? null : const Icon(Icons.today_outlined),
              label: const Text('Daily'),
            ),
            ButtonSegment<ActivityMode>(
              value: ActivityMode.monthly,
              icon: compact ? null : const Icon(Icons.calendar_month_outlined),
              label: const Text('Monthly'),
            ),
          ],
        );
      },
    );
  }
}

class _ActivityPeriodNavigator extends StatelessWidget {
  const _ActivityPeriodNavigator({
    required this.mode,
    required this.selectedDay,
    required this.selectedMonth,
    required this.onPreviousDay,
    required this.onNextDay,
    required this.onPickDay,
    required this.onToday,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onPickMonth,
  });

  final ActivityMode mode;
  final DateTime selectedDay;
  final DateTime selectedMonth;
  final VoidCallback onPreviousDay;
  final VoidCallback onNextDay;
  final VoidCallback onPickDay;
  final VoidCallback onToday;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onPickMonth;

  @override
  Widget build(BuildContext context) {
    final today = _dateOnly(DateTime.now());
    final nowMonth = _monthOnly(DateTime.now());
    final daily = mode == ActivityMode.daily;
    final atCurrentPeriod = daily
        ? _isSameDay(selectedDay, today)
        : _isSameMonth(selectedMonth, nowMonth);
    final label = daily
        ? atCurrentPeriod
              ? 'Today'
              : DateFormat('EEE, MMM d').format(selectedDay)
        : formatMonth(selectedMonth);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 336;
        return Container(
          padding: EdgeInsets.all(compact ? 8 : 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              IconButton.outlined(
                tooltip: daily ? 'Previous day' : 'Previous month',
                onPressed: daily ? onPreviousDay : onPreviousMonth,
                icon: const Icon(Icons.chevron_left),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: daily ? onPickDay : onPickMonth,
                  icon: const Icon(Icons.calendar_today_outlined, size: 16),
                  label: Text(label, overflow: TextOverflow.ellipsis),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    alignment: Alignment.centerLeft,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: daily ? 'Next day' : 'Next month',
                onPressed: atCurrentPeriod
                    ? null
                    : daily
                    ? onNextDay
                    : onNextMonth,
                icon: const Icon(Icons.chevron_right),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              if (daily && !atCurrentPeriod) ...[
                const SizedBox(width: 6),
                if (compact)
                  IconButton(
                    tooltip: 'Jump to today',
                    onPressed: onToday,
                    icon: const Icon(Icons.today),
                  )
                else
                  TextButton(onPressed: onToday, child: const Text('Today')),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ActivitySearchField extends StatelessWidget {
  const _ActivitySearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final hasQuery = query.trim().isNotEmpty;

    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: 'Search all history',
        hintText: 'Note, category, account, person',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: hasQuery
            ? IconButton(
                tooltip: 'Clear search',
                onPressed: onClear,
                icon: const Icon(Icons.close),
              )
            : null,
      ),
    );
  }
}

class _ActivityAccountFilter extends StatelessWidget {
  const _ActivityAccountFilter({
    required this.accounts,
    required this.value,
    required this.onChanged,
  });

  final List<Account> accounts;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Account',
        prefixIcon: Icon(Icons.account_balance_wallet_outlined),
      ),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('All accounts')),
        ...accounts.map(
          (account) => DropdownMenuItem(
            value: account.id,
            child: Text(account.name, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      onChanged: (next) {
        if (next == null) return;
        onChanged(next);
      },
    );
  }
}

class _ActivitySummaryCard extends StatelessWidget {
  const _ActivitySummaryCard({
    super.key,
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.16)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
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

class _ActivityGroupHeader extends StatelessWidget {
  const _ActivityGroupHeader({required this.group});

  final _TransactionGroup group;

  @override
  Widget build(BuildContext context) {
    final count = group.items.length;
    final title = group.byMonth
        ? formatMonth(group.date)
        : _activityGroupTitle(group.date);
    final dateLabel = group.byMonth
        ? '$count match${count == 1 ? '' : 'es'}'
        : DateFormat('MMM d, yyyy').format(group.date);

    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '${group.items.length}',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              Text(
                dateLabel,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TransactionGroup {
  const _TransactionGroup({
    required this.date,
    required this.items,
    this.byMonth = false,
  });

  /// The day, or the first of the month when [byMonth] is set.
  final DateTime date;
  final List<TransactionRecord> items;

  /// Search results are grouped by month rather than by day.
  final bool byMonth;
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.value,
    required this.activeValue,
    required this.onChanged,
    this.color,
  });

  final String label;
  final String value;
  final String activeValue;
  final ValueChanged<String> onChanged;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final active = value == activeValue;
    final activeColor = color ?? Theme.of(context).colorScheme.primary;

    return ChoiceChip(
      label: Text(label),
      selected: active,
      selectedColor: activeColor.withValues(alpha: 0.16),
      checkmarkColor: activeColor,
      labelStyle: TextStyle(
        color: active ? activeColor : Theme.of(context).colorScheme.onSurface,
        fontWeight: FontWeight.w800,
      ),
      onSelected: (_) => onChanged(value),
    );
  }
}

class _LedgerTab extends StatelessWidget {
  const _LedgerTab({
    required this.snapshot,
    required this.onAddPerson,
    required this.onLoanAction,
    required this.onViewPerson,
    required this.onEditPerson,
    required this.onDeletePerson,
  });

  final DashboardSnapshot snapshot;
  final VoidCallback onAddPerson;
  final void Function(LoanAction action, String? personId) onLoanAction;
  final ValueChanged<Person> onViewPerson;
  final ValueChanged<Person> onEditPerson;
  final ValueChanged<Person> onDeletePerson;

  @override
  Widget build(BuildContext context) {
    final openPersonIds = snapshot.ledgerEntries
        .map((entry) => entry.person.id)
        .toSet();
    final labels = personLabels(snapshot.people);
    final settledPeople = snapshot.people.where((person) {
      return !openPersonIds.contains(person.id);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorkspaceHeader(
          title: 'Ledger',
          meta: '${snapshot.people.length} people',
          icon: Icons.people_alt_outlined,
          color: AppTheme.neonAmber,
        ),
        const SizedBox(height: 14),
        _LedgerNetCard(
          totalToReceive: snapshot.totalToReceive,
          totalToPay: snapshot.totalToPay,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onAddPerson,
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Person'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: snapshot.people.isEmpty
                    ? null
                    : () => onLoanAction(LoanAction.borrow, null),
                icon: const Icon(Icons.handshake_outlined),
                label: const Text('Borrow'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.neonAmber.withValues(alpha: 0.12),
                  foregroundColor: AppTheme.neonAmber,
                  side: BorderSide(
                    color: AppTheme.neonAmber.withValues(alpha: 0.3),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: snapshot.people.isEmpty
                    ? null
                    : () => onLoanAction(LoanAction.lend, null),
                icon: const Icon(Icons.volunteer_activism_outlined),
                label: const Text('Lend'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.neonEmerald.withValues(alpha: 0.12),
                  foregroundColor: AppTheme.neonEmerald,
                  side: BorderSide(
                    color: AppTheme.neonEmerald.withValues(alpha: 0.3),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _SectionTitle(
          title: 'Open Balances',
          actionLabel: '${snapshot.ledgerEntries.length} active',
        ),
        const SizedBox(height: 8),
        if (snapshot.ledgerEntries.isEmpty)
          _EmptyLedger(hasPeople: snapshot.people.isNotEmpty)
        else
          ...snapshot.ledgerEntries.map(
            (entry) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _LedgerTile(
                entry: entry,
                label: labels[entry.person.id] ?? entry.person.name,
                onSettle: (action) => onLoanAction(action, entry.person.id),
                onView: () => onViewPerson(entry.person),
                onEdit: () => onEditPerson(entry.person),
                onDelete: () => onDeletePerson(entry.person),
              ),
            ),
          ),
        if (snapshot.people.isNotEmpty) ...[
          const SizedBox(height: 6),
          _SectionTitle(
            title: 'People',
            actionLabel: '${snapshot.people.length} saved',
          ),
          const SizedBox(height: 8),
          if (settledPeople.isEmpty)
            const _SettledPeopleEmpty()
          else
            ...settledPeople.map(
              (person) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PersonDirectoryTile(
                  person: person,
                  label: labels[person.id] ?? person.name,
                  onView: () => onViewPerson(person),
                  onEdit: () => onEditPerson(person),
                  onDelete: () => onDeletePerson(person),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// The Ledger tab's hero card: leads with the single net figure (what's
/// actually owed, on net) instead of two equal-weight "To Receive"/"To Pay"
/// boxes that made the reader do the subtraction themselves, plus a slim
/// proportion bar and the receive/pay breakdown underneath for anyone who
/// wants the detail.
class _LedgerNetCard extends StatelessWidget {
  const _LedgerNetCard({
    required this.totalToReceive,
    required this.totalToPay,
  });

  final double totalToReceive;
  final double totalToPay;

  @override
  Widget build(BuildContext context) {
    final net = totalToReceive - totalToPay;
    final total = totalToReceive + totalToPay;
    final hasBalance = total > 0;
    final neutral = Theme.of(context).colorScheme.onSurface;
    final color = net > 0
        ? AppTheme.neonEmerald
        : net < 0
        ? AppTheme.neonAmber
        : neutral;
    final label = net > 0
        ? 'owed to you'
        : net < 0
        ? 'you owe overall'
        : 'all settled';
    final receiveFlex = hasBalance
        ? (totalToReceive / total * 1000).round().clamp(0, 1000)
        : 500;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: 0.1),
            AppTheme.nebula.withValues(alpha: 0.4),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NET LEDGER POSITION',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${net > 0
                        ? '+'
                        : net < 0
                        ? '-'
                        : ''}${formatMoney(net.abs())}',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 8,
              child: !hasBalance
                  ? Container(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.15),
                    )
                  : Row(
                      children: [
                        Expanded(
                          flex: receiveFlex,
                          child: Container(color: AppTheme.neonEmerald),
                        ),
                        Expanded(
                          flex: 1000 - receiveFlex,
                          child: Container(
                            color: AppTheme.neonAmber.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.call_received,
                      size: 13,
                      color: AppTheme.neonEmerald,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'To receive ${formatMoney(totalToReceive)}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: AppTheme.neonEmerald),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'To pay ${formatMoney(totalToPay)}',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LedgerTile extends StatelessWidget {
  const _LedgerTile({
    required this.entry,
    required this.label,
    required this.onSettle,
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final LedgerEntry entry;

  /// The person's name, with a detail when someone else shares it.
  final String label;
  final ValueChanged<LoanAction> onSettle;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final receive = entry.netBalance > 0;
    final color = receive ? AppTheme.neonEmerald : AppTheme.neonAmber;
    final status = receive ? 'They owe you' : 'You owe';
    final action = receive ? LoanAction.receive : LoanAction.repay;
    final actionLabel = receive ? 'Receive' : 'Repay';
    // Most people only ever owe in one direction. Only spell out both sides
    // of the ledger when there's genuinely two-way activity to disambiguate
    // - otherwise the two mini boxes just restate the headline number and
    // crowd out a clear single call to action.
    final hasBothDirections = entry.theyOwe > 0 && entry.youOwe > 0;

    return Card(
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.3),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: color),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color.withValues(alpha: 0.4),
                          width: 1.5,
                        ),
                      ),
                      child: CircleAvatar(
                        backgroundColor: color.withValues(alpha: 0.14),
                        foregroundColor: color,
                        child: Text(
                          entry.person.name.isEmpty
                              ? '?'
                              : entry.person.name[0].toUpperCase(),
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w900),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${receive ? '+' : '-'}${formatMoney(entry.netBalance.abs())}',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      color: color,
                                      fontWeight: FontWeight.w900,
                                    ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              status,
                              if (entry.lastActivityAt != null)
                                'Last ${formatShortDate(entry.lastActivityAt!)}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 10),
                          if (hasBothDirections) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: _MiniLedgerValue(
                                    label: 'They owe',
                                    value: formatMoney(entry.theyOwe),
                                    color: AppTheme.neonEmerald,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _MiniLedgerValue(
                                    label: 'You owe',
                                    value: formatMoney(entry.youOwe),
                                    color: AppTheme.neonAmber,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton(
                                  onPressed: () => onSettle(action),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: color,
                                    minimumSize: const Size(0, 44),
                                  ),
                                  child: Text(actionLabel),
                                ),
                              ),
                              const SizedBox(width: 4),
                              _PersonActionMenu(
                                onView: onView,
                                onEdit: onEdit,
                                onDelete: onDelete,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonDirectoryTile extends StatelessWidget {
  const _PersonDirectoryTile({
    required this.person,
    required this.label,
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final Person person;

  /// The person's name, with a detail when someone else shares it.
  final String label;
  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final details = [
      if (person.phone?.isNotEmpty == true) person.phone!,
      if (person.note?.isNotEmpty == true) person.note!,
      if (person.phone?.isNotEmpty != true && person.note?.isNotEmpty != true)
        'No open balance',
    ].join(' | ');
    final avatarColor = AppTheme.colorForLabel(person.name);

    return Semantics(
      button: true,
      label: 'View history for ${person.name}',
      child: Card(
        elevation: 8,
        shadowColor: AppTheme.neonViolet.withValues(alpha: 0.25),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onView,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: avatarColor.withValues(alpha: 0.12),
                  foregroundColor: avatarColor,
                  child: Text(
                    person.name.isEmpty ? '?' : person.name[0].toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        details,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _PersonActionMenu(
                  onView: onView,
                  onEdit: onEdit,
                  onDelete: onDelete,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonActionMenu extends StatelessWidget {
  const _PersonActionMenu({
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final VoidCallback onView;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Person actions',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        switch (value) {
          case 'history':
            onView();
          case 'edit':
            onEdit();
          case 'delete':
            onDelete();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: 'history',
          child: Row(
            children: [
              Icon(Icons.receipt_long_outlined),
              SizedBox(width: 10),
              Text('History'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit_outlined),
              SizedBox(width: 10),
              Text('Edit'),
            ],
          ),
        ),
        PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete_outline, color: AppTheme.neonRose),
              SizedBox(width: 10),
              Text('Delete'),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettledPeopleEmpty extends StatelessWidget {
  const _SettledPeopleEmpty();

  @override
  Widget build(BuildContext context) {
    return const AppInlineNotice(
      icon: Icons.info_outline,
      message: 'Every saved person currently has an open balance.',
      color: AppTheme.neonCyan,
    );
  }
}

class _MiniLedgerValue extends StatelessWidget {
  const _MiniLedgerValue({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLedger extends StatelessWidget {
  const _EmptyLedger({required this.hasPeople});

  final bool hasPeople;

  @override
  Widget build(BuildContext context) {
    return _EmptyCard(
      icon: hasPeople
          ? Icons.balance_outlined
          : Icons.person_add_alt_1_outlined,
      title: hasPeople ? 'No open balances' : 'No people yet',
      subtitle: hasPeople
          ? 'Borrowing and lending balances will show here.'
          : 'Add a person before tracking loans.',
    );
  }
}

class _BudgetTab extends StatelessWidget {
  const _BudgetTab({
    required this.snapshot,
    required this.selectedMonth,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onSetBudgets,
    required this.onCopyLastMonth,
  });

  final DashboardSnapshot snapshot;
  final DateTime selectedMonth;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onSetBudgets;
  final VoidCallback onCopyLastMonth;

  @override
  Widget build(BuildContext context) {
    final rows = _budgetRowsForMonth(snapshot, selectedMonth);
    final totals = _BudgetTotals.fromRows(rows);
    final overBudget = [
      for (final row in rows)
        if (row.budget > 0 && row.remaining < -0.005) row,
    ];
    // One tap to start a month with last month's budgets, while it has none.
    final lastMonth = _previousMonth(selectedMonth);
    final lastMonthBudgets = budgetsForMonth(snapshot.budgets, lastMonth);
    final canCopyLastMonth =
        lastMonthBudgets.isNotEmpty && totals.totalBudget <= 0;
    final atCurrentMonth = _isSameMonth(selectedMonth, DateTime.now());
    final totalColor = totals.totalBudget <= 0
        ? AppTheme.neonCyan
        : totals.remaining < 0
        ? AppTheme.neonRose
        : totals.percent >= 0.8
        ? AppTheme.neonAmber
        : AppTheme.neonEmerald;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorkspaceHeader(
          title: 'Budget',
          meta: formatMonth(selectedMonth),
          icon: Icons.donut_small_outlined,
          color: AppTheme.neonCyan,
        ),
        const SizedBox(height: 14),
        Card(
          elevation: 10,
          shadowColor: AppTheme.neonCyan.withValues(alpha: 0.3),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton.outlined(
                      tooltip: 'Previous month',
                      onPressed: onPreviousMonth,
                      icon: const Icon(Icons.chevron_left),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: null,
                        icon: const Icon(
                          Icons.calendar_month_outlined,
                          size: 16,
                        ),
                        label: Text(
                          formatMonth(selectedMonth),
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Next month',
                      onPressed: atCurrentMonth ? null : onNextMonth,
                      icon: const Icon(Icons.chevron_right),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onSetBudgets,
                    icon: const Icon(Icons.tune),
                    label: const Text('Set Budgets'),
                  ),
                ),
                if (canCopyLastMonth) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const ValueKey('budget-copy-last-month'),
                      onPressed: onCopyLastMonth,
                      icon: const Icon(Icons.content_copy_outlined, size: 18),
                      label: Text(
                        'Copy ${formatMonth(lastMonth)} '
                        '(${formatMoney(lastMonthBudgets.values.fold(0.0, (a, b) => a + b))})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (overBudget.isNotEmpty) ...[
          const SizedBox(height: 12),
          AppInlineNotice(
            key: const ValueKey('budget-over-warning'),
            icon: Icons.warning_amber_rounded,
            color: AppTheme.neonRose,
            message: overBudget.length == 1
                ? '${overBudget.single.category} is '
                      '${formatMoney(-overBudget.single.remaining)} over budget '
                      'for ${formatMonth(selectedMonth)}.'
                : '${overBudget.length} categories are over budget for '
                      '${formatMonth(selectedMonth)}: '
                      '${overBudget.map((row) => row.category).join(', ')}.',
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _BudgetSummaryTile(
                label: 'Budget',
                value: formatMoney(totals.totalBudget),
                color: AppTheme.neonCyan,
                icon: Icons.account_balance_wallet_outlined,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _BudgetSummaryTile(
                label: 'Spent',
                value: formatMoney(totals.totalSpent),
                color: AppTheme.neonRose,
                icon: Icons.north_east,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _BudgetTotalCard(totals: totals, color: totalColor),
        const SizedBox(height: 14),
        _SectionTitle(title: 'Category Budgets', actionLabel: '${rows.length}'),
        const SizedBox(height: 10),
        if (rows.isEmpty)
          const _EmptyCard(
            icon: Icons.bar_chart_rounded,
            title: 'No budgets yet',
            subtitle: 'Set a monthly budget or add expenses to see categories.',
          )
        else
          ...rows.map(
            (row) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _BudgetRowTile(row: row),
            ),
          ),
      ],
    );
  }
}

class _BudgetSummaryTile extends StatelessWidget {
  const _BudgetSummaryTile({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.16)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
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

class _BudgetTotalCard extends StatelessWidget {
  const _BudgetTotalCard({required this.totals, required this.color});

  final _BudgetTotals totals;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final percentLabel = (totals.percent * 100).round();
    final status = totals.totalBudget <= 0
        ? 'No budget set'
        : totals.remaining >= 0
        ? 'Remaining ${formatMoney(totals.remaining)}'
        : 'Over ${formatMoney(totals.remaining.abs())}';
    final hasBudget = totals.totalBudget > 0;
    final budgeted = formatMoney(totals.budgetedSpent);
    final spent = hasBudget
        ? 'Spent $budgeted of ${formatMoney(totals.totalBudget)}'
        : 'Spent ${formatMoney(totals.totalSpent)}';

    return Card(
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.3),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total Progress',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Text(
                  hasBudget ? '$percentLabel%' : '-',
                  key: const ValueKey('budget-total-percent'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 9,
                value: hasBudget ? _barValue(totals.percent) : 0,
                backgroundColor: color.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    spent,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  status,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            if (hasBudget && totals.unbudgetedSpent > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Outside budgets: ${formatMoney(totals.unbudgetedSpent)}',
                key: const ValueKey('budget-unbudgeted-spending'),
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BudgetRowTile extends StatelessWidget {
  const _BudgetRowTile({required this.row});

  final _BudgetRowData row;

  @override
  Widget build(BuildContext context) {
    final color = row.budget <= 0
        ? AppTheme.neonCyan
        : row.remaining < 0
        ? AppTheme.neonRose
        : row.percent >= 0.8
        ? AppTheme.neonAmber
        : AppTheme.neonEmerald;
    final status = row.budget <= 0
        ? 'No budget'
        : row.remaining >= 0
        ? 'Remaining ${formatMoney(row.remaining)}'
        : 'Over ${formatMoney(row.remaining.abs())}';

    return Card(
      elevation: 8,
      shadowColor: color.withValues(alpha: 0.25),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.sell_outlined, color: color, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.category,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Spent ${formatMoney(row.spent)} / Budget ${formatMoney(row.budget)}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  row.budget > 0 ? '${(row.percent * 100).round()}%' : '-',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 8,
                value: row.budget > 0 ? _barValue(row.percent) : 0,
                backgroundColor: color.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                status,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BudgetRowData {
  const _BudgetRowData({
    required this.category,
    required this.budget,
    required this.spent,
    required this.remaining,
    required this.percent,
  });

  final String category;
  final double budget;
  final double spent;
  final double remaining;
  final double percent;
}

/// Total Progress compares spending in budgeted categories with the budget
/// total. Spending in categories without a budget used to count against it
/// too, so ৳15,000 of rent with no budget made Food and Transport look
/// over budget; it's now shown on its own line.
class _BudgetTotals {
  const _BudgetTotals({
    required this.totalBudget,
    required this.budgetedSpent,
    required this.unbudgetedSpent,
  });

  final double totalBudget;

  /// Spent in categories that have a budget.
  final double budgetedSpent;

  /// Spent in categories without a budget.
  final double unbudgetedSpent;

  /// Every expense in the month, budgeted or not.
  double get totalSpent => budgetedSpent + unbudgetedSpent;

  double get remaining => totalBudget - budgetedSpent;

  /// Not capped: 2.5 means 250% of the budget.
  double get percent => totalBudget > 0 ? budgetedSpent / totalBudget : 0;

  factory _BudgetTotals.fromRows(List<_BudgetRowData> rows) {
    var totalBudget = 0.0;
    var budgetedSpent = 0.0;
    var unbudgetedSpent = 0.0;
    for (final row in rows) {
      if (row.budget > 0) {
        totalBudget += row.budget;
        budgetedSpent += row.spent;
      } else {
        unbudgetedSpent += row.spent;
      }
    }

    return _BudgetTotals(
      totalBudget: totalBudget,
      budgetedSpent: budgetedSpent,
      unbudgetedSpent: unbudgetedSpent,
    );
  }
}

/// A progress bar can't fill past full, so only the bar is capped; labels
/// print the real percentage (an overspent budget reads 250%, not 100%).
double _barValue(double fraction) {
  if (fraction <= 0) return 0;
  return fraction > 1 ? 1.0 : fraction;
}

List<_BudgetRowData> _budgetRowsForMonth(
  DashboardSnapshot snapshot,
  DateTime month,
) {
  final budgetByCategory = <String, double>{};
  for (final budget in snapshot.budgets) {
    if (!_isSameMonth(budget.month, month)) continue;
    final category = budget.category.trim().isEmpty
        ? 'Uncategorized'
        : budget.category.trim();
    budgetByCategory[category] = budget.amount;
  }

  final spentByCategory = <String, double>{};
  for (final transaction in snapshot.transactions) {
    // A balance adjustment isn't spending, so it never shows as a budget row.
    if (!transaction.countsAsExpense) continue;
    if (!_isSameMonth(transaction.displayDate, month)) continue;

    final category = (transaction.category ?? '').trim().isEmpty
        ? 'Uncategorized'
        : transaction.category!.trim();
    spentByCategory[category] =
        (spentByCategory[category] ?? 0) + transaction.amount;
  }

  final categories = <String>{
    ...budgetByCategory.keys,
    ...spentByCategory.keys,
  }.toList()..sort((a, b) => a.compareTo(b));

  return categories.map((category) {
    final budget = budgetByCategory[category] ?? 0;
    final spent = spentByCategory[category] ?? 0;
    // Not capped, so an overspent category reads 250% rather than 100%.
    final percent = budget > 0 ? spent / budget : 0.0;

    return _BudgetRowData(
      category: category,
      budget: budget,
      spent: spent,
      remaining: budget - spent,
      percent: percent,
    );
  }).toList();
}

class _InvestmentsTab extends StatelessWidget {
  const _InvestmentsTab({
    required this.snapshot,
    required this.onNewInvestment,
    required this.onAddFunds,
    required this.onRecordReturn,
    required this.onEdit,
    required this.onSetStatus,
    required this.onDelete,
    required this.onOpen,
    required this.onUpdateValue,
  });

  final DashboardSnapshot snapshot;
  final VoidCallback onNewInvestment;
  final ValueChanged<Investment> onAddFunds;
  final ValueChanged<Investment> onRecordReturn;
  final ValueChanged<Investment> onEdit;
  final void Function(Investment investment, bool active) onSetStatus;
  final ValueChanged<Investment> onDelete;
  final ValueChanged<Investment> onOpen;
  final ValueChanged<Investment> onUpdateValue;

  @override
  Widget build(BuildContext context) {
    final cards = _investmentCards(snapshot);
    final summary = _InvestmentPortfolioSummary.fromCards(cards);

    if (snapshot.investments.isEmpty) {
      return _EmptyInvestmentState(onNewInvestment: onNewInvestment);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WorkspaceHeader(
          title: 'Investments',
          meta: '${summary.activeCount} active',
          icon: Icons.trending_up_rounded,
          color: AppTheme.neonCyan,
        ),
        const SizedBox(height: 14),
        _InvestmentSummaryCard(summary: summary),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: onNewInvestment,
            icon: const Icon(Icons.add),
            label: const Text('New Investment'),
          ),
        ),
        const SizedBox(height: 14),
        _SectionTitle(
          title: 'Investments',
          actionLabel: '${snapshot.investments.length}',
        ),
        const SizedBox(height: 10),
        ...cards.map(
          (card) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _InvestmentTile(
              card: card,
              onAddFunds: () => onAddFunds(card.investment),
              onRecordReturn: () => onRecordReturn(card.investment),
              onEdit: () => onEdit(card.investment),
              onReopen: () => onSetStatus(card.investment, true),
              onClose: () => onSetStatus(card.investment, false),
              onDelete: () => onDelete(card.investment),
              onOpen: () => onOpen(card.investment),
              onUpdateValue: () => onUpdateValue(card.investment),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyInvestmentState extends StatelessWidget {
  const _EmptyInvestmentState({required this.onNewInvestment});

  final VoidCallback onNewInvestment;

  @override
  Widget build(BuildContext context) {
    return AppEmptyState(
      key: const ValueKey('investments-empty-state'),
      icon: Icons.trending_up,
      title: 'No investments yet',
      message:
          'Track invested capital and returned money without mixing it into income or expenses.',
      color: AppTheme.neonCyan,
      actionLabel: 'Add First Investment',
      onAction: onNewInvestment,
    );
  }
}

class _InvestmentSummaryCard extends StatelessWidget {
  const _InvestmentSummaryCard({required this.summary});

  final _InvestmentPortfolioSummary summary;

  @override
  Widget build(BuildContext context) {
    // Profit or loss only exists once an investment is closed. Until then
    // the headline is the money still invested, never a loss.
    final realized = summary.closedCount > 0;
    final profit = summary.realizedProfitLoss >= 0;
    final color = realized
        ? (profit ? AppTheme.neonEmerald : AppTheme.neonRose)
        : AppTheme.neonCyan;
    final plural = summary.closedCount == 1 ? '' : 's';
    final closed = '${summary.closedCount} closed investment$plural';
    final stillInvested = formatMoney(summary.stillInvested);
    final note = !realized
        ? 'Profit or loss shows once an investment is closed.'
        : summary.activeCount > 0
        ? 'From $closed. $stillInvested is still invested.'
        : 'From $closed.';
    final realizedAmount = formatMoney(summary.realizedProfitLoss.abs());
    final headline = realized
        ? '${profit ? '+' : '-'}$realizedAmount'
        : stillInvested;
    final roiValue = summary.realizedRoi.toStringAsFixed(1);
    final roiLabel = '${profit ? '+' : ''}$roiValue% ROI';

    return Card(
      key: const ValueKey('investment-summary-card'),
      elevation: 10,
      shadowColor: color.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.analytics_outlined, color: AppTheme.neonCyan),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Investment Portfolio',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: AppTheme.neonCyan,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              realized ? 'REALIZED PROFIT / LOSS' : 'STILL INVESTED',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      headline,
                      key: const ValueKey('investment-summary-headline'),
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(color: color, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                if (realized && summary.realizedInvested > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      roiLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              note,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _InvestmentMetric(
                    label: 'Invested',
                    value: formatMoney(summary.totalInvested),
                    color: AppTheme.neonViolet,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _InvestmentMetric(
                    label: 'Returns',
                    value: formatMoney(summary.totalReturns),
                    color: AppTheme.neonEmerald,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InvestmentMetric extends StatelessWidget {
  const _InvestmentMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _InvestmentTile extends StatelessWidget {
  const _InvestmentTile({
    required this.card,
    required this.onAddFunds,
    required this.onRecordReturn,
    required this.onEdit,
    required this.onReopen,
    required this.onClose,
    required this.onDelete,
    required this.onOpen,
    required this.onUpdateValue,
  });

  final _InvestmentCardData card;
  final VoidCallback onAddFunds;
  final VoidCallback onRecordReturn;
  final VoidCallback onEdit;
  final VoidCallback onReopen;
  final VoidCallback onClose;
  final VoidCallback onDelete;

  /// Opens its page (history, current value and every action).
  final VoidCallback onOpen;
  final VoidCallback onUpdateValue;

  @override
  Widget build(BuildContext context) {
    final active = card.active;
    final profit = card.profitLoss >= 0;
    final estimate = card.estimate;
    final accent = active
        ? AppTheme.neonCyan
        : profit
        ? AppTheme.neonEmerald
        : AppTheme.neonRose;
    // An active investment's money is still invested, not lost, so it shows
    // what's still in and what has come back instead of a profit or loss.
    // With a current value typed in, that value shows instead, and the
    // footnote gives the estimate it makes, dated.
    final thirdLabel = !active
        ? 'P/L'
        : estimate != null
        ? 'Value'
        : 'Still invested';
    final thirdValue = !active
        ? '${profit ? '+' : '-'}${formatMoney(card.profitLoss.abs())}'
        : estimate != null
        ? formatMoney(estimate.value)
        : formatMoney(card.stillInvested);
    final thirdColor = active
        ? AppTheme.neonViolet
        : profit
        ? AppTheme.neonEmerald
        : AppTheme.neonRose;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final String footnote;
    final Color footnoteColor;
    if (estimate != null) {
      final kind = estimate.gain ? 'profit' : 'loss';
      footnote =
          'Estimated $kind ${formatEstimate(estimate)} as of '
          '${formatShortDate(estimate.asOf)}';
      footnoteColor = estimate.gain ? AppTheme.neonEmerald : AppTheme.neonRose;
    } else if (card.totalInvested <= 0) {
      footnote = 'No funds yet';
      footnoteColor = muted;
    } else if (active) {
      final returned = (card.totalReturns / card.totalInvested) * 100;
      footnote = '${returned.toStringAsFixed(1)}% returned so far';
      footnoteColor = muted;
    } else {
      footnote = '${profit ? '+' : ''}${card.roi.toStringAsFixed(1)}% ROI';
      footnoteColor = profit ? AppTheme.neonEmerald : AppTheme.neonRose;
    }

    return Card(
      key: ValueKey('investment-card-${card.investment.id}'),
      elevation: 10,
      shadowColor: accent.withValues(alpha: 0.3),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        hint: 'Open for its history and current value.',
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.trending_up, color: accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  card.investment.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w900),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _InvestmentStatusBadge(
                                label: card.investment.status,
                                color: active
                                    ? AppTheme.neonCyan
                                    : Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                          if (card.investment.description != null)
                            Text(
                              card.investment.description!,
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
                    PopupMenuButton<String>(
                      tooltip: 'Investment actions',
                      icon: const Icon(Icons.more_vert),
                      onSelected: (value) {
                        switch (value) {
                          case 'edit':
                            onEdit();
                          case 'value':
                            onUpdateValue();
                          case 'reopen':
                            onReopen();
                          case 'close':
                            onClose();
                          case 'delete':
                            onDelete();
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'edit',
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 18),
                              SizedBox(width: 8),
                              Text('Edit details'),
                            ],
                          ),
                        ),
                        if (active)
                          const PopupMenuItem(
                            value: 'value',
                            child: Row(
                              children: [
                                Icon(Icons.query_stats, size: 18),
                                SizedBox(width: 8),
                                Text('Update value'),
                              ],
                            ),
                          ),
                        PopupMenuItem(
                          value: active ? 'close' : 'reopen',
                          child: Row(
                            children: [
                              Icon(
                                active ? Icons.lock_outline : Icons.lock_open,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Text(active ? 'Close' : 'Reopen'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Row(
                            children: [
                              Icon(
                                Icons.delete_outline,
                                color: AppTheme.neonRose,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Delete',
                                style: TextStyle(color: AppTheme.neonRose),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _MiniInvestmentValue(
                        label: 'Invested',
                        value: formatMoney(card.totalInvested),
                        color: AppTheme.neonCyan,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _MiniInvestmentValue(
                        label: 'Returns',
                        value: formatMoney(card.totalReturns),
                        color: AppTheme.neonEmerald,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _MiniInvestmentValue(
                        label: thirdLabel,
                        value: thirdValue,
                        color: thirdColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    footnote,
                    key: ValueKey('investment-footnote-${card.investment.id}'),
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: footnoteColor,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (active)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onAddFunds,
                          icon: const Icon(Icons.add),
                          label: const Text('Add Funds'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: onRecordReturn,
                          icon: const Icon(Icons.call_received),
                          label: const Text('Return'),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Closed investment',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                      TextButton.icon(
                        key: ValueKey(
                          'investment-reopen-${card.investment.id}',
                        ),
                        onPressed: onReopen,
                        icon: const Icon(Icons.lock_open, size: 16),
                        label: const Text('Reopen'),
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

class _InvestmentStatusBadge extends StatelessWidget {
  const _InvestmentStatusBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w900,
          fontSize: 10,
        ),
      ),
    );
  }
}

class _MiniInvestmentValue extends StatelessWidget {
  const _MiniInvestmentValue({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

/// The Investments tab's headline figures. Money in an active investment is
/// still invested, not lost (there's no current value to compare with), so
/// profit/loss and ROI come from closed investments only.
class _InvestmentPortfolioSummary {
  const _InvestmentPortfolioSummary({
    required this.activeCount,
    required this.closedCount,
    required this.totalInvested,
    required this.totalReturns,
    required this.stillInvested,
    required this.realizedInvested,
    required this.realizedProfitLoss,
    required this.realizedRoi,
  });

  final int activeCount;
  final int closedCount;
  final double totalInvested;
  final double totalReturns;

  /// Put into active investments and not back yet.
  final double stillInvested;

  /// Put into the closed investments.
  final double realizedInvested;

  /// Returned minus invested, over the closed investments.
  final double realizedProfitLoss;
  final double realizedRoi;

  factory _InvestmentPortfolioSummary.fromCards(
    List<_InvestmentCardData> cards,
  ) {
    var activeCount = 0;
    var closedCount = 0;
    var totalInvested = 0.0;
    var totalReturns = 0.0;
    var stillInvested = 0.0;
    var closedInvested = 0.0;
    var closedReturns = 0.0;
    for (final card in cards) {
      totalInvested += card.totalInvested;
      totalReturns += card.totalReturns;
      if (card.active) {
        activeCount++;
        stillInvested += card.stillInvested;
      } else {
        closedCount++;
        closedInvested += card.totalInvested;
        closedReturns += card.totalReturns;
      }
    }
    final realized = closedReturns - closedInvested;

    return _InvestmentPortfolioSummary(
      activeCount: activeCount,
      closedCount: closedCount,
      totalInvested: totalInvested,
      totalReturns: totalReturns,
      stillInvested: stillInvested,
      realizedInvested: closedInvested,
      realizedProfitLoss: realized,
      realizedRoi: closedInvested > 0 ? (realized / closedInvested) * 100 : 0,
    );
  }
}

/// An investment card's figures, from [InvestmentSummary] (which the
/// detail screen uses too, so both always agree).
class _InvestmentCardData {
  const _InvestmentCardData(this.summary);

  final InvestmentSummary summary;

  Investment get investment => summary.investment;

  double get totalInvested => summary.totalInvested;

  double get totalReturns => summary.totalReturned;

  bool get active => summary.active;

  /// Put in and not back yet. For an active investment this is money still
  /// invested, not a loss.
  double get stillInvested => summary.stillInvested;

  /// Returned minus invested. Only a real profit or loss once the
  /// investment is closed.
  double get profitLoss => summary.profitLoss;

  double get roi => summary.roi;

  /// Against the current value typed in, for an active investment that
  /// has one.
  InvestmentEstimate? get estimate => summary.estimate;
}

List<_InvestmentCardData> _investmentCards(DashboardSnapshot snapshot) {
  final cards = snapshot.investments.map((investment) {
    return _InvestmentCardData(
      InvestmentSummary.of(investment, snapshot.transactions),
    );
  }).toList();

  cards.sort((a, b) {
    final aActive = a.investment.status == 'active';
    final bActive = b.investment.status == 'active';
    if (aActive != bActive) return aActive ? -1 : 1;
    return b.investment.createdAt.compareTo(a.investment.createdAt);
  });

  return cards;
}

class _TransactionTile extends StatelessWidget {
  const _TransactionTile({
    required this.transaction,
    this.accountName,
    this.onEdit,
    this.onDelete,
  });

  final TransactionRecord transaction;

  /// An account's name from its id, to title a reconcile ("Reconciled
  /// bKash").
  final String Function(String accountId)? accountName;
  final ValueChanged<TransactionRecord>? onEdit;
  final ValueChanged<TransactionRecord>? onDelete;

  @override
  Widget build(BuildContext context) {
    final color = transactionColor(transaction);
    final amountText = transactionAmountText(transaction);
    final reconcile = transaction.isReconcileAdjustment
        ? reconcileNoteParts(transaction.note)
        : null;

    final leading = Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        reconcile != null
            ? Icons.fact_check_outlined
            : _iconFor(transaction.type),
        color: color,
        size: 20,
      ),
    );
    final String title;
    final List<String> subtitleLabels;
    if (reconcile != null) {
      // "Reconciled bKash" over "Dec 24 | Real balance ৳4,230".
      final accountId = transaction.toAccountId ?? transaction.fromAccountId;
      final name = accountId == null ? '' : accountName?.call(accountId) ?? '';
      title = name.isEmpty ? 'Reconciled' : 'Reconciled $name';
      subtitleLabels = [
        'Real balance ${reconcile.realBalance}',
        ?reconcile.note,
      ];
    } else {
      // The note ("Breakfast", "Rickshaw") is what people remember, so it
      // leads and the category follows in the small line. Without a note
      // the category is the title, as before.
      final category = transaction.category ?? transaction.type;
      var note = transaction.note?.trim() ?? '';
      final labels = <String>[];
      if (category == mimiCategory) {
        // Mimi-time expenses keep what they were for at the start of the
        // note ("Transport · Rickshaw"); show it like a category instead:
        // Rickshaw over "Sep 28 | Transport | Mimi".
        final parts = MimiTime.split(note);
        if (parts.whatFor != null) labels.add(parts.whatFor!);
        note = parts.note;
      }
      labels.add(category);
      title = note.isEmpty ? labels.first : note;
      subtitleLabels = labels.where((label) => label != title).toList();
    }
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        Text(
          [
            formatShortDate(transaction.displayDate),
            ...subtitleLabels,
          ].join(' | '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (transaction.pending)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_upload_outlined,
                  size: 14,
                  color: AppTheme.neonAmber,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Waiting to sync',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AppTheme.neonAmber,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    final amount = Text(
      amountText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w900,
      ),
    );
    final hasActions = onEdit != null || onDelete != null;

    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onEdit == null ? null : () => onEdit!(transaction),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 320;
              final actions = hasActions
                  ? _TransactionActionsMenu(
                      transaction: transaction,
                      onEdit: onEdit,
                      onDelete: onDelete,
                    )
                  : null;

              if (compact) {
                return Column(
                  children: [
                    Row(
                      children: [
                        leading,
                        const SizedBox(width: 12),
                        Expanded(child: details),
                        ?actions,
                      ],
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(left: 50),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: amount,
                      ),
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Expanded(child: details),
                  const SizedBox(width: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 118),
                    child: amount,
                  ),
                  if (actions != null) ...[const SizedBox(width: 2), actions],
                ],
              );
            },
          ),
        ),
      ),
    );

    final semanticContent = Semantics(
      button: onEdit != null,
      label:
          '$title, ${subtitleLabels.map((label) => '$label, ').join()}$amountText, ${formatShortDate(transaction.displayDate)}${transaction.pending ? ', waiting to sync' : ''}',
      hint: onEdit != null
          ? 'Open to edit. More transaction actions are available.'
          : null,
      child: content,
    );

    if (!hasActions) return semanticContent;

    final direction = onEdit != null && onDelete != null
        ? DismissDirection.horizontal
        : onEdit != null
        ? DismissDirection.startToEnd
        : DismissDirection.endToStart;

    return Semantics(
      customSemanticsActions: {
        if (onEdit != null)
          const CustomSemanticsAction(label: 'Edit transaction'): () {
            onEdit!(transaction);
          },
        if (onDelete != null)
          const CustomSemanticsAction(label: 'Delete transaction'): () {
            onDelete!(transaction);
          },
      },
      child: Dismissible(
        key: ValueKey('transaction-swipe-${transaction.id}'),
        direction: direction,
        dismissThresholds: const {
          DismissDirection.startToEnd: 0.28,
          DismissDirection.endToStart: 0.28,
        },
        movementDuration: const Duration(milliseconds: 180),
        resizeDuration: null,
        background: const _SwipeActionBackground(
          alignment: Alignment.centerLeft,
          color: AppTheme.neonCyan,
          icon: Icons.edit_outlined,
          label: 'Edit',
        ),
        secondaryBackground: const _SwipeActionBackground(
          alignment: Alignment.centerRight,
          color: AppTheme.neonRose,
          icon: Icons.delete_outline,
          label: 'Delete',
        ),
        confirmDismiss: (swipeDirection) async {
          if (swipeDirection == DismissDirection.startToEnd) {
            onEdit?.call(transaction);
          } else if (swipeDirection == DismissDirection.endToStart) {
            onDelete?.call(transaction);
          }
          return false;
        },
        child: semanticContent,
      ),
    );
  }

  IconData _iconFor(String type) {
    return switch (type) {
      'income' => Icons.south_west,
      'expense' => Icons.north_east,
      'transfer' => Icons.swap_horiz,
      'lend' => Icons.person_remove_alt_1,
      'borrow' => Icons.person_add_alt_1,
      'repay' => Icons.call_made,
      'receive' => Icons.call_received,
      'invest' => Icons.trending_up,
      'invest_return' => Icons.savings_outlined,
      _ => Icons.receipt_long,
    };
  }
}

class _SwipeActionBackground extends StatelessWidget {
  const _SwipeActionBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final leftAligned = alignment == Alignment.centerLeft;
    final foreground = _readableOn(color);
    return Container(
      alignment: alignment,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: leftAligned
            ? MainAxisAlignment.start
            : MainAxisAlignment.end,
        children: [
          if (!leftAligned) ...[
            Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Icon(icon, color: foreground, size: 20),
          if (leftAligned) ...[
            const SizedBox(width: 8),
            Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Dark ink or white, whichever contrasts more with [fill]. White on the
/// neon fills was 1.6:1 on cyan and 2.9:1 on rose; the dark ink the filled
/// buttons already use is above 4.5:1 on both.
Color _readableOn(Color fill) {
  const ink = Color(0xFF04231A);
  final fillLuminance = fill.computeLuminance();
  final inkContrast = (fillLuminance + 0.05) / (ink.computeLuminance() + 0.05);
  final whiteContrast = 1.05 / (fillLuminance + 0.05);
  return inkContrast >= whiteContrast ? ink : Colors.white;
}

class _TransactionActionsMenu extends StatelessWidget {
  const _TransactionActionsMenu({
    required this.transaction,
    this.onEdit,
    this.onDelete,
  });

  final TransactionRecord transaction;
  final ValueChanged<TransactionRecord>? onEdit;
  final ValueChanged<TransactionRecord>? onDelete;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Transaction actions',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        if (value == 'edit') onEdit?.call(transaction);
        if (value == 'delete') onDelete?.call(transaction);
      },
      itemBuilder: (context) => [
        if (onEdit != null)
          const PopupMenuItem(
            value: 'edit',
            child: Row(
              children: [
                Icon(Icons.edit_outlined, size: 18),
                SizedBox(width: 8),
                Text('Edit'),
              ],
            ),
          ),
        if (onDelete != null)
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete_outline, color: AppTheme.neonRose, size: 18),
                const SizedBox(width: 8),
                Text('Delete', style: TextStyle(color: AppTheme.neonRose)),
              ],
            ),
          ),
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
