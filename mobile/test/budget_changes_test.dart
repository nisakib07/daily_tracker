import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/budget/budget_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('budgetChanges lists only the budgets that changed', () {
    final changes = budgetChanges(
      saved: const {'Food': 4000, 'Rent': 9000, 'Transport': 1500, 'Gym': 0},
      edited: const {'Food': 4500, 'Rent': 9000, 'Gym': 0, 'Mimi': 800},
      shown: const ['Food', 'Rent', 'Transport', 'Gym', 'Mimi', 'Health'],
    );

    // Food changed, Transport was cleared and Mimi is new. Rent, Gym (no
    // budget either way) and Health are left alone.
    expect(changes, {'Food': 4500, 'Transport': null, 'Mimi': 800});
  });

  test('budgetChanges treats 0 as no budget', () {
    final changes = budgetChanges(
      saved: const {'Food': 4000},
      edited: const {'Food': 0},
      shown: const ['Food'],
    );

    expect(changes, {'Food': null});
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('Set Budgets sends only what changed at $label', (
      tester,
    ) async {
      final recorder = _BudgetRecorder();
      await _pump(
        tester,
        size,
        BudgetEntrySheet(
          month: DateTime(2026, 7),
          categories: const ['Food', 'Rent', 'Bills'],
          existingBudgets: const {'Food': 4000, 'Rent': 9000, 'Bills': 1500},
          transactions: const [],
          dataSource: recorder,
        ),
      );

      await _enter(tester, 'Food', '4500');
      await _enter(tester, 'Bills', '');
      await _enter(tester, 'Mimi', '800');
      await tester.tap(find.widgetWithText(FilledButton, 'Save Budgets'));
      await tester.pumpAndSettle();

      expect(recorder.saved, {'Food': 4500, 'Bills': null, 'Mimi': 800});
      expect(tester.takeException(), isNull);
    });

    testWidgets('Set Budgets with nothing changed sends nothing at $label', (
      tester,
    ) async {
      final recorder = _BudgetRecorder();
      await _pump(
        tester,
        size,
        BudgetEntrySheet(
          month: DateTime(2026, 7),
          categories: const ['Food'],
          existingBudgets: const {'Food': 4000},
          transactions: const [],
          dataSource: recorder,
        ),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Save Budgets'));
      await tester.pumpAndSettle();

      expect(recorder.saves, 0);
      expect(tester.takeException(), isNull);
    });
  }

  test('a budget save keeps budgets set elsewhere on screen', () async {
    final onServer = DashboardSnapshot(
      accounts: const [],
      people: const [],
      investments: const [],
      transactions: const [],
      budgets: [
        _budget('Food', 4000),
        _budget('Bills', 1500),
        // Set on the website after this phone last downloaded.
        _budget('Gifts', 700),
      ],
    );
    final remote = _Remote(onServer);
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'budget-changes',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    await cache.fetchDashboard();

    await cache.saveBudgetChanges(
      month: DateTime(2026, 7),
      changes: {'Food': 4500, 'Bills': null, 'Rent': 0},
    );

    final sent = remote.executed.single;
    expect(sent.kind, 'set_budgets');
    final changes = sent.payload['changes'];
    expect(changes, {'Food': 4500, 'Bills': null, 'Rent': null});
    final budgets = cache.snapshot!.budgets;
    final shown = {for (final item in budgets) item.category: item.amount};
    expect(shown, {'Food': 4500, 'Gifts': 700});
    await cache.close();
  });
}

Budget _budget(String category, double amount) {
  final created = DateTime(2026, 7, 1);
  return Budget(
    id: category.toLowerCase(),
    month: DateTime(2026, 7),
    category: category,
    amount: amount,
    createdAt: created,
    updatedAt: created,
  );
}

Future<void> _enter(WidgetTester tester, String category, String text) async {
  final field = find.byKey(ValueKey('budget-amount-$category'));
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, text);
}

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
  int saves = 0;

  @override
  Future<void> saveBudgetChanges({
    required DateTime month,
    required Map<String, double?> changes,
  }) async {
    saves++;
    saved = changes;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Remote implements MoneyDataSource, IdempotentMoneyMutationExecutor {
  _Remote(this.snapshot);

  final DashboardSnapshot snapshot;
  final executed = <QueuedMoneyMutation>[];

  @override
  Future<DashboardSnapshot> fetchDashboard() async => snapshot;

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    executed.add(mutation);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
