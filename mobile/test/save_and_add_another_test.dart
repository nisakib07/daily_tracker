import 'package:flutter_test/flutter_test.dart';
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

    testWidgets('Save and add another keeps the form open ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _open(tester, size, source);

      await tester.enterText(_amount, '120');
      await tester.enterText(find.widgetWithText(TextFormField, 'Note'), 'Tea');
      await tester.tap(_saveAndAddAnother);
      await tester.pumpAndSettle();

      expect(source.saved, ['120.0 cash Food']);
      expect(find.byType(TransactionEntrySheet), findsOneWidget);
      expect(
        find.text('Saved ৳120 in Food. Add the next one.'),
        findsOneWidget,
      );
      expect(_text(tester, 'Amount'), isEmpty);
      expect(_text(tester, 'Note'), isEmpty);
      expect(_amountHasFocus(tester), isTrue);

      await tester.enterText(_amount, '80');
      await tester.tap(find.widgetWithText(FilledButton, 'Add Expense'));
      await tester.pumpAndSettle();

      expect(source.saved, ['120.0 cash Food', '80.0 cash Food']);
      expect(find.byType(TransactionEntrySheet), findsNothing);
      expect(host.result, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('closing after Save and add another still refreshes ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _open(tester, size, source);

      await tester.enterText(_amount, '50');
      await tester.tap(_saveAndAddAnother);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Nothing new was typed, so nothing to discard; the form reports the
      // saved entry so the dashboard reloads.
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(TransactionEntrySheet), findsNothing);
      expect(host.result, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('spending more than the account holds warns ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      await _open(tester, size, source);
      final notice = find.byKey(const ValueKey('overspend-notice'));

      await tester.enterText(_amount, '1500');
      await tester.pump();
      expect(notice, findsOneWidget);
      expect(
        find.textContaining('৳500 more than Cash has (৳1,000)'),
        findsOneWidget,
      );

      await tester.enterText(_amount, '800');
      await tester.pump();
      expect(notice, findsNothing);

      // Saved from this form, so Cash now has ৳200 left.
      await tester.tap(_saveAndAddAnother);
      await tester.pumpAndSettle();
      await tester.enterText(_amount, '300');
      await tester.pump();
      expect(notice, findsOneWidget);
      expect(find.textContaining('more than Cash has (৳200)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an expense over its budget warns ($label)', (tester) async {
      final source = _Recorder();
      await _open(
        tester,
        size,
        source,
        budgets: [
          Budget(
            id: 'food-budget',
            month: DateTime(_today.year, _today.month),
            category: 'Food',
            amount: 1000,
            createdAt: _today,
            updatedAt: _today,
          ),
        ],
        transactions: [
          TransactionRecord(
            id: 'lunch',
            type: 'expense',
            amount: 900,
            fromAccountId: 'cash',
            category: 'Food',
            occurredAt: _today,
            createdAt: _today,
          ),
        ],
      );
      final notice = find.byKey(const ValueKey('budget-warning-notice'));

      await tester.enterText(_amount, '50');
      await tester.pump();
      expect(notice, findsNothing);

      await tester.enterText(_amount, '200');
      await tester.pump();
      expect(notice, findsOneWidget);
      expect(
        find.textContaining('This takes Food ৳100 over its ৳1,000 budget'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an expense starts on the last category used', (tester) async {
    SharedPreferences.setMockInitialValues({
      lastExpenseCategoryKey: 'Transport',
    });
    final source = _Recorder();
    await _open(tester, const Size(320, 568), source);

    await tester.enterText(_amount, '40');
    await tester.tap(find.widgetWithText(FilledButton, 'Add Expense'));
    await tester.pumpAndSettle();

    expect(source.saved, ['40.0 cash Transport']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastExpenseCategoryKey), 'Transport');
  });

  testWidgets('a removed last category falls back to the first', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      lastExpenseCategoryKey: 'Gone for good',
    });
    final source = _Recorder();
    await _open(tester, const Size(320, 568), source);

    await tester.enterText(_amount, '40');
    await tester.tap(find.widgetWithText(FilledButton, 'Add Expense'));
    await tester.pumpAndSettle();

    expect(source.saved, ['40.0 cash Food']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastExpenseCategoryKey), 'Food');
  });

  testWidgets('income keeps its own last category', (tester) async {
    SharedPreferences.setMockInitialValues({
      lastExpenseCategoryKey: 'Transport',
    });
    final source = _Recorder();
    await _open(
      tester,
      const Size(320, 568),
      source,
      kind: TransactionEntryKind.income,
    );

    await tester.enterText(_amount, '40');
    await tester.tap(find.widgetWithText(FilledButton, 'Add Income'));
    await tester.pumpAndSettle();

    expect(source.saved.single, isNot(contains('Transport')));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(lastExpenseCategoryKey), 'Transport');
    expect(prefs.getString(lastIncomeCategoryKey), isNotNull);
  });
}

final _amount = find.widgetWithText(TextFormField, 'Amount');
final _saveAndAddAnother = find.byKey(
  const ValueKey('form-save-and-add-another'),
);

final _today = DateTime.now();

String _text(WidgetTester tester, String label) {
  return tester
      .widget<TextFormField>(find.widgetWithText(TextFormField, label))
      .controller!
      .text;
}

bool _amountHasFocus(WidgetTester tester) {
  final editable = tester.widget<EditableText>(
    find.descendant(of: _amount, matching: find.byType(EditableText)),
  );
  return editable.focusNode.hasFocus;
}

class _Host {
  Object? result;
}

Future<_Host> _open(
  WidgetTester tester,
  Size size,
  MoneyDataSource source, {
  TransactionEntryKind kind = TransactionEntryKind.expense,
  List<Budget> budgets = const [],
  List<TransactionRecord> transactions = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final host = _Host();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                host.result = await showTransactionEntrySheet(
                  context: context,
                  kind: kind,
                  accounts: _accounts,
                  dataSource: source,
                  budgets: budgets,
                  transactions: transactions,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return host;
}

class _Recorder implements MoneyDataSource {
  final saved = <String>[];

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    saved.add('$amount $accountId $category');
  }

  @override
  Future<void> createMoneyIn({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    saved.add('$amount $accountId $category');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _accounts = [
  AccountBalance(
    account: Account(
      id: 'cash',
      name: 'Cash',
      type: 'cash',
      createdAt: DateTime(2026, 1, 1),
    ),
    balance: 1000,
  ),
];
