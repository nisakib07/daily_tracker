import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/category_store.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/budget/budget_entry_sheet.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = CategoryStore();
    await store.renameCategory(CategoryKind.expense, 'Food', 'Meals');
    await store.deleteCategory(CategoryKind.expense, 'Charity');
    await store.addCustom(CategoryKind.expense, 'Groceries');
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('Set Budgets offers the managed categories at $label', (
      tester,
    ) async {
      await _pump(
        tester,
        size,
        BudgetEntrySheet(
          month: DateTime(2026, 7),
          categories: const [],
          existingBudgets: const {},
          transactions: const [],
        ),
      );

      expect(_field('Mimi'), findsOneWidget);
      expect(_field('Meals'), findsOneWidget);
      expect(_field('Groceries'), findsOneWidget);
      expect(_field('Transport'), findsOneWidget);
      expect(_field('Food'), findsNothing);
      expect(_field('Charity'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a budget on a removed category is kept, and left alone', (
    tester,
  ) async {
    final recorder = _BudgetRecorder();
    await _pump(
      tester,
      const Size(320, 568),
      BudgetEntrySheet(
        month: DateTime(2026, 7),
        categories: const ['Food'],
        existingBudgets: const {'Charity': 500},
        transactions: const [],
        dataSource: recorder,
      ),
    );

    expect(_field('Charity'), findsOneWidget);
    expect(_field('Food'), findsOneWidget);
    final charity = tester.widget<TextFormField>(_field('Charity'));
    expect(charity.controller?.text, '500');

    await tester.enterText(_field('Mimi'), '1500');
    await tester.tap(find.widgetWithText(FilledButton, 'Save Budgets'));
    await tester.pumpAndSettle();

    // Only the changed budget is sent: Charity stays as the server has it.
    expect(recorder.saved, {'Mimi': 1500});
    expect(tester.takeException(), isNull);
  });
}

Finder _field(String category) =>
    find.byKey(ValueKey('budget-amount-$category'));

Future<void> _pump(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: child));
  await tester.pumpAndSettle();
}

class _BudgetRecorder implements MoneyDataSource {
  Map<String, double?>? saved;

  @override
  Future<void> saveBudgetChanges({
    required DateTime month,
    required Map<String, double?> changes,
  }) async {
    saved = changes;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
