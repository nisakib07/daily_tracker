import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/core/date_times.dart';
import 'package:money_master/data/backup_restore.dart';
import 'package:money_master/data/data_export.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/preferences_sync.dart';
import 'package:money_master/data/quick_add_shortcut_store.dart';
import 'package:money_master/models/money_models.dart';

/// Ids look like the database's uuids: the restore refuses anything else.
String _id(int number) =>
    '00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

final _cash = _id(1);
final _oldCard = _id(2);
final _rahim = _id(10);
final _bond = _id(20);

final _snapshot = DashboardSnapshot(
  accounts: [
    Account(
      id: _cash,
      name: 'Cash',
      type: 'cash',
      createdAt: DateTime.utc(2026, 1, 1, 6),
    ),
    Account(
      id: _oldCard,
      name: 'Old card',
      type: 'card',
      createdAt: DateTime.utc(2026, 1, 2),
      archivedAt: DateTime.utc(2026, 6, 1, 12, 30),
    ),
  ],
  people: [
    Person(
      id: _rahim,
      name: 'Rahim',
      phone: '01711-000000',
      createdAt: DateTime.utc(2026, 2, 1),
    ),
  ],
  investments: [
    Investment(
      id: _bond,
      name: 'Savings bond',
      status: 'closed',
      createdAt: DateTime.utc(2026, 3, 1),
    ),
  ],
  transactions: [
    TransactionRecord(
      id: _id(30),
      type: 'income',
      amount: 5000,
      toAccountId: _cash,
      category: TransactionRecord.balanceAdjustmentCategory,
      note: 'Starting balance',
      occurredAt: DateTime.utc(2026, 1, 1, 6),
      createdAt: DateTime.utc(2026, 1, 1, 6),
    ),
    TransactionRecord(
      id: _id(31),
      type: 'expense',
      amount: 80.25,
      fromAccountId: _cash,
      category: TransactionRecord.balanceAdjustmentCategory,
      note: 'Reconciled to ৳4,919.75',
      occurredAt: DateTime.utc(2026, 9, 1, 10),
      createdAt: DateTime.utc(2026, 9, 1, 10),
    ),
    TransactionRecord(
      id: _id(32),
      type: 'lend',
      amount: 1000,
      fromAccountId: _cash,
      personId: _rahim,
      category: 'Loan Given',
      occurredAt: DateTime.utc(2026, 9, 2, 9),
      createdAt: DateTime.utc(2026, 9, 2, 9),
    ),
    TransactionRecord(
      id: _id(33),
      type: 'invest',
      amount: 2000,
      fromAccountId: _cash,
      investmentId: _bond,
      category: 'Investment',
      occurredAt: DateTime.utc(2026, 9, 3, 9),
      createdAt: DateTime.utc(2026, 9, 3, 9),
    ),
    // Late at night: the kind of entry that used to move to the next day.
    TransactionRecord(
      id: _id(34),
      type: 'expense',
      amount: 18.5,
      fromAccountId: _cash,
      category: 'Food',
      note: 'Late dinner',
      occurredAt: DateTime.utc(2026, 9, 14, 17, 45, 12, 345, 678),
      createdAt: DateTime.utc(2026, 9, 14, 17, 45, 13),
    ),
  ],
  budgets: [
    Budget(
      id: _id(40),
      month: DateTime(2026, 9),
      category: 'Food',
      amount: 5000,
      createdAt: DateTime.utc(2026, 9, 1),
      updatedAt: DateTime.utc(2026, 9, 5),
    ),
  ],
);

const _shortcut = QuickAddShortcut(
  id: 'lunch',
  category: 'Food',
  subCategory: 'Lunch',
  accountId: '00000000-0000-4000-8000-000000000001',
  amount: 120,
);

String _backupOf(
  DashboardSnapshot snapshot, {
  String userId = 'user-1',
  List<String> customExpense = const ['Fees'],
  List<String> hiddenExpense = const ['Rent'],
  List<Map<String, dynamic>> shortcuts = const [],
}) {
  return backupJson(
    snapshot,
    userId: userId,
    exportedAt: DateTime(2026, 12, 24, 15, 15),
    customExpenseCategories: customExpense,
    hiddenExpenseCategories: hiddenExpense,
    quickAddShortcuts: shortcuts,
  );
}

const _empty = DashboardSnapshot(
  accounts: [],
  people: [],
  investments: [],
  transactions: [],
  budgets: [],
);

void main() {
  group('reading a backup', () {
    test('reads back exactly what Full backup writes', () {
      final backup = parseBackup(
        _backupOf(_snapshot, shortcuts: [_shortcut.toJson()]),
      );

      expect(backup.exportedAt, DateTime(2026, 12, 24, 15, 15));
      expect(backup.ownerIds, {'user-1'});
      expect(backup[BackupTable.accounts], hasLength(2));
      expect(backup[BackupTable.people], hasLength(1));
      expect(backup[BackupTable.investments], hasLength(1));
      expect(backup[BackupTable.transactions], hasLength(5));
      expect(backup[BackupTable.budgets], hasLength(1));

      final card = backup[BackupTable.accounts][1];
      expect(card['archived_at'], '2026-06-01T12:30:00.000Z');
      expect(card.containsKey('user_id'), isFalse);

      final reconcile = backup[BackupTable.transactions][1];
      expect(reconcile, {
        'id': _id(31),
        'type': 'expense',
        'amount': 80.25,
        'from_account_id': _cash,
        'to_account_id': null,
        'person_id': null,
        'investment_id': null,
        'category': 'Balance Adjustment',
        'note': 'Reconciled to ৳4,919.75',
        'occurred_at': '2026-09-01T10:00:00.000Z',
        'created_at': '2026-09-01T10:00:00.000Z',
      });
      // Timestamps keep every digit, in UTC.
      expect(
        backup[BackupTable.transactions][4]['occurred_at'],
        toSupabaseTimestamp(DateTime.utc(2026, 9, 14, 17, 45, 12, 345, 678)),
      );
      expect(backup[BackupTable.budgets].single['month'], '2026-09-01');

      expect(backup.preferences, {
        'income_categories': <String>[],
        'expense_categories': ['Fees'],
        'hidden_income_categories': <String>[],
        'hidden_expense_categories': ['Rent'],
        'quick_add_shortcuts': [_shortcut.toJson()],
      });
    });

    test('an older backup without newer fields is read', () {
      final file = jsonEncode({
        'version': 1,
        'exportedAt': '2026-09-27T10:00:00.000Z',
        'data': {
          'accounts': [
            {
              'id': _cash,
              'name': 'Cash',
              'type': 'cash',
              'created_at': '2026-01-01T00:00:00.000Z',
            },
          ],
          'people': [],
          'transactions': [
            {
              'id': _id(30),
              'type': 'income',
              'amount': '2500.50',
              'to_account_id': _cash,
              'category': 'Salary',
              'occurred_at': '2026-09-01T04:00:00+00:00',
              // The website's backups have its legacy column too.
              'date': '2026-09-01',
            },
          ],
          'budgets': [],
          'customCategories': {
            'income': ['Tuition'],
            'expense': [],
          },
        },
      });

      final backup = parseBackup(file);

      expect(backup[BackupTable.accounts].single['archived_at'], isNull);
      expect(backup[BackupTable.investments], isEmpty);
      final income = backup[BackupTable.transactions].single;
      expect(income['amount'], 2500.5);
      expect(income.containsKey('date'), isFalse);
      // No created_at: it keeps the date it happened.
      expect(income['created_at'], '2026-09-01T04:00:00.000Z');
      expect(backup.preferences, {
        'income_categories': ['Tuition'],
        'expense_categories': <String>[],
      });
    });

    test('a file that is not a backup is refused with a clear message', () {
      for (final text in [
        'not json at all',
        '[1, 2, 3]',
        '{"hello": "world"}',
        '{"version": 1, "data": {"accounts": []}}',
        '{"version": 0, "data": {"accounts": [], "transactions": []}}',
        '{"version": "1", "data": {"accounts": [], "transactions": []}}',
      ]) {
        expect(
          () => parseBackup(text),
          throwsA(
            isA<BackupFormatException>().having(
              (error) => error.message,
              'message',
              BackupFormatException.notABackup,
            ),
          ),
          reason: text,
        );
      }
    });

    test('a backup from a newer version asks to update the app', () {
      expect(
        () => parseBackup(
          '{"version": 2, "data": {"accounts": [], "transactions": []}}',
        ),
        throwsA(
          isA<BackupFormatException>().having(
            (error) => error.message,
            'message',
            contains('newer version'),
          ),
        ),
      );
    });

    test('a damaged row refuses the whole file and says which', () {
      final data = jsonDecode(_backupOf(_snapshot)) as Map<String, dynamic>;
      final transactions = (data['data'] as Map)['transactions'] as List;
      (transactions[1] as Map)['amount'] = -5;

      expect(
        () => parseBackup(jsonEncode(data)),
        throwsA(
          isA<BackupFormatException>().having(
            (error) => error.message,
            'message',
            'This backup is damaged: transaction 2 in it has no valid '
                'amount. Nothing was restored.',
          ),
        ),
      );

      (transactions[1] as Map)['amount'] = 10;
      (transactions[2] as Map)['id'] = 'not-an-id';
      expect(
        () => parseBackup(jsonEncode(data)),
        throwsA(
          isA<BackupFormatException>().having(
            (error) => error.message,
            'message',
            contains('transaction 3 in it has no id'),
          ),
        ),
      );
    });

    test('a byte-order mark in front is ignored', () {
      final backup = parseBackup('\uFEFF${_backupOf(_snapshot)}');
      expect(backup.rowCount, 10);
    });
  });

  group('comparing with what is saved', () {
    test('into an empty account, everything is new', () {
      final backup = parseBackup(_backupOf(_snapshot));
      final plan = planRestore(backup, _empty, userId: 'user-1');

      for (final table in BackupTable.values) {
        expect(plan.adding(table), plan.inBackup(table), reason: table.name);
        expect(plan.saved(table), 0);
      }
      expect(plan.rowsToAdd, 10);
      expect(plan.transactionsMissingLinks, 0);
      expect(plan.fromAnotherAccount, isFalse);
      expect(plan.nothingToAdd, isFalse);
    });

    test('rows already saved are matched by id and left alone', () {
      final backup = parseBackup(_backupOf(_snapshot));
      final saved = DashboardSnapshot(
        accounts: _snapshot.accounts,
        people: _snapshot.people,
        investments: const [],
        // Two transactions were deleted since the backup.
        transactions: _snapshot.transactions.sublist(0, 3),
        budgets: _snapshot.budgets,
      );

      final plan = planRestore(backup, saved, userId: 'user-1');

      expect(plan.adding(BackupTable.accounts), 0);
      expect(plan.saved(BackupTable.accounts), 2);
      expect(plan.adding(BackupTable.investments), 1);
      expect(plan.adding(BackupTable.transactions), 2);
      expect(plan.saved(BackupTable.transactions), 3);
      expect(plan.toAdd[BackupTable.transactions]!.map((row) => row['id']), [
        _id(33),
        _id(34),
      ]);
      expect(plan.adding(BackupTable.budgets), 0);
    });

    test('a budget already set for that month and category is kept', () {
      final backup = parseBackup(_backupOf(_snapshot));
      final saved = DashboardSnapshot(
        accounts: _snapshot.accounts,
        people: const [],
        investments: const [],
        transactions: const [],
        budgets: [
          Budget(
            id: _id(99),
            month: DateTime(2026, 9),
            category: 'Food',
            amount: 7000,
            createdAt: DateTime(2026, 9, 2),
            updatedAt: DateTime(2026, 9, 2),
          ),
        ],
      );

      final plan = planRestore(backup, saved, userId: 'user-1');

      expect(plan.adding(BackupTable.budgets), 0);
      expect(plan.saved(BackupTable.budgets), 1);
    });

    test('a transaction whose account is nowhere is left out', () {
      final data = jsonDecode(_backupOf(_snapshot)) as Map<String, dynamic>;
      final transactions = (data['data'] as Map)['transactions'] as List;
      (transactions[4] as Map)['from_account_id'] = _id(77);

      final plan = planRestore(
        parseBackup(jsonEncode(data)),
        _empty,
        userId: 'user-1',
      );

      expect(plan.transactionsMissingLinks, 1);
      expect(plan.adding(BackupTable.transactions), 4);
    });

    test('names a saved account already has are pointed out', () {
      final backup = parseBackup(_backupOf(_snapshot));
      final freshSignUp = DashboardSnapshot(
        accounts: [
          Account(
            id: _id(500),
            name: 'cash',
            type: 'cash',
            createdAt: DateTime(2026, 12, 24),
          ),
        ],
        people: const [],
        investments: const [],
        transactions: const [],
        budgets: const [],
      );

      final plan = planRestore(backup, freshSignUp, userId: 'user-2');

      expect(plan.accountNamesInUse, ['Cash']);
      expect(plan.fromAnotherAccount, isTrue);
      expect(plan.adding(BackupTable.accounts), 2);
    });

    test('categories and shortcuts: only what the phone lacks', () {
      final backup = parseBackup(
        _backupOf(
          _snapshot,
          customExpense: ['Fees', 'Gym'],
          shortcuts: [_shortcut.toJson()],
        ),
      );

      final plan = planRestore(
        backup,
        _snapshot,
        userId: 'user-1',
        phonePreferences: {
          'income_categories': <String>[],
          'expense_categories': ['fees'],
          'hidden_income_categories': <String>[],
          'hidden_expense_categories': <String>[],
          'quick_add_shortcuts': [_shortcut.toJson()],
        },
      );

      expect(plan.rowsToAdd, 0);
      expect(plan.preferences.categories, 1);
      expect(plan.preferences.hiddenCategories, 1);
      expect(plan.preferences.shortcuts, 0);
      expect(
        plan.preferences.summary,
        '1 category, 1 removed built-in category',
      );
      expect(plan.nothingToAdd, isFalse);
    });
  });

  test('restoring preferences adds and never removes', () {
    final merged = addMissingPreferences(
      phone: {
        'income_categories': ['Bonus'],
        'expense_categories': ['Fees'],
        'hidden_income_categories': <String>[],
        'hidden_expense_categories': <String>[],
        'quick_add_shortcuts': [
          {..._shortcut.toJson(), 'amount': 150},
        ],
      },
      fromBackup: {
        'expense_categories': ['Gym', 'fees'],
        'hidden_expense_categories': ['Rent'],
        'quick_add_shortcuts': [
          _shortcut.toJson(),
          {..._shortcut.toJson(), 'id': 'tea', 'subCategory': 'Tea'},
        ],
      },
    );

    expect(merged['income_categories'], ['Bonus']);
    expect(merged['expense_categories'], ['Fees', 'Gym']);
    expect(merged['hidden_expense_categories'], ['Rent']);
    final shortcuts = merged['quick_add_shortcuts'] as List;
    // The phone's own version of a shortcut it has stays.
    expect((shortcuts.first as Map)['amount'], 150);
    expect((shortcuts.last as Map)['id'], 'tea');
  });

  group('sending it', () {
    test('rows go in foreign-key order, a few hundred per request', () {
      final plan = planRestore(
        parseBackup(_backupOf(_snapshot)),
        _empty,
        userId: 'user-1',
      );

      final single = restoreChunks(plan);
      expect(single, hasLength(1));
      expect(single.single.size, 10);

      final chunks = restoreChunks(plan, rowsPerRequest: 3);
      expect(chunks.map((chunk) => chunk.size), [3, 3, 3, 1]);
      expect(chunks.first.toJson().keys, [
        'accounts',
        'people',
        'investments',
        'transactions',
        'budgets',
      ]);
      final order = [
        for (final chunk in chunks)
          for (final table in BackupTable.values)
            for (final _ in chunk[table]) table,
      ];
      expect(order, [
        BackupTable.accounts,
        BackupTable.accounts,
        BackupTable.people,
        BackupTable.investments,
        for (var index = 0; index < 5; index++) BackupTable.transactions,
        BackupTable.budgets,
      ]);
    });

    test(
      'balances come back exactly, and a second restore adds nothing',
      () async {
        final server = _MemoryServer();
        final backup = parseBackup(_backupOf(_snapshot));
        final progress = <RestoreProgress>[];

        final added = await runRestore(
          planRestore(backup, server.snapshot, userId: 'user-1'),
          server,
          onProgress: progress.add,
          rowsPerRequest: 4,
        );

        expect(added.total, 10);
        expect(
          added.summary,
          '2 accounts, 1 person, 1 investment, '
          '5 transactions, 1 budget',
        );
        expect(progress.map((item) => item.done), [0, 4, 8, 10]);
        expect(progress.last.fraction, 1);

        Map<String, double> balances(DashboardSnapshot snapshot) => {
          for (final item in snapshot.accountBalances)
            item.account.id: item.balance,
        };
        expect(balances(server.snapshot), balances(_snapshot));
        expect(
          toSupabaseTimestamp(server.snapshot.accounts[1].archivedAt!),
          toSupabaseTimestamp(_snapshot.accounts[1].archivedAt!),
        );

        final again = planRestore(
          backup,
          server.snapshot,
          userId: 'user-1',
          phonePreferences: backup.preferences,
        );
        expect(again.nothingToAdd, isTrue);
        expect(again.saved(BackupTable.transactions), 5);
      },
    );

    test(
      'a restore that stops partway is finished by running it again',
      () async {
        final server = _MemoryServer()..failOnRequest = 2;
        final backup = parseBackup(_backupOf(_snapshot));

        final stopped = await runRestore(
          planRestore(backup, server.snapshot, userId: 'user-1'),
          server,
          rowsPerRequest: 4,
        ).then<Object?>((_) => null, onError: (Object error) => error);

        expect(stopped, isA<RestoreStoppedException>());
        final partial = (stopped as RestoreStoppedException).added;
        expect(partial.total, 4);
        expect(server.snapshot.transactions, isEmpty);

        server.failOnRequest = null;
        final rest = planRestore(backup, server.snapshot, userId: 'user-1');
        expect(rest.rowsToAdd, 6);
        final added = await runRestore(rest, server, rowsPerRequest: 4);
        expect(added.total, 6);
        expect(server.snapshot.transactions, hasLength(5));
        expect(server.snapshot.totalBalance, _snapshot.totalBalance);
      },
    );

    test("server counts are read from restore_backup's answer", () {
      final counts = RestoreCounts.fromServer({
        'accounts': 1,
        'people': 0,
        'investments': 2,
        'transactions': 340,
        'budgets': 3,
        'transactions_left_out': 4,
      });
      expect(counts[BackupTable.transactions], 340);
      expect(counts.total, 346);
      expect(counts.transactionsLeftOut, 4);
      expect(RestoreCounts.fromServer(null).total, 0);
    });
  });
}

/// The server's side of a restore, in memory: adds rows whose id isn't
/// taken, as restore_backup does.
class _MemoryServer implements BackupRestorer {
  final _rows = {
    for (final table in BackupTable.values) table: <Map<String, dynamic>>[],
  };
  int _requests = 0;

  /// Which request, counting from 1, fails as if the connection dropped.
  int? failOnRequest;

  DashboardSnapshot get snapshot => DashboardSnapshot(
    accounts: _rows[BackupTable.accounts]!.map(Account.fromJson).toList(),
    people: _rows[BackupTable.people]!.map(Person.fromJson).toList(),
    investments: _rows[BackupTable.investments]!
        .map(Investment.fromJson)
        .toList(),
    transactions: _rows[BackupTable.transactions]!
        .map(TransactionRecord.fromJson)
        .toList(),
    budgets: _rows[BackupTable.budgets]!.map(Budget.fromJson).toList(),
  );

  @override
  Future<RestoreCounts> restoreChunk(RestoreChunk chunk) async {
    _requests++;
    if (_requests == failOnRequest) throw Exception('Connection closed');
    final added = <BackupTable, int>{};
    for (final table in BackupTable.values) {
      final saved = _rows[table]!;
      final ids = {for (final row in saved) row['id']};
      var count = 0;
      for (final row in chunk[table]) {
        if (ids.add(row['id'])) {
          saved.add(row);
          count++;
        }
      }
      added[table] = count;
    }
    return RestoreCounts(added: added);
  }
}
