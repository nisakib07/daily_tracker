import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/accounts/account_edit_sheet.dart';
import 'package:money_master/features/budget/budget_entry_sheet.dart';
import 'package:money_master/features/investments/investment_entry_sheets.dart';
import 'package:money_master/features/people/people_entry_sheets.dart';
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

    testWidgets('back with a typed amount asks first at $label', (
      tester,
    ) async {
      final host = await _open(tester, size, _expenseForm());
      await tester.enterText(_amount, '250');
      await _pressBack(tester);

      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsNothing);
      expect(host.closed, isFalse);
      expect(tester.widget<TextFormField>(_amount).controller?.text, '250');

      // An icon on a narrow phone, where Add another shares its row.
      await tester.tap(find.byKey(const ValueKey('form-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(host.closed, isTrue);
      expect(host.result, isFalse);
      expect(find.text('Open form'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('back with nothing entered closes at $label', (tester) async {
      final host = await _open(tester, size, _expenseForm());
      await _pressBack(tester);

      expect(find.text('Discard changes?'), findsNothing);
      expect(host.closed, isTrue);
      expect(host.result, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the close button asks too when something was typed', (
    tester,
  ) async {
    final host = await _open(tester, const Size(320, 568), _expenseForm());
    await tester.enterText(find.widgetWithText(TextFormField, 'Note'), 'Lunch');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(host.result, isFalse);
  });

  testWidgets('the form stays open while it saves', (tester) async {
    final source = _SlowSource();
    final host = await _open(
      tester,
      const Size(320, 568),
      _expenseForm(dataSource: source),
    );
    await tester.enterText(_amount, '250');
    await tester.tap(find.widgetWithText(FilledButton, 'Add Expense'));
    await tester.pump();
    expect(find.text('Saving...'), findsOneWidget);

    await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
    await tester.pump();
    expect(find.text('Discard changes?'), findsNothing);
    expect(host.closed, isFalse);
    final close = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.close),
    );
    expect(close.onPressed, isNull);

    source.finish();
    await tester.pumpAndSettle();
    expect(host.result, isTrue);
    expect(tester.takeException(), isNull);
  });

  final forms = [
    (
      name: 'Give Loan',
      form: LoanEntrySheet(
        action: LoanAction.lend,
        accounts: _accounts,
        people: [_person],
      ),
      field: find.widgetWithText(TextFormField, 'Amount'),
    ),
    (
      name: 'Add Person',
      form: const PersonEntrySheet(),
      field: find.widgetWithText(TextFormField, 'Name'),
    ),
    (
      name: 'Edit Account',
      form: AccountEditSheet(accountBalance: _accounts.first),
      field: find.widgetWithText(TextFormField, 'Account name'),
    ),
    (
      name: 'Set Budgets',
      form: BudgetEntrySheet(
        month: DateTime(2026, 7),
        categories: const ['Food'],
        existingBudgets: const {'Food': 500},
        transactions: const [],
      ),
      field: find.byKey(const ValueKey('budget-amount-Food')),
    ),
    (
      name: 'New Investment',
      form: InvestmentEntrySheet(accounts: _accounts),
      field: find.widgetWithText(TextFormField, 'Amount'),
    ),
  ];

  for (final entry in forms) {
    testWidgets('${entry.name} asks before throwing away an edit', (
      tester,
    ) async {
      final host = await _open(tester, const Size(320, 568), entry.form);
      await _pressBack(tester);
      expect(host.closed, isTrue, reason: 'nothing was changed yet');

      await tester.tap(find.text('Open form'));
      await tester.pumpAndSettle();
      await tester.enterText(entry.field, '75');
      await _pressBack(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(host.result, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
}

final _amount = find.widgetWithText(TextFormField, 'Amount');

Widget _expenseForm({MoneyDataSource? dataSource}) {
  return TransactionEntrySheet(
    kind: TransactionEntryKind.expense,
    accounts: _accounts,
    dataSource: dataSource,
  );
}

class _Host {
  bool closed = false;
  bool? result;
}

Future<_Host> _open(WidgetTester tester, Size size, Widget form) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final host = _Host();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () async {
                host.closed = false;
                host.result = await Navigator.of(
                  context,
                ).push<bool>(MaterialPageRoute(builder: (_) => form));
                host.closed = true;
              },
              child: const Text('Open form'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open form'));
  await tester.pumpAndSettle();
  return host;
}

/// The system back button or gesture.
Future<void> _pressBack(WidgetTester tester) async {
  await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
  await tester.pumpAndSettle();
}

class _SlowSource implements MoneyDataSource {
  final _done = Completer<void>();

  void finish() => _done.complete();

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) {
    return _done.future;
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

final _person = Person(id: 'rahim', name: 'Rahim', createdAt: _now);
