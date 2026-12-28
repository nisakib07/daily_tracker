import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/error_messages.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/pending_mutations.dart';
import 'package:money_master/features/accounts/account_create_sheet.dart';
import 'package:money_master/features/accounts/account_edit_sheet.dart';
import 'package:money_master/features/accounts/archived_accounts_screen.dart';
import 'package:money_master/features/dashboard/dashboard_screen.dart';
import 'package:money_master/features/sync/unsynced_changes_screen.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _sizes = [Size(320, 568), Size(1440, 900)];

void main() {
  group('accounts in the data', () {
    test('archived_at is read when there and left out when not', () {
      final before006 = Account.fromJson({
        'id': 'a1',
        'name': 'Nagad',
        'type': 'wallet',
        'created_at': '2026-07-01T00:00:00Z',
      });
      expect(before006.archived, isFalse);

      final archived = Account.fromJson({
        ...before006.toJson(),
        'archived_at': '2026-07-10T04:00:00Z',
      });
      expect(archived.archived, isTrue);
      expect(Account.fromJson(archived.toJson()).archived, isTrue);
    });

    test('archived accounts leave the dashboard and new entries', () {
      final snapshot = _snapshot();

      List<String> ids(List<AccountBalance> items) {
        return [for (final item in items) item.account.id];
      }

      // The empty archived wallet is hidden; the archived card that still
      // holds money stays, so the cards add up to the total.
      expect(ids(snapshot.shownAccountBalances), ['cash', 'old-card']);
      expect(ids(snapshot.activeAccountBalances), ['cash']);
      expect(snapshot.totalBalance, 1050);
      // Editing an old entry keeps the archived account it used.
      expect(
        ids(snapshot.accountsForEditing(_spend('lunch', 'old-wallet', 0))),
        ['cash', 'old-wallet'],
      );
    });

    test('a new account and its starting balance show before syncing', () {
      final create = _mutation('create_account', {
        'name': 'City Bank',
        'type': 'bank',
        'opening_balance': 2500,
      });

      final shown = applyPendingMutations(_snapshot(), [create]);

      final account = shown.accountBalances.firstWhere((item) {
        return item.account.id == create.id;
      });
      expect(account.account.name, 'City Bank');
      expect(account.account.type, 'bank');
      expect(account.balance, 2500);
      // Bank accounts sort after cash, wallets and cards.
      expect(shown.accountBalances.last.account.id, create.id);
      final opening = shown.transactions.firstWhere((item) {
        return item.toAccountId == create.id;
      });
      expect(opening.category, 'Balance Adjustment');
      // Income and expense totals leave balance adjustments out.
      expect(opening.countsAsIncome, isFalse);
    });

    test('archiving and restoring show before syncing', () {
      final archive = _mutation('archive_account', {
        'account_id': 'cash',
        'archived': true,
      });
      final archived = applyPendingMutations(_snapshot(), [archive]);
      expect(_find(archived, 'cash').archived, isTrue);

      final restore = _mutation('archive_account', {
        'account_id': 'old-wallet',
        'archived': false,
      });
      final restored = applyPendingMutations(_snapshot(), [restore]);
      expect(_find(restored, 'old-wallet').archived, isFalse);
    });

    test('a change that needs migration 006 says so', () {
      const error = DatabaseUpdateNeededException('Run scripts/006 first.');

      expect(isPermanentMutationError(error), isTrue);
      expect(isRetryableMutationError(error), isFalse);
      expect(describeMutationFailure(error, attempts: 3), error.message);
      expect(friendlyErrorMessage(error), error.message);
    });

    test('unsynced account changes are described in words', () {
      final snapshot = _snapshot();
      final create = describeQueuedMutation(
        _mutation('create_account', {
          'name': 'Rocket',
          'type': 'wallet',
          'opening_balance': 300,
        }),
        snapshot,
      );
      expect(create.title, 'Add account');
      expect(create.detail, contains('Rocket'));
      expect(create.detail, contains('starting balance'));

      final archive = describeQueuedMutation(
        _mutation('archive_account', {'account_id': 'cash', 'archived': true}),
        snapshot,
      );
      expect(archive.title, 'Archive account');
      expect(archive.detail, 'Cash');

      final restore = describeQueuedMutation(
        _mutation('archive_account', {
          'account_id': 'old-wallet',
          'archived': false,
        }),
        snapshot,
      );
      expect(restore.title, 'Restore account');
    });
  });

  for (final size in _sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('Add Account saves a bank account ($label)', (tester) async {
      final source = _Recorder();
      final host = _Host();
      await _pumpPage(
        tester,
        size,
        _opener(host, (context) {
          return showAccountCreateSheet(
            context: context,
            existingNames: const ['Cash'],
            dataSource: source,
          );
        }),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Add Account'), findsWidgets);
      expect(tester.takeException(), isNull);

      final name = find.byKey(const ValueKey('account-name-field'));
      await tester.enterText(name, ' cash ');
      await _tapSave(tester, 'Add Account');
      expect(
        find.text('You already have an account with this name'),
        findsOneWidget,
      );
      expect(source.calls, isEmpty);

      await tester.enterText(name, 'City Bank');
      final bank = find.byKey(const ValueKey('account-type-bank'));
      await tester.ensureVisible(bank);
      await tester.tap(bank);
      await tester.pumpAndSettle();
      expect(find.text('Savings or current account'), findsOneWidget);

      final balance = find.byKey(
        const ValueKey('account-opening-balance-field'),
      );
      await tester.ensureVisible(balance);
      await tester.enterText(balance, '2,500');
      await _tapSave(tester, 'Add Account');

      expect(source.calls, ['create City Bank bank 2500.0']);
      expect(host.result, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an account with money cannot be archived ($label)', (
      tester,
    ) async {
      await _pumpPage(
        tester,
        size,
        AccountEditSheet(
          accountBalance: AccountBalance(account: _cash, balance: 1000),
          dataSource: _Recorder(),
        ),
      );

      final button = find.byKey(const ValueKey('account-archive-button'));
      await tester.ensureVisible(button);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      expect(
        find.textContaining('Bring its balance to \u09F30 first'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the only account in use cannot be archived ($label)', (
      tester,
    ) async {
      await _pumpPage(
        tester,
        size,
        AccountEditSheet(
          accountBalance: AccountBalance(account: _cash, balance: 0),
          isOnlyActiveAccount: true,
          dataSource: _Recorder(),
        ),
      );

      final button = find.byKey(const ValueKey('account-archive-button'));
      await tester.ensureVisible(button);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      expect(find.textContaining('only account you use'), findsOneWidget);
    });

    testWidgets('an empty account is archived after asking ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _openEditSheet(
        tester,
        size,
        AccountBalance(account: _cash, balance: 0),
        source,
      );

      final button = find.byKey(const ValueKey('account-archive-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Archive Cash?'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
      await tester.pumpAndSettle();

      expect(source.calls, ['archive cash']);
      expect(host.result, AccountEditResult.archived);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an archived account is restored from its form ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final host = await _openEditSheet(
        tester,
        size,
        AccountBalance(account: _oldWallet, balance: 0),
        source,
      );

      final button = find.byKey(const ValueKey('account-archive-button'));
      await tester.ensureVisible(button);
      expect(find.text('Restore Account'), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(source.calls, ['restore old-wallet']);
      expect(host.result, AccountEditResult.restored);
    });

    testWidgets('Archived accounts restores one at a time ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      final restored = <String>[];
      await _pumpPage(
        tester,
        size,
        ArchivedAccountsScreen(
          accounts: [AccountBalance(account: _oldWallet, balance: 0)],
          onRestored: (item) => restored.add(item.account.name),
          dataSource: source,
        ),
      );
      expect(find.text('Old wallet'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.byKey(const ValueKey('restore-account-old-wallet')),
      );
      await tester.pumpAndSettle();

      expect(source.calls, ['restore old-wallet']);
      expect(restored, ['Old wallet']);
      expect(find.text('No archived accounts'), findsOneWidget);
    });

    testWidgets('the dashboard hides empty archived accounts ($label)', (
      tester,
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
            snapshotLoader: () async => _snapshot(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('account-card-cash')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-card-old-wallet')),
        findsNothing,
      );
      // Archived but still holding money: shown, and marked.
      expect(
        find.byKey(const ValueKey('account-card-old-card')),
        findsOneWidget,
      );
      expect(find.text('CARD · ARCHIVED'), findsOneWidget);

      final add = find.byKey(const ValueKey('add-account-button'));
      await _revealOnHome(tester, add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.byType(AccountCreateSheet), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountCreateSheet), findsNothing);

      final archivedLink = find.byKey(
        const ValueKey('archived-accounts-button'),
      );
      await tester.scrollUntilVisible(
        archivedLink,
        200,
        scrollable: _dashboardScrollable(),
      );
      expect(find.text('Archived accounts (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

final _created = DateTime(2026, 1, 1);
final _archivedAt = DateTime(2026, 6, 1);

final _cash = Account(
  id: 'cash',
  name: 'Cash',
  type: 'cash',
  createdAt: _created,
);
final _oldWallet = Account(
  id: 'old-wallet',
  name: 'Old wallet',
  type: 'wallet',
  createdAt: _created,
  archivedAt: _archivedAt,
);
final _oldCard = Account(
  id: 'old-card',
  name: 'Old card',
  type: 'card',
  createdAt: _created,
  archivedAt: _archivedAt,
);

TransactionRecord _income(String id, String to, double amount) {
  return TransactionRecord(
    id: id,
    type: 'income',
    amount: amount,
    toAccountId: to,
    category: 'Salary',
    occurredAt: DateTime(2026, 5, 1),
    createdAt: DateTime(2026, 5, 1),
  );
}

TransactionRecord _spend(String id, String from, double amount) {
  return TransactionRecord(
    id: id,
    type: 'expense',
    amount: amount,
    fromAccountId: from,
    category: 'Food',
    occurredAt: DateTime(2026, 5, 2),
    createdAt: DateTime(2026, 5, 2),
  );
}

/// Cash with ৳1000, an archived empty wallet and an archived card with ৳50.
DashboardSnapshot _snapshot() {
  return DashboardSnapshot(
    accounts: [_cash, _oldWallet, _oldCard],
    people: const [],
    investments: const [],
    transactions: [
      _income('pay', 'cash', 1000),
      _income('wallet-in', 'old-wallet', 200),
      _spend('wallet-out', 'old-wallet', 200),
      _income('card-left', 'old-card', 50),
    ],
    budgets: const [],
  );
}

Account _find(DashboardSnapshot snapshot, String id) {
  return snapshot.accounts.firstWhere((account) => account.id == id);
}

var _mutationCount = 0;

QueuedMoneyMutation _mutation(String kind, Map<String, dynamic> payload) {
  _mutationCount++;
  final number = _mutationCount.toString().padLeft(12, '0');
  return QueuedMoneyMutation(
    id: '00000000-0000-4000-8000-$number',
    kind: kind,
    payload: payload,
    createdAt: DateTime(2026, 7, 10),
  );
}

/// Brings an account card's button on screen: along the swipeable row of
/// accounts, then up from under the + button on a small phone.
Future<void> _revealOnHome(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.dragUntilVisible(
    finder.hitTestable(),
    _dashboardScrollable(),
    const Offset(0, -100),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpPage(WidgetTester tester, Size size, Widget page) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: page));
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

Future<void> _tapSave(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(FilledButton, label).last);
  await tester.pumpAndSettle();
}

/// What a form opened by [_opener] closed with.
class _Host {
  Object? result;
}

/// A page with an Open button that opens a form, as the dashboard does,
/// and keeps what the form closes with in [host].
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

Future<_Host> _openEditSheet(
  WidgetTester tester,
  Size size,
  AccountBalance account,
  MoneyDataSource source,
) async {
  final host = _Host();
  await _pumpPage(
    tester,
    size,
    _opener(host, (context) {
      return showAccountEditSheet(
        context: context,
        accountBalance: account,
        dataSource: source,
      );
    }),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return host;
}

class _Recorder implements MoneyDataSource {
  final calls = <String>[];

  @override
  Future<void> createAccount({
    required String name,
    required String type,
    double openingBalance = 0,
  }) async {
    calls.add('create $name $type $openingBalance');
  }

  @override
  Future<void> setAccountArchived({
    required String accountId,
    required bool archived,
  }) async {
    calls.add('${archived ? 'archive' : 'restore'} $accountId');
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
