import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/app_logger.dart';
import '../core/date_times.dart';
import '../models/money_models.dart';
import 'backup_restore.dart';
import 'category_store.dart';
import 'loan_position.dart';
import 'offline_mutation_queue.dart';
import 'recurring.dart';

class AccountBalance {
  const AccountBalance({required this.account, required this.balance});

  final Account account;
  final double balance;
}

class LedgerEntry {
  const LedgerEntry({
    required this.person,
    required this.youOwe,
    required this.theyOwe,
    required this.netBalance,
    required this.lastActivityAt,
  });

  final Person person;
  final double youOwe;
  final double theyOwe;
  final double netBalance;
  final DateTime? lastActivityAt;
}

class TransactionCursor {
  const TransactionCursor({required this.occurredAt, required this.id});

  final DateTime occurredAt;
  final String id;
}

class TransactionPage {
  const TransactionPage({
    required this.items,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<TransactionRecord> items;
  final TransactionCursor? nextCursor;
  final bool hasMore;
}

class DashboardServerSummary {
  const DashboardServerSummary({
    required this.month,
    required this.accountBalances,
    required this.monthIncome,
    required this.monthExpense,
    required this.transactionCount,
  });

  final DateTime month;
  final Map<String, double> accountBalances;
  final double monthIncome;
  final double monthExpense;
  final int transactionCount;

  factory DashboardServerSummary.fromJson(Map<String, dynamic> json) {
    return DashboardServerSummary(
      month:
          DateTime.tryParse(json['month']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      accountBalances: Map<String, dynamic>.from(
        json['account_balances'] as Map? ?? const {},
      ).map((key, value) => MapEntry(key, _number(value))),
      monthIncome: _number(json['month_income']),
      monthExpense: _number(json['month_expense']),
      transactionCount: _number(json['transaction_count']).round(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'month': month.toIso8601String(),
      'account_balances': accountBalances,
      'month_income': monthIncome,
      'month_expense': monthExpense,
      'transaction_count': transactionCount,
    };
  }
}

/// Renames a category on everything already saved with it.
abstract interface class CategoryRenamer {
  Future<void> renameCategory({
    required CategoryKind kind,
    required String from,
    required String to,
  });
}

abstract interface class AdvancedMoneyDataSource {
  Future<TransactionPage> fetchTransactionPage({
    TransactionCursor? before,
    int limit = 100,
  });

  Future<DashboardServerSummary?> fetchServerSummary(DateTime month);
}

class DashboardSnapshot {
  const DashboardSnapshot({
    required this.accounts,
    required this.people,
    required this.investments,
    required this.transactions,
    required this.budgets,
    this.serverSummary,
    this.recurringRules = const [],
    this.recurringOccurrences = const [],
    this.recurringAvailable = false,
  });

  final List<Account> accounts;
  final List<Person> people;
  final List<Investment> investments;
  final List<TransactionRecord> transactions;
  final List<Budget> budgets;
  final DashboardServerSummary? serverSummary;

  /// Repeating entries (scripts/010_recurring.sql), and the dates of them
  /// already added or skipped.
  final List<RecurringRule> recurringRules;
  final List<RecurringOccurrence> recurringOccurrences;

  /// Whether the server has the recurring tables (scripts/010 was run).
  final bool recurringAvailable;

  /// What's due from [recurringRules] on [today].
  RecurringOverview recurringOverview(DateTime today) {
    if (recurringRules.isEmpty) return RecurringOverview.empty;
    return RecurringOverview.build(
      rules: recurringRules,
      occurrences: recurringOccurrences,
      accounts: accounts,
      today: today,
    );
  }

  factory DashboardSnapshot.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> rows(String key) {
      final value = json[key];
      if (value is! List) return const [];
      return value
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    }

    return DashboardSnapshot(
      accounts: rows('accounts').map(Account.fromJson).toList(),
      people: rows('people').map(Person.fromJson).toList(),
      investments: rows('investments').map(Investment.fromJson).toList(),
      transactions: rows(
        'transactions',
      ).map(TransactionRecord.fromJson).toList(),
      budgets: rows('budgets').map(Budget.fromJson).toList(),
      serverSummary: json['server_summary'] is Map
          ? DashboardServerSummary.fromJson(
              Map<String, dynamic>.from(json['server_summary'] as Map),
            )
          : null,
      recurringRules: rows(
        'recurring_rules',
      ).map(RecurringRule.fromJson).toList(),
      recurringOccurrences: rows(
        'recurring_occurrences',
      ).map(RecurringOccurrence.fromJson).toList(),
      recurringAvailable: json['recurring_available'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'accounts': accounts.map((item) => item.toJson()).toList(),
      'people': people.map((item) => item.toJson()).toList(),
      'investments': investments.map((item) => item.toJson()).toList(),
      'transactions': transactions.map((item) => item.toJson()).toList(),
      'budgets': budgets.map((item) => item.toJson()).toList(),
      'server_summary': serverSummary?.toJson(),
      'recurring_rules': recurringRules.map((item) => item.toJson()).toList(),
      'recurring_occurrences': recurringOccurrences
          .map((item) => item.toJson())
          .toList(),
      'recurring_available': recurringAvailable,
    };
  }

  /// Each account with its balance: the server's when the summary has it,
  /// else to-account amounts minus from-account amounts. Worked out once
  /// per snapshot (see [_SnapshotFigures]); each call gets its own list.
  List<AccountBalance> get accountBalances => [..._figures.accountBalances];

  /// The accounts on the dashboard: all but the archived ones. An archived
  /// account that holds money again (an old entry was edited) stays shown,
  /// so the cards always add up to the total balance.
  List<AccountBalance> get shownAccountBalances {
    return _figures.accountBalances.where((item) {
      return !item.account.archived || item.balance.abs() >= 0.005;
    }).toList();
  }

  /// The accounts a new entry can use: those not archived.
  List<AccountBalance> get activeAccountBalances {
    return _figures.accountBalances
        .where((item) => !item.account.archived)
        .toList();
  }

  /// The accounts an edit of [transaction] can use: the active ones, and an
  /// archived one it already uses.
  List<AccountBalance> accountsForEditing(TransactionRecord transaction) {
    return _figures.accountBalances.where((item) {
      final id = item.account.id;
      return !item.account.archived ||
          id == transaction.fromAccountId ||
          id == transaction.toAccountId;
    }).toList();
  }

  double get totalBalance => _figures.totalBalance;

  _SnapshotFigures get _figures =>
      _snapshotFigures[this] ??= _SnapshotFigures(this);

  /// The closed investment that [transaction] closed, when it's the latest
  /// return of a closed investment (which return closed it isn't stored,
  /// and closing comes with the last one). Otherwise null.
  Investment? investmentClosedBy(TransactionRecord transaction) {
    final investmentId = transaction.investmentId;
    if (transaction.type != 'invest_return' || investmentId == null) {
      return null;
    }
    Investment? investment;
    for (final item in investments) {
      if (item.id == investmentId) investment = item;
    }
    if (investment == null || investment.status != 'closed') return null;

    TransactionRecord? latest;
    for (final item in transactions) {
      if (item.investmentId != investmentId || item.type != 'invest_return') {
        continue;
      }
      if (latest == null ||
          item.occurredAt.isAfter(latest.occurredAt) ||
          (item.occurredAt == latest.occurredAt &&
              item.createdAt.isAfter(latest.createdAt))) {
        latest = item;
      }
    }
    return latest?.id == transaction.id ? investment : null;
  }

  // This month's totals are always worked out here, in the phone's time
  // zone, rather than taken from serverSummary: the summary RPC splits
  // months at UTC midnight (06:00 in Bangladesh), so transactions from the
  // early hours of the 1st landed in the previous month and the header
  // disagreed with the Monthly snapshot panel. Every transaction is loaded
  // anyway. The summary's account balances don't depend on time zone and
  // are still used. Balance adjustments aren't income or spending, so
  // they're left out (they still count in account balances).
  double get monthIncome => _thisMonth().income;

  double get monthExpense => _thisMonth().expense;

  /// This month's income and spending, kept per month so a rebuild doesn't
  /// sum the history again (the month is read from the clock each time).
  ({double income, double expense}) _thisMonth() {
    final now = DateTime.now();
    final key = now.year * 12 + now.month;
    final kept = _figures.months[key];
    if (kept != null) return kept;
    final totals = (
      income: _monthlyTotal(now, (item) => item.countsAsIncome),
      expense: _monthlyTotal(now, (item) => item.countsAsExpense),
    );
    _figures.months[key] = totals;
    return totals;
  }

  double _monthlyTotal(
    DateTime now,
    bool Function(TransactionRecord item) counts,
  ) {
    return transactions
        .where((transaction) {
          final date = transaction.displayDate;
          return counts(transaction) &&
              date.year == now.year &&
              date.month == now.month;
        })
        .fold(0, (total, transaction) => total + transaction.amount);
  }

  List<TransactionRecord> get recentTransactions {
    return transactions.take(12).toList();
  }

  /// Everyone with an open balance, largest first. Worked out once per
  /// snapshot (see [_SnapshotFigures]); each call gets its own list.
  List<LedgerEntry> get ledgerEntries => [..._figures.ledgerEntries];

  double get totalToReceive => _figures.totalToReceive;

  double get totalToPay => _figures.totalToPay;
}

/// The figures of each [DashboardSnapshot], made the first time one is
/// asked for. A snapshot never changes once made (a refresh or a pending
/// change makes a new one), so they never go stale.
final Expando<_SnapshotFigures> _snapshotFigures = Expando(
  'DashboardSnapshot figures',
);

/// A snapshot's account balances and ledger, each from one pass over the
/// transactions. The dashboard asks for them several times a frame, and
/// each ask used to go through the whole history again, once per account
/// and once per person. The sums are the same: each account's and each
/// person's transactions are added in the same order as before.
class _SnapshotFigures {
  factory _SnapshotFigures(DashboardSnapshot snapshot) {
    final balances = _accountBalancesOf(snapshot);
    final entries = _ledgerEntriesOf(snapshot);
    return _SnapshotFigures._(
      accountBalances: balances,
      totalBalance: balances.fold(0, (total, item) => total + item.balance),
      ledgerEntries: entries,
      totalToReceive: entries.fold(
        0,
        (total, entry) =>
            entry.netBalance > 0 ? total + entry.netBalance : total,
      ),
      totalToPay: entries.fold(
        0,
        (total, entry) =>
            entry.netBalance < 0 ? total + entry.netBalance.abs() : total,
      ),
    );
  }

  _SnapshotFigures._({
    required this.accountBalances,
    required this.totalBalance,
    required this.ledgerEntries,
    required this.totalToReceive,
    required this.totalToPay,
  });

  final List<AccountBalance> accountBalances;
  final double totalBalance;
  final List<LedgerEntry> ledgerEntries;
  final double totalToReceive;
  final double totalToPay;

  /// This month's income and spending by `year * 12 + month`.
  final Map<int, ({double income, double expense})> months = {};

  static List<AccountBalance> _accountBalancesOf(DashboardSnapshot snapshot) {
    final remoteBalances = snapshot.serverSummary?.accountBalances;
    final sums = <String, double>{};
    for (final transaction in snapshot.transactions) {
      final to = transaction.toAccountId;
      if (to != null) sums[to] = (sums[to] ?? 0.0) + transaction.amount;
      final from = transaction.fromAccountId;
      if (from != null) sums[from] = (sums[from] ?? 0.0) - transaction.amount;
    }

    final balances = snapshot.accounts.map((account) {
      final balance = remoteBalances?[account.id] ?? sums[account.id] ?? 0.0;
      return AccountBalance(account: account, balance: balance);
    }).toList();

    balances.sort((a, b) {
      final order = {'cash': 0, 'wallet': 1, 'card': 2, 'bank': 3};
      return (order[a.account.type] ?? 99).compareTo(
        order[b.account.type] ?? 99,
      );
    });

    return List.unmodifiable(balances);
  }

  static List<LedgerEntry> _ledgerEntriesOf(DashboardSnapshot snapshot) {
    final byPerson = <String, List<TransactionRecord>>{};
    for (final transaction in snapshot.transactions) {
      final personId = transaction.personId;
      if (personId != null) (byPerson[personId] ??= []).add(transaction);
    }

    final entries = snapshot.people
        .map((person) {
          final position = LoanPosition.from(
            byPerson[person.id] ?? const <TransactionRecord>[],
          );
          return LedgerEntry(
            person: person,
            youOwe: position.youOwe,
            theyOwe: position.theyOwe,
            netBalance: position.netBalance,
            lastActivityAt: position.lastActivityAt,
          );
        })
        .where((entry) {
          return entry.netBalance != 0;
        })
        .toList();

    entries.sort((a, b) {
      final amountCompare = b.netBalance.abs().compareTo(a.netBalance.abs());
      if (amountCompare != 0) return amountCompare;
      final aTime = a.lastActivityAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime = b.lastActivityAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });

    return List.unmodifiable(entries);
  }
}

abstract interface class MoneyDataSource {
  Future<DashboardSnapshot> fetchDashboard();

  Future<void> createMoneyIn({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  });

  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  });

  Future<void> createTransfer({
    required double amount,
    required String fromAccountId,
    required String toAccountId,
    required DateTime occurredAt,
    String? note,
  });

  Future<void> createPerson({
    required String name,
    String? phone,
    String? note,
  });

  Future<void> updatePerson({
    required String personId,
    required String name,
    String? phone,
    String? note,
  });

  Future<void> deletePerson(String personId);

  Future<void> updateAccount({
    required String accountId,
    required String name,
    required double adjustmentAmount,
    required bool addMoney,
    String? note,
  });

  /// Adds an account of [type] (cash, wallet, card or bank). A positive
  /// [openingBalance] is recorded as a balance adjustment into it.
  Future<void> createAccount({
    required String name,
    required String type,
    double openingBalance = 0,
  });

  /// Archives an account (hidden from the dashboard and from new entries,
  /// its history kept) or, with [archived] false, restores it.
  Future<void> setAccountArchived({
    required String accountId,
    required bool archived,
  });

  Future<void> createLoanTransaction({
    required String type,
    required double amount,
    required String accountId,
    required String personId,
    required DateTime occurredAt,
    String? note,
  });

  Future<void> createInvestment({
    required String name,
    required double amount,
    required String fromAccountId,
    required DateTime occurredAt,
    String? description,
    String? note,
  });

  Future<void> addInvestmentFunds({
    required String investmentId,
    required double amount,
    required String fromAccountId,
    required DateTime occurredAt,
    String? note,
  });

  Future<void> recordInvestmentReturn({
    required String investmentId,
    required double amount,
    required String toAccountId,
    required DateTime occurredAt,
    required bool closeInvestment,
    String? note,
  });

  /// Renames an investment, changes its description (empty clears it), or
  /// reopens or closes it ([status] 'active' or 'closed'). Only the values
  /// given change, so reopening doesn't overwrite a rename made elsewhere.
  Future<void> updateInvestment({
    required String investmentId,
    String? name,
    String? description,
    String? status,
  });

  Future<void> updateTransaction({
    required TransactionRecord transaction,
    required double amount,
    required DateTime occurredAt,
    required String accountId,
    String? toAccountId,
    String? personId,
    String? category,
    String? note,
  });

  /// Sets the budgets of [month] for the categories in [changes] only: an
  /// amount above 0 sets that category's budget, null or 0 removes it.
  /// Budgets of other categories are left as they are on the server, so
  /// ones set on the website or another phone are never deleted by a save
  /// made from an older copy here.
  Future<void> saveBudgetChanges({
    required DateTime month,
    required Map<String, double?> changes,
  });

  Future<void> clearBudgetsForMonth(DateTime month);

  Future<void> deleteInvestment(String investmentId);

  Future<void> deleteTransaction(String transactionId);
}

/// Saves recurring entries (scripts/010_recurring.sql). Kept apart from
/// [MoneyDataSource], so a data source without them needs nothing new.
abstract interface class RecurringDataSource {
  /// Adds [rule]. Its id is the mutation's id, so make a new one (UUID v4)
  /// for each rule.
  Future<void> createRecurringRule(RecurringRule rule);

  /// Saves every value of [rule] over the one with its id.
  Future<void> updateRecurringRule(RecurringRule rule);

  /// Deletes a rule. The entries it added stay.
  Future<void> deleteRecurringRule(String ruleId);

  /// Adds the entry for one of a rule's dates and remembers the date as
  /// added. A date already added or skipped (on any phone) adds nothing.
  Future<void> addRecurringEntry(RecurringEntry entry);

  /// Remembers one of a rule's dates as skipped, on every phone.
  Future<void> skipRecurringDate({
    required String ruleId,
    required DateTime date,
  });
}

/// Saves what an investment is worth today
/// (scripts/011_investment_value.sql). Kept apart from [MoneyDataSource]
/// like [RecurringDataSource], so a data source without it needs nothing
/// new.
abstract interface class InvestmentValueDataSource {
  /// Sets [investmentId]'s current value to [value] as of [asOf] (a local
  /// calendar day), or clears it when [value] is null. Only an estimate:
  /// no money moves and no account balance changes.
  Future<void> setInvestmentValue({
    required String investmentId,
    double? value,
    DateTime? asOf,
  });
}

/// The payload of a set_investment_value mutation. A null [value] clears
/// the value and its day.
Map<String, dynamic> investmentValuePayload({
  required String investmentId,
  double? value,
  DateTime? asOf,
}) {
  final day = value == null ? null : asOf;
  return {
    'investment_id': investmentId,
    'current_value': day == null ? null : value,
    'value_as_of': day == null ? null : toSupabaseDate(day),
  };
}

/// Shown when an investment's value is saved before migration 011 is run.
const needsMigration011 =
    "An investment's current value needs the database update in "
    'scripts/011_investment_value.sql. Run it in the Supabase SQL editor, '
    'then open the app again.';

/// Shown for a recurring entry before migration 010 is run.
const needsMigration010 =
    'Recurring entries need the database update in '
    'scripts/010_recurring.sql. Run it in the Supabase SQL editor, then '
    'open the app again.';

class MoneyRepository
    implements
        MoneyDataSource,
        AdvancedMoneyDataSource,
        IdempotentMoneyMutationExecutor,
        CategoryRenamer,
        BackupRestorer,
        RecurringDataSource,
        InvestmentValueDataSource {
  /// [currentUserId] replaces the signed-in user's id (for tests).
  MoneyRepository(this.client, {String? Function()? currentUserId})
    : _userIdOverride = currentUserId;

  final SupabaseClient client;
  final String? Function()? _userIdOverride;
  bool? _advancedRpcAvailable;
  bool? _mutationRpcAvailable;

  /// Whether restore_backup (scripts/009_restore_backup.sql) is installed;
  /// null until the first restore asks.
  bool? _restoreRpcAvailable;

  /// Mutation kinds the server's apply_money_mutation doesn't know yet
  /// (set_budgets and rename_category need migration 005). They're written
  /// to the tables directly instead.
  final Set<String> _kindsWithoutRpc = {};

  /// For each category rename written directly to the tables, the amount
  /// each month's budget under the new name ends up with, worked out on the
  /// first try. A retry after a failure partway reuses them, so a budget
  /// that already took in the renamed one's amount isn't given it twice.
  final Map<String, Map<String, double>> _renamedBudgetTotals = {};

  String? _currentUserId() =>
      _userIdOverride?.call() ?? client.auth.currentUser?.id;

  /// How long a save may take before it's treated as offline and queued.
  /// Retrying is safe: apply_money_mutation ignores a mutation id it has
  /// already applied.
  static const mutationTimeout = Duration(seconds: 20);

  /// How long one read (a table, or a page of transactions) may take.
  static const readTimeout = Duration(seconds: 30);

  /// How long one part of a restore (up to [restoreRowsPerRequest] rows)
  /// may take. One that times out may still have been saved; restoring
  /// again skips whatever was.
  static const restoreTimeout = Duration(seconds: 60);

  static const _transactionColumns =
      'id,type,amount,from_account_id,to_account_id,person_id,'
      'investment_id,category,note,occurred_at,created_at';

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    // Started together and awaited together. (A query builder only sends
    // its request once awaited, so awaiting them one by one used to run
    // them one after another.)
    final accountsFuture = _timed(
      () => client
          .from('accounts')
          // Every column, so archived_at comes along once migration 006 has
          // added it (naming it would fail before then).
          .select()
          .order('created_at'),
    );
    final peopleFuture = _timed(
      () => client
          .from('people')
          .select('id,name,phone,note,created_at')
          .order('name'),
    );
    final investmentsFuture = _timed(
      () => client
          .from('investments')
          // Every column, so current_value and value_as_of come along once
          // migration 011 has added them (naming them would fail before).
          .select()
          .order('created_at', ascending: false),
    );
    final transactionsFuture = _fetchAllTransactions();
    final budgetsFuture = _timed(
      () => client
          .from('budgets')
          .select('id,month,category,amount,created_at,updated_at')
          .order('month', ascending: false)
          .order('category'),
    );
    final summaryFuture = _optionalServerSummary(DateTime.now());
    final recurringFuture = _fetchRecurring();

    await Future.wait<Object?>([
      accountsFuture,
      peopleFuture,
      investmentsFuture,
      transactionsFuture,
      budgetsFuture,
      summaryFuture,
      recurringFuture,
    ]);
    final accountRows = await accountsFuture;
    final personRows = await peopleFuture;
    final investmentRows = await investmentsFuture;
    final transactions = await transactionsFuture;
    final budgetRows = await budgetsFuture;
    final serverSummary = await summaryFuture;
    final recurring = await recurringFuture;

    final accounts = accountRows
        .map((row) => Account.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
    final people = personRows
        .map((row) => Person.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
    final investments = investmentRows
        .map(
          (row) => Investment.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    final budgets = budgetRows
        .map((row) => Budget.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();

    return DashboardSnapshot(
      accounts: accounts,
      people: people,
      investments: investments,
      transactions: transactions,
      budgets: budgets,
      serverSummary: serverSummary,
      recurringRules: recurring.rules,
      recurringOccurrences: recurring.occurrences,
      recurringAvailable: recurring.available,
    );
  }

  /// Recurring rules and the dates of them already added or skipped
  /// (scripts/010_recurring.sql). Before 010 the tables don't exist:
  /// nothing repeats, and the Recurring screen says what to run. Any other
  /// failure fails the refresh like the tables above, so dates already
  /// dealt with are never mistaken for new ones.
  Future<_RecurringRows> _fetchRecurring() async {
    try {
      final rulesFuture = _timed(
        () => client.from('recurring_rules').select().order('created_at'),
      );
      final occurrencesFuture = _fetchRecurringOccurrences();
      await Future.wait<Object?>([rulesFuture, occurrencesFuture]);
      final ruleRows = await rulesFuture;
      return (
        rules: ruleRows
            .map(
              (row) =>
                  RecurringRule.fromJson(Map<String, dynamic>.from(row as Map)),
            )
            .toList(),
        occurrences: await occurrencesFuture,
        available: true,
      );
    } on PostgrestException catch (error) {
      if (!_isMissingTable(error)) rethrow;
      return (
        rules: const <RecurringRule>[],
        occurrences: const <RecurringOccurrence>[],
        available: false,
      );
    }
  }

  /// Every date already added or skipped. A page at a time, until an empty
  /// one, so a server row limit can't cut the list short.
  Future<List<RecurringOccurrence>> _fetchRecurringOccurrences() async {
    const pageSize = 1000;
    final occurrences = <RecurringOccurrence>[];
    var from = 0;
    while (true) {
      final start = from;
      final rows = await _timed(
        () => client
            .from('recurring_occurrences')
            .select('rule_id,occurs_on,action,transaction_id')
            .order('occurs_on')
            .order('rule_id')
            .range(start, start + pageSize - 1),
      );
      if (rows.isEmpty) break;
      occurrences.addAll(
        rows.map(
          (row) => RecurringOccurrence.fromJson(Map<String, dynamic>.from(row)),
        ),
      );
      from += rows.length;
    }
    return occurrences;
  }

  /// Every transaction, newest first. Pages by keyset (each page starts
  /// after the last row of the one before) rather than by offset: a save or
  /// a queued change syncing during the download used to shift the offsets,
  /// so a row came back twice or was skipped, and the totals built from
  /// this list were wrong. Rows are also de-duplicated by id, and paging
  /// stops only on an empty page, so a server limit below [pageSize] can't
  /// cut the history short.
  Future<List<TransactionRecord>> _fetchAllTransactions() async {
    const pageSize = 1000;
    final transactions = <TransactionRecord>[];
    final seen = <String>{};
    String? beforeAt;
    String? beforeId;

    while (true) {
      final afterAt = beforeAt;
      final afterId = beforeId;
      final rows = await _timed(() {
        var query = client.from('transactions').select(_transactionColumns);
        if (afterAt != null && afterId != null) {
          query = query.or(
            'occurred_at.lt.$afterAt,'
            'and(occurred_at.eq.$afterAt,id.lt.$afterId)',
          );
        }
        return query
            .order('occurred_at', ascending: false)
            .order('id', ascending: false)
            .limit(pageSize);
      });
      if (rows.isEmpty) break;

      for (final row in rows) {
        final transaction = TransactionRecord.fromJson(
          Map<String, dynamic>.from(row),
        );
        if (seen.add(transaction.id)) transactions.add(transaction);
      }
      final last = Map<String, dynamic>.from(rows.last);
      beforeAt = _cursorTimestamp(last['occurred_at']);
      beforeId = last['id'].toString();
    }

    return transactions;
  }

  /// [value] as a filter value that keeps the server's full precision:
  /// timestamps have microseconds, which a DateTime on the web drops, and a
  /// cursor that lost them would skip rows sharing the last row's
  /// millisecond.
  String _cursorTimestamp(Object? value) {
    final raw = value?.toString() ?? '';
    // "+" would need escaping in the query string; UTC can be written "Z".
    if (raw.endsWith('+00:00')) return '${raw.substring(0, raw.length - 6)}Z';
    return toSupabaseTimestamp(parseLocalDateTime(raw));
  }

  /// Runs [request] (a query, which only sends when awaited) and gives up
  /// after [limit], so a stalled connection fails like an offline one
  /// instead of hanging the screen.
  Future<T> _timed<T>(
    Future<T> Function() request, [
    Duration limit = readTimeout,
  ]) {
    Future<T> run() async => await request();
    return run().timeout(limit);
  }

  /// The server's account balances, or null when they can't be had. The
  /// balances are worked out on the phone without it, so a failure here
  /// (a timeout on this heavier query, say) mustn't fail the whole refresh.
  Future<DashboardServerSummary?> _optionalServerSummary(DateTime month) async {
    try {
      return await fetchServerSummary(month).timeout(readTimeout);
    } catch (error, stackTrace) {
      AppLogger.error('Dashboard summary unavailable', error, stackTrace);
      return null;
    }
  }

  @override
  Future<void> createMoneyIn({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add a transaction.');
    }

    await client.from('transactions').insert({
      'type': 'income',
      'amount': amount,
      'from_account_id': null,
      'to_account_id': accountId,
      'person_id': null,
      'investment_id': null,
      'category': category,
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });
  }

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add a transaction.');
    }

    await client.from('transactions').insert({
      'type': 'expense',
      'amount': amount,
      'from_account_id': accountId,
      'to_account_id': null,
      'person_id': null,
      'investment_id': null,
      'category': category,
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });
  }

  @override
  Future<void> createTransfer({
    required double amount,
    required String fromAccountId,
    required String toAccountId,
    required DateTime occurredAt,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add a transfer.');
    }

    await client.from('transactions').insert({
      'type': 'transfer',
      'amount': amount,
      'from_account_id': fromAccountId,
      'to_account_id': toAccountId,
      'person_id': null,
      'investment_id': null,
      'category': 'Transfer',
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });
  }

  @override
  Future<void> createPerson({
    required String name,
    String? phone,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add a person.');
    }

    await client.from('people').insert({
      'name': name.trim(),
      'phone': _blankToNull(phone),
      'note': _blankToNull(note),
      'user_id': userId,
    });
  }

  @override
  Future<void> updatePerson({
    required String personId,
    required String name,
    String? phone,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to update a person.');
    }

    await client
        .from('people')
        .update({
          'name': name.trim(),
          'phone': _blankToNull(phone),
          'note': _blankToNull(note),
        })
        .eq('id', personId)
        .eq('user_id', userId);
  }

  @override
  Future<void> deletePerson(String personId) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to delete a person.');
    }

    await client
        .from('people')
        .delete()
        .eq('id', personId)
        .eq('user_id', userId);
  }

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required double adjustmentAmount,
    required bool addMoney,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to update an account.');
    }

    await client
        .from('accounts')
        .update({'name': name.trim()})
        .eq('id', accountId)
        .eq('user_id', userId);

    if (adjustmentAmount <= 0) return;

    await client.from('transactions').insert({
      'type': addMoney ? 'income' : 'expense',
      'amount': adjustmentAmount,
      'from_account_id': addMoney ? null : accountId,
      'to_account_id': addMoney ? accountId : null,
      'person_id': null,
      'investment_id': null,
      'category': 'Balance Adjustment',
      'note':
          _blankToNull(note) ??
          'Manual balance ${addMoney ? 'increase' : 'decrease'}',
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(DateTime.now()),
    });
  }

  @override
  Future<void> createAccount({
    required String name,
    required String type,
    double openingBalance = 0,
  }) async {
    if (_currentUserId() == null) {
      throw const AuthException('You must be signed in to add an account.');
    }
    final mutation = QueuedMoneyMutation(
      id: const Uuid().v4(),
      kind: 'create_account',
      payload: {
        'name': name,
        'type': type,
        'opening_balance': openingBalance,
        'occurred_at': toSupabaseTimestamp(DateTime.now()),
      },
      createdAt: DateTime.now(),
    );
    await executeMutation(mutation);
  }

  @override
  Future<void> setAccountArchived({
    required String accountId,
    required bool archived,
  }) async {
    if (_currentUserId() == null) {
      throw const AuthException('You must be signed in to change an account.');
    }
    final mutation = QueuedMoneyMutation(
      id: const Uuid().v4(),
      kind: 'archive_account',
      payload: {'account_id': accountId, 'archived': archived},
      createdAt: DateTime.now(),
    );
    await executeMutation(mutation);
  }

  /// create_account without migration 006. The account and its starting
  /// balance both get the mutation's id, so a retry after a failure partway
  /// finds them already there instead of adding them twice.
  Future<void> _createAccountDirectly(QueuedMoneyMutation mutation) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add an account.');
    }
    final payload = mutation.payload;
    final type = payload['type'].toString();
    // The accounts table only allows bank from migration 006 on.
    if (type == 'bank') {
      throw const DatabaseUpdateNeededException(_needsMigration006);
    }
    await _insertOnce('accounts', {
      'id': mutation.id,
      'name': payload['name'].toString().trim(),
      'type': type,
      'user_id': userId,
    });
    final opening = _number(payload['opening_balance']);
    if (opening <= 0) return;
    final occurredAt =
        payload['occurred_at'] ?? toSupabaseTimestamp(mutation.createdAt);
    await _insertOnce('transactions', {
      'id': mutation.id,
      'type': 'income',
      'amount': opening,
      'to_account_id': mutation.id,
      'category': 'Balance Adjustment',
      'note': 'Starting balance',
      'user_id': userId,
      'occurred_at': occurredAt,
    });
  }

  /// Inserts [row], taking "already exists" (an earlier attempt got
  /// through) as done.
  Future<void> _insertOnce(String table, Map<String, dynamic> row) async {
    try {
      await client.from(table).insert(row);
    } on PostgrestException catch (error) {
      if (error.code != '23505') rethrow;
    }
  }

  @override
  Future<void> createLoanTransaction({
    required String type,
    required double amount,
    required String accountId,
    required String personId,
    required DateTime occurredAt,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add a loan entry.');
    }

    final moneyIn = type == 'borrow' || type == 'receive';

    await client.from('transactions').insert({
      'type': type,
      'amount': amount,
      'from_account_id': moneyIn ? null : accountId,
      'to_account_id': moneyIn ? accountId : null,
      'person_id': personId,
      'investment_id': null,
      'category': _loanCategory(type),
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });
  }

  @override
  Future<void> createInvestment({
    required String name,
    required double amount,
    required String fromAccountId,
    required DateTime occurredAt,
    String? description,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add an investment.');
    }

    final investmentRow = await client
        .from('investments')
        .insert({
          'name': name.trim(),
          'description': _blankToNull(description),
          'status': 'active',
          'user_id': userId,
        })
        .select('id')
        .single();

    final investmentId = investmentRow['id'].toString();

    await client.from('transactions').insert({
      'type': 'invest',
      'amount': amount,
      'from_account_id': fromAccountId,
      'to_account_id': null,
      'person_id': null,
      'investment_id': investmentId,
      'category': 'Investment',
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });
  }

  @override
  Future<void> addInvestmentFunds({
    required String investmentId,
    required double amount,
    required String fromAccountId,
    required DateTime occurredAt,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to add funds.');
    }

    await client.from('transactions').insert({
      'type': 'invest',
      'amount': amount,
      'from_account_id': fromAccountId,
      'to_account_id': null,
      'person_id': null,
      'investment_id': investmentId,
      'category': 'Investment',
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });
  }

  @override
  Future<void> recordInvestmentReturn({
    required String investmentId,
    required double amount,
    required String toAccountId,
    required DateTime occurredAt,
    required bool closeInvestment,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to record a return.');
    }

    await client.from('transactions').insert({
      'type': 'invest_return',
      'amount': amount,
      'from_account_id': null,
      'to_account_id': toAccountId,
      'person_id': null,
      'investment_id': investmentId,
      'category': 'Investment Return',
      'note': _blankToNull(note),
      'user_id': userId,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    });

    if (!closeInvestment) return;

    await client
        .from('investments')
        .update({'status': 'closed'})
        .eq('id', investmentId)
        .eq('user_id', userId);
  }

  /// Sent as one update_investment mutation (migration 007). Without it, the
  /// investments table is written directly ([_updateInvestmentDirectly]);
  /// setting values rather than adding to them, so a retry is harmless.
  @override
  Future<void> updateInvestment({
    required String investmentId,
    String? name,
    String? description,
    String? status,
  }) async {
    if (_currentUserId() == null) {
      throw const AuthException('You must be signed in to change investments.');
    }
    final mutation = QueuedMoneyMutation(
      id: const Uuid().v4(),
      kind: 'update_investment',
      payload: investmentUpdatePayload(
        investmentId: investmentId,
        name: name,
        description: description,
        status: status,
      ),
      createdAt: DateTime.now(),
    );
    await executeMutation(mutation);
  }

  /// Sent as one set_investment_value mutation. It only exists from
  /// migration 011 on, along with the columns it writes, so without it the
  /// change fails with [DatabaseUpdateNeededException] (nothing to write
  /// directly).
  @override
  Future<void> setInvestmentValue({
    required String investmentId,
    double? value,
    DateTime? asOf,
  }) async {
    if (_currentUserId() == null) {
      throw const AuthException('You must be signed in to change investments.');
    }
    await executeMutation(
      QueuedMoneyMutation(
        id: const Uuid().v4(),
        kind: 'set_investment_value',
        payload: investmentValuePayload(
          investmentId: investmentId,
          value: value,
          asOf: asOf,
        ),
        createdAt: DateTime.now(),
      ),
    );
  }

  /// update_investment without migration 007.
  Future<void> _updateInvestmentDirectly(Map<String, dynamic> payload) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to change investments.');
    }
    final update = <String, Object?>{};
    if (payload.containsKey('name')) {
      final name = payload['name']?.toString().trim() ?? '';
      if (name.isEmpty) {
        throw const PostgrestException(
          message: 'An investment needs a name',
          code: '22000',
        );
      }
      update['name'] = name;
    }
    if (payload.containsKey('description')) {
      update['description'] = _blankToNull(payload['description']?.toString());
    }
    if (payload.containsKey('status')) {
      final status = payload['status']?.toString();
      if (status != 'active' && status != 'closed') {
        throw const PostgrestException(
          message: 'An investment is either active or closed',
          code: '22000',
        );
      }
      update['status'] = status;
    }
    if (update.isEmpty) return;

    final updatedRows = await client
        .from('investments')
        .update(update)
        .eq('id', payload['investment_id'].toString())
        .eq('user_id', userId)
        .select('id');
    if (updatedRows.isEmpty) {
      throw const PostgrestException(
        message: 'No matching investment was updated.',
        code: 'P0002',
      );
    }
  }

  @override
  Future<void> updateTransaction({
    required TransactionRecord transaction,
    required double amount,
    required DateTime occurredAt,
    required String accountId,
    String? toAccountId,
    String? personId,
    String? category,
    String? note,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException(
        'You must be signed in to update a transaction.',
      );
    }

    final type = transaction.type;
    final moneyIn = transaction.isIncomeLike;
    final transfer = type == 'transfer';
    final loan = const {'borrow', 'lend', 'repay', 'receive'}.contains(type);
    final investment = const {'invest', 'invest_return'}.contains(type);

    final update = <String, Object?>{
      'amount': amount,
      'note': _blankToNull(note),
      'occurred_at': toSupabaseTimestamp(occurredAt),
      'person_id': investment ? transaction.personId : _blankToNull(personId),
      'category': transfer
          ? 'Transfer'
          : loan
          ? _loanCategory(type)
          : _blankToNull(category) ?? transaction.category,
    };

    if (transfer) {
      update['from_account_id'] = accountId;
      update['to_account_id'] = toAccountId;
    } else if (moneyIn) {
      update['from_account_id'] = null;
      update['to_account_id'] = accountId;
    } else {
      update['from_account_id'] = accountId;
      update['to_account_id'] = null;
    }

    final updatedRows = await client
        .from('transactions')
        .update(update)
        .eq('id', transaction.id)
        .select('id');

    if (updatedRows.isEmpty) {
      throw const PostgrestException(
        message: 'No matching transaction was updated.',
        code: 'P0002',
      );
    }
  }

  /// Written to the table one category at a time. Each step sets a value
  /// rather than adding to one, so running it again after a failure partway
  /// gives the same result. (apply_money_mutation does it in one step from
  /// migration 005 on; this is its fallback.)
  @override
  Future<void> saveBudgetChanges({
    required DateTime month,
    required Map<String, double?> changes,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to save budgets.');
    }

    final monthKey = _monthKey(month);
    final now = toSupabaseTimestamp(DateTime.now());
    for (final entry in changes.entries) {
      final category = entry.key.trim();
      if (category.isEmpty) continue;
      final amount = entry.value;
      if (amount == null || amount <= 0) {
        await client
            .from('budgets')
            .delete()
            .eq('user_id', userId)
            .eq('month', monthKey)
            .eq('category', category);
        continue;
      }
      final updated = await client
          .from('budgets')
          .update({'amount': amount, 'updated_at': now})
          .eq('user_id', userId)
          .eq('month', monthKey)
          .eq('category', category)
          .select('id');
      if (updated.isNotEmpty) continue;
      await client.from('budgets').insert({
        'month': monthKey,
        'category': category,
        'amount': amount,
        'user_id': userId,
        'updated_at': now,
      });
    }
  }

  /// Replaces every budget of [month]. Only for replace_budgets changes
  /// queued by an older version of the app: saves now go through
  /// [saveBudgetChanges].
  Future<void> _replaceBudgetsForMonth({
    required DateTime month,
    required Map<String, double> budgets,
  }) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to save budgets.');
    }

    final monthKey = _monthKey(month);
    await client
        .from('budgets')
        .delete()
        .eq('month', monthKey)
        .eq('user_id', userId);

    final rows = budgets.entries
        .where((entry) => entry.key.trim().isNotEmpty && entry.value > 0)
        .map(
          (entry) => {
            'month': monthKey,
            'category': entry.key.trim(),
            'amount': entry.value,
            'user_id': userId,
            'updated_at': toSupabaseTimestamp(DateTime.now()),
          },
        )
        .toList();

    if (rows.isEmpty) return;

    await client.from('budgets').insert(rows);
  }

  @override
  Future<void> clearBudgetsForMonth(DateTime month) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to clear budgets.');
    }

    await client
        .from('budgets')
        .delete()
        .eq('month', _monthKey(month))
        .eq('user_id', userId);
  }

  @override
  Future<void> deleteInvestment(String investmentId) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to delete investments.');
    }

    await client
        .from('transactions')
        .delete()
        .eq('investment_id', investmentId)
        .eq('user_id', userId);

    await client
        .from('investments')
        .delete()
        .eq('id', investmentId)
        .eq('user_id', userId);
  }

  /// Renames [from] to [to] on every income or expense transaction and,
  /// for expenses, every budget. A budget already under [to] in the same
  /// month absorbs the renamed one's amount. Needs a connection; it isn't
  /// queued, since the category list only changes once this succeeds.
  ///
  /// Sent as one rename_category mutation, which apply_money_mutation
  /// (migration 005) applies in a single transaction, so it either happens
  /// completely or not at all and trying again is safe. Without migration
  /// 005 it's written to the tables directly ([_renameCategoryDirectly]).
  @override
  Future<void> renameCategory({
    required CategoryKind kind,
    required String from,
    required String to,
  }) async {
    if (_currentUserId() == null) {
      throw const AuthException('You must be signed in to rename a category.');
    }
    final mutation = QueuedMoneyMutation(
      id: const Uuid().v4(),
      kind: 'rename_category',
      payload: {'kind': kind.name, 'from': from, 'to': to},
      createdAt: DateTime.now(),
    );
    await executeMutation(mutation);
    _renamedBudgetTotals.remove(_renameKey(mutation.payload));
  }

  /// The rename without migration 005: several requests. Every step sets a
  /// value, and a budget's new total is worked out once and kept until the
  /// rename succeeds (in [_renamedBudgetTotals]), so trying again after a
  /// failure partway finishes the rename without counting an amount twice.
  Future<void> _renameCategoryDirectly(Map<String, dynamic> payload) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to rename a category.');
    }
    final from = payload['from'].toString();
    final to = payload['to'].toString();
    final expense = payload['kind'] != CategoryKind.income.name;
    if (from == to) return;

    await client
        .from('transactions')
        .update({'category': to})
        .eq('user_id', userId)
        .eq('type', expense ? 'expense' : 'income')
        .eq('category', from);

    if (!expense) return;
    final renamed = await client
        .from('budgets')
        .select('id,month,amount')
        .eq('user_id', userId)
        .eq('category', from);
    if (renamed.isEmpty) return;
    final existing = await client
        .from('budgets')
        .select('id,month,amount')
        .eq('user_id', userId)
        .eq('category', to);
    final existingByMonth = {
      for (final row in existing) row['month'].toString(): row,
    };
    final key = _renameKey(payload);
    final totals = _renamedBudgetTotals.putIfAbsent(key, () => {});
    final now = toSupabaseTimestamp(DateTime.now());
    for (final budget in renamed) {
      final month = budget['month'].toString();
      final target = existingByMonth[month];
      if (target == null) {
        await client
            .from('budgets')
            .update({'category': to, 'updated_at': now})
            .eq('id', budget['id'] as Object);
        continue;
      }
      // Kept before writing: if the delete below fails, the budget already
      // holds this total, and the retry must not add the amount again.
      final sum = _number(target['amount']) + _number(budget['amount']);
      final total = totals.putIfAbsent(month, () => sum);
      await client
          .from('budgets')
          .update({'amount': total, 'updated_at': now})
          .eq('id', target['id'] as Object);
      await client.from('budgets').delete().eq('id', budget['id'] as Object);
    }
  }

  String _renameKey(Map<String, dynamic> payload) =>
      '${payload['kind']}|${payload['from']}|${payload['to']}';

  /// One request of a backup restore (see backup_restore.dart): adds the
  /// rows that aren't saved, for the signed-in user, keeping their ids and
  /// timestamps. Never queued: it needs a connection.
  ///
  /// With migration 009 it's one call to restore_backup, which the server
  /// runs in one transaction. Without it the same rows are written to the
  /// tables directly, each insert skipping ids already taken.
  @override
  Future<RestoreCounts> restoreChunk(RestoreChunk chunk) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException('You must be signed in to restore a backup.');
    }
    if (_restoreRpcAvailable != false) {
      try {
        final answer = await _timed(
          () => client.rpc(
            'restore_backup',
            params: {'p_backup': chunk.toJson()},
          ),
          restoreTimeout,
        );
        _restoreRpcAvailable = true;
        return RestoreCounts.fromServer(answer);
      } on PostgrestException catch (error) {
        if (!_isMissingRpc(error)) rethrow;
        _restoreRpcAvailable = false;
      }
    }
    return _restoreChunkDirectly(chunk, userId);
  }

  /// [restoreChunk] without migration 009: an insert per table, in the
  /// same order, each ignoring rows whose id is already taken ("on conflict
  /// do nothing"), so it's as safe to repeat.
  Future<RestoreCounts> _restoreChunkDirectly(
    RestoreChunk chunk,
    String userId,
  ) async {
    Future<int> addMissing(
      String table,
      List<Map<String, dynamic>> rows,
    ) async {
      if (rows.isEmpty) return 0;
      final added = await _timed(
        () => client
            .from(table)
            .upsert(
              [
                for (final row in rows) {...row, 'user_id': userId},
              ],
              onConflict: 'id',
              ignoreDuplicates: true,
            )
            // Only the rows actually inserted come back.
            .select('id'),
        restoreTimeout,
      );
      return added.length;
    }

    // archived_at only exists from migration 006 on, so it's only sent when
    // an account has one.
    final accounts = chunk[BackupTable.accounts];
    final anyArchived = accounts.any((row) => row['archived_at'] != null);
    final accountsAdded = await addMissing('accounts', [
      for (final row in accounts)
        anyArchived ? row : (Map.of(row)..remove('archived_at')),
    ]);
    final peopleAdded = await addMissing('people', chunk[BackupTable.people]);
    final investmentsAdded = await _addInvestments(
      chunk[BackupTable.investments],
      addMissing,
    );

    // Like restore_backup: a transaction is only added when its accounts,
    // person and investment are this user's own.
    final transactions = chunk[BackupTable.transactions];
    final linked = await _withOwnLinks(transactions);
    final transactionsAdded = await addMissing('transactions', linked);

    final budgets = chunk[BackupTable.budgets];
    int budgetsAdded;
    try {
      budgetsAdded = await addMissing('budgets', budgets);
    } on PostgrestException catch (error) {
      // A budget for one of these months and categories was set since the
      // restore was checked: add the others one by one, keeping that one.
      if (error.code != '23505') rethrow;
      budgetsAdded = 0;
      for (final row in budgets) {
        try {
          budgetsAdded += await addMissing('budgets', [row]);
        } on PostgrestException catch (rowError) {
          if (rowError.code != '23505') rethrow;
        }
      }
    }

    return RestoreCounts(
      added: {
        BackupTable.accounts: accountsAdded,
        BackupTable.people: peopleAdded,
        BackupTable.investments: investmentsAdded,
        BackupTable.transactions: transactionsAdded,
        BackupTable.budgets: budgetsAdded,
      },
      transactionsLeftOut: transactions.length - linked.length,
    );
  }

  /// Adds the investments of a restore part. Their current values only go
  /// when one has a value (every row then names both columns, so the
  /// request is the same shape), and are dropped if the server doesn't
  /// have the columns yet (migration 011 not run): the investments still
  /// come back, without a value.
  Future<int> _addInvestments(
    List<Map<String, dynamic>> rows,
    Future<int> Function(String table, List<Map<String, dynamic>> rows) add,
  ) async {
    const valueColumns = ['current_value', 'value_as_of'];
    List<Map<String, dynamic>> withoutValues() => [
      for (final row in rows)
        Map.of(row)..removeWhere((key, _) => valueColumns.contains(key)),
    ];
    final anyValue = rows.any((row) => row['current_value'] != null);
    if (!anyValue) return add('investments', withoutValues());
    try {
      return await add('investments', [
        for (final row in rows)
          {
            ...row,
            'current_value': row['current_value'],
            'value_as_of': row['value_as_of'],
          },
      ]);
    } on PostgrestException catch (error) {
      if (!_isMissingColumn(error)) rethrow;
      return add('investments', withoutValues());
    }
  }

  /// The [transactions] whose accounts, person and investment the
  /// signed-in user can see, which row-level security limits to their own.
  Future<List<Map<String, dynamic>>> _withOwnLinks(
    List<Map<String, dynamic>> transactions,
  ) async {
    if (transactions.isEmpty) return transactions;
    Future<Set<String>> visible(String table, Iterable<Object?> ids) async {
      final wanted = {
        for (final id in ids)
          if (id is String) id,
      };
      if (wanted.isEmpty) return const {};
      final rows = await _timed(
        () => client.from(table).select('id').inFilter('id', wanted.toList()),
      );
      return {for (final row in rows) row['id'].toString().toLowerCase()};
    }

    final accounts = await visible('accounts', [
      for (final row in transactions) ...[
        row['from_account_id'],
        row['to_account_id'],
      ],
    ]);
    final people = await visible('people', [
      for (final row in transactions) row['person_id'],
    ]);
    final investments = await visible('investments', [
      for (final row in transactions) row['investment_id'],
    ]);
    bool has(Object? id, Set<String> within) =>
        id == null || within.contains(id);
    return [
      for (final row in transactions)
        if (has(row['from_account_id'], accounts) &&
            has(row['to_account_id'], accounts) &&
            has(row['person_id'], people) &&
            has(row['investment_id'], investments))
          row,
    ];
  }

  @override
  Future<void> deleteTransaction(String transactionId) async {
    final userId = _currentUserId();
    if (userId == null) {
      throw const AuthException(
        'You must be signed in to delete a transaction.',
      );
    }

    final deletedRows = await client
        .from('transactions')
        .delete()
        .eq('id', transactionId)
        .select('id');

    if (deletedRows.isEmpty) {
      throw const PostgrestException(
        message: 'No matching transaction was deleted.',
        code: 'P0002',
      );
    }
  }

  @override
  Future<void> createRecurringRule(RecurringRule rule) =>
      _sendRecurring(recurringCreateMutation(rule));

  @override
  Future<void> updateRecurringRule(RecurringRule rule) =>
      _sendRecurring(recurringUpdateMutation(rule));

  @override
  Future<void> deleteRecurringRule(String ruleId) =>
      _sendRecurring(recurringDeleteMutation(ruleId));

  @override
  Future<void> addRecurringEntry(RecurringEntry entry) =>
      _sendRecurring(recurringAddMutation(entry));

  @override
  Future<void> skipRecurringDate({
    required String ruleId,
    required DateTime date,
  }) => _sendRecurring(recurringSkipMutation(ruleId, date));

  /// Recurring changes only go through apply_money_mutation (migration
  /// 010): there's no table to write to before it.
  Future<void> _sendRecurring(RecurringMutation change) async {
    if (_currentUserId() == null) {
      throw const AuthException(
        'You must be signed in to change recurring entries.',
      );
    }
    await executeMutation(
      QueuedMoneyMutation(
        id: change.id ?? const Uuid().v4(),
        kind: change.kind,
        payload: change.payload,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<TransactionPage> fetchTransactionPage({
    TransactionCursor? before,
    int limit = 100,
  }) async {
    final safeLimit = limit.clamp(1, 250);
    if (_advancedRpcAvailable == false) {
      return _fetchTransactionPageDirect(before: before, limit: safeLimit);
    }
    try {
      final result = await client.rpc(
        'money_master_transaction_page',
        params: {
          'p_before': before == null
              ? null
              : toSupabaseTimestamp(before.occurredAt),
          'p_before_id': before?.id,
          'p_limit': safeLimit,
        },
      );
      _advancedRpcAvailable = true;
      return _transactionPageFromRows(result, safeLimit);
    } on PostgrestException catch (error) {
      if (!_isMissingRpc(error)) rethrow;
      _advancedRpcAvailable = false;
      return _fetchTransactionPageDirect(before: before, limit: safeLimit);
    }
  }

  Future<TransactionPage> _fetchTransactionPageDirect({
    TransactionCursor? before,
    required int limit,
  }) async {
    var query = client
        .from('transactions')
        .select(
          'id,type,amount,from_account_id,to_account_id,person_id,'
          'investment_id,category,note,occurred_at,created_at',
        );
    if (before != null) {
      // Matches the tie-break in the money_master_transaction_page RPC: rows
      // sharing the exact same occurred_at as the cursor must still be
      // ordered by id, or same-timestamp transactions can be skipped between
      // pages.
      final beforeAt = toSupabaseTimestamp(before.occurredAt);
      query = query.or(
        'occurred_at.lt.$beforeAt,'
        'and(occurred_at.eq.$beforeAt,id.lt.${before.id})',
      );
    }
    final rows = await query
        .order('occurred_at', ascending: false)
        .order('id', ascending: false)
        .limit(limit);
    return _transactionPageFromRows(rows, limit);
  }

  TransactionPage _transactionPageFromRows(Object? value, int limit) {
    final rows = value is List ? value : const [];
    final items = rows
        .whereType<Map>()
        .map(
          (row) => TransactionRecord.fromJson(Map<String, dynamic>.from(row)),
        )
        .toList();
    final last = items.lastOrNull;
    return TransactionPage(
      items: items,
      nextCursor: last == null
          ? null
          : TransactionCursor(occurredAt: last.occurredAt, id: last.id),
      hasMore: items.length == limit,
    );
  }

  @override
  Future<DashboardServerSummary?> fetchServerSummary(DateTime month) async {
    if (_advancedRpcAvailable == false) return null;
    try {
      final result = await client.rpc(
        'money_master_dashboard_summary',
        params: {'p_month': _monthKey(month)},
      );
      if (result is! Map) return null;
      final rows = result['account_balances'];
      final balances = <String, double>{};
      if (rows is List) {
        for (final row in rows.whereType<Map>()) {
          balances[row['account_id'].toString()] = _number(row['balance']);
        }
      }
      _advancedRpcAvailable = true;
      return DashboardServerSummary(
        month: DateTime(month.year, month.month),
        accountBalances: balances,
        monthIncome: _number(result['month_income']),
        monthExpense: _number(result['month_expense']),
        transactionCount: _number(result['transaction_count']).round(),
      );
    } on PostgrestException catch (error) {
      if (_isMissingRpc(error)) {
        _advancedRpcAvailable = false;
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    if (_mutationRpcAvailable == false ||
        _kindsWithoutRpc.contains(mutation.kind)) {
      await _executeLegacyMutation(mutation);
      return;
    }
    try {
      // A stalled save throws TimeoutException, which the queue treats like
      // being offline: the change is kept and sent again later.
      await _timed(
        () => client.rpc(
          'apply_money_mutation',
          params: {
            'p_mutation_id': mutation.id,
            'p_kind': mutation.kind,
            'p_payload': mutation.payload,
          },
        ),
        mutationTimeout,
      );
      _mutationRpcAvailable = true;
    } on PostgrestException catch (error) {
      if (_isMissingRpc(error)) {
        _mutationRpcAvailable = false;
      } else if (_isUnsupportedKind(error)) {
        // The server's apply_money_mutation predates this kind (migration
        // 005 hasn't been run). Nothing was written: the error rolled back
        // its receipt too.
        _kindsWithoutRpc.add(mutation.kind);
      } else {
        rethrow;
      }
      await _executeLegacyMutation(mutation);
    }
  }

  Future<void> _executeLegacyMutation(QueuedMoneyMutation mutation) async {
    final payload = mutation.payload;
    switch (mutation.kind) {
      case 'money_in':
        await createMoneyIn(
          amount: _number(payload['amount']),
          accountId: payload['account_id'].toString(),
          category: payload['category'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          note: payload['note']?.toString(),
        );
      case 'money_out':
        await createMoneyOut(
          amount: _number(payload['amount']),
          accountId: payload['account_id'].toString(),
          category: payload['category'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          note: payload['note']?.toString(),
        );
      case 'transfer':
        await createTransfer(
          amount: _number(payload['amount']),
          fromAccountId: payload['from_account_id'].toString(),
          toAccountId: payload['to_account_id'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          note: payload['note']?.toString(),
        );
      case 'create_person':
        await createPerson(
          name: payload['name'].toString(),
          phone: payload['phone']?.toString(),
          note: payload['note']?.toString(),
        );
      case 'update_person':
        await updatePerson(
          personId: payload['person_id'].toString(),
          name: payload['name'].toString(),
          phone: payload['phone']?.toString(),
          note: payload['note']?.toString(),
        );
      case 'delete_person':
        await deletePerson(payload['person_id'].toString());
      case 'update_account':
        await updateAccount(
          accountId: payload['account_id'].toString(),
          name: payload['name'].toString(),
          adjustmentAmount: _number(payload['adjustment_amount']),
          addMoney: payload['add_money'] == true,
          note: payload['note']?.toString(),
        );
      case 'loan':
        await createLoanTransaction(
          type: payload['type'].toString(),
          amount: _number(payload['amount']),
          accountId: payload['account_id'].toString(),
          personId: payload['person_id'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          note: payload['note']?.toString(),
        );
      case 'create_investment':
        await createInvestment(
          name: payload['name'].toString(),
          amount: _number(payload['amount']),
          fromAccountId: payload['from_account_id'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          description: payload['description']?.toString(),
          note: payload['note']?.toString(),
        );
      case 'add_investment_funds':
        await addInvestmentFunds(
          investmentId: payload['investment_id'].toString(),
          amount: _number(payload['amount']),
          fromAccountId: payload['from_account_id'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          note: payload['note']?.toString(),
        );
      case 'investment_return':
        await recordInvestmentReturn(
          investmentId: payload['investment_id'].toString(),
          amount: _number(payload['amount']),
          toAccountId: payload['to_account_id'].toString(),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          closeInvestment: payload['close_investment'] == true,
          note: payload['note']?.toString(),
        );
      case 'update_investment':
        await _updateInvestmentDirectly(payload);
      case 'set_investment_value':
        // Its columns come with migration 011, along with this kind.
        throw const DatabaseUpdateNeededException(needsMigration011);
      case 'update_transaction':
        final transaction = TransactionRecord.fromJson(
          Map<String, dynamic>.from(payload['transaction'] as Map),
        );
        await updateTransaction(
          transaction: transaction,
          amount: _number(payload['amount']),
          occurredAt: _payloadDate(payload, 'occurred_at'),
          accountId: payload['account_id'].toString(),
          toAccountId: payload['to_account_id']?.toString(),
          personId: payload['person_id']?.toString(),
          category: payload['category']?.toString(),
          note: payload['note']?.toString(),
        );
      case 'replace_budgets':
        final values = Map<String, dynamic>.from(
          payload['budgets'] as Map? ?? const {},
        ).map((key, value) => MapEntry(key, _number(value)));
        await _replaceBudgetsForMonth(
          month: _payloadDate(payload, 'month'),
          budgets: values,
        );
      case 'set_budgets':
        final changes = <String, double?>{};
        final listed = payload['changes'];
        if (listed is Map) {
          for (final entry in listed.entries) {
            changes[entry.key.toString()] = _nullableNumber(entry.value);
          }
        }
        await saveBudgetChanges(
          month: _payloadDate(payload, 'month'),
          changes: changes,
        );
      case 'rename_category':
        await _renameCategoryDirectly(payload);
      case 'create_account':
        await _createAccountDirectly(mutation);
      case 'archive_account':
        // Needs the archived_at column, which migration 006 adds along with
        // archive_account itself.
        throw const DatabaseUpdateNeededException(_needsMigration006);
      case 'create_recurring_rule':
      case 'update_recurring_rule':
      case 'delete_recurring_rule':
      case 'add_recurring':
      case 'skip_recurring':
        // Their tables come with migration 010, along with these kinds.
        throw const DatabaseUpdateNeededException(needsMigration010);
      case 'clear_budgets':
        await clearBudgetsForMonth(_payloadDate(payload, 'month'));
      case 'delete_investment':
        await deleteInvestment(payload['investment_id'].toString());
      case 'delete_transaction':
        try {
          await deleteTransaction(payload['transaction_id'].toString());
        } on PostgrestException catch (error) {
          if (error.message != 'No matching transaction was deleted.') rethrow;
        }
      default:
        throw ArgumentError.value(
          mutation.kind,
          'mutation.kind',
          'Unsupported money mutation',
        );
    }
  }
}

String? _blankToNull(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

/// The payload of an update_investment mutation: only the values that
/// change are listed. An empty [description] clears it.
Map<String, dynamic> investmentUpdatePayload({
  required String investmentId,
  String? name,
  String? description,
  String? status,
}) {
  return {
    'investment_id': investmentId,
    if (name != null) 'name': name.trim(),
    if (description != null) 'description': description.trim(),
    'status': ?status,
  };
}

String _loanCategory(String type) {
  return switch (type) {
    'borrow' => 'Borrowed Money',
    'lend' => 'Loan Given',
    'repay' => 'Loan Repayment',
    'receive' => 'Loan Received Back',
    _ => 'Loan',
  };
}

String _monthKey(DateTime month) {
  final year = month.year.toString().padLeft(4, '0');
  final value = month.month.toString().padLeft(2, '0');
  return '$year-$value-01';
}

bool _isMissingRpc(PostgrestException error) {
  return error.code == 'PGRST202' || error.code == '42883';
}

/// Shown for a bank account or an archive before migration 006 is run.
const _needsMigration006 =
    'This needs the database update in scripts/006_manage_accounts.sql. '
    'Run it in the Supabase SQL editor, then try again.';

/// apply_money_mutation's answer to a kind it doesn't handle.
bool _isUnsupportedKind(PostgrestException error) {
  return error.code == '22023' &&
      error.message.startsWith('Unsupported mutation kind');
}

double _number(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

double? _nullableNumber(Object? value) => value == null ? null : _number(value);

DateTime _payloadDate(Map<String, dynamic> payload, String key) {
  return DateTime.parse(payload[key].toString());
}

/// What [MoneyRepository] reads from the recurring tables.
typedef _RecurringRows = ({
  List<RecurringRule> rules,
  List<RecurringOccurrence> occurrences,
  bool available,
});

/// A table that isn't there: scripts/010_recurring.sql hasn't been run.
bool _isMissingTable(PostgrestException error) {
  return error.code == 'PGRST205' || error.code == '42P01';
}

/// A column that isn't there, such as current_value before
/// scripts/011_investment_value.sql.
bool _isMissingColumn(PostgrestException error) {
  return error.code == 'PGRST204' || error.code == '42703';
}
