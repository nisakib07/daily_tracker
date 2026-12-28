import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/pending_mutations.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/features/investments/investment_entry_sheets.dart';
import 'package:money_master/features/sync/unsynced_changes_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _sizes = [Size(320, 568), Size(1440, 900)];

void main() {
  group('update_investment in the data', () {
    test('the payload lists only what changes', () {
      expect(investmentUpdatePayload(investmentId: 'gold', status: 'active'), {
        'investment_id': 'gold',
        'status': 'active',
      });
      expect(
        investmentUpdatePayload(
          investmentId: 'gold',
          name: '  Gold coins ',
          description: '',
        ),
        {'investment_id': 'gold', 'name': 'Gold coins', 'description': ''},
      );
    });

    test('reopening before it syncs keeps the name', () {
      final shown = applyPendingMutations(_snapshot(), [
        _mutation({'investment_id': 'gold', 'status': 'active'}),
      ]);
      final gold = shown.investments.single;
      expect(gold.status, 'active');
      expect(gold.name, 'Gold');
      expect(gold.description, 'Coins');
    });

    test('a rename before it syncs keeps the status', () {
      final shown = applyPendingMutations(_snapshot(), [
        _mutation({
          'investment_id': 'gold',
          'name': 'Gold coins',
          'description': '',
        }),
      ]);
      final gold = shown.investments.single;
      expect(gold.name, 'Gold coins');
      expect(gold.description, isNull);
      expect(gold.status, 'closed');
    });

    test('unsynced investment changes are described in words', () {
      final snapshot = _snapshot();
      final reopen = describeQueuedMutation(
        _mutation({'investment_id': 'gold', 'status': 'active'}),
        snapshot,
      );
      expect(reopen.title, 'Reopen investment');
      expect(reopen.detail, 'Gold');

      final close = describeQueuedMutation(
        _mutation({'investment_id': 'gold', 'status': 'closed'}),
        snapshot,
      );
      expect(close.title, 'Close investment');

      final rename = describeQueuedMutation(
        _mutation({'investment_id': 'gold', 'name': 'Gold coins'}),
        snapshot,
      );
      expect(rename.title, 'Edit investment');
      expect(rename.detail, 'Gold coins');
    });

    test('only the latest return of a closed investment closed it', () {
      final snapshot = _snapshot();
      expect(snapshot.investmentClosedBy(_closingReturn)?.id, 'gold');
      expect(snapshot.investmentClosedBy(_earlierReturn), isNull);
      expect(snapshot.investmentClosedBy(_buy), isNull);

      final reopened = applyPendingMutations(snapshot, [
        _mutation({'investment_id': 'gold', 'status': 'active'}),
      ]);
      expect(reopened.investmentClosedBy(_closingReturn), isNull);
    });
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('Edit Investment renames it ($label)', (tester) async {
      final source = _Recorder();
      final host = _Host();
      await _pumpPage(
        tester,
        size,
        _opener(host, (context) {
          return showInvestmentEditSheet(
            context: context,
            investment: _gold,
            dataSource: source,
          );
        }),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.textContaining('This investment is closed'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('investment-edit-name')),
        'Gold coins',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();

      expect(source.calls, [
        'update gold name=Gold coins description=Coins status=null',
      ]);
      expect(host.result, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Close after return asks first ($label)', (tester) async {
      final source = _Recorder();
      await _pumpPage(
        tester,
        size,
        InvestmentReturnSheet(
          investments: [_activeGold],
          accounts: _balances,
          dataSource: source,
        ),
      );

      await tester.enterText(
        find.byKey(const ValueKey('investment-amount')),
        '1200',
      );
      final close = find.text('Close after return');
      // The form is a lazy list, so on a small phone the switch isn't built
      // until it's scrolled to.
      await tester.scrollUntilVisible(
        close,
        100,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(close);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Record Return'));
      await tester.pumpAndSettle();
      expect(find.text('Close Gold?'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(source.calls, isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Record Return'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Record and close'));
      await tester.pumpAndSettle();
      expect(source.calls, ['return gold 1200.0 close=true']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a closed investment can be reopened ($label)', (tester) async {
      final source = _Recorder(_snapshot());
      await _pumpDashboard(tester, size, source);
      await _openTab(tester, 'dashboard-tab-investments');

      final reopen = find.byKey(const ValueKey('investment-reopen-gold'));
      // On a small phone the + button can cover it until the list moves.
      await tester.dragUntilVisible(
        reopen.hitTestable(),
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      await tester.tap(reopen);
      await tester.pumpAndSettle();

      expect(source.calls, [
        'update gold name=null description=null status=active',
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('deleting the closing return reopens it ($label)', (
      tester,
    ) async {
      final source = _Recorder(_snapshot());
      await _pumpDashboard(tester, size, source);

      final swipe = find.byKey(
        ValueKey('transaction-swipe-${_closingReturn.id}'),
      );
      await tester.dragUntilVisible(
        swipe.hitTestable(),
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      await tester.fling(swipe, const Offset(-500, 0), 1000);
      await tester.pumpAndSettle();

      expect(find.text('Delete Return?'), findsOneWidget);
      expect(find.textContaining('reopens Gold'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete and reopen'));
      await tester.pumpAndSettle();

      expect(source.calls, [
        'delete ${_closingReturn.id}',
        'update gold name=null description=null status=active',
      ]);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pumpPage(WidgetTester tester, Size size, Widget page) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: page));
  await tester.pumpAndSettle();
}

Future<void> _pumpDashboard(
  WidgetTester tester,
  Size size,
  MoneyDataSource source,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: DashboardScreen(user: _user, dataSource: source),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTab(WidgetTester tester, String key) async {
  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    final label = switch (key) {
      'dashboard-tab-home' => 'Home',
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
  await tester.scrollUntilVisible(tab, 300, scrollable: _dashboardScrollable());
  await tester.pumpAndSettle();
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Finder _dashboardScrollable() {
  return find
      .descendant(
        of: find.byKey(const ValueKey('dashboard-scroll-view')),
        matching: find.byType(Scrollable),
      )
      .first;
}

/// What a form opened by [_opener] closed with.
class _Host {
  Object? result;
}

Widget _opener(_Host host, Future<Object?> Function(BuildContext) open) {
  return Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: () async {
            host.result = await open(context);
          },
          child: const Text('Open'),
        ),
      ),
    ),
  );
}

class _Recorder implements MoneyDataSource {
  _Recorder([this.snapshot]);

  final DashboardSnapshot? snapshot;
  final calls = <String>[];

  @override
  Future<DashboardSnapshot> fetchDashboard() async => snapshot!;

  @override
  Future<void> updateInvestment({
    required String investmentId,
    String? name,
    String? description,
    String? status,
  }) async {
    calls.add(
      'update $investmentId name=$name description=$description '
      'status=$status',
    );
  }

  @override
  Future<void> recordInvestmentReturn({
    required String investmentId,
    required double amount,
    required String toAccountId,
    required DateTime occurredAt,
    required bool closeInvestment,
    String? note,
  }) async {
    calls.add('return $investmentId $amount close=$closeInvestment');
  }

  @override
  Future<void> deleteTransaction(String transactionId) async {
    calls.add('delete $transactionId');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'someone@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);

final _now = DateTime.now();

final _cash = Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now);

final _balances = [AccountBalance(account: _cash, balance: 5000)];

final _gold = Investment(
  id: 'gold',
  name: 'Gold',
  description: 'Coins',
  status: 'closed',
  createdAt: _now,
);

final _activeGold = Investment(
  id: 'gold',
  name: 'Gold',
  description: 'Coins',
  status: 'active',
  createdAt: _now,
);

final _buy = TransactionRecord(
  id: 'buy',
  type: 'invest',
  amount: 1000,
  fromAccountId: _cash.id,
  investmentId: 'gold',
  category: 'Investment',
  occurredAt: _now.subtract(const Duration(minutes: 30)),
  createdAt: _now.subtract(const Duration(minutes: 30)),
);

final _earlierReturn = TransactionRecord(
  id: 'return-1',
  type: 'invest_return',
  amount: 200,
  toAccountId: _cash.id,
  investmentId: 'gold',
  category: 'Investment Return',
  occurredAt: _now.subtract(const Duration(minutes: 20)),
  createdAt: _now.subtract(const Duration(minutes: 20)),
);

final _closingReturn = TransactionRecord(
  id: 'return-2',
  type: 'invest_return',
  amount: 1000,
  toAccountId: _cash.id,
  investmentId: 'gold',
  category: 'Investment Return',
  occurredAt: _now.subtract(const Duration(minutes: 10)),
  createdAt: _now.subtract(const Duration(minutes: 10)),
);

DashboardSnapshot _snapshot() {
  return DashboardSnapshot(
    accounts: [_cash],
    people: const [],
    investments: [_gold],
    transactions: [
      TransactionRecord(
        id: 'pay',
        type: 'income',
        amount: 5000,
        toAccountId: _cash.id,
        category: 'Salary',
        occurredAt: _now.subtract(const Duration(hours: 1)),
        createdAt: _now.subtract(const Duration(hours: 1)),
      ),
      _buy,
      _earlierReturn,
      _closingReturn,
    ],
    budgets: const [],
  );
}

var _mutationCount = 0;

QueuedMoneyMutation _mutation(Map<String, dynamic> payload) {
  _mutationCount++;
  final number = _mutationCount.toString().padLeft(12, '0');
  return QueuedMoneyMutation(
    id: '00000000-0000-4000-8000-$number',
    kind: 'update_investment',
    payload: payload,
    createdAt: DateTime(2026, 7, 10),
  );
}
