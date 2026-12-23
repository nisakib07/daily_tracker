import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/category_store.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/transactions/transaction_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('Add Expense skips a renamed Food at $label', (tester) async {
      await CategoryStore().renameCategory(
        CategoryKind.expense,
        'Food',
        'Meals',
      );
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

      expect(tester.takeException(), isNull);
      expect(find.text('Food'), findsNothing);
      expect(find.text('Transport'), findsOneWidget);

      await _enterAmountAndSave(tester, 'Add Expense');

      expect(recorder.categories, ['Transport']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Add Expense saves under a current category after Food was '
      'removed', (tester) async {
    await CategoryStore().deleteCategory(CategoryKind.expense, 'Food');
    final recorder = _Recorder();

    await _pump(
      tester,
      _sizes.first,
      TransactionEntrySheet(
        kind: TransactionEntryKind.expense,
        accounts: _accounts,
        dataSource: recorder,
      ),
    );
    await _enterAmountAndSave(tester, 'Add Expense');

    expect(recorder.categories, ['Transport']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add Income saves under a current category after Salary was '
      'removed', (tester) async {
    await CategoryStore().deleteCategory(CategoryKind.income, 'Salary');
    final recorder = _Recorder();

    await _pump(
      tester,
      _sizes.first,
      TransactionEntrySheet(
        kind: TransactionEntryKind.income,
        accounts: _accounts,
        dataSource: recorder,
      ),
    );

    expect(find.text('Salary'), findsNothing);
    await _enterAmountAndSave(tester, 'Add Income');

    expect(recorder.categories, ['Freelance']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Editing keeps a transaction on its own removed category', (
    tester,
  ) async {
    await CategoryStore().deleteCategory(CategoryKind.expense, 'Food');

    await _pump(
      tester,
      _sizes.first,
      EditTransactionSheet(
        transaction: _expense(category: 'Food'),
        accounts: _accounts,
        people: const [],
      ),
    );

    expect(find.text('Food'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Editing a transaction without a category starts on a current '
      'one', (tester) async {
    await CategoryStore().deleteCategory(CategoryKind.expense, 'Food');

    await _pump(
      tester,
      _sizes.first,
      EditTransactionSheet(
        transaction: _expense(category: null),
        accounts: _accounts,
        people: const [],
      ),
    );

    expect(find.text('Food'), findsNothing);
    expect(find.text('Transport'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

const _sizes = [Size(320, 568), Size(1440, 900)];

Future<void> _pump(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: child));
  await tester.pumpAndSettle();
}

Future<void> _enterAmountAndSave(WidgetTester tester, String saveLabel) async {
  await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '120');
  final save = find.widgetWithText(FilledButton, saveLabel);
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

class _Recorder implements MoneyDataSource {
  final categories = <String>[];

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    categories.add(category);
  }

  @override
  Future<void> createMoneyIn({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    categories.add(category);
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
];

TransactionRecord _expense({required String? category}) {
  return TransactionRecord(
    id: 'tx-expense',
    type: 'expense',
    amount: 75,
    fromAccountId: 'cash',
    category: category,
    note: 'Lunch',
    occurredAt: _now,
    createdAt: _now,
  );
}
