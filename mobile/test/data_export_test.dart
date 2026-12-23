import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/data_export.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/settings/settings_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _created = DateTime(2026, 1, 1);

final _snapshot = DashboardSnapshot(
  accounts: [
    Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _created),
    Account(id: 'bkash', name: 'bKash', type: 'wallet', createdAt: _created),
  ],
  people: [Person(id: 'rahim', name: 'Rahim', createdAt: _created)],
  investments: [
    Investment(
      id: 'bond',
      name: 'Savings bond',
      status: 'active',
      createdAt: _created,
    ),
  ],
  budgets: [
    Budget(
      id: 'budget-1',
      month: DateTime(2026, 9),
      category: 'Food',
      amount: 5000,
      createdAt: _created,
      updatedAt: _created,
    ),
  ],
  transactions: [
    TransactionRecord(
      id: 'tx-1',
      type: 'expense',
      amount: 18.5,
      fromAccountId: 'bkash',
      category: 'Fees',
      note: 'Cash out, "urgent"\nsecond line',
      occurredAt: DateTime(2026, 9, 14, 9, 5),
      createdAt: DateTime(2026, 9, 14, 9, 5),
    ),
    TransactionRecord(
      id: 'tx-2',
      type: 'lend',
      amount: 1000,
      fromAccountId: 'cash',
      personId: 'rahim',
      category: 'Loan Given',
      note: '=HYPERLINK("x")',
      occurredAt: DateTime(2026, 9, 10, 18, 30),
      createdAt: DateTime(2026, 9, 10, 18, 30),
    ),
    TransactionRecord(
      id: 'tx-3',
      type: 'invest',
      amount: 2500,
      fromAccountId: 'cash',
      investmentId: 'bond',
      category: 'Investment',
      occurredAt: DateTime(2026, 9, 1, 12),
      createdAt: DateTime(2026, 9, 1, 12),
    ),
  ],
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('CSV has readable names, plain amounts and safe fields', () {
    final csv = transactionsCsv(_snapshot);

    expect(csv.startsWith('﻿'), isTrue);
    final lines = csv.substring(1).split('\r\n');
    expect(
      lines.first,
      'Date,Time,Type,Amount,Category,From Account,To Account,Person,'
      'Investment,Note',
    );
    // Quotes, commas and line breaks stay inside one quoted field.
    expect(
      lines[1],
      '2026-09-14,09:05,Expense,18.50,Fees,bKash,,,,'
      '"Cash out, ""urgent""\nsecond line"',
    );
    // Text that looks like a formula can't run in a spreadsheet.
    expect(
      lines[2],
      '2026-09-10,18:30,Loan given,1000.00,Loan Given,Cash,,Rahim,,'
      '"\'=HYPERLINK(""x"")"',
    );
    expect(
      lines[3],
      '2026-09-01,12:00,Investment,2500.00,Investment,Cash,,,'
      'Savings bond,',
    );
    expect(lines.last, isEmpty);
  });

  test('backup matches the website format and can be imported there', () {
    final json =
        jsonDecode(
              backupJson(
                _snapshot,
                userId: 'user-1',
                exportedAt: DateTime.utc(2026, 9, 27, 10),
                customIncomeCategories: const ['Tuition'],
                customExpenseCategories: const ['Fees'],
              ),
            )
            as Map<String, dynamic>;

    expect(json['version'], 1);
    expect(json['exportedAt'], '2026-09-27T10:00:00.000Z');
    final data = json['data'] as Map<String, dynamic>;
    for (final table in [
      'accounts',
      'people',
      'investments',
      'transactions',
      'budgets',
    ]) {
      final rows = (data[table] as List).cast<Map<String, dynamic>>();
      expect(rows, isNotEmpty, reason: table);
      // The website's import writes rows back as they are; row-level
      // security only accepts ones owned by the signed-in user.
      expect(rows.every((row) => row['user_id'] == 'user-1'), isTrue);
    }
    final transaction = (data['transactions'] as List).first as Map;
    expect(transaction['id'], 'tx-1');
    expect(transaction['amount'], 18.5);
    expect(transaction['from_account_id'], 'bkash');
    expect(transaction['occurred_at'], endsWith('Z'));
    expect(transaction.containsKey('date'), isFalse);
    expect((data['budgets'] as List).first['month'], '2026-09-01');
    expect(data['customCategories'], {
      'income': ['Tuition'],
      'expense': ['Fees'],
    });
  });

  test('a month covers exactly that calendar month', () {
    final september = ExportPeriod.month(DateTime(2026, 9, 14, 20));

    expect(september.first, DateTime(2026, 9));
    expect(september.last, DateTime(2026, 9, 30));
    expect(september.includes(DateTime(2026, 9, 30, 23, 59)), isTrue);
    expect(september.includes(DateTime(2026, 10, 1)), isFalse);
    expect(september.includes(DateTime(2026, 8, 31, 23)), isFalse);
    expect(september.fileLabel, '2026-09');
    expect(september.description, 'September 2026');
  });

  test('a date range includes both ends', () {
    final range = ExportPeriod.range(
      DateTime(2026, 9, 10, 15),
      DateTime(2026, 9, 14, 8),
    );

    expect(range.includes(DateTime(2026, 9, 10)), isTrue);
    expect(range.includes(DateTime(2026, 9, 14, 23)), isTrue);
    expect(range.includes(DateTime(2026, 9, 15)), isFalse);
    expect(range.fileLabel, '2026-09-10-to-2026-09-14');
    expect(
      ExportPeriod.range(DateTime(2026, 9, 3), DateTime(2026, 9, 3)).fileLabel,
      '2026-09-03',
    );
    expect(const ExportPeriod.all().fileLabel, isNull);
  });

  test('the CSV only has the transactions in the period', () {
    final range = ExportPeriod.range(
      DateTime(2026, 9, 10),
      DateTime(2026, 9, 14),
    );
    final csv = transactionsCsv(_snapshot, period: range);
    final rows = csv.substring(1).split('\r\n').where((l) => l.isNotEmpty);

    // Header, 14 Sep and 10 Sep; not the 1 Sep investment.
    expect(rows.length, 3);
    expect(csv, isNot(contains('Savings bond')));
    expect(transactionsCsv(_snapshot).contains('Savings bond'), isTrue);
  });

  testWidgets('a month export is named after the month', (tester) async {
    final shared = <ExportFile>[];
    final setup = await _pumpSettings(tester, shared);

    await _tapExport(tester, 'settings-export-csv');
    expect(find.text('All transactions'), findsOneWidget);
    expect(find.text('One month'), findsOneWidget);
    expect(find.text('Date range'), findsOneWidget);
    await _choosePeriod(tester, 'export-period-month');
    // The month picker opens on today; accept it.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final month = DateTime.now();
    final label = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    if (shared.isEmpty) {
      // No fixture transactions fall in the current month.
      expect(find.textContaining('No transactions in'), findsOneWidget);
    } else {
      expect(shared.single.name, 'money-master-transactions-$label.csv');
    }
    await setup.close();
  });

  testWidgets('a date range asks for a start date, then an end date', (
    tester,
  ) async {
    final shared = <ExportFile>[];
    final setup = await _pumpSettings(tester, shared);

    await _tapExport(tester, 'settings-export-csv');
    await _choosePeriod(tester, 'export-period-range');
    // Ordinary date pickers with month arrows, not the scrolling range one.
    expect(find.text('Export from'), findsOneWidget);
    expect(find.byTooltip('Previous month'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Export until'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final from = '${today.year}-${two(today.month)}-01';
    final until = '${today.year}-${two(today.month)}-${two(today.day)}';
    final label = from == until ? from : '$from-to-$until';
    if (shared.isEmpty) {
      expect(find.textContaining('No transactions in'), findsOneWidget);
    } else {
      expect(shared.single.name, 'money-master-transactions-$label.csv');
    }
    await setup.close();
  });

  testWidgets('Settings exports a CSV through the share sheet', (tester) async {
    final shared = <ExportFile>[];
    final setup = await _pumpSettings(tester, shared);

    await _tapExport(tester, 'settings-export-csv');
    await _choosePeriod(tester, 'export-period-all');

    final file = shared.single;
    expect(file.name, startsWith('money-master-transactions-'));
    expect(file.name, endsWith('.csv'));
    expect(file.mimeType, 'text/csv');
    final csv = file.contents;
    expect(csv, contains('Expense,18.50,Fees,bKash'));
    await setup.close();
  });

  testWidgets('Settings backup includes the custom categories', (tester) async {
    SharedPreferences.setMockInitialValues({
      'dmt_custom_expense_categories': <String>['Fees'],
    });
    final shared = <ExportFile>[];
    final setup = await _pumpSettings(tester, shared);

    await _tapExport(tester, 'settings-export-backup');

    final file = shared.single;
    expect(file.name, startsWith('money-master-backup-'));
    final json = jsonDecode(file.contents) as Map;
    final data = json['data'] as Map;
    expect((data['transactions'] as List), hasLength(3));
    expect(data['customCategories']['expense'], ['Fees']);
    await setup.close();
  });

  testWidgets('offline, it exports the last synced data and says so', (
    tester,
  ) async {
    final shared = <ExportFile>[];
    final setup = await _pumpSettings(tester, shared);
    await setup.fetchDashboard();
    (setup.remote as _FakeRemote).offline = true;

    await _tapExport(tester, 'settings-export-csv');
    await _choosePeriod(tester, 'export-period-all');

    expect(shared, hasLength(1));
    expect(find.textContaining("You're offline"), findsOneWidget);
    await setup.close();
  });
}

Future<CachedMoneyDataSource> _pumpSettings(
  WidgetTester tester,
  List<ExportFile> shared,
) async {
  tester.view.physicalSize = const Size(320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final cache = CachedMoneyDataSource(
    _FakeRemote(),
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
          shareFile: (file, subject) async => shared.add(file),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cache;
}

Future<void> _choosePeriod(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> _tapExport(WidgetTester tester, String key) async {
  final button = find.byKey(ValueKey(key));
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

class _FakeRemote implements MoneyDataSource, IdempotentMoneyMutationExecutor {
  bool offline = false;

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    if (offline) throw TimeoutException('offline');
    return _snapshot;
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
