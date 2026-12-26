import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_master/data/category_store.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _july = '2026-07-01';
const _june = '2026-06-01';

/// What apply_money_mutation from before migration 005 answers.
const _unsupportedKind = {
  'code': '22023',
  'message': 'Unsupported mutation kind: x',
};

/// What the server answers without apply_money_mutation (no migration 003).
const _missingFunction = {
  'code': 'PGRST202',
  'message': 'Could not find the function',
};

void main() {
  late _FakeSupabase server;
  late MoneyRepository repository;

  void useServer(_FakeSupabase fake) {
    server = fake;
    repository = MoneyRepository(fake.client, currentUserId: () => 'me');
  }

  tearDown(() => server.client.dispose());

  group('budget saves', () {
    test('without migration 005, only the listed budgets change', () async {
      useServer(_FakeSupabase(rpcError: _unsupportedKind));
      server.budgets.addAll([
        _budget(_july, 'Food', 4000),
        _budget(_july, 'Bills', 1500),
        // Set on the website after this phone last downloaded.
        _budget(_july, 'Gifts', 700),
        _budget(_june, 'Food', 3000),
      ]);
      final save = _mutation('set_budgets', {
        'month': DateTime(2026, 7).toIso8601String(),
        'changes': {'Food': 4500, 'Bills': null, 'Rent': 9000},
      });

      await repository.executeMutation(save);
      // Running it again, as a retry would, gives the same result.
      await repository.executeMutation(save);

      final july = _budgetsOf(server, _july);
      expect(july, {'Food': 4500, 'Gifts': 700, 'Rent': 9000});
      expect(_budgetsOf(server, _june), {'Food': 3000});
      // The server said it doesn't know set_budgets; it isn't asked again.
      expect(server.rpcCalls, hasLength(1));
    });

    test('with migration 005 a save is one call to the server', () async {
      useServer(_FakeSupabase());
      final save = _mutation('set_budgets', {
        'month': DateTime(2026, 7).toIso8601String(),
        'changes': {'Food': 4500, 'Bills': null},
      });

      await repository.executeMutation(save);

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'set_budgets');
      expect(call['p_mutation_id'], save.id);
      expect(call['p_payload']['changes'], {'Food': 4500, 'Bills': null});
      expect(server.writes, isEmpty);
    });
  });

  group('category renames', () {
    test('with migration 005 a rename is one call to the server', () async {
      useServer(_FakeSupabase());

      await _rename(repository);

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'rename_category');
      final payload = call['p_payload'] as Map;
      expect(payload['kind'], 'expense');
      expect([payload['from'], payload['to']], ['Food', 'Meals']);
      expect(server.writes, isEmpty);
    });

    test('a retry after a dropped connection counts a budget once', () async {
      // Without apply_money_mutation, the rename is several requests.
      useServer(_FakeSupabase(rpcError: _missingFunction));
      server.budgets.addAll([
        _budget(_july, 'Food', 4000),
        _budget(_july, 'Meals', 1000),
        _budget(_june, 'Food', 3000),
      ]);
      server.transactions.addAll([
        _transaction('lunch', 'expense'),
        _transaction('refund', 'income'),
      ]);

      // The connection drops on the third write: after July's Meals budget
      // took in Food's amount, before July's Food budget was deleted.
      server.dropWrite = 3;
      await expectLater(_rename(repository), throwsA(isA<Exception>()));
      expect(_budgetsOf(server, _july), {'Food': 4000, 'Meals': 5000});

      await _rename(repository);

      // Not 9000: the retry doesn't add Food's amount a second time.
      expect(_budgetsOf(server, _july), {'Meals': 5000});
      expect(_budgetsOf(server, _june), {'Meals': 3000});
      final categories = server.transactions.map((row) => row['category']);
      expect(categories, ['Meals', 'Food']);
    });
  });

  group('accounts', () {
    test('with migration 006 adding an account is one call', () async {
      useServer(_FakeSupabase());

      await repository.createAccount(
        name: 'City Bank',
        type: 'bank',
        openingBalance: 2500,
      );

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'create_account');
      final payload = call['p_payload'] as Map;
      expect(payload['name'], 'City Bank');
      expect(payload['type'], 'bank');
      expect(payload['opening_balance'], 2500);
      expect(server.writes, isEmpty);
    });

    test('without 006 an account is written directly, once', () async {
      useServer(_FakeSupabase(rpcError: _unsupportedKind));
      final create = _mutation('create_account', {
        'name': ' Nagad ',
        'type': 'wallet',
        'opening_balance': 500,
        'occurred_at': '2026-07-10T04:00:00.000Z',
      });

      await repository.executeMutation(create);
      // A retry finds both rows there and adds nothing.
      await repository.executeMutation(create);

      final account = server.accounts.single;
      expect(account['id'], create.id);
      expect(account['name'], 'Nagad');
      expect(account['type'], 'wallet');
      expect(account['user_id'], 'me');
      final opening = server.transactions.single;
      expect(opening['id'], create.id);
      expect(opening['type'], 'income');
      expect(opening['amount'], 500);
      expect(opening['to_account_id'], create.id);
      expect(opening['category'], 'Balance Adjustment');
      expect(opening['occurred_at'], '2026-07-10T04:00:00.000Z');
      expect(server.rpcCalls, hasLength(1));
    });

    test('without migration 006 no starting balance adds no entry', () async {
      useServer(_FakeSupabase(rpcError: _unsupportedKind));

      await repository.executeMutation(
        _mutation('create_account', {'name': 'Rocket', 'type': 'wallet'}),
      );

      expect(server.accounts, hasLength(1));
      expect(server.transactions, isEmpty);
    });

    test('without 006 bank accounts and archiving ask for it', () async {
      useServer(_FakeSupabase(rpcError: _unsupportedKind));
      final mutations = [
        _mutation('create_account', {'name': 'City Bank', 'type': 'bank'}),
        _mutation('archive_account', {'account_id': 'a1', 'archived': true}),
      ];

      for (final mutation in mutations) {
        Object? error;
        try {
          await repository.executeMutation(mutation);
        } catch (caught) {
          error = caught;
        }
        expect(error, isA<DatabaseUpdateNeededException>());
        final failure = error!;
        // It waits in Unsynced changes instead of being retried forever.
        expect(isPermanentMutationError(failure), isTrue);
        expect(
          describeMutationFailure(failure, attempts: 1),
          contains('scripts/006_manage_accounts.sql'),
        );
      }
      expect(server.writes, isEmpty);
    });

    test('with migration 006 archiving is one call', () async {
      useServer(_FakeSupabase());

      await repository.setAccountArchived(accountId: 'a1', archived: true);

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'archive_account');
      expect(call['p_payload'], {'account_id': 'a1', 'archived': true});
    });
  });

  group('investment updates', () {
    test('with migration 007, reopening is one call', () async {
      useServer(_FakeSupabase());

      await repository.updateInvestment(investmentId: 'gold', status: 'active');

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'update_investment');
      expect(call['p_payload'], {'investment_id': 'gold', 'status': 'active'});
      expect(server.writes, isEmpty);
    });

    test('without migration 007, only the listed values change', () async {
      useServer(_FakeSupabase(rpcError: _unsupportedKind));
      server.investments.add({
        'id': 'gold',
        'user_id': 'me',
        'name': 'Gold',
        'description': 'Coins',
        'status': 'closed',
      });

      await repository.updateInvestment(investmentId: 'gold', status: 'active');
      await repository.updateInvestment(
        investmentId: 'gold',
        name: ' Gold coins ',
        description: '',
      );

      expect(server.investments.single, {
        'id': 'gold',
        'user_id': 'me',
        'name': 'Gold coins',
        'description': null,
        'status': 'active',
      });
      // The server said it doesn't know update_investment; it isn't asked
      // again.
      expect(server.rpcCalls, hasLength(1));
    });

    test('without migration 007, a missing investment is reported', () async {
      useServer(_FakeSupabase(rpcError: _unsupportedKind));

      await expectLater(
        repository.updateInvestment(investmentId: 'gone', status: 'active'),
        throwsA(
          isA<PostgrestException>().having((e) => e.code, 'code', 'P0002'),
        ),
      );
    });
  });

  group('investment values', () {
    test('with migration 011, a value is one call', () async {
      useServer(_FakeSupabase());

      await repository.setInvestmentValue(
        investmentId: 'dps',
        value: 62000,
        asOf: DateTime(2026, 12, 20),
      );

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'set_investment_value');
      expect(call['p_payload'], {
        'investment_id': 'dps',
        'current_value': 62000,
        'value_as_of': '2026-12-20',
      });
      expect(server.writes, isEmpty);
    });

    for (final (missing, error) in [
      ('011', _unsupportedKind),
      ('003', _missingFunction),
    ]) {
      test('without migration $missing, saving a value asks for 011', () async {
        useServer(_FakeSupabase(rpcError: error));

        Object? failure;
        try {
          await repository.setInvestmentValue(
            investmentId: 'dps',
            value: 62000,
            asOf: DateTime(2026, 12, 20),
          );
        } catch (caught) {
          failure = caught;
        }

        expect(failure, isA<DatabaseUpdateNeededException>());
        expect(
          (failure! as DatabaseUpdateNeededException).message,
          needsMigration011,
        );
        // Queued offline, it waits in Unsynced changes instead of being
        // retried forever.
        expect(isPermanentMutationError(failure), isTrue);
        expect(server.writes, isEmpty);
      });
    }
  });
}

Future<void> _rename(MoneyRepository repository) {
  return repository.renameCategory(
    kind: CategoryKind.expense,
    from: 'Food',
    to: 'Meals',
  );
}

QueuedMoneyMutation _mutation(String kind, Map<String, dynamic> payload) {
  return QueuedMoneyMutation(
    id: '00000000-0000-4000-8000-000000000001',
    kind: kind,
    payload: payload,
    createdAt: DateTime(2026, 7, 10),
  );
}

Map<String, dynamic> _budget(String month, String category, num amount) {
  return {
    'id': '$month-$category',
    'user_id': 'me',
    'month': month,
    'category': category,
    'amount': amount,
  };
}

Map<String, dynamic> _transaction(String id, String type) {
  return {'id': id, 'user_id': 'me', 'type': type, 'category': 'Food'};
}

/// The budgets of [month] on the server, by category.
Map<String, num> _budgetsOf(_FakeSupabase server, String month) {
  final found = <String, num>{};
  for (final row in server.budgets) {
    if (row['month'] != month) continue;
    found[row['category'] as String] = row['amount'] as num;
  }
  return found;
}

/// A JSON answer to [request] (postgrest reads the request back from it).
http.Response _json(http.Request request, Object? body, [int status = 200]) {
  const headers = {'content-type': 'application/json; charset=utf-8'};
  return http.Response(
    jsonEncode(body),
    status,
    headers: headers,
    request: request,
  );
}

/// Answers the repository's requests the way Supabase would, from tables
/// kept in memory. Only eq filters are understood.
class _FakeSupabase {
  _FakeSupabase({this.rpcError});

  /// The error apply_money_mutation answers with; null means it applies
  /// the change.
  final Map<String, String>? rpcError;

  final budgets = <Map<String, dynamic>>[];
  final transactions = <Map<String, dynamic>>[];
  final accounts = <Map<String, dynamic>>[];
  final investments = <Map<String, dynamic>>[];
  final rpcCalls = <Map<String, dynamic>>[];

  /// The writes made to the tables, as "PATCH budgets".
  final writes = <String>[];

  /// Which write, counting from 1, fails as if the connection dropped
  /// before it reached the server.
  int? dropWrite;
  int _writeCount = 0;

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'anon-key',
    httpClient: MockClient(_answer),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.pathSegments;
    if (path.contains('rpc')) {
      rpcCalls.add(jsonDecode(request.body) as Map<String, dynamic>);
      final error = rpcError;
      if (error != null) return _json(request, error, 400);
      return _json(request, {'applied': true, 'duplicate': false});
    }

    final rows = switch (path.last) {
      'budgets' => budgets,
      'accounts' => accounts,
      'investments' => investments,
      _ => transactions,
    };
    final filters = <String, String>{};
    request.url.queryParameters.forEach((key, value) {
      if (value.startsWith('eq.')) filters[key] = value.substring(3);
    });
    bool matches(Map<String, dynamic> row) {
      for (final filter in filters.entries) {
        if ('${row[filter.key]}' != filter.value) return false;
      }
      return true;
    }

    if (request.method == 'GET') {
      return _json(request, rows.where(matches).toList());
    }

    _writeCount++;
    if (_writeCount == dropWrite) {
      throw http.ClientException('Connection closed', request.url);
    }
    writes.add('${request.method} ${path.last}');
    switch (request.method) {
      case 'POST':
        final body = jsonDecode(request.body);
        final ids = rows.map((row) => row['id']).toSet();
        for (final row in body is List ? body : [body]) {
          // A primary key that's already taken, as Postgres refuses it.
          if (ids.contains((row as Map<String, dynamic>)['id'])) {
            const duplicate = {
              'code': '23505',
              'message': 'duplicate key value violates unique constraint',
            };
            return _json(request, duplicate, 409);
          }
        }
        for (final row in body is List ? body : [body]) {
          rows.add({'id': 'new-$_writeCount', ...row as Map<String, dynamic>});
        }
        return _json(request, <Object>[], 201);
      case 'PATCH':
        final changes = jsonDecode(request.body) as Map<String, dynamic>;
        final changed = rows.where(matches).toList();
        for (final row in changed) {
          row.addAll(changes);
        }
        return _json(request, changed);
      default:
        final removed = rows.where(matches).toList();
        rows.removeWhere(matches);
        return _json(request, removed);
    }
  }
}
