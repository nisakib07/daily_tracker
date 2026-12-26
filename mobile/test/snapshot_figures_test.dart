import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/loan_position.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/models/money_models.dart';

/// The dashboard's balances and ledger are worked out once per snapshot,
/// in one pass over the history. These check the numbers are exactly the
/// ones the old way gave (a sum over the whole history for each account and
/// each person), down to the last bit of each double.
void main() {
  for (final seed in [1, 2, 3, 42, 2026]) {
    test('balances match the per-account sums (history $seed)', () {
      final snapshot = _randomSnapshot(seed);
      final expected = _oldAccountBalances(snapshot);
      final edited = snapshot.transactions.first;
      bool editable(AccountBalance item) {
        final id = item.account.id;
        return !item.account.archived ||
            id == edited.fromAccountId ||
            id == edited.toAccountId;
      }

      final shown = expected.where(_shownOnDashboard).toList();
      final active = expected.where((item) => !item.account.archived).toList();
      final forEditing = expected.where(editable).toList();

      expect(_balances(snapshot.accountBalances), _balances(expected));
      expect(
        snapshot.totalBalance,
        expected.fold<double>(0, (total, item) => total + item.balance),
      );
      expect(_balances(snapshot.shownAccountBalances), _balances(shown));
      expect(_balances(snapshot.activeAccountBalances), _balances(active));
      expect(
        _balances(snapshot.accountsForEditing(edited)),
        _balances(forEditing),
      );
    });

    test('ledger matches the per-person positions (history $seed)', () {
      final snapshot = _randomSnapshot(seed);
      final expected = _oldLedgerEntries(snapshot);

      expect(_entries(snapshot.ledgerEntries), _entries(expected));
      expect(
        snapshot.totalToReceive,
        expected.fold<double>(
          0,
          (total, entry) =>
              entry.netBalance > 0 ? total + entry.netBalance : total,
        ),
      );
      expect(
        snapshot.totalToPay,
        expected.fold<double>(
          0,
          (total, entry) =>
              entry.netBalance < 0 ? total + entry.netBalance.abs() : total,
        ),
      );
    });

    test('this month matches the old totals (history $seed)', () {
      final snapshot = _randomSnapshot(seed);
      final income = _oldMonthlyTotal(snapshot, (item) => item.countsAsIncome);
      final expense = _oldMonthlyTotal(
        snapshot,
        (item) => item.countsAsExpense,
      );

      expect(snapshot.monthIncome, income);
      expect(snapshot.monthExpense, expense);
      // Asked again, from what was kept: the same.
      expect(snapshot.monthIncome, income);
      expect(snapshot.monthExpense, expense);
    });
  }

  test('the server summary still supplies the balances it has', () {
    final plain = _randomSnapshot(5);
    final first = plain.accounts.first.id;
    final snapshot = DashboardSnapshot(
      accounts: plain.accounts,
      people: plain.people,
      investments: const [],
      transactions: plain.transactions,
      budgets: const [],
      serverSummary: DashboardServerSummary(
        month: DateTime(2026, 7),
        accountBalances: {first: 123.45},
        monthIncome: 0,
        monthExpense: 0,
        transactionCount: 0,
      ),
    );

    final balances = {
      for (final item in snapshot.accountBalances)
        item.account.id: item.balance,
    };
    expect(balances[first], 123.45);
    expect(
      _balances(snapshot.accountBalances),
      _balances(_oldAccountBalances(snapshot)),
    );
  });

  test('each call gets its own list, so changing one changes nothing', () {
    final snapshot = _randomSnapshot(9);
    final balances = snapshot.accountBalances;
    final entries = snapshot.ledgerEntries;
    expect(entries, isNotEmpty);

    balances.clear();
    entries.clear();

    expect(snapshot.accountBalances, hasLength(snapshot.accounts.length));
    expect(snapshot.ledgerEntries, isNotEmpty);
    final again = snapshot.accountBalances;
    expect(identical(again, snapshot.accountBalances), isFalse);
  });

  test('a new snapshot has its own figures', () {
    final before = _randomSnapshot(11);
    final after = DashboardSnapshot(
      accounts: before.accounts,
      people: before.people,
      investments: const [],
      transactions: [
        ...before.transactions,
        TransactionRecord(
          id: 'late-income',
          type: 'income',
          amount: 1000.5,
          toAccountId: before.accounts.first.id,
          occurredAt: DateTime.now(),
          createdAt: DateTime.now(),
        ),
      ],
      budgets: const [],
    );

    expect(before.totalBalance, isNot(after.totalBalance));
    expect(
      _balances(after.accountBalances),
      _balances(_oldAccountBalances(after)),
    );
  });
}

bool _shownOnDashboard(AccountBalance item) =>
    !item.account.archived || item.balance.abs() >= 0.005;

List<String> _balances(List<AccountBalance> items) {
  return [for (final item in items) '${item.account.id}=${item.balance}'];
}

List<String> _entries(List<LedgerEntry> entries) {
  return [for (final entry in entries) _describeEntry(entry)];
}

String _describeEntry(LedgerEntry entry) {
  return '${entry.person.id}: ${entry.theyOwe}/${entry.youOwe}/'
      '${entry.netBalance}/${entry.lastActivityAt?.toIso8601String()}';
}

/// DashboardSnapshot.accountBalances before balances were kept.
List<AccountBalance> _oldAccountBalances(DashboardSnapshot snapshot) {
  final remoteBalances = snapshot.serverSummary?.accountBalances;
  final balances = snapshot.accounts.map((account) {
    final balance =
        remoteBalances?[account.id] ??
        snapshot.transactions.fold<double>(0, (total, transaction) {
          var next = total;
          if (transaction.toAccountId == account.id) {
            next += transaction.amount;
          }
          if (transaction.fromAccountId == account.id) {
            next -= transaction.amount;
          }
          return next;
        });
    return AccountBalance(account: account, balance: balance);
  }).toList();

  balances.sort((a, b) {
    final order = {'cash': 0, 'wallet': 1, 'card': 2, 'bank': 3};
    return (order[a.account.type] ?? 99).compareTo(
      order[b.account.type] ?? 99,
    );
  });

  return balances;
}

/// DashboardSnapshot.ledgerEntries before the ledger was kept.
List<LedgerEntry> _oldLedgerEntries(DashboardSnapshot snapshot) {
  final entries = snapshot.people
      .map((person) {
        final position = LoanPosition.from(
          snapshot.transactions.where(
            (transaction) => transaction.personId == person.id,
          ),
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

  return entries;
}

/// DashboardSnapshot.monthIncome and monthExpense before they were kept.
double _oldMonthlyTotal(
  DashboardSnapshot snapshot,
  bool Function(TransactionRecord item) counts,
) {
  final now = DateTime.now();
  return snapshot.transactions
      .where((transaction) {
        final date = transaction.displayDate;
        return counts(transaction) &&
            date.year == now.year &&
            date.month == now.month;
      })
      .fold(0, (total, transaction) => total + transaction.amount);
}

/// A made-up history with amounts that don't add up exactly in binary
/// (0.1, 18.35), every transaction type, archived accounts, accounts of an
/// unknown type, transfers to and from the same account, and people with
/// and without open balances.
DashboardSnapshot _randomSnapshot(int seed) {
  final random = Random(seed);
  final now = DateTime.now();
  const types = ['cash', 'wallet', 'card', 'bank', 'savings'];
  final accounts = [
    for (var index = 0; index < 9; index++)
      Account(
        id: 'account-$index',
        name: 'Account $index',
        type: types[random.nextInt(types.length)],
        createdAt: DateTime(2025, 1, index + 1),
        archivedAt: index % 4 == 3 ? DateTime(2026, 1, 1) : null,
      ),
  ];
  final people = [
    for (var index = 0; index < 12; index++)
      Person(
        id: 'person-$index',
        name: 'Person $index',
        createdAt: DateTime(2025, 1, index + 1),
      ),
  ];
  const transactionTypes = [
    'income',
    'expense',
    'transfer',
    'lend',
    'borrow',
    'repay',
    'receive',
    'invest',
    'invest_return',
  ];
  const amounts = <double>[0.1, 0.2, 0.3, 18.35, 99.99, 250, 1234.56, 5000];
  const loanTypes = {'lend', 'borrow', 'repay', 'receive'};

  String? someAccount() {
    if (random.nextInt(12) == 0) return null;
    // Now and then an account that isn't in the list (deleted since).
    if (random.nextInt(40) == 0) return 'gone';
    return accounts[random.nextInt(accounts.length)].id;
  }

  final transactions = <TransactionRecord>[];
  for (var index = 0; index < 900; index++) {
    final type = transactionTypes[random.nextInt(transactionTypes.length)];
    final day = now.subtract(Duration(days: random.nextInt(120)));
    final from = someAccount();
    transactions.add(
      TransactionRecord(
        id: 'transaction-$index',
        type: type,
        amount: amounts[random.nextInt(amounts.length)],
        fromAccountId: from,
        // Sometimes the same account on both sides.
        toAccountId: random.nextInt(30) == 0 ? from : someAccount(),
        personId: loanTypes.contains(type) && random.nextInt(10) > 0
            ? people[random.nextInt(people.length)].id
            : null,
        category: random.nextBool() ? 'Balance Adjustment' : 'Food',
        occurredAt: day,
        createdAt: day,
      ),
    );
  }

  return DashboardSnapshot(
    accounts: accounts,
    people: people,
    investments: const [],
    transactions: transactions,
    budgets: const [],
  );
}
