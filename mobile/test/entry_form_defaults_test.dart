import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/transactions/transaction_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('a new entry opens with the amount focused at $label', (
      tester,
    ) async {
      for (final kind in TransactionEntryKind.values) {
        await _pump(
          tester,
          size,
          TransactionEntrySheet(kind: kind, accounts: _accounts),
        );
        expect(_amountHasFocus(tester), isTrue, reason: kind.name);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('editing leaves the amount unfocused at $label', (
      tester,
    ) async {
      await _pump(
        tester,
        size,
        EditTransactionSheet(
          transaction: _expense,
          accounts: _accounts,
          people: const [],
        ),
      );
      expect(_amountHasFocus(tester), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an expense starts on the last account used at $label', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({lastEntryAccountKey: 'bkash'});
      final recorder = _Recorder();
      await _pump(
        tester,
        size,
        TransactionEntrySheet(
          kind: TransactionEntryKind.expense,
          accounts: _accounts,
          dataSource: recorder,
        ),
      );

      await _save(tester, 'Add Expense');
      expect(recorder.accounts, ['bkash']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('income remembers the account it was saved to', (tester) async {
    final recorder = _Recorder();
    await _pump(
      tester,
      const Size(320, 568),
      TransactionEntrySheet(
        kind: TransactionEntryKind.income,
        accounts: _accounts,
        dataSource: recorder,
      ),
    );
    await _save(tester, 'Add Income');

    expect(recorder.accounts, ['cash']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastEntryAccountKey), 'cash');
  });

  testWidgets('a removed last account falls back to the first', (tester) async {
    SharedPreferences.setMockInitialValues({lastEntryAccountKey: 'closed'});
    final recorder = _Recorder();
    await _pump(
      tester,
      const Size(320, 568),
      TransactionEntrySheet(
        kind: TransactionEntryKind.expense,
        accounts: _accounts,
        dataSource: recorder,
      ),
    );
    await _save(tester, 'Add Expense');

    expect(recorder.accounts, ['cash']);
  });

  testWidgets('a transfer neither uses nor changes the last account', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({lastEntryAccountKey: 'bkash'});
    final recorder = _Recorder();
    await _pump(
      tester,
      const Size(320, 568),
      TransactionEntrySheet(
        kind: TransactionEntryKind.transfer,
        accounts: _accounts,
        dataSource: recorder,
      ),
    );
    await _save(tester, 'Transfer');

    expect(recorder.accounts, ['cash']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastEntryAccountKey), 'bkash');
  });

  testWidgets('an entry starts on the day it was opened for', (tester) async {
    final recorder = _Recorder();
    await _pump(
      tester,
      const Size(320, 568),
      TransactionEntrySheet(
        kind: TransactionEntryKind.expense,
        accounts: _accounts,
        dataSource: recorder,
        initialDate: DateTime(2026, 7, 5),
      ),
    );
    expect(find.text('Jul 5, 2026'), findsOneWidget);

    await _save(tester, 'Add Expense');
    final day = recorder.dates.single;
    expect([day.year, day.month, day.day], [2026, 7, 5]);
  });

  testWidgets('a future day starts the entry on today', (tester) async {
    await _pump(
      tester,
      const Size(320, 568),
      TransactionEntrySheet(
        kind: TransactionEntryKind.expense,
        accounts: _accounts,
        initialDate: DateTime.now().add(const Duration(days: 3)),
      ),
    );

    final today = DateFormat('MMM d, yyyy').format(DateTime.now());
    expect(find.text(today), findsOneWidget);
  });
}

bool _amountHasFocus(WidgetTester tester) {
  final editable = tester.widget<EditableText>(
    find.descendant(
      of: find.widgetWithText(TextFormField, 'Amount'),
      matching: find.byType(EditableText),
    ),
  );
  return editable.focusNode.hasFocus;
}

Future<void> _pump(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  // A new key each time, so every form starts from initState.
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: KeyedSubtree(key: UniqueKey(), child: child),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, String saveLabel) async {
  await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '120');
  await tester.tap(find.widgetWithText(FilledButton, saveLabel));
  await tester.pumpAndSettle();
}

class _Recorder implements MoneyDataSource {
  final accounts = <String>[];
  final dates = <DateTime>[];

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    accounts.add(accountId);
    dates.add(occurredAt);
  }

  @override
  Future<void> createMoneyIn({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    accounts.add(accountId);
    dates.add(occurredAt);
  }

  @override
  Future<void> createTransfer({
    required double amount,
    required String fromAccountId,
    required String toAccountId,
    required DateTime occurredAt,
    String? note,
  }) async {
    accounts.add(fromAccountId);
    dates.add(occurredAt);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _now = DateTime(2026, 7, 7, 10, 30);

final _accounts = [
  AccountBalance(
    account: Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now),
    balance: 1000,
  ),
  AccountBalance(
    account: Account(
      id: 'bkash',
      name: 'bKash',
      type: 'wallet',
      createdAt: _now,
    ),
    balance: 500,
  ),
];

final _expense = TransactionRecord(
  id: 'tx-expense',
  type: 'expense',
  amount: 75,
  fromAccountId: 'cash',
  category: 'Food',
  note: 'Lunch',
  occurredAt: _now,
  createdAt: _now,
);
