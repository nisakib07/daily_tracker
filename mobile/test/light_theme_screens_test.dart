import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/app_lock_controller.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/accounts/account_edit_sheet.dart';
import 'package:money_master/features/analytics/analytics_sheet.dart';
import 'package:money_master/features/auth/app_lock_gate.dart';
import 'package:money_master/features/auth/sign_in_screen.dart';
import 'package:money_master/features/budget/budget_entry_sheet.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/features/investments/investment_detail_screen.dart';
import 'package:money_master/features/investments/investment_entry_sheets.dart';
import 'package:money_master/features/people/people_entry_sheets.dart';
import 'package:money_master/features/settings/settings_sheet.dart';
import 'package:money_master/features/transactions/transaction_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:money_master/shared/widgets/app_dialogs.dart';
import 'package:money_master/shared/widgets/app_form_page.dart';
import 'package:money_master/shared/widgets/app_messages.dart';
import 'package:money_master/shared/widgets/app_state_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Light mode used to paint the dark design's neon accents as text on white
// (1.3-2.5:1) and leave dark panels behind light-theme text. These render
// every main screen in the light theme on a small phone and a desktop
// window, and check that no text or icon uses a dark-only colour and no
// panel is still one of the dark surfaces.

const _sizes = [Size(320, 568), Size(1440, 900)];

String _label(Size size) => '${size.width.toInt()}x${size.height.toInt()}';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in _sizes) {
    final label = _label(size);

    testWidgets('dashboard tabs are light-theme colours ($label)', (
      tester,
    ) async {
      await _setSize(tester, size);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: DashboardScreen(
            user: _user,
            snapshotLoader: () async => _snapshot,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      _expectLightColours(tester, 'overview');

      for (final tab in const [
        'dashboard-tab-activity',
        'dashboard-tab-ledger',
        'dashboard-tab-budget',
        'dashboard-tab-investments',
      ]) {
        await _openTab(tester, tab);
        expect(tester.takeException(), isNull, reason: tab);
        _expectLightColours(tester, tab);
      }
    });

    final screens = <String, Widget Function()>{
      'Analytics': () => AnalyticsSheet(snapshot: _snapshot),
      'Settings': () =>
          SettingsSheet(email: 'user@example.com', accounts: _balances),
      'Add Expense': () => TransactionEntrySheet(
        kind: TransactionEntryKind.expense,
        accounts: _balances,
        budgets: _snapshot.budgets,
        transactions: _snapshot.transactions,
      ),
      'Add Income': () => TransactionEntrySheet(
        kind: TransactionEntryKind.income,
        accounts: _balances,
      ),
      'Transfer': () => TransactionEntrySheet(
        kind: TransactionEntryKind.transfer,
        accounts: _balances,
      ),
      'Give Loan': () => LoanEntrySheet(
        action: LoanAction.lend,
        accounts: _balances,
        people: [_person],
        transactions: _snapshot.transactions,
      ),
      'Add Person': () => PersonEntrySheet(people: [_person]),
      'Set Budgets': () => BudgetEntrySheet(
        month: DateTime(_now.year, _now.month),
        categories: const ['Food', 'Rent', 'Transport'],
        existingBudgets: const {'Food': 5000},
        transactions: _snapshot.transactions,
      ),
      'New Investment': () => InvestmentEntrySheet(accounts: _balances),
      'Investment details': () => InvestmentDetailScreen(
        investmentId: _investment.id,
        snapshot: _snapshot,
        actions: _noActions,
      ),
      'Edit Account': () => AccountEditSheet(accountBalance: _balances.first),
      'Sign in': () => const SignInScreen(),
      'Empty, error and loading states': () => Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const AppEmptyState(
              icon: Icons.inbox_outlined,
              title: 'Nothing here yet',
              message: 'Add your first entry to see it here.',
            ),
            const SizedBox(height: 12),
            const AppInlineNotice(
              icon: Icons.info_outline,
              message: 'Budgets are kept per month.',
            ),
            const SizedBox(height: 12),
            AppErrorPanel(
              title: 'Could not load',
              message: 'Check the connection and try again.',
              onRetry: () {},
            ),
            const SizedBox(height: 12),
            const AppSkeletonBox(height: 48),
          ],
        ),
      ),
    };

    for (final screen in screens.entries) {
      testWidgets('${screen.key} is light-theme colours ($label)', (
        tester,
      ) async {
        await _setSize(tester, size);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.light(),
              home: screen.value(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        _expectLightColours(tester, screen.key);
      });
    }

    testWidgets('the app lock screen follows the light theme ($label)', (
      tester,
    ) async {
      await _setSize(tester, size);
      final navigatorKey = GlobalKey<NavigatorState>();
      final signedIn = ValueNotifier<bool>(true);
      addTearDown(signedIn.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appLockProvider.overrideWith(_LockedApp.new)],
          child: MaterialApp(
            theme: AppTheme.light(),
            navigatorKey: navigatorKey,
            builder: (context, child) => AppLockGate(
              navigatorKey: navigatorKey,
              signedIn: signedIn,
              child: child!,
            ),
            home: const Scaffold(body: Text('Balances')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Money Master is locked'), findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectLightColours(tester, 'lock screen');
    });
  }

  testWidgets('dialogs and messages are readable in the light theme', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => confirmDiscardChanges(context),
                  child: const Text('Open discard'),
                ),
                TextButton(
                  onPressed: () => showAppDestructiveConfirmation(
                    context: context,
                    title: 'Delete this entry?',
                    message: 'It will be gone for good.',
                    confirmLabel: 'Delete',
                  ),
                  child: const Text('Open delete'),
                ),
                TextButton(
                  onPressed: () => showAppConfirmation(
                    context: context,
                    title: 'Close this investment?',
                    message: 'You can reopen it later.',
                    confirmLabel: 'Close it',
                    icon: Icons.lock_outline,
                  ),
                  child: const Text('Open confirm'),
                ),
                TextButton(
                  onPressed: () => showAppMessage(context, 'Saved'),
                  child: const Text('Show message'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    for (final (open, confirm, cancel) in const [
      ('Open discard', 'Discard', 'Keep editing'),
      ('Open delete', 'Delete', 'Cancel'),
      ('Open confirm', 'Close it', 'Cancel'),
    ]) {
      await tester.tap(find.text(open));
      await tester.pumpAndSettle();
      _expectLightColours(tester, open);
      _expectReadableFilledButton(tester, confirm);
      await tester.tap(find.text(cancel));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Show message'));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    _expectLightColours(tester, 'snack bar');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dark theme still paints the neon design', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: DashboardScreen(
          user: _user,
          snapshotLoader: () async => _snapshot,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final textColours = {
      for (final text in tester.widgetList<RichText>(find.byType(RichText)))
        ?text.text.style?.color,
    }.map(_rgb).toSet();
    expect(textColours, contains(_rgb(AppTheme.neonEmerald)));
    expect(textColours, contains(_rgb(AppTheme.neonRose)));

    final fills = <int>{};
    for (final box in tester.widgetList<DecoratedBox>(
      find.byType(DecoratedBox),
    )) {
      final decoration = box.decoration;
      if (decoration is! BoxDecoration) continue;
      if (decoration.color case final color?) fills.add(_rgb(color));
      for (final color in decoration.gradient?.colors ?? const <Color>[]) {
        fills.add(_rgb(color));
      }
    }
    expect(fills, contains(_rgb(AppTheme.nebula)));
    expect(fills, contains(0x162447));
    expect(tester.takeException(), isNull);
  });
}

/// Colours that only suit the dark design: the neon accents and the dark
/// theme's text colours as text or icons...
const _darkText = <int, String>{
  0x3CF2C0: 'neon emerald',
  0x9B7BFF: 'neon violet',
  0x4FE0FF: 'neon cyan',
  0xFFC15C: 'neon amber',
  0xFF5C88: 'neon rose',
  0xF2F5FA: 'dark-theme text colour',
  0x8A94AC: 'dark-theme muted text colour',
};

/// ...and its near-black surfaces as fills.
const _darkSurfaces = <int, String>{
  0x05070C: 'void black',
  0x0D1220: 'nebula',
  0x141B2E: 'nebula alt',
  0x0F1A2E: 'the dark balance-card gradient',
  0x162447: 'the dark header gradient',
};

int _rgb(Color color) => color.toARGB32() & 0xFFFFFF;

void _expectLightColours(WidgetTester tester, String screen) {
  final problems = <String>{};
  for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
    text.text.visitChildren((span) {
      final color = span.style?.color;
      final name = color == null ? null : _darkText[_rgb(color)];
      if (name != null) problems.add('"${span.toPlainText()}" in $name');
      return true;
    });
  }

  void checkFill(Color? color, String what) {
    final name = color == null ? null : _darkSurfaces[_rgb(color)];
    if (name != null) problems.add('$what in $name');
  }

  for (final box in tester.widgetList<DecoratedBox>(
    find.byType(DecoratedBox),
  )) {
    final decoration = box.decoration;
    if (decoration is! BoxDecoration) continue;
    checkFill(decoration.color, 'a panel');
    for (final color in decoration.gradient?.colors ?? const <Color>[]) {
      checkFill(color, 'a gradient');
    }
  }
  for (final box in tester.widgetList<ColoredBox>(find.byType(ColoredBox))) {
    checkFill(box.color, 'a coloured box');
  }
  for (final material in tester.widgetList<Material>(find.byType(Material))) {
    checkFill(material.color, 'a surface');
  }
  expect(problems, isEmpty, reason: screen);
}

/// The dialog's filled button labelled [label] has at least 4.5:1 between
/// its label and its fill.
void _expectReadableFilledButton(WidgetTester tester, String label) {
  final button = tester.widget<FilledButton>(
    find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    ),
  );
  final fill = button.style!.backgroundColor!.resolve({})!;
  final text = button.style!.foregroundColor!.resolve({})!;
  final first = fill.computeLuminance();
  final second = text.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  expect((lighter + 0.05) / (darker + 0.05), greaterThanOrEqualTo(4.5));
}

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openTab(WidgetTester tester, String key) async {
  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    final label = switch (key) {
      'dashboard-tab-activity' => 'Activity',
      'dashboard-tab-ledger' => 'Ledger',
      'dashboard-tab-budget' => 'Budget',
      'dashboard-tab-investments' => 'Invest',
      _ => throw ArgumentError.value(key, 'key'),
    };
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
    return;
  }

  final tab = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(
    tab,
    300,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('dashboard-scroll-view')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

class _LockedApp extends AppLockController {
  @override
  AppLockSettings build() {
    return AppLockSettings(loaded: true, enabled: true, isSupported: true);
  }

  @override
  Future<bool> authenticate() async => false;
}

final _noActions = InvestmentDetailActions(
  addFunds: (_) async {},
  recordReturn: (_) async {},
  updateValue: (_) async {},
  editDetails: (_) async {},
  setStatus: (_, _) async {},
  delete: (_) async => false,
  editEntry: (_) async {},
  deleteEntry: (_) async {},
);

final _now = DateTime.now();
final _lastMonth = DateTime(_now.year, _now.month - 1, 12);

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'daylight@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);
final _wallet = Account(
  id: 'wallet',
  name: 'bKash',
  type: 'wallet',
  createdAt: _now,
);
final _card = Account(id: 'card', name: 'Card', type: 'card', createdAt: _now);
final _bank = Account(id: 'bank', name: 'Bank', type: 'bank', createdAt: _now);

final _balances = [
  AccountBalance(account: _cash, balance: 12500),
  AccountBalance(account: _wallet, balance: 3400),
  AccountBalance(account: _card, balance: -800),
  AccountBalance(account: _bank, balance: 90000),
];

final _person = Person(id: 'person-1', name: 'Onil Bhai', createdAt: _now);

final _investment = Investment(
  id: 'investment-1',
  name: 'DPS',
  description: 'Monthly deposit scheme',
  status: 'active',
  createdAt: _now,
);

final _snapshot = DashboardSnapshot(
  accounts: [_cash, _wallet, _card, _bank],
  people: [_person],
  investments: [_investment],
  budgets: [
    Budget(
      id: 'budget-food',
      month: DateTime(_now.year, _now.month),
      category: 'Food',
      amount: 5000,
      createdAt: _now,
      updatedAt: _now,
    ),
    Budget(
      id: 'budget-rent',
      month: DateTime(_now.year, _now.month),
      category: 'Rent',
      amount: 100,
      createdAt: _now,
      updatedAt: _now,
    ),
  ],
  transactions: [
    _entry('salary', 'income', 60000, to: _cash.id, category: 'Salary'),
    _entry('food', 'expense', 4200, from: _cash.id, category: 'Food'),
    _entry('rent', 'expense', 15000, from: _bank.id, category: 'Rent'),
    _entry('topup', 'transfer', 2000, from: _cash.id, to: _wallet.id),
    _entry('lend', 'lend', 3000, from: _wallet.id, person: _person.id),
    _entry('borrow', 'borrow', 1000, to: _cash.id, person: _person.id),
    _entry('invest', 'invest', 10000, from: _bank.id, investment: 'dps'),
    _entry('return', 'invest_return', 500, to: _bank.id, investment: 'dps'),
    _entry(
      'old-salary',
      'income',
      58000,
      to: _cash.id,
      category: 'Salary',
      at: _lastMonth,
    ),
    _entry(
      'old-food',
      'expense',
      6100,
      from: _cash.id,
      category: 'Food',
      at: _lastMonth,
    ),
  ],
);

TransactionRecord _entry(
  String id,
  String type,
  double amount, {
  String? from,
  String? to,
  String? person,
  String? investment,
  String? category,
  DateTime? at,
}) {
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: from,
    toAccountId: to,
    personId: person,
    investmentId: investment == null ? null : _investment.id,
    category: category,
    note: 'Light theme check',
    occurredAt: at ?? _now,
    createdAt: at ?? _now,
  );
}
