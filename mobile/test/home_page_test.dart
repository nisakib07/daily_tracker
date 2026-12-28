import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/formatters.dart';
import 'package:money_master/data/app_update_checker.dart';
import 'package:money_master/data/cached_money_data_source.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:money_master/shared/widgets/app_state_widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Home is the first page: notices only when they apply, the MT box, one
// balance card with the accounts in a swipeable row, today's and this
// month's figures in one strip, then the latest entries. Activity, Ledger,
// Budget and Invest are pages of their own in the bottom bar.
void main() {
  testWidgets('Home runs notices, MT, balance, strip, then recent', (
    tester,
  ) async {
    await _pump(
      tester,
      const Size(390, 1800),
      updateChecker: () async => const AppUpdateInfo(
        buildNumber: 999,
        downloadUrl: 'https://example.com/app-release.apk',
      ),
    );

    final order = [
      find.text('Update available'),
      find.byKey(const ValueKey('mimi-time-toggle')),
      find.byKey(const ValueKey('home-balance-card')),
      find.byKey(const ValueKey('home-period-strip')),
      find.byKey(const ValueKey('home-recent-activity')),
    ];
    for (var index = 1; index < order.length; index++) {
      expect(
        tester.getTopLeft(order[index]).dy,
        greaterThan(tester.getTopLeft(order[index - 1]).dy),
        reason: '$index',
      );
    }

    // Income and spending show once for each period, each named.
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('home-today-period'))).data,
      'Today',
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('home-month-period'))).data,
      DateFormat('MMM yyyy').format(DateTime.now()),
    );
    expect(find.text('Income'), findsNWidgets(2));
    expect(find.text('Spent'), findsNWidgets(2));
    // The month's details wait until they're asked for.
    expect(find.text('Monthly snapshot'), findsNothing);

    // The latest eight entries, newest first.
    expect(_swipeIds(), [for (var i = 11; i >= 4; i--) 'entry-$i']);

    await tester.tap(find.byKey(const ValueKey('home-month-details-toggle')));
    await tester.pumpAndSettle();
    final details = find.byKey(const ValueKey('home-month-details'));
    final strip = find.byKey(const ValueKey('home-period-strip'));
    expect(find.text('Monthly snapshot'), findsOneWidget);
    expect(
      tester.getTopLeft(details).dy,
      greaterThan(tester.getBottomLeft(strip).dy),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('home-recent-activity'))).dy,
      greaterThan(tester.getBottomLeft(details).dy),
    );
    expect(tester.takeException(), isNull);
  });

  for (final (label, size) in _sizes) {
    testWidgets('See all opens the Activity page ($label)', (tester) async {
      await _pump(tester, size);

      final seeAll = find.byKey(const ValueKey('home-see-all'));
      await _reveal(tester, seeAll);
      await tester.tap(seeAll);
      await tester.pumpAndSettle();

      expect(_page('activity'), findsOneWidget);
      expect(_page('home'), findsNothing);
      final bar = find.byType(NavigationBar);
      if (bar.evaluate().isNotEmpty) {
        expect(
          tester.widget<NavigationBar>(bar).selectedIndex,
          DashboardTab.activity.index,
        );
      }
      final modes = find.byKey(const ValueKey('activity-mode-switcher'));
      await _scrollTo(tester, modes);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('each page keeps its own scroll position', (tester) async {
    await _pump(
      tester,
      const Size(390, 844),
      snapshot: _snapshot(entries: 60, sameDay: true),
    );

    final home = _position(tester);
    final homeOffset = home.maxScrollExtent.clamp(0.0, 150.0).toDouble();
    home.jumpTo(homeOffset);
    await tester.pumpAndSettle();

    await _openPage(tester, DashboardTab.activity);
    expect(_position(tester).pixels, 0);
    _position(tester).jumpTo(600);
    await tester.pumpAndSettle();

    await _openPage(tester, DashboardTab.ledger);
    await _openPage(tester, DashboardTab.activity);
    expect(_position(tester).pixels, 600);

    await _openPage(tester, DashboardTab.home);
    expect(_position(tester).pixels, homeOffset);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the account row stays put when Home scrolls away and back', (
    tester,
  ) async {
    // Every scroller in a page used to share the page's saved offset, so
    // after scrolling Home down and back up the account row came back
    // swiped to its end.
    await _pump(tester, const Size(320, 568));
    final details = find.byKey(const ValueKey('home-month-details-toggle'));
    await _reveal(tester, details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();

    expect(_strip(tester).pixels, 0);
    await _scrollHomeAwayAndBack(tester);
    expect(_strip(tester).pixels, 0);

    // Swiped by hand, it comes back where it was left.
    await tester.drag(find.byKey(_stripKey), const Offset(-80, 0));
    await tester.pumpAndSettle();
    final swiped = _strip(tester).pixels;
    expect(swiped, greaterThan(0));
    await _scrollHomeAwayAndBack(tester);
    expect(_strip(tester).pixels, swiped);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pages keep their place when the screen turns wide', (
    tester,
  ) async {
    await _pump(
      tester,
      const Size(390, 844),
      snapshot: _snapshot(entries: 60, sameDay: true),
    );
    await _openPage(tester, DashboardTab.activity);
    _position(tester).jumpTo(600);
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(1000, 844);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(_page('activity'), findsOneWidget);
    expect(_position(tester).pixels, 600);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(_page('activity'), findsOneWidget);
    expect(_position(tester).pixels, 600);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sync icon shows synced, offline and waiting changes', (
    tester,
  ) async {
    final remote = _FakeRemote(_snapshot());
    final cache = CachedMoneyDataSource(
      remote,
      cacheKey: 'user-1',
      staleAfter: const Duration(days: 1),
      cacheStore: MemoryDashboardCacheStore(),
    );
    await _pump(tester, const Size(390, 844), dataSource: cache);

    final icon = find.byKey(const ValueKey('sync-status-button'));
    expect(find.byTooltip('All changes synced'), findsOneWidget);
    // Sync no longer pushes Home down with notices.
    expect(find.byType(AppInlineNotice), findsNothing);

    // Tapping it says what it means, with a way to sync now.
    await tester.tap(icon);
    await tester.pumpAndSettle();
    expect(find.text('All synced'), findsOneWidget);
    expect(find.textContaining('Last synced today at'), findsOneWidget);

    // A refresh that can't reach the server keeps the saved data.
    remote.offline = true;
    await tester.tap(find.byKey(const ValueKey('sync-status-action')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Offline: showing saved data'), findsOneWidget);
    await tester.tap(icon);
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tapAt(const Offset(195, 40));
    await tester.pumpAndSettle();

    // A change made offline waits, and the icon counts it.
    final actions = find.byTooltip('Transaction actions').first;
    await _reveal(tester, actions);
    await tester.tap(actions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete Transaction'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('1 change waiting to sync'), findsOneWidget);
    expect(find.descendant(of: icon, matching: find.text('1')), findsOneWidget);
    expect(find.textContaining('waiting to sync'), findsNothing);

    await tester.tap(icon);
    await tester.pumpAndSettle();
    expect(find.text('Waiting to sync'), findsOneWidget);

    // Back online, Sync now sends it.
    remote.offline = false;
    await tester.tap(find.byKey(const ValueKey('sync-status-action')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('All changes synced'), findsOneWidget);
    expect(remote.executed, greaterThan(0));
    expect(tester.takeException(), isNull);
    await cache.close();
  });

  for (final (label, size) in _sizes) {
    for (final (themeName, theme) in [
      ('light', AppTheme.light()),
      ('dark', AppTheme.dark()),
    ]) {
      testWidgets('every page fits at $label in the $themeName theme', (
        tester,
      ) async {
        await _pump(tester, size, theme: theme);
        expect(tester.takeException(), isNull);

        final details = find.byKey(const ValueKey('home-month-details-toggle'));
        await _reveal(tester, details);
        await tester.tap(details);
        await tester.pumpAndSettle();
        await _flingToEnd(tester);
        expect(tester.takeException(), isNull, reason: 'home');

        for (final tab in [
          DashboardTab.activity,
          DashboardTab.ledger,
          DashboardTab.budget,
          DashboardTab.investments,
          DashboardTab.home,
        ]) {
          await _openPage(tester, tab);
          expect(tester.takeException(), isNull, reason: tab.name);
          await _flingToEnd(tester);
          expect(tester.takeException(), isNull, reason: tab.name);
        }
      });
    }
  }

  for (final scale in const [1.0, 1.3, 2.0]) {
    testWidgets('Home grows with text scale $scale, figures whole', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(320, 568),
        textScale: scale,
        snapshot: _bigSnapshot(),
      );
      expect(tester.takeException(), isNull);

      final figures = {
        'home-total-balance': _bigCash + _bigBkash,
        'account-balance-cash': _bigCash,
        'account-balance-bkash': _bigBkash,
        'home-today-income': _bigIncome,
        'home-today-spent': _bigSpent,
        'home-month-income': _bigIncome,
        'home-month-spent': _bigSpent,
      };
      for (final MapEntry(key: key, value: value) in figures.entries) {
        final figure = find.byKey(ValueKey(key));
        await _scrollTo(tester, figure);
        // The whole amount, shrunk if it must be, never cut off.
        expect(
          find.descendant(of: figure, matching: find.text(formatMoney(value))),
          findsOneWidget,
          reason: key,
        );
        for (final paragraph in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: figure, matching: find.byType(RichText)),
        )) {
          expect(paragraph.didExceedMaxLines, isFalse, reason: key);
        }
      }

      // Opening the month's details still fits.
      final details = find.byKey(const ValueKey('home-month-details-toggle'));
      await _reveal(tester, details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      await _flingToEnd(tester);
      expect(tester.takeException(), isNull);
    });
  }
}

const _sizes = [('320x568', Size(320, 568)), ('1440x900', Size(1440, 900))];

Future<void> _pump(
  WidgetTester tester,
  Size size, {
  ThemeData? theme,
  double textScale = 1,
  DashboardSnapshot? snapshot,
  MoneyDataSource? dataSource,
  Future<AppUpdateInfo?> Function()? updateChecker,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final shown = snapshot ?? _snapshot();
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: DashboardScreen(
        user: _user,
        snapshotLoader: dataSource == null ? () async => shown : null,
        dataSource: dataSource,
        updateChecker: updateChecker ?? () async => null,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The page on screen; the others are kept, but offstage.
Finder _page(String name) {
  return find.byKey(ValueKey('dashboard-page-$name'));
}

const _stripKey = PageStorageKey<String>('home-account-strip');

/// The account row's sideways scroll.
ScrollPosition _strip(WidgetTester tester) {
  final strip = find.byKey(_stripKey);
  final row = find.descendant(of: strip, matching: find.byType(Scrollable));
  return tester.state<ScrollableState>(row.first).position;
}

/// Scrolls Home to the end, far enough that the balance card is let go,
/// then drags back up the way a finger does, frame by frame.
Future<void> _scrollHomeAwayAndBack(WidgetTester tester) async {
  final home = _position(tester);
  home.jumpTo(home.maxScrollExtent);
  await tester.pumpAndSettle();
  expect(find.byKey(_stripKey), findsNothing);

  final gesture = await tester.startGesture(
    tester.getCenter(_dashboardScrollable()),
  );
  while (_position(tester).pixels > 60) {
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
  _position(tester).jumpTo(0);
  await tester.pumpAndSettle();
}

Future<void> _openPage(WidgetTester tester, DashboardTab tab) async {
  await tester.tap(find.byKey(ValueKey('dashboard-tab-${tab.name}')));
  await tester.pumpAndSettle();
  expect(_page(tab.name), findsOneWidget);
}

Finder _dashboardScrollable() {
  return find
      .descendant(
        of: find.byKey(const ValueKey('dashboard-scroll-view')),
        matching: find.byType(Scrollable),
      )
      .first;
}

ScrollPosition _position(WidgetTester tester) {
  return tester.state<ScrollableState>(_dashboardScrollable()).position;
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: _dashboardScrollable(),
  );
  await tester.pumpAndSettle();
}

/// On screen and tappable: along the account row if it's there, then up
/// from under the + button on a small phone.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await _scrollTo(tester, finder);
  await tester.dragUntilVisible(
    finder.hitTestable(),
    _dashboardScrollable(),
    const Offset(0, -80),
  );
  await tester.pumpAndSettle();
}

Future<void> _flingToEnd(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    final position = _position(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
}

List<String> _swipeIds() {
  return [
    for (final element in find.byType(Dismissible).evaluate())
      if (element.widget.key case ValueKey<String>(
        :final value,
      ) when value.startsWith('transaction-swipe-'))
        value.substring('transaction-swipe-'.length),
  ];
}

class _FakeRemote implements MoneyDataSource, IdempotentMoneyMutationExecutor {
  _FakeRemote(this.snapshot);

  final DashboardSnapshot snapshot;
  bool offline = false;
  int executed = 0;

  @override
  Future<DashboardSnapshot> fetchDashboard() async {
    if (offline) throw TimeoutException('offline');
    return snapshot;
  }

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    if (offline) throw TimeoutException('offline');
    executed++;
  }

  // Everything else goes through executeMutation via the cache.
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
final _bkash = Account(
  id: 'bkash',
  name: 'bKash',
  type: 'wallet',
  createdAt: _created,
);

/// [entries] entries, one an hour back from now (or a minute apart, all
/// today, with [sameDay]); `entry-0` is the oldest.
DashboardSnapshot _snapshot({int entries = 12, bool sameDay = false}) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day, 12);
  return DashboardSnapshot(
    accounts: [_cash, _bkash],
    people: const [],
    investments: const [],
    budgets: const [],
    transactions: [
      for (var index = 0; index < entries; index++)
        _entry(
          'entry-$index',
          sameDay
              ? today.add(Duration(minutes: index))
              : now.subtract(Duration(hours: entries - index)),
          income: index.isEven,
        ),
    ],
  );
}

TransactionRecord _entry(
  String id,
  DateTime at, {
  required bool income,
  double amount = 120,
  String account = 'cash',
}) {
  return TransactionRecord(
    id: id,
    type: income ? 'income' : 'expense',
    amount: amount,
    toAccountId: income ? account : null,
    fromAccountId: income ? null : account,
    category: income ? 'Salary' : 'Food',
    occurredAt: at,
    createdAt: at,
  );
}

// Long figures with paisa, to fill the cards on a small phone.
const _bigIncome = 98765432.10;
const _bigSpent = 12345678.91;
const _bigBkash = 4567890.12;
const _bigCash = _bigIncome - _bigSpent;

DashboardSnapshot _bigSnapshot() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day, 9);
  return DashboardSnapshot(
    accounts: [_cash, _bkash],
    people: const [],
    investments: const [],
    budgets: const [],
    transactions: [
      _entry('salary', today, income: true, amount: _bigIncome),
      _entry(
        'shopping',
        today.add(const Duration(minutes: 5)),
        income: false,
        amount: _bigSpent,
      ),
      // Moved in from before this month, so it's in neither period.
      _entry(
        'savings',
        DateTime(now.year, now.month - 1, 2),
        income: true,
        amount: _bigBkash,
        account: 'bkash',
      ),
    ],
  );
}

const _user = User(
  id: 'user-1',
  appMetadata: {},
  userMetadata: {},
  aud: 'authenticated',
  email: 'someone@example.com',
  createdAt: '2026-07-10T00:00:00.000Z',
);
