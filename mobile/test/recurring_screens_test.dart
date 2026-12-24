import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/formatters.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/recurring.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/features/recurring/recurring_rule_form.dart';
import 'package:money_master/features/recurring/recurring_screen.dart';
import 'package:money_master/features/transactions/transaction_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _created = DateTime(2026, 1, 1);
final _bkash = Account(
  id: 'bkash',
  name: 'bKash',
  type: 'wallet',
  createdAt: _created,
);
final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: _created,
);

/// January 5, 2027, mid-morning.
DateTime _now() => DateTime(2027, 1, 5, 10, 30);

RecurringRule _rule({
  String id = 'rent',
  String type = 'expense',
  double amount = 15000,
  String? from = 'bkash',
  String? to,
  String? note = 'Rent',
  RecurringFrequency frequency = RecurringFrequency.monthly,
  int? day = 5,
  int? weekday,
  required DateTime starts,
  RecurringMode mode = RecurringMode.remind,
  DateTime? pausedAt,
}) {
  return RecurringRule(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: from,
    toAccountId: to,
    category: type == 'transfer' ? null : 'Bhara',
    note: note,
    frequency: frequency,
    dayOfMonth: frequency == RecurringFrequency.weekly ? null : day,
    weekday: weekday,
    startsOn: starts,
    mode: mode,
    pausedAt: pausedAt,
    activeFrom: starts,
    createdAt: _created,
  );
}

DashboardSnapshot _snapshot({
  List<RecurringRule> rules = const [],
  List<RecurringOccurrence> occurrences = const [],
  List<Account>? accounts,
  bool available = true,
}) {
  return DashboardSnapshot(
    accounts: accounts ?? [_bkash, _cash],
    people: const [],
    investments: const [],
    transactions: const [],
    budgets: const [],
    recurringRules: rules,
    recurringOccurrences: occurrences,
    recurringAvailable: available,
  );
}

/// Saves recurring changes as the server would: an added or skipped date
/// shows up as dealt with in the next snapshot.
class _FakeSource implements MoneyDataSource, RecurringDataSource {
  _FakeSource(this.snapshot);

  DashboardSnapshot snapshot;
  final created = <RecurringRule>[];
  final updated = <RecurringRule>[];
  final deleted = <String>[];
  final added = <RecurringEntry>[];
  final skipped = <({String ruleId, DateTime date})>[];

  void _handle(String ruleId, DateTime date, {required bool skip}) {
    snapshot = _snapshot(
      rules: snapshot.recurringRules,
      accounts: snapshot.accounts,
      occurrences: [
        ...snapshot.recurringOccurrences,
        RecurringOccurrence(ruleId: ruleId, occursOn: date, skipped: skip),
      ],
    );
  }

  @override
  Future<DashboardSnapshot> fetchDashboard() async => snapshot;

  @override
  Future<void> createRecurringRule(RecurringRule rule) async {
    created.add(rule);
  }

  @override
  Future<void> updateRecurringRule(RecurringRule rule) async {
    updated.add(rule);
  }

  @override
  Future<void> deleteRecurringRule(String ruleId) async {
    deleted.add(ruleId);
  }

  @override
  Future<void> addRecurringEntry(RecurringEntry entry) async {
    added.add(entry);
    _handle(entry.ruleId, entry.date, skip: false);
  }

  @override
  Future<void> skipRecurringDate({
    required String ruleId,
    required DateTime date,
  }) async {
    skipped.add((ruleId: ruleId, date: date));
    _handle(ruleId, date, skip: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'recurring@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

String? _textOf(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey(key))).data;
}

void _useSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpDashboard(WidgetTester tester, _FakeSource source) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: DashboardScreen(
        user: _user,
        dataSource: source,
        snapshotLoader: () async => source.snapshot,
        updateChecker: () async => null,
        clock: _now,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpScreen(WidgetTester tester, _FakeSource source) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: RecurringScreen(
        snapshot: source.snapshot,
        dataSource: source,
        clock: _now,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('a reminder due today is added from the Due card ($label)', (
      tester,
    ) async {
      _useSize(tester, size);
      final source = _FakeSource(
        _snapshot(rules: [_rule(starts: DateTime(2027, 1, 1))]),
      );
      await _pumpDashboard(tester, source);

      expect(find.byKey(const ValueKey('recurring-due-card')), findsOneWidget);
      expect(find.text('Rent ${formatMoney(15000)}'), findsOneWidget);
      final card = find.byKey(const ValueKey('recurring-due-card'));
      expect(
        find.descendant(of: card, matching: find.text('Today')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.byKey(const ValueKey('recurring-due-add-rent:2027-01-05')),
      );
      await tester.pumpAndSettle();

      final entry = source.added.single;
      expect(entry.id, recurringEntryId('rent', DateTime(2027, 1, 5)));
      expect(entry.amount, 15000);
      expect(entry.fromAccountId, 'bkash');
      expect(entry.occurredAt, DateTime(2027, 1, 5, 10, 30));
      expect(find.byKey(const ValueKey('recurring-due-card')), findsNothing);
      expect(find.text('Added Rent ${formatMoney(15000)}'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an overdue reminder can be skipped ($label)', (tester) async {
      _useSize(tester, size);
      final source = _FakeSource(
        _snapshot(rules: [_rule(day: 3, starts: DateTime(2027, 1, 1))]),
      );
      await _pumpDashboard(tester, source);

      expect(find.text('Overdue · Sun, Jan 3'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('recurring-due-skip-rent:2027-01-03')),
      );
      await tester.pumpAndSettle();

      expect(source.skipped.single.date, DateTime(2027, 1, 3));
      expect(source.added, isEmpty);
      expect(find.byKey(const ValueKey('recurring-due-card')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('automatic entries are added once, with their dates ($label)', (
      tester,
    ) async {
      _useSize(tester, size);
      final dps = _rule(
        id: 'dps',
        note: 'DPS',
        amount: 5000,
        day: 3,
        mode: RecurringMode.auto,
        starts: DateTime(2026, 12, 1),
      );
      final source = _FakeSource(_snapshot(rules: [dps]));
      await _pumpDashboard(tester, source);

      expect(source.added.map((entry) => entry.date), [
        DateTime(2026, 12, 3),
        DateTime(2027, 1, 3),
      ]);
      expect(source.added.map((entry) => entry.id), [
        recurringEntryId('dps', DateTime(2026, 12, 3)),
        recurringEntryId('dps', DateTime(2027, 1, 3)),
      ]);
      final summary = find.byKey(const ValueKey('recurring-added-summary'));
      expect(summary, findsOneWidget);
      final money = formatMoney(5000);
      expect(
        tester.widget<Text>(summary).data,
        'Added: DPS $money, DPS $money',
      );

      // Building again adds nothing more.
      await tester.pumpAndSettle();
      expect(source.added, hasLength(2));

      await tester.tap(find.byKey(const ValueKey('recurring-added-dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('recurring-due-card')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a long backlog is added only when asked ($label)', (
      tester,
    ) async {
      _useSize(tester, size);
      final bazar = _rule(
        id: 'bazar',
        note: 'Bazar',
        amount: 800,
        frequency: RecurringFrequency.weekly,
        weekday: DateTime.monday,
        mode: RecurringMode.auto,
        starts: DateTime(2026, 9, 1),
      );
      final source = _FakeSource(_snapshot(rules: [bazar]));
      await _pumpDashboard(tester, source);

      expect(source.added, isEmpty);
      expect(
        find.byKey(const ValueKey('recurring-backlog-question')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('recurring-backlog-add')));
      await tester.pumpAndSettle();

      // Every Monday from September 7 to January 4.
      expect(source.added, hasLength(18));
      expect(source.added.first.date, DateTime(2026, 9, 7));
      expect(source.added.last.date, DateTime(2027, 1, 4));
      expect(
        find.byKey(const ValueKey('recurring-backlog-question')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Recurring screen says why one is paused ($label)', (
      tester,
    ) async {
      _useSize(tester, size);
      final archived = Account(
        id: 'card',
        name: 'Old card',
        type: 'card',
        createdAt: _created,
        archivedAt: DateTime(2026, 12, 1),
      );
      final source = _FakeSource(
        _snapshot(
          accounts: [_bkash, _cash, archived],
          rules: [
            _rule(day: 10, starts: DateTime(2027, 1, 1)),
            _rule(
              id: 'salary',
              type: 'income',
              from: null,
              to: 'cash',
              note: 'Salary',
              amount: 60000,
              day: 1,
              mode: RecurringMode.auto,
              starts: DateTime(2027, 1, 1),
              pausedAt: DateTime(2027, 1, 2),
            ),
            _rule(
              id: 'netflix',
              from: 'card',
              note: 'Netflix',
              amount: 1200,
              day: 20,
              starts: DateTime(2027, 1, 1),
            ),
          ],
        ),
      );
      await _pumpScreen(tester, source);

      expect(find.text('Rent'), findsOneWidget);
      expect(_textOf(tester, 'recurring-status-rent'), 'Next: Sun, Jan 10');
      expect(_textOf(tester, 'recurring-status-salary'), 'Paused');
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('recurring-status-netflix')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        _textOf(tester, 'recurring-status-netflix'),
        'Paused: Old card is archived. Restore the account to resume.',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('without migration 010 the screen says what to run ($label)', (
      tester,
    ) async {
      _useSize(tester, size);
      final source = _FakeSource(_snapshot(available: false));
      await _pumpScreen(tester, source);

      expect(find.text(needsMigration010), findsOneWidget);
      final add = tester.widget<FilledButton>(
        find.byKey(const ValueKey('recurring-add')),
      );
      expect(add.onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new rule is saved from the form ($label)', (tester) async {
      _useSize(tester, size);
      final source = _FakeSource(_snapshot());
      await _pumpScreen(tester, source);

      await tester.tap(find.byKey(const ValueKey('recurring-add')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.enterText(
        find.byKey(const ValueKey('recurring-amount')),
        '1200',
      );
      await tester.enterText(
        find.byKey(const ValueKey('recurring-note')),
        'Internet',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final rule = source.created.single;
      expect(rule.type, 'expense');
      expect(rule.amount, 1200);
      expect(rule.note, 'Internet');
      final first = source.snapshot.activeAccountBalances.first.account.id;
      expect(rule.fromAccountId, first);
      expect(rule.category, isNotNull);
      expect(rule.frequency, RecurringFrequency.monthly);
      expect(rule.dayOfMonth, 5);
      expect(rule.startsOn, DateTime(2027, 1, 5));
      expect(rule.activeFrom, DateTime(2027, 1, 5));
      expect(rule.mode, RecurringMode.remind);
      expect(find.byType(RecurringRuleForm), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a rule is paused from its menu ($label)', (tester) async {
      _useSize(tester, size);
      final source = _FakeSource(
        _snapshot(rules: [_rule(day: 10, starts: DateTime(2027, 1, 1))]),
      );
      await _pumpScreen(tester, source);

      await tester.tap(find.byKey(const ValueKey('recurring-menu-rent')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();

      final rule = source.updated.single;
      expect(rule.id, 'rent');
      expect(rule.paused, isTrue);
      expect(rule.toPayload()['paused'], isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Repeat this is offered for an expense ($label)', (
      tester,
    ) async {
      _useSize(tester, size);
      var asked = 0;
      final transaction = TransactionRecord(
        id: 'rent-dec',
        type: 'expense',
        amount: 15000,
        fromAccountId: 'bkash',
        category: 'Bhara',
        note: 'Rent',
        occurredAt: DateTime(2026, 12, 5, 9),
        createdAt: DateTime(2026, 12, 5, 9),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: EditTransactionSheet(
            transaction: transaction,
            accounts: [
              AccountBalance(account: _bkash, balance: 20000),
              AccountBalance(account: _cash, balance: 500),
            ],
            people: const [],
            onRepeat: (context) async {
              asked++;
              return 'Repeats monthly on the 5th.';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('transaction-repeat')));
      await tester.pumpAndSettle();

      expect(asked, 1);
      expect(
        find.byKey(const ValueKey('transaction-repeat-notice')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Repeat this is not offered for a loan', (tester) async {
    final loan = TransactionRecord(
      id: 'loan',
      type: 'lend',
      amount: 500,
      fromAccountId: 'cash',
      personId: 'rahim',
      occurredAt: DateTime(2026, 12, 5, 9),
      createdAt: DateTime(2026, 12, 5, 9),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: EditTransactionSheet(
          transaction: loan,
          accounts: [AccountBalance(account: _cash, balance: 500)],
          people: [Person(id: 'rahim', name: 'Rahim', createdAt: _created)],
          onRepeat: (context) async => 'Repeats',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('transaction-repeat')), findsNothing);
  });

  test('Repeat this starts after the entry, never before today', () {
    final transaction = TransactionRecord(
      id: 'rent-dec',
      type: 'expense',
      amount: 15000,
      fromAccountId: 'bkash',
      category: 'Bhara',
      note: 'Rent',
      occurredAt: DateTime(2026, 12, 5, 9),
      createdAt: DateTime(2026, 12, 5, 9),
    );

    final old = recurringTemplateFrom(transaction, today: DateTime(2027, 1, 7));
    final recent = recurringTemplateFrom(
      transaction,
      today: DateTime(2026, 12, 5),
    );

    expect(old.startsOn, DateTime(2027, 1, 7));
    expect(recurringFirstDate(old), DateTime(2027, 2, 5));
    expect(recent.startsOn, DateTime(2026, 12, 6));
    expect(recurringFirstDate(recent), DateTime(2027, 1, 5));
    expect(old.dayOfMonth, 5);
    expect(old.fromAccountId, 'bkash');
    expect(old.toAccountId, isNull);
    expect(old.category, 'Bhara');
    expect(old.note, 'Rent');
  });
}
