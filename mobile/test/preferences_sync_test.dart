import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/category_store.dart';
import 'package:money_master/data/preferences_sync.dart';
import 'package:money_master/data/quick_add_shortcut_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAccount implements AccountPreferencesStore {
  _FakeAccount({this.stored});

  Map<String, dynamic>? stored;
  final saves = <Map<String, dynamic>>[];
  bool offline = false;
  bool saveFails = false;

  @override
  String? userId = 'me';

  @override
  Future<Map<String, dynamic>?> fetch() async {
    if (offline) throw Exception('offline');
    return stored;
  }

  @override
  Future<void> save(Map<String, dynamic> preferences) async {
    if (offline || saveFails) throw Exception('offline');
    saves.add(preferences);
    stored = preferences;
  }
}

/// What another phone saved to the account meanwhile.
void _savedElsewhere(_FakeAccount account, Map<String, dynamic> changes) {
  account.stored = {...?account.stored, ...changes};
}

QuickAddShortcut _shortcutWith(Map<String, dynamic> changes) {
  return QuickAddShortcut.fromJson({..._shortcut, ...changes})!;
}

const _shortcut = {
  'id': 'lunch',
  'category': 'Food',
  'subCategory': 'Lunch',
  'accountId': 'cash',
  'amount': 120,
};

Future<List<String>> _custom(CategoryKind kind) {
  return CategoryStore().loadCustom(kind);
}

void main() {
  late PreferencesSync original;
  setUp(() => original = PreferencesSync.instance);
  tearDown(() => PreferencesSync.instance = original);

  _FakeAccount use(_FakeAccount account) {
    PreferencesSync.instance = PreferencesSync(account: account);
    return account;
  }

  test(
    'a new phone takes the categories and shortcuts from the account',
    () async {
      SharedPreferences.setMockInitialValues({});
      use(
        _FakeAccount(
          stored: {
            'income_categories': ['Tuition'],
            'expense_categories': ['Fees'],
            'quick_add_shortcuts': [_shortcut],
            'updated_at': '2026-09-20T10:00:00.000Z',
          },
        ),
      );

      await PreferencesSync.instance.pull();

      expect(await _custom(CategoryKind.income), ['Tuition']);
      expect(await _custom(CategoryKind.expense), ['Fees']);
      final shortcuts = await QuickAddShortcutStore().load();
      expect(shortcuts.single.subCategory, 'Lunch');
      expect(shortcuts.single.amount, 120);
    },
  );

  test('an empty account gets what this phone already has', () async {
    SharedPreferences.setMockInitialValues({
      CategoryStore.expenseKey: <String>['Fees'],
    });
    final account = use(_FakeAccount());

    await PreferencesSync.instance.pull();

    expect(account.saves.single['expense_categories'], ['Fees']);
    expect(account.saves.single['updated_at'], isNotNull);
  });

  test('the first sync merges both copies so nothing is lost', () async {
    SharedPreferences.setMockInitialValues({
      CategoryStore.expenseKey: <String>['Fees', 'Rickshaw'],
    });
    final account = use(
      _FakeAccount(
        stored: {
          'income_categories': <String>[],
          'expense_categories': ['Rickshaw', 'Tea'],
          'quick_add_shortcuts': <Object>[],
          'updated_at': '2026-09-20T10:00:00.000Z',
        },
      ),
    );

    await PreferencesSync.instance.pull();

    // This phone's order, with what the account adds at the end.
    expect(await _custom(CategoryKind.expense), ['Fees', 'Rickshaw', 'Tea']);
    expect(account.stored!['expense_categories'], ['Fees', 'Rickshaw', 'Tea']);
  });

  test('removed built-in categories sync both ways', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());

    await CategoryStore().deleteCategory(CategoryKind.expense, 'Food');
    expect(account.stored!['hidden_expense_categories'], ['Food']);

    // Another phone restored it and removed Transport instead.
    account.stored = {
      ...account.stored!,
      'hidden_expense_categories': ['Transport'],
      'updated_at': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 5))
          .toIso8601String(),
    };
    await PreferencesSync.instance.pull();

    final list = await CategoryStore().loadMerged(CategoryKind.expense);
    expect(list, contains('Food'));
    expect(list, isNot(contains('Transport')));
  });

  test('a change is uploaded as soon as it is made', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());

    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');
    await QuickAddShortcutStore().add(
      QuickAddShortcut.fromJson(Map<String, dynamic>.from(_shortcut))!,
    );

    expect(account.stored!['expense_categories'], ['Fees']);
    expect((account.stored!['quick_add_shortcuts'] as List).single, isA<Map>());
  });

  test('a change made offline is uploaded on the next sync', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(
      _FakeAccount(
        stored: {
          'expense_categories': <String>[],
          'updated_at': '2020-01-01T00:00:00.000Z',
        },
      ),
    )..offline = true;

    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');
    expect(account.saves, isEmpty);

    account.offline = false;
    await PreferencesSync.instance.pull();

    expect(account.stored!['expense_categories'], ['Fees']);
    expect(await _custom(CategoryKind.expense), ['Fees']);
  });

  test('a newer copy from another phone replaces a synced one', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');

    account.stored = {
      'income_categories': <String>[],
      'expense_categories': ['Fees', 'Tea'],
      'quick_add_shortcuts': <Object>[],
      'updated_at': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 5))
          .toIso8601String(),
    };
    await PreferencesSync.instance.pull();

    expect(await _custom(CategoryKind.expense), ['Fees', 'Tea']);
  });

  test("someone else's leftovers on this phone are never uploaded", () async {
    SharedPreferences.setMockInitialValues({
      CategoryStore.expenseKey: <String>['Private'],
      'dmt_preferences_owner': 'someone-else',
      'dmt_preferences_updated_at': '2026-09-20T10:00:00.000Z',
      'dmt_preferences_unsynced': true,
    });
    final account = use(_FakeAccount());

    await PreferencesSync.instance.pull();

    expect(account.saves, isEmpty);
    expect(await _custom(CategoryKind.expense), isEmpty);
  });

  test('offline or signed out, pull leaves the phone copy alone', () async {
    SharedPreferences.setMockInitialValues({
      CategoryStore.expenseKey: <String>['Fees'],
    });
    final account = use(_FakeAccount()..offline = true);
    await PreferencesSync.instance.pull();
    account
      ..offline = false
      ..userId = null;
    await PreferencesSync.instance.pull();

    expect(account.saves, isEmpty);
    expect(await _custom(CategoryKind.expense), ['Fees']);
  });

  test('an edit here keeps a category another phone added', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');

    // Another phone adds Tea; this one hasn't synced since and adds
    // Rickshaw. Its upload used to replace the account's copy, erasing Tea.
    _savedElsewhere(account, {
      'expense_categories': ['Fees', 'Tea'],
    });
    await CategoryStore().addCustom(CategoryKind.expense, 'Rickshaw');

    expect(account.stored!['expense_categories'], ['Fees', 'Rickshaw', 'Tea']);
    expect(await _custom(CategoryKind.expense), ['Fees', 'Rickshaw', 'Tea']);
  });

  test('a category removed on another phone stays removed', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');
    await CategoryStore().addCustom(CategoryKind.expense, 'Tea');

    account.offline = true;
    await CategoryStore().addCustom(CategoryKind.expense, 'Rickshaw');
    account.offline = false;
    _savedElsewhere(account, {
      'expense_categories': ['Fees'],
    });
    await PreferencesSync.instance.pull();

    expect(account.stored!['expense_categories'], ['Fees', 'Rickshaw']);
    expect(await _custom(CategoryKind.expense), ['Fees', 'Rickshaw']);
  });

  test('a category removed here stays removed', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');
    await CategoryStore().addCustom(CategoryKind.expense, 'Tea');

    account.offline = true;
    await CategoryStore().deleteCategory(CategoryKind.expense, 'Tea');
    account.offline = false;
    _savedElsewhere(account, {
      'expense_categories': ['Fees', 'Tea', 'Gym'],
    });
    await PreferencesSync.instance.pull();

    expect(account.stored!['expense_categories'], ['Fees', 'Gym']);
    expect(await _custom(CategoryKind.expense), ['Fees', 'Gym']);
  });

  test('a rename here keeps categories another phone added', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    final categories = CategoryStore();
    final shortcuts = QuickAddShortcutStore();
    await categories.addCustom(CategoryKind.expense, 'Fees');
    await shortcuts.add(_shortcutWith({'category': 'Fees'}));

    account.offline = true;
    await categories.renameCategory(CategoryKind.expense, 'Fees', 'School');
    await shortcuts.renameCategory('Fees', 'School');
    account.offline = false;
    _savedElsewhere(account, {
      'expense_categories': ['Fees', 'Tea'],
    });
    await PreferencesSync.instance.pull();

    expect(account.stored!['expense_categories'], ['School', 'Tea']);
    expect(await _custom(CategoryKind.expense), ['School', 'Tea']);
    expect((await shortcuts.load()).single.category, 'School');
  });

  test('shortcuts merge one by one', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    final store = QuickAddShortcutStore();
    await store.add(_shortcutWith({}));
    await store.add(_shortcutWith({'id': 'tea', 'subCategory': 'Tea'}));

    // This phone deletes tea and adds breakfast while offline; another
    // phone changes lunch's amount and adds dinner.
    account.offline = true;
    await store.delete('tea');
    await store.add(_shortcutWith({'id': 'breakfast', 'subCategory': 'Egg'}));
    account.offline = false;
    _savedElsewhere(account, {
      'quick_add_shortcuts': [
        {..._shortcut, 'amount': 150},
        {..._shortcut, 'id': 'tea', 'subCategory': 'Tea'},
        {..._shortcut, 'id': 'dinner', 'subCategory': 'Dinner'},
      ],
    });
    await PreferencesSync.instance.pull();

    final merged = await store.load();
    expect(merged.map((item) => item.id), ['lunch', 'breakfast', 'dinner']);
    expect(merged.first.amount, 150);
    expect(account.stored!['quick_add_shortcuts'], hasLength(3));
  });

  test('a change of spelling on another phone is kept', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    await CategoryStore().addCustom(CategoryKind.expense, 'school fees');

    _savedElsewhere(account, {
      'expense_categories': ['School Fees'],
    });
    await PreferencesSync.instance.pull();

    expect(await _custom(CategoryKind.expense), ['School Fees']);
  });

  test('a failed upload is merged again on the next sync', () async {
    SharedPreferences.setMockInitialValues({});
    final account = use(_FakeAccount());
    await CategoryStore().addCustom(CategoryKind.expense, 'Fees');

    account.saveFails = true;
    await CategoryStore().addCustom(CategoryKind.expense, 'Tea');
    account.saveFails = false;
    _savedElsewhere(account, {
      'expense_categories': ['Fees', 'Gym'],
    });
    await PreferencesSync.instance.pull();

    expect(account.stored!['expense_categories'], ['Fees', 'Tea', 'Gym']);
    expect(await _custom(CategoryKind.expense), ['Fees', 'Tea', 'Gym']);
  });

  test('after updating the app, the synced copy is the base', () async {
    // Synced by the version before merging; Tea was removed elsewhere since.
    SharedPreferences.setMockInitialValues({
      CategoryStore.expenseKey: <String>['Fees', 'Tea'],
      'dmt_preferences_owner': 'me',
      'dmt_preferences_updated_at': '2026-09-20T10:00:00.000Z',
      'dmt_preferences_unsynced': false,
    });
    final account = use(
      _FakeAccount(
        stored: {
          'expense_categories': ['Fees'],
          'updated_at': '2026-09-21T10:00:00.000Z',
        },
      ),
    );

    await PreferencesSync.instance.pull();

    expect(await _custom(CategoryKind.expense), ['Fees']);
    expect(account.stored!['expense_categories'], ['Fees']);
  });

  test('a list an older version left out counts as unchanged', () {
    final merged = mergePreferences(
      base: {
        'hidden_expense_categories': ['Food'],
      },
      local: {
        'hidden_expense_categories': ['Food'],
      },
      remote: {
        'expense_categories': ['Fees'],
      },
    );

    expect(merged['hidden_expense_categories'], ['Food']);
    expect(merged['expense_categories'], ['Fees']);
  });
}
