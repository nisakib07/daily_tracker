import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/category_store.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/quick_add_shortcut_store.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/settings/settings_sheet.dart';
import 'package:money_master/features/transactions/transaction_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shortcutsKey = 'dmt_quick_add_shortcuts';
const _syncedAtKey = 'dmt_preferences_updated_at';

void main() {
  group('QuickAddShortcutStore.renameCategory', () {
    test('moves the shortcuts filed under the old name', () async {
      SharedPreferences.setMockInitialValues({
        _shortcutsKey: _encode([
          _shortcut('qa-lunch', 'Food', 'Lunch'),
          _shortcut('qa-tea', 'food ', 'Tea'),
          _shortcut('qa-bus', 'Transport', 'Bus'),
        ]),
      });
      final store = QuickAddShortcutStore();

      await store.renameCategory('Food', 'Meals');

      final shortcuts = await store.load();
      expect(shortcuts.map((item) => item.category), [
        'Meals',
        'Meals',
        'Transport',
      ]);
      expect(shortcuts.map((item) => item.subCategory), [
        'Lunch',
        'Tea',
        'Bus',
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_syncedAtKey), isNotNull);
    });

    test('changes nothing when no shortcut uses the category', () async {
      SharedPreferences.setMockInitialValues({
        _shortcutsKey: _encode([_shortcut('qa-bus', 'Transport', 'Bus')]),
      });

      await QuickAddShortcutStore().renameCategory('Food', 'Meals');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_syncedAtKey), isNull);
      final shortcuts = await QuickAddShortcutStore().load();
      expect(shortcuts.single.category, 'Transport');
    });
  });

  group('Settings', () {
    testWidgets('renaming a category moves its shortcuts too', (tester) async {
      await _pumpSettings(tester, [
        _shortcut('qa-lunch', 'Food', 'Lunch'),
        _shortcut('qa-bus', 'Transport', 'Bus'),
      ]);

      await tester.tap(_chip('Food'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rename-category-input')),
        'Meals',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();

      final saved = await QuickAddShortcutStore().load();
      expect(saved.map((item) => item.category), ['Meals', 'Transport']);

      await _scrollTo(tester, _shortcutRow('qa-lunch'));
      expect(find.text('Meals · Cash'), findsOneWidget);
      final options = _quickAddCategoryOptions(tester);
      expect(options, contains('Meals'));
      expect(options, isNot(contains('Food')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('removing a category keeps its shortcuts and marks them', (
      tester,
    ) async {
      await _pumpSettings(tester, [_shortcut('qa-bus', 'Transport', 'Bus')]);

      await tester.tap(
        find.descendant(
          of: _chip('Transport'),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('So does the quick add shortcut that uses it.'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Delete Category'));
      await tester.pumpAndSettle();

      final saved = await QuickAddShortcutStore().load();
      expect(saved.single.category, 'Transport');

      await _scrollTo(tester, _shortcutRow('qa-bus'));
      expect(find.text('Transport (removed) · Cash'), findsOneWidget);
      expect(_quickAddCategoryOptions(tester), isNot(contains('Transport')));
      expect(tester.takeException(), isNull);
    });
  });

  group('Add Expense', () {
    for (final size in const [Size(320, 568), Size(1440, 900)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';
      testWidgets('a shortcut keeps its removed category at $label', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({
          _shortcutsKey: _encode([_shortcut('qa-bus', 'Transport', 'Bus')]),
        });
        final categories = CategoryStore();
        await categories.deleteCategory(CategoryKind.expense, 'Transport');
        final recorder = _Recorder();
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(),
            home: TransactionEntrySheet(
              kind: TransactionEntryKind.expense,
              accounts: [AccountBalance(account: _cash, balance: 500)],
              dataSource: recorder,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final chip = find.widgetWithText(ActionChip, 'Bus');
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(find.text('Transport'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount'),
          '40',
        );
        final save = find.widgetWithText(FilledButton, 'Add Expense');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        expect(recorder.categories, ['Transport']);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

Map<String, Object> _shortcut(String id, String category, String name) {
  return {
    'id': id,
    'category': category,
    'subCategory': name,
    'accountId': _cash.id,
  };
}

String _encode(List<Map<String, Object>> shortcuts) => jsonEncode(shortcuts);

Finder _chip(String category) =>
    find.byKey(ValueKey('settings-expense-chip-$category'));

Finder _shortcutRow(String id) =>
    find.byKey(ValueKey('settings-quick-add-item-$id'));

List<String?> _quickAddCategoryOptions(WidgetTester tester) {
  final dropdown = tester.widget<DropdownButton<String>>(
    find.descendant(
      of: find.byKey(const ValueKey('settings-quick-add-category-dropdown')),
      matching: find.byWidgetPredicate(
        (widget) => widget is DropdownButton<String>,
      ),
    ),
  );
  return [for (final item in dropdown.items ?? const []) item.value];
}

Future<void> _pumpSettings(
  WidgetTester tester,
  List<Map<String, Object>> shortcuts,
) async {
  SharedPreferences.setMockInitialValues({_shortcutsKey: _encode(shortcuts)});
  tester.view.physicalSize = const Size(420, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final cache = CachedMoneyDataSource(
    _RenamingRemote(),
    cacheKey: 'user-1',
    staleAfter: const Duration(days: 1),
    cacheStore: MemoryDashboardCacheStore(),
  );
  addTearDown(cache.close);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light(),
        home: SettingsSheet(
          email: 'me@example.com',
          userId: 'user-1',
          dataSource: cache,
          accounts: [AccountBalance(account: _cash, balance: 500)],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _scrollTo(tester, _chip('Food'));
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('settings-scroll-view')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

class _RenamingRemote
    implements
        MoneyDataSource,
        IdempotentMoneyMutationExecutor,
        CategoryRenamer {
  @override
  Future<DashboardSnapshot> fetchDashboard() async => _snapshot;

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {}

  @override
  Future<void> renameCategory({
    required CategoryKind kind,
    required String from,
    required String to,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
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
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _created = DateTime(2026, 1, 1);

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: _created,
);

final _snapshot = DashboardSnapshot(
  accounts: [_cash],
  people: const [],
  investments: const [],
  transactions: const [],
  budgets: const [],
);
