import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/date_times.dart';
import 'package:money_master/data/backup_restore.dart';
import 'package:money_master/data/data_export.dart';
import 'package:money_master/data/investment_summary.dart';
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
  group('the figures', () {
    test('history is newest first, with totals and names', () {
      final summary = InvestmentSummary.of(_dps(), _transactions());

      expect(summary.history.map((entry) => entry.id), ['ret', 'add', 'open']);
      expect(summary.totalInvested, 60000);
      expect(summary.totalReturned, 2000);
      expect(summary.stillInvested, 58000);
      expect(summary.entryTitle(_open), 'Invested');
      expect(summary.entryTitle(_add), 'Added funds');
      expect(summary.entryTitle(_ret), 'Return');
      expect(summary.firstFunded, _open.occurredAt);
      expect(summary.lastReturn, _ret.occurredAt);
      // Without a value there is no estimate, so never a false loss.
      expect(summary.estimate, isNull);
    });

    test('the estimate is against what went in by the value day', () {
      final value = _dps(value: 62000, asOf: DateTime(2026, 12, 20));
      final estimate = InvestmentSummary.of(value, _transactions()).estimate!;

      expect(estimate.netPutIn, 58000);
      expect(estimate.profitLoss, 4000);
      expect(estimate.gain, isTrue);
      expect(formatEstimate(estimate), '+৳4,000 (+6.9%)');
      expect(estimate.laterEntries, 0);

      final loss = InvestmentSummary.of(
        _dps(value: 50000, asOf: DateTime(2026, 12, 20)),
        _transactions(),
      ).estimate!;
      expect(loss.gain, isFalse);
      expect(formatEstimate(loss), '-৳8,000 (-13.8%)');
    });

    test('entries after the value day are left out and counted', () {
      final topUp = _entry(
        'later',
        'invest',
        5000,
        DateTime(2026, 12, 22, 9),
        investmentId: 'dps',
        from: 'cash',
      );
      // The same day as the value counts, whatever the time.
      final sameDay = _entry(
        'same-day',
        'invest',
        1000,
        DateTime(2026, 12, 20, 23, 30),
        investmentId: 'dps',
        from: 'cash',
      );
      final estimate = InvestmentSummary.of(
        _dps(value: 62000, asOf: DateTime(2026, 12, 20)),
        [..._transactions(), topUp, sameDay],
      ).estimate!;

      expect(estimate.netPutIn, 59000);
      expect(estimate.laterEntries, 1);
      expect(formatEstimate(estimate), '+৳3,000 (+5.1%)');
    });

    test('no percentage once more came back than went in', () {
      final estimate = InvestmentEstimate.of(
        value: 200,
        asOf: DateTime(2026, 12, 20),
        history: [
          _entry('in', 'invest', 1000, DateTime(2026, 1, 1)),
          _entry('back', 'invest_return', 1500, DateTime(2026, 6, 1)),
        ],
      );
      expect(estimate.netPutIn, -500);
      expect(estimate.percent, isNull);
      expect(formatEstimate(estimate), '+৳700');
    });

    test('a closed investment keeps its real result, not an estimate', () {
      final summary = InvestmentSummary.of(
        _gold(value: 900, asOf: DateTime(2026, 10, 1)),
        _transactions(),
      );
      expect(summary.estimate, isNull);
      expect(summary.profitLoss, 200);
      expect(summary.roi, closeTo(20, 0.001));
    });
  });

  group('current value in the data', () {
    test('the payload has the value and its day, or clears both', () {
      expect(
        investmentValuePayload(
          investmentId: 'dps',
          value: 62000,
          asOf: DateTime(2026, 12, 20, 23, 59),
        ),
        {
          'investment_id': 'dps',
          'current_value': 62000.0,
          'value_as_of': '2026-12-20',
        },
      );
      expect(investmentValuePayload(investmentId: 'dps'), {
        'investment_id': 'dps',
        'current_value': null,
        'value_as_of': null,
      });
    });

    test('the model reads both columns or neither', () {
      final read = Investment.fromJson({
        'id': 'dps',
        'name': 'DPS',
        'status': 'active',
        'created_at': '2026-01-10T00:00:00.000Z',
        'current_value': '62000.50',
        'value_as_of': '2026-12-20',
      });
      expect(read.currentValue, 62000.5);
      expect(read.valueAsOf, DateTime(2026, 12, 20));
      expect(Investment.fromJson(read.toJson()).valueAsOf, read.valueAsOf);

      final half = Investment.fromJson({
        'id': 'dps',
        'name': 'DPS',
        'status': 'active',
        'created_at': '2026-01-10T00:00:00.000Z',
        'current_value': 62000,
      });
      expect(half.hasValue, isFalse);
      expect(half.currentValue, isNull);
    });

    test('a value saved offline shows before it syncs, and clears', () {
      final shown = applyPendingMutations(_snapshot(), [
        _valueMutation(62000, '2026-12-20'),
        // A rename queued after it keeps the value.
        QueuedMoneyMutation(
          id: '00000000-0000-4000-8000-000000000099',
          kind: 'update_investment',
          payload: const {'investment_id': 'dps', 'name': 'DPS 2'},
          createdAt: DateTime(2026, 12, 26),
        ),
      ]);
      final dps = shown.investments.firstWhere((item) => item.id == 'dps');
      expect(dps.name, 'DPS 2');
      expect(dps.currentValue, 62000);
      expect(dps.valueAsOf, DateTime(2026, 12, 20));

      final cleared = applyPendingMutations(shown, [
        _valueMutation(null, null),
      ]);
      final after = cleared.investments.firstWhere((item) => item.id == 'dps');
      expect(after.hasValue, isFalse);
      expect(after.name, 'DPS 2');
    });

    test('unsynced value changes are described in words', () {
      final update = describeQueuedMutation(
        _valueMutation(62000, '2026-12-20'),
        _snapshot(),
      );
      expect(update.title, 'Update value ৳62,000');
      expect(update.detail, 'DPS · as of Dec 20');

      final remove = describeQueuedMutation(
        _valueMutation(null, null),
        _snapshot(),
      );
      expect(remove.title, 'Remove value');
      expect(remove.detail, 'DPS');
    });

    test('a full backup keeps the value, and restoring reads it', () {
      final dps = Investment(
        id: _uuid(7),
        name: 'DPS',
        status: 'active',
        createdAt: DateTime.utc(2026, 1, 10),
        currentValue: 62000.5,
        valueAsOf: DateTime(2026, 12, 20),
      );
      final gold = Investment(
        id: _uuid(8),
        name: 'Gold',
        status: 'closed',
        createdAt: DateTime.utc(2026, 3, 1),
      );
      final text = backupJson(
        DashboardSnapshot(
          accounts: const [],
          people: const [],
          investments: [dps, gold],
          transactions: const [],
          budgets: const [],
        ),
        userId: 'me',
        exportedAt: DateTime(2026, 12, 26),
      );

      final data = (jsonDecode(text) as Map<String, dynamic>)['data'] as Map;
      final rows = (data['investments'] as List).cast<Map<String, dynamic>>();
      expect(rows.first['current_value'], 62000.5);
      expect(rows.first['value_as_of'], '2026-12-20');
      expect(rows.last.containsKey('current_value'), isFalse);

      final parsed = parseBackup(text)[BackupTable.investments];
      expect(parsed.first['current_value'], 62000.5);
      expect(parsed.first['value_as_of'], '2026-12-20');
      expect(parsed.last.containsKey('current_value'), isFalse);
    });

    test('a backup with an unreadable value is refused', () {
      final text = jsonEncode({
        'version': 1,
        'data': {
          'accounts': [],
          'transactions': [],
          'investments': [
            {
              'id': _uuid(7),
              'name': 'DPS',
              'status': 'active',
              'created_at': '2026-01-10T00:00:00.000Z',
              'current_value': -5,
              'value_as_of': '2026-12-20',
            },
          ],
        },
      });
      expect(
        () => parseBackup(text),
        throwsA(
          isA<BackupFormatException>().having(
            (error) => error.message,
            'message',
            contains('has a value that is not readable'),
          ),
        ),
      );
    });
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('a card opens its page with the full history ($label)', (
      tester,
    ) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openInvestment(tester, 'dps', 'DPS');

      expect(
        find.byKey(const ValueKey('investment-detail-status')),
        findsOneWidget,
      );
      expect(find.text('ACTIVE'), findsOneWidget);
      expect(find.text('Monthly savings'), findsOneWidget);
      expect(find.text('Still invested'), findsOneWidget);
      expect(find.text('৳58,000'), findsOneWidget);
      expect(find.textContaining('Not set.'), findsOneWidget);
      expect(find.textContaining('Estimated'), findsNothing);
      expect(find.textContaining('ROI'), findsNothing);

      await _showOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-dates')),
      );
      expect(find.text('First funded'), findsOneWidget);
      expect(find.text('Jan 10, 2026'), findsOneWidget);
      expect(find.text('Last return'), findsOneWidget);
      expect(find.text('Aug 1, 2026'), findsOneWidget);

      await _showOnPage(
        tester,
        find.byKey(const ValueKey('investment-entry-open')),
      );
      expect(find.text('3 entries'), findsOneWidget);
      expect(find.text('Jan 10, 2026 · from Cash'), findsOneWidget);
      expect(find.text('Jun 10, 2026 · from bKash'), findsOneWidget);
      expect(find.text('Aug 1, 2026 · to bKash'), findsOneWidget);
      expect(find.text('Profit share'), findsOneWidget);
      expect(find.text('Invested'), findsOneWidget);
      expect(find.text('Added funds'), findsOneWidget);
      expect(find.text('Return'), findsOneWidget);

      double top(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('investment-entry-$id'))).dy;
      expect(top('ret'), lessThan(top('add')));
      expect(top('add'), lessThan(top('open')));
      expect(tester.takeException(), isNull);

      await _tapOnPage(
        tester,
        find.byKey(const ValueKey('investment-entry-add')),
      );
      expect(find.text('Edit Transaction'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a current value shows as an estimate ($label)', (
      tester,
    ) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openInvestment(tester, 'dps', 'DPS');

      await _tapOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-update-value')),
      );
      expect(find.text('Current Value'), findsWidgets);
      await tester.enterText(
        find.byKey(const ValueKey('investment-value')),
        '62000',
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Estimated profit: +৳4,000 (+6.9%)'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save Value'));
      await tester.pumpAndSettle();

      expect(store.calls, ['value dps 62000.0 2026-12-26']);
      await _showOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-estimate')),
      );
      expect(_textOf(tester, 'investment-detail-value'), '৳62,000');
      expect(_textOf(tester, 'investment-detail-estimate'), '+৳4,000 (+6.9%)');
      expect(find.text('as of Dec 26, 2026'), findsOneWidget);
      expect(find.text('Estimated profit'), findsOneWidget);
      expect(find.textContaining("doesn't change any account"), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        _textOf(tester, 'investment-footnote-dps'),
        'Estimated profit +৳4,000 (+6.9%) as of Dec 26',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('close and reopen from its page ($label)', (tester) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openInvestment(tester, 'dps', 'DPS');

      await _chooseFromMenu(tester, 'Close');
      expect(find.text('Close DPS?'), findsOneWidget);
      await tester.tap(find.text('Close investment'));
      await tester.pumpAndSettle();

      expect(store.calls, ['update dps status=closed']);
      expect(find.text('CLOSED'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('investment-detail-value-card')),
        findsNothing,
      );

      await _tapOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-reopen')),
      );
      expect(store.calls.last, 'update dps status=active');
      await _toPageTop(tester);
      expect(find.text('ACTIVE'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('deleting the closing return from its page reopens it '
        '($label)', (tester) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openInvestment(tester, 'gold', 'Gold');

      await _tapOnPage(
        tester,
        find.byKey(const ValueKey('investment-entry-delete-sold')),
      );
      expect(find.text('Delete Return?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete and reopen'));
      await tester.pumpAndSettle();

      expect(store.calls, ['delete sold', 'update gold status=active']);
      await _toPageTop(tester);
      expect(find.text('ACTIVE'), findsOneWidget);
      await _showOnPage(tester, find.text('1 entry'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('deleting it from its page goes back ($label)', (tester) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openInvestment(tester, 'dps', 'DPS');

      await _chooseFromMenu(tester, 'Delete');
      expect(find.text('Delete Investment?'), findsOneWidget);
      expect(find.textContaining('go up by ৳58,000'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete Investment'));
      await tester.pumpAndSettle();

      expect(store.calls, ['delete investment dps']);
      expect(
        find.byKey(const ValueKey('investment-detail-list')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('investment-card-dps')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('its page opens the usual forms ($label)', (tester) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openInvestment(tester, 'dps', 'DPS');

      await _tapOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-add-funds')),
      );
      expect(find.text('Add Funds'), findsWidgets);
      await _closeForm(tester);

      await _tapOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-record-return')),
      );
      expect(find.text('Record Return'), findsWidgets);
      await _closeForm(tester);

      await _chooseFromMenu(tester, 'Edit details');
      expect(find.text('Edit Investment'), findsWidgets);
      await _closeForm(tester);

      expect(
        find.byKey(const ValueKey('investment-detail-list')),
        findsOneWidget,
      );
      expect(store.calls, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a closed one keeps its real profit and ROI ($label)', (
      tester,
    ) async {
      final store = _Store(_snapshot());
      await _pumpDashboard(tester, size, store);
      await _openTab(tester, 'dashboard-tab-investments');
      final footnote = find.byKey(const ValueKey('investment-footnote-gold'));
      await tester.dragUntilVisible(
        footnote,
        _dashboardScrollable(),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      // Its old value is ignored: closed, its result is final.
      expect(_textOf(tester, 'investment-footnote-gold'), '+20.0% ROI');

      await _openInvestment(tester, 'gold', 'Gold');
      expect(find.text('CLOSED'), findsOneWidget);
      expect(find.text('Profit / loss'), findsOneWidget);
      expect(find.text('+৳200'), findsOneWidget);
      expect(
        _textOf(tester, 'investment-detail-roi'),
        '+20.0% ROI. Final, since it is closed.',
      );
      expect(
        find.byKey(const ValueKey('investment-detail-value-card')),
        findsNothing,
      );
      await _showOnPage(
        tester,
        find.byKey(const ValueKey('investment-detail-dates')),
      );
      expect(find.text('With the return of Nov 1, 2026'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without migration 011 the value form says so ($label)', (
      tester,
    ) async {
      final store = _Store(_snapshot())
        ..valueError = const DatabaseUpdateNeededException(needsMigration011);
      final host = _Host();
      await _pumpPage(
        tester,
        size,
        _opener(host, (context) {
          return showInvestmentValueSheet(
            context: context,
            summary: InvestmentSummary.of(_dps(), _transactions()),
            dataSource: store,
            clock: () => _today,
          );
        }),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('investment-value')),
        '62000',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save Value'));
      await tester.pumpAndSettle();

      final message = find.textContaining('scripts/011_investment_value.sql');
      await tester.scrollUntilVisible(
        message,
        150,
        scrollable: find
            .descendant(
              of: find.byKey(
                const ValueKey('investment-form-scroll-Save Value'),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(message, findsOneWidget);
      expect(find.text('Current Value'), findsWidgets);
      expect(host.result, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a value can be removed, after asking ($label)', (
      tester,
    ) async {
      final store = _Store(_snapshot());
      final host = _Host();
      final withValue = _dps(value: 62000, asOf: DateTime(2026, 12, 20));
      await _pumpPage(
        tester,
        size,
        _opener(host, (context) {
          return showInvestmentValueSheet(
            context: context,
            summary: InvestmentSummary.of(withValue, _transactions()),
            dataSource: store,
            clock: () => _today,
          );
        }),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // It starts from the saved value.
      expect(find.text('62000'), findsOneWidget);
      final remove = find.byKey(const ValueKey('investment-value-remove'));
      await tester.scrollUntilVisible(
        remove,
        150,
        scrollable: find
            .descendant(
              of: find.byKey(
                const ValueKey('investment-form-scroll-Save Value'),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pumpAndSettle();

      expect(find.text('Remove the value?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Remove value'));
      await tester.pumpAndSettle();

      expect(store.calls, ['value dps null null']);
      expect(host.result, InvestmentValueChange.removed);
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
      home: DashboardScreen(
        user: _user,
        dataSource: source,
        clock: () => _today,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTab(WidgetTester tester, String key) async {
  if (find.byType(NavigationBar).evaluate().isNotEmpty) {
    final label = switch (key) {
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

/// Opens the Invest tab, then [id]'s page by tapping its card.
Future<void> _openInvestment(
  WidgetTester tester,
  String id,
  String name,
) async {
  if (find.byKey(ValueKey('investment-card-$id')).evaluate().isEmpty) {
    await _openTab(tester, 'dashboard-tab-investments');
  }
  final title = find.descendant(
    of: find.byKey(ValueKey('investment-card-$id')),
    matching: find.text(name),
  );
  await tester.dragUntilVisible(
    title.hitTestable(),
    _dashboardScrollable(),
    const Offset(0, -100),
  );
  await tester.pumpAndSettle();
  await tester.tap(title.hitTestable());
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('investment-detail-list')), findsOneWidget);
}

Finder _pageScrollable() {
  return find
      .descendant(
        of: find.byKey(const ValueKey('investment-detail-list')),
        matching: find.byType(Scrollable),
      )
      .first;
}

/// Scrolls the investment's page until [finder] is on screen.
Future<void> _showOnPage(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 150, scrollable: _pageScrollable());
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

/// Scrolls the investment's page back to its top.
Future<void> _toPageTop(WidgetTester tester) async {
  await tester.drag(_pageScrollable(), const Offset(0, 3000));
  await tester.pumpAndSettle();
}

Future<void> _tapOnPage(WidgetTester tester, Finder finder) async {
  await _showOnPage(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _chooseFromMenu(WidgetTester tester, String item) async {
  await tester.tap(find.byKey(const ValueKey('investment-detail-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

/// Closes the form on top without saving.
Future<void> _closeForm(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await tester.pumpAndSettle();
}

String? _textOf(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey(key))).data;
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

/// The server, as far as these screens use it: keeps what's saved, so the
/// dashboard and the investment's page show it after reloading.
class _Store implements MoneyDataSource, InvestmentValueDataSource {
  _Store(this.snapshot);

  DashboardSnapshot snapshot;
  final calls = <String>[];

  /// What saving a value fails with, as without migration 011.
  Object? valueError;

  @override
  Future<DashboardSnapshot> fetchDashboard() async => snapshot;

  void _replace({
    List<Investment>? investments,
    List<TransactionRecord>? transactions,
  }) {
    snapshot = DashboardSnapshot(
      accounts: snapshot.accounts,
      people: snapshot.people,
      investments: investments ?? snapshot.investments,
      transactions: transactions ?? snapshot.transactions,
      budgets: snapshot.budgets,
    );
  }

  void _change(String id, Investment Function(Investment) change) {
    _replace(
      investments: [
        for (final item in snapshot.investments)
          item.id == id ? change(item) : item,
      ],
    );
  }

  @override
  Future<void> setInvestmentValue({
    required String investmentId,
    double? value,
    DateTime? asOf,
  }) async {
    final day = asOf == null ? null : toSupabaseDate(asOf);
    calls.add('value $investmentId $value $day');
    final error = valueError;
    if (error != null) throw error;
    _change(
      investmentId,
      (item) => value == null
          ? item.copyWith(clearValue: true)
          : item.copyWith(currentValue: value, valueAsOf: asOf),
    );
  }

  @override
  Future<void> updateInvestment({
    required String investmentId,
    String? name,
    String? description,
    String? status,
  }) async {
    calls.add('update $investmentId status=$status');
    _change(investmentId, (item) => item.copyWith(status: status));
  }

  @override
  Future<void> deleteInvestment(String investmentId) async {
    calls.add('delete investment $investmentId');
    _replace(
      investments: [
        for (final item in snapshot.investments)
          if (item.id != investmentId) item,
      ],
      transactions: [
        for (final item in snapshot.transactions)
          if (item.investmentId != investmentId) item,
      ],
    );
  }

  @override
  Future<void> deleteTransaction(String transactionId) async {
    calls.add('delete $transactionId');
    _replace(
      transactions: [
        for (final item in snapshot.transactions)
          if (item.id != transactionId) item,
      ],
    );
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

final _today = DateTime(2026, 12, 26, 10);

String _uuid(int number) =>
    '00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: DateTime(2026, 1, 1),
);

final _bkash = Account(
  id: 'bkash',
  name: 'bKash',
  type: 'wallet',
  createdAt: DateTime(2026, 1, 1),
);

Investment _dps({double? value, DateTime? asOf}) => Investment(
  id: 'dps',
  name: 'DPS',
  description: 'Monthly savings',
  status: 'active',
  createdAt: DateTime(2026, 1, 10),
  currentValue: value,
  valueAsOf: asOf,
);

Investment _gold({double? value, DateTime? asOf}) => Investment(
  id: 'gold',
  name: 'Gold',
  status: 'closed',
  createdAt: DateTime(2026, 3, 1),
  currentValue: value,
  valueAsOf: asOf,
);

TransactionRecord _entry(
  String id,
  String type,
  double amount,
  DateTime at, {
  String? investmentId,
  String? from,
  String? to,
  String? note,
}) {
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: from,
    toAccountId: to,
    investmentId: investmentId,
    category: switch (type) {
      'invest' => 'Investment',
      'invest_return' => 'Investment Return',
      _ => 'Salary',
    },
    note: note,
    occurredAt: at,
    createdAt: at,
  );
}

final _pay = _entry(
  'pay',
  'income',
  100000,
  DateTime(2026, 1, 1, 9),
  to: 'cash',
);

final _open = _entry(
  'open',
  'invest',
  50000,
  DateTime(2026, 1, 10, 9),
  investmentId: 'dps',
  from: 'cash',
  note: 'First deposit',
);

final _add = _entry(
  'add',
  'invest',
  10000,
  DateTime(2026, 6, 10, 9),
  investmentId: 'dps',
  from: 'bkash',
);

final _ret = _entry(
  'ret',
  'invest_return',
  2000,
  DateTime(2026, 8, 1, 9),
  investmentId: 'dps',
  to: 'bkash',
  note: 'Profit share',
);

final _buy = _entry(
  'buy',
  'invest',
  1000,
  DateTime(2026, 3, 1, 9),
  investmentId: 'gold',
  from: 'cash',
);

final _sold = _entry(
  'sold',
  'invest_return',
  1200,
  DateTime(2026, 11, 1, 9),
  investmentId: 'gold',
  to: 'cash',
);

/// Newest first, as the server sends them.
List<TransactionRecord> _transactions() => [
  _sold,
  _ret,
  _add,
  _buy,
  _open,
  _pay,
];

DashboardSnapshot _snapshot() {
  return DashboardSnapshot(
    accounts: [_cash, _bkash],
    people: const [],
    // Gold has an old value from before it closed.
    investments: [
      _dps(),
      _gold(value: 900, asOf: DateTime(2026, 10, 1)),
    ],
    transactions: _transactions(),
    budgets: const [],
  );
}

QueuedMoneyMutation _valueMutation(double? value, String? asOf) {
  return QueuedMoneyMutation(
    id: '00000000-0000-4000-8000-00000000001${value == null ? 0 : 1}',
    kind: 'set_investment_value',
    payload: {
      'investment_id': 'dps',
      'current_value': value,
      'value_as_of': asOf,
    },
    createdAt: DateTime(2026, 12, 26),
  );
}
