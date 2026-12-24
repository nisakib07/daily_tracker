import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/backup_file_picker.dart';
import 'package:money_master/data/backup_restore.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/data_export.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/settings/settings_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sizes = [Size(320, 568), Size(1440, 900)];

String _id(int number) =>
    '00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

final _created = DateTime.utc(2026, 1, 1);

final _cash = Account(
  id: _id(1),
  name: 'Cash',
  type: 'cash',
  createdAt: _created,
);

final _startingBalance = TransactionRecord(
  id: _id(30),
  type: 'income',
  amount: 5000,
  toAccountId: _id(1),
  category: TransactionRecord.balanceAdjustmentCategory,
  note: 'Starting balance',
  occurredAt: _created,
  createdAt: _created,
);

/// What the backup was made from.
final _everything = DashboardSnapshot(
  accounts: [
    _cash,
    Account(id: _id(2), name: 'bKash', type: 'wallet', createdAt: _created),
  ],
  people: [Person(id: _id(10), name: 'Rahim', createdAt: _created)],
  investments: const [],
  transactions: [
    _startingBalance,
    TransactionRecord(
      id: _id(31),
      type: 'lend',
      amount: 1000,
      fromAccountId: _id(1),
      personId: _id(10),
      occurredAt: DateTime.utc(2026, 9, 2),
      createdAt: DateTime.utc(2026, 9, 2),
    ),
    TransactionRecord(
      id: _id(32),
      type: 'expense',
      amount: 250,
      fromAccountId: _id(2),
      category: 'Gym',
      occurredAt: DateTime.utc(2026, 9, 3),
      createdAt: DateTime.utc(2026, 9, 3),
    ),
  ],
  budgets: [
    Budget(
      id: _id(40),
      month: DateTime(2026, 9),
      category: 'Food',
      amount: 5000,
      createdAt: _created,
      updatedAt: _created,
    ),
  ],
);

/// What's saved now: the account and its starting balance, nothing else.
final _partial = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: const [],
  transactions: [_startingBalance],
  budgets: const [],
);

final _backup = PickedBackupFile(
  name: 'money-master-backup-2026-12-24.json',
  contents: backupJson(
    _everything,
    userId: 'user-1',
    exportedAt: DateTime(2026, 12, 24, 15, 15),
    customExpenseCategories: const ['Gym'],
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('restores only what is missing ($label)', (tester) async {
      final setup = await _pumpSettings(tester, size, _partial);

      await _tapRestoreFromBackup(tester);

      expect(find.text('Backup of 24 Dec 2026, 3:15 PM'), findsOneWidget);
      expect(find.text(_backup.name), findsOneWidget);
      _expectCount('accounts', '1 new', '2 in the backup · 1 already here');
      _expectCount('people', '1 new', '1 in the backup · 0 already here');
      _expectCount('transactions', '2 new', '3 in the backup · 1 already here');
      _expectCount('budgets', '1 new', '1 in the backup · 0 already here');
      _expectCount(
        'investments',
        'Nothing new',
        '0 in the backup · 0 already here',
      );
      expect(find.text('1 category to add'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(FilledButton, 'Restore 5 items'));
      await tester.pumpAndSettle();
      expect(find.text('Restore this backup?'), findsOneWidget);
      expect(
        find.textContaining(
          'This adds 1 account, 1 person, 2 transactions, 1 budget and '
          '1 category from the backup.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();

      expect(find.text('Restore finished'), findsOneWidget);
      expect(
        find.textContaining(
          'Added 1 account, 1 person, 2 transactions, 1 budget.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // The dashboard's data was downloaded again, so it has them.
      final snapshot = setup.cache.snapshot!;
      expect(snapshot.transactions, hasLength(3));
      expect(snapshot.accounts.map((account) => account.name), [
        'Cash',
        'bKash',
      ]);
      expect(snapshot.totalBalance, _everything.totalBalance);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('dmt_custom_expense_categories'), ['Gym']);

      await tester.tap(find.byKey(const ValueKey('restore-done')));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      await setup.cache.close();
    });

    testWidgets('shows progress and can not be closed meanwhile ($label)', (
      tester,
    ) async {
      final setup = await _pumpSettings(tester, size, _partial);
      final gate = Completer<void>();
      setup.remote.gate = gate;

      await _tapRestoreFromBackup(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Restore 5 items'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Adding transactions...'), findsOneWidget);
      expect(find.text('0 of 5'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final close = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.close),
      );
      expect(close.onPressed, isNull);
      expect(tester.takeException(), isNull);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Restore finished'), findsOneWidget);
      await setup.cache.close();
    });

    testWidgets('a file that is not a backup is refused ($label)', (
      tester,
    ) async {
      final setup = await _pumpSettings(
        tester,
        size,
        _partial,
        file: const PickedBackupFile(name: 'photo.json', contents: '{"a": 1}'),
      );

      await _tapRestoreFromBackup(tester);

      expect(find.text("Can't restore this file"), findsOneWidget);
      expect(find.text(BackupFormatException.notABackup), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Restore from backup'), findsOneWidget);
      expect(setup.remote.restoreCalls, 0);
      await setup.cache.close();
    });

    testWidgets('with everything already here, nothing is sent ($label)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'dmt_custom_expense_categories': <String>['Gym'],
      });
      final setup = await _pumpSettings(tester, size, _everything);

      await _tapRestoreFromBackup(tester);

      expect(
        find.byKey(const ValueKey('restore-nothing-to-add')),
        findsOneWidget,
      );
      _expectCount(
        'transactions',
        'Nothing new',
        '3 in the backup · 3 already here',
      );
      expect(find.textContaining('Restore 0'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('restore-done')));
      await tester.pumpAndSettle();
      expect(setup.remote.restoreCalls, 0);
      expect(find.text('Settings'), findsOneWidget);
      await setup.cache.close();
    });

    testWidgets('offline, it says a connection is needed ($label)', (
      tester,
    ) async {
      final setup = await _pumpSettings(tester, size, _partial);
      await setup.cache.fetchDashboard();
      setup.remote.offline = true;

      await _tapRestoreFromBackup(tester);

      expect(find.text("You're offline"), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Restore 5 items'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      setup.remote.offline = false;
      await tester.tap(find.text('Try Again'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'Restore 5 items'),
        findsOneWidget,
      );
      await setup.cache.close();
    });

    testWidgets('a restore that stops can be tried again ($label)', (
      tester,
    ) async {
      final setup = await _pumpSettings(tester, size, _partial);
      setup.remote.failRestores = 1;

      await _tapRestoreFromBackup(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Restore 5 items'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();

      expect(find.text('Restore stopped'), findsOneWidget);
      expect(find.textContaining('Nothing was added yet.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('restore-try-again')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Restore 5 items'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();

      expect(find.text('Restore finished'), findsOneWidget);
      expect(setup.cache.snapshot!.transactions, hasLength(3));
      await setup.cache.close();
    });
  }
}

void _expectCount(String table, String count, String detail) {
  final row = find.byKey(ValueKey('restore-count-$table'));
  expect(
    find.descendant(of: row, matching: find.text(count)),
    findsOneWidget,
    reason: table,
  );
  expect(
    find.descendant(of: row, matching: find.text(detail)),
    findsOneWidget,
    reason: table,
  );
}

class _Setup {
  _Setup(this.remote, this.cache);

  final _FakeRemote remote;
  final CachedMoneyDataSource cache;
}

Future<_Setup> _pumpSettings(
  WidgetTester tester,
  Size size,
  DashboardSnapshot saved, {
  PickedBackupFile? file,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final remote = _FakeRemote(saved);
  final cache = CachedMoneyDataSource(
    remote,
    cacheKey: 'user-1',
    staleAfter: const Duration(days: 1),
    cacheStore: MemoryDashboardCacheStore(),
  );
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light(),
        home: SettingsSheet(
          email: 'me@example.com',
          userId: 'user-1',
          dataSource: cache,
          shareFile: (file, subject) async {},
          pickBackupFile: () async => file ?? _backup,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Setup(remote, cache);
}

Future<void> _tapRestoreFromBackup(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('settings-restore-backup'));
  await tester.scrollUntilVisible(
    button,
    200,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('settings-scroll-view')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

/// The server, in memory: restoring adds rows whose id isn't taken.
class _FakeRemote
    implements
        MoneyDataSource,
        IdempotentMoneyMutationExecutor,
        BackupRestorer {
  _FakeRemote(this.saved);

  DashboardSnapshot saved;
  bool offline = false;
  int failRestores = 0;
  int restoreCalls = 0;

  /// When set, a restore request waits for it.
  Completer<void>? gate;

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    if (offline) throw TimeoutException('offline');
    return saved;
  }

  @override
  Future<RestoreCounts> restoreChunk(RestoreChunk chunk) async {
    restoreCalls++;
    await gate?.future;
    if (failRestores > 0) {
      failRestores--;
      throw TimeoutException('Connection dropped');
    }
    List<T> merged<T>(
      List<T> current,
      BackupTable table,
      T Function(Map<String, dynamic>) fromJson,
      String Function(T) idOf,
    ) {
      final ids = {for (final item in current) idOf(item)};
      return [
        ...current,
        for (final row in chunk[table])
          if (ids.add(row['id'] as String)) fromJson(row),
      ];
    }

    final before = saved;
    saved = DashboardSnapshot(
      accounts: merged(
        saved.accounts,
        BackupTable.accounts,
        Account.fromJson,
        (item) => item.id,
      ),
      people: merged(
        saved.people,
        BackupTable.people,
        Person.fromJson,
        (item) => item.id,
      ),
      investments: merged(
        saved.investments,
        BackupTable.investments,
        Investment.fromJson,
        (item) => item.id,
      ),
      transactions: merged(
        saved.transactions,
        BackupTable.transactions,
        TransactionRecord.fromJson,
        (item) => item.id,
      ),
      budgets: merged(
        saved.budgets,
        BackupTable.budgets,
        Budget.fromJson,
        (item) => item.id,
      ),
    );
    return RestoreCounts(
      added: {
        BackupTable.accounts: saved.accounts.length - before.accounts.length,
        BackupTable.people: saved.people.length - before.people.length,
        BackupTable.investments:
            saved.investments.length - before.investments.length,
        BackupTable.transactions:
            saved.transactions.length - before.transactions.length,
        BackupTable.budgets: saved.budgets.length - before.budgets.length,
      },
    );
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
