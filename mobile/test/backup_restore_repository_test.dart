import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_master/data/backup_restore.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _id(int number) =>
    '00000000-0000-4000-8000-${number.toString().padLeft(12, '0')}';

final _cash = _id(1);
final _theirs = _id(2);
final _rahim = _id(10);

/// A backup with an account, a person, three transactions (one using an
/// account that belongs to someone else) and a budget.
String _backupFile() => jsonEncode({
  'version': 1,
  'exportedAt': '2026-12-24T09:00:00.000Z',
  'data': {
    'accounts': [
      {
        'id': _cash,
        'name': 'Cash',
        'type': 'cash',
        'created_at': '2026-01-01T00:00:00.000Z',
        'user_id': 'me',
      },
    ],
    'people': [
      {
        'id': _rahim,
        'name': 'Rahim',
        'created_at': '2026-02-01T00:00:00.000Z',
        'user_id': 'me',
      },
    ],
    'transactions': [
      {
        'id': _id(30),
        'type': 'income',
        'amount': 5000,
        'to_account_id': _cash,
        'category': 'Balance Adjustment',
        'note': 'Starting balance',
        'occurred_at': '2026-01-01T00:00:00.000Z',
        'created_at': '2026-01-01T00:00:00.000Z',
        'user_id': 'me',
      },
      {
        'id': _id(31),
        'type': 'lend',
        'amount': 300,
        'from_account_id': _cash,
        'person_id': _rahim,
        'occurred_at': '2026-03-01T00:00:00.000Z',
        'user_id': 'me',
      },
      {
        'id': _id(32),
        'type': 'expense',
        'amount': 20,
        'from_account_id': _theirs,
        'occurred_at': '2026-03-02T00:00:00.000Z',
        'user_id': 'me',
      },
    ],
    'budgets': [
      {
        'id': _id(40),
        'month': '2026-03-01',
        'category': 'Food',
        'amount': 4000,
        'created_at': '2026-03-01T00:00:00.000Z',
        'updated_at': '2026-03-01T00:00:00.000Z',
        'user_id': 'me',
      },
    ],
  },
});

const _missingFunction = {
  'code': 'PGRST202',
  'message': 'Could not find the function public.restore_backup',
};

void main() {
  late _FakeServer server;
  late MoneyRepository repository;

  void useServer(_FakeServer fake) {
    server = fake;
    repository = MoneyRepository(fake.client, currentUserId: () => 'me');
  }

  tearDown(() => server.client.dispose());

  /// What planning against the fake server's tables gives: _theirs is in
  /// another user's account, so planning (which sees only this user's
  /// rows) thinks it's missing from the app, and the backup doesn't have
  /// it either.
  RestorePlan plan({bool includeForeignAccount = false}) {
    final backup = parseBackup(_backupFile());
    const empty = DashboardSnapshot(
      accounts: [],
      people: [],
      investments: [],
      transactions: [],
      budgets: [],
    );
    final planned = planRestore(backup, empty, userId: 'me');
    if (!includeForeignAccount) return planned;
    // As if the plan had been made against a server that showed it.
    return RestorePlan(
      backup: backup,
      toAdd: {
        ...planned.toAdd,
        BackupTable.transactions: backup[BackupTable.transactions],
      },
      alreadySaved: planned.alreadySaved,
    );
  }

  test('with migration 009, each part is one restore_backup call', () async {
    useServer(_FakeServer());

    final added = await runRestore(plan(), repository, rowsPerRequest: 3);

    expect(server.rpcCalls, hasLength(2));
    final first = server.rpcCalls.first['p_backup'] as Map<String, dynamic>;
    expect((first['accounts'] as List).single['id'], _cash);
    expect((first['people'] as List).single['id'], _rahim);
    expect(first['transactions'], hasLength(1));
    // Whoever restores owns the rows: the file's user_id isn't sent.
    expect((first['accounts'] as List).single.containsKey('user_id'), isFalse);
    expect(server.writes, isEmpty);
    // The transaction using another user's account was left out when
    // planning: it's in neither the backup nor this account.
    expect(added.total, 5);
  });

  test('without migration 009, rows are added directly, skipping what '
      'is saved', () async {
    useServer(_FakeServer(rpcError: _missingFunction));
    // Saved already: the person, and an account of another user.
    server.tables['people']!.add({
      'id': _rahim,
      'name': 'Rahim',
      'user_id': 'me',
    });
    server.tables['accounts']!.add({
      'id': _theirs,
      'name': 'Theirs',
      'type': 'cash',
      'user_id': 'someone-else',
    });

    final added = await runRestore(
      plan(includeForeignAccount: true),
      repository,
    );

    // Asked once; afterwards straight to the tables.
    expect(server.rpcCalls, hasLength(1));
    expect(server.writes, [
      'POST accounts',
      'POST people',
      'POST transactions',
      'POST budgets',
    ]);
    expect(
      server.preferHeaders,
      everyElement(contains('resolution=ignore-duplicates')),
    );
    expect(added[BackupTable.accounts], 1);
    expect(added[BackupTable.people], 0);
    expect(added[BackupTable.transactions], 2);
    expect(added[BackupTable.budgets], 1);
    expect(added.transactionsLeftOut, 1);

    final transactions = server.tables['transactions']!;
    expect(transactions.map((row) => row['id']), [_id(30), _id(31)]);
    expect(transactions.every((row) => row['user_id'] == 'me'), isTrue);
    expect(transactions.first['category'], 'Balance Adjustment');
    expect(transactions.first['occurred_at'], '2026-01-01T00:00:00.000Z');
    // The person saved before is untouched, and kept once.
    expect(server.tables['people'], hasLength(1));

    // Again: nothing new, nothing changed.
    final again = await runRestore(
      plan(includeForeignAccount: true),
      repository,
    );
    expect(again.total, 0);
    expect(server.tables['transactions'], hasLength(2));
  });

  test('a budget set meanwhile for the same month is kept', () async {
    useServer(_FakeServer(rpcError: _missingFunction));
    server.tables['budgets']!.add({
      'id': _id(99),
      'month': '2026-03-01',
      'category': 'Food',
      'amount': 7000,
      'user_id': 'me',
    });

    final added = await runRestore(plan(), repository);

    expect(added[BackupTable.budgets], 0);
    expect(server.tables['budgets']!.single['amount'], 7000);
    expect(added[BackupTable.transactions], 2);
  });

  test('a failed part stops the restore with what got through', () async {
    useServer(_FakeServer()..dropRpcCall = 2);

    final error = await runRestore(
      plan(),
      repository,
      rowsPerRequest: 3,
    ).then<Object?>((_) => null, onError: (Object error) => error);

    expect(error, isA<RestoreStoppedException>());
    expect((error as RestoreStoppedException).added.total, 3);
  });

  group('investment values without migration 009', () {
    final dps = _id(50);
    final gold = _id(51);

    RestorePlan valuePlan() {
      final backup = parseBackup(
        jsonEncode({
          'version': 1,
          'data': {
            'accounts': [],
            'transactions': [],
            'investments': [
              {
                'id': dps,
                'name': 'DPS',
                'status': 'active',
                'created_at': '2026-01-10T00:00:00.000Z',
                'current_value': 62000,
                'value_as_of': '2026-12-20',
              },
              {
                'id': gold,
                'name': 'Gold',
                'status': 'closed',
                'created_at': '2026-03-01T00:00:00.000Z',
              },
            ],
          },
        }),
      );
      const empty = DashboardSnapshot(
        accounts: [],
        people: [],
        investments: [],
        transactions: [],
        budgets: [],
      );
      return planRestore(backup, empty, userId: 'me');
    }

    test('a value comes back with its investment', () async {
      useServer(_FakeServer(rpcError: _missingFunction));

      final added = await runRestore(valuePlan(), repository);

      expect(added[BackupTable.investments], 2);
      expect(server.writes, ['POST investments']);
      final rows = server.tables['investments']!;
      expect(rows.map((row) => row['id']), [dps, gold]);
      expect(rows.first['current_value'], 62000);
      expect(rows.first['value_as_of'], '2026-12-20');
      // Every row names both columns, so the request has one shape.
      expect(rows.last.containsKey('current_value'), isTrue);
      expect(rows.last['current_value'], isNull);
    });

    test('without migration 011 the investments still come back', () async {
      useServer(
        _FakeServer(rpcError: _missingFunction)..investmentValueColumns = false,
      );

      final added = await runRestore(valuePlan(), repository);

      expect(added[BackupTable.investments], 2);
      // Refused for the value columns, then sent again without them.
      expect(server.writes, ['POST investments', 'POST investments']);
      final rows = server.tables['investments']!;
      expect(rows, hasLength(2));
      expect(rows.any((row) => row.containsKey('current_value')), isFalse);
      expect(rows.any((row) => row.containsKey('value_as_of')), isFalse);
    });
  });
}

http.Response _json(http.Request request, Object? body, [int status = 200]) {
  const headers = {'content-type': 'application/json; charset=utf-8'};
  return http.Response(
    jsonEncode(body),
    status,
    headers: headers,
    request: request,
  );
}

/// Answers like Supabase would, from tables in memory. Rows belong to a
/// user_id; reads only see "me"'s rows, as row-level security would.
class _FakeServer {
  _FakeServer({this.rpcError});

  /// What restore_backup answers with; null means it's installed.
  final Map<String, String>? rpcError;

  final tables = {
    for (final name in [
      'accounts',
      'people',
      'investments',
      'transactions',
      'budgets',
    ])
      name: <Map<String, dynamic>>[],
  };
  final rpcCalls = <Map<String, dynamic>>[];
  final writes = <String>[];
  final preferHeaders = <String>[];

  /// Which restore_backup call, counting from 1, fails as if the connection
  /// dropped.
  int? dropRpcCall;

  /// Whether investments have current_value and value_as_of (migration
  /// 011). Without them PostgREST refuses a row that names them.
  bool investmentValueColumns = true;

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'anon-key',
    httpClient: MockClient(_answer),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.pathSegments;
    if (path.contains('rpc')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      rpcCalls.add(body);
      if (rpcCalls.length == dropRpcCall) {
        throw http.ClientException('Connection closed', request.url);
      }
      final error = rpcError;
      if (error != null) return _json(request, error, 404);
      final backup = body['p_backup'] as Map<String, dynamic>;
      final counts = <String, int>{};
      for (final table in BackupTable.values) {
        final rows = (backup[table.plural] as List)
            .cast<Map<String, dynamic>>();
        counts[table.plural] = _insertMissing(table.plural, [
          for (final row in rows) {...row, 'user_id': 'me'},
        ]).length;
      }
      return _json(request, {...counts, 'transactions_left_out': 0});
    }

    final table = path.last;
    if (request.method == 'GET') {
      final filter = request.url.queryParameters['id'] ?? '';
      final wanted = filter.startsWith('in.(')
          ? filter
                .substring(4, filter.length - 1)
                .split(',')
                .map((id) => id.replaceAll('"', ''))
                .toSet()
          : null;
      return _json(request, [
        for (final row in tables[table]!)
          if (row['user_id'] == 'me' &&
              (wanted == null || wanted.contains(row['id'])))
            {'id': row['id']},
      ]);
    }

    writes.add('${request.method} $table');
    preferHeaders.add(request.headers['Prefer'] ?? '');
    final rows = (jsonDecode(request.body) as List)
        .cast<Map<String, dynamic>>();
    if (table == 'investments' &&
        !investmentValueColumns &&
        rows.any((row) => row.containsKey('current_value'))) {
      return _json(request, {
        'code': 'PGRST204',
        'message':
            "Could not find the 'current_value' column of 'investments' in "
            'the schema cache',
      }, 400);
    }
    if (table == 'budgets') {
      for (final row in rows) {
        final taken = tables['budgets']!.any(
          (saved) =>
              saved['id'] != row['id'] &&
              saved['user_id'] == row['user_id'] &&
              saved['month'] == row['month'] &&
              saved['category'] == row['category'],
        );
        if (taken) {
          return _json(request, {
            'code': '23505',
            'message': 'duplicate key value violates unique constraint',
          }, 409);
        }
      }
    }
    final inserted = _insertMissing(table, rows);
    return _json(request, [
      for (final row in inserted) {'id': row['id']},
    ], 201);
  }

  /// "on conflict (id) do nothing": the rows whose id was free.
  List<Map<String, dynamic>> _insertMissing(
    String table,
    List<Map<String, dynamic>> rows,
  ) {
    final saved = tables[table]!;
    final ids = {for (final row in saved) row['id']};
    final inserted = <Map<String, dynamic>>[];
    for (final row in rows) {
      if (!ids.add(row['id'])) continue;
      saved.add(row);
      inserted.add(row);
    }
    return inserted;
  }
}
