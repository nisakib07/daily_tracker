import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/pending_mutations.dart';
import 'package:money_master/data/recurring.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:money_master/models/money_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _queue = OfflineMutationQueue(
  store: MemoryDashboardCacheStore(),
  key: 'recurring-test',
);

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

RecurringRule _rent({DateTime? pausedAt}) {
  return RecurringRule(
    id: 'rent',
    type: 'expense',
    amount: 15000,
    fromAccountId: 'bkash',
    category: 'Bhara',
    note: 'Rent',
    frequency: RecurringFrequency.monthly,
    dayOfMonth: 5,
    startsOn: DateTime(2027, 1, 1),
    mode: RecurringMode.remind,
    pausedAt: pausedAt,
    activeFrom: DateTime(2027, 1, 1),
    createdAt: _created,
  );
}

DashboardSnapshot _snapshot({
  List<RecurringRule> rules = const [],
  List<RecurringOccurrence> occurrences = const [],
  List<TransactionRecord> transactions = const [],
}) {
  return DashboardSnapshot(
    accounts: [_bkash, _cash],
    people: const [],
    investments: const [],
    transactions: transactions,
    budgets: const [],
    recurringRules: rules,
    recurringOccurrences: occurrences,
    recurringAvailable: true,
  );
}

QueuedMoneyMutation _queued(RecurringMutation change) {
  return _queue.create(change.kind, change.payload, id: change.id);
}

final _day = DateTime(2027, 1, 5);

/// What apply_money_mutation from before migration 010 answers.
const _unsupportedKind = {
  'code': '22023',
  'message': 'Unsupported mutation kind: skip_recurring',
};

/// What the server answers without apply_money_mutation (no migration 003).
const _missingFunction = {
  'code': 'PGRST202',
  'message': 'Could not find the function',
};

RecurringEntry _entry({double amount = 15000}) {
  final entry = RecurringEntry.of(
    _rent(),
    _day,
    now: DateTime(2027, 1, 5, 10, 30),
  );
  return RecurringEntry(
    ruleId: entry.ruleId,
    date: entry.date,
    type: entry.type,
    amount: amount,
    fromAccountId: entry.fromAccountId,
    category: entry.category,
    note: entry.note,
    occurredAt: entry.occurredAt,
  );
}

void main() {
  group('changes waiting to sync', () {
    test('a new rule shows at once', () {
      final shown = applyPendingMutations(_snapshot(), [
        _queued(recurringCreateMutation(_rent())),
      ]);

      final rule = shown.recurringRules.single;
      expect(rule.id, 'rent');
      expect(rule.pending, isTrue);
      expect(rule.amount, 15000);
      expect(rule.dayOfMonth, 5);
      expect(shown.recurringAvailable, isTrue);
    });

    test('an added date shows its entry and is no longer due', () {
      final entry = _entry(amount: 15500);

      final shown = applyPendingMutations(_snapshot(rules: [_rent()]), [
        _queued(recurringAddMutation(entry)),
      ]);

      final transaction = shown.transactions.single;
      expect(transaction.id, 'pending-${entry.id}');
      expect(transaction.type, 'expense');
      expect(transaction.amount, 15500);
      expect(transaction.fromAccountId, 'bkash');
      expect(transaction.category, 'Bhara');
      final occurrence = shown.recurringOccurrences.single;
      expect(occurrence.occursOn, _day);
      expect(occurrence.skipped, isFalse);
      expect(shown.recurringOverview(DateTime(2027, 1, 6)).reminders, isEmpty);
    });

    test('a date is dealt with once: a later skip is ignored', () {
      final shown = applyPendingMutations(_snapshot(rules: [_rent()]), [
        _queued(recurringAddMutation(_entry())),
        _queued(recurringSkipMutation('rent', _day)),
      ]);

      expect(shown.recurringOccurrences, hasLength(1));
      expect(shown.recurringOccurrences.single.skipped, isFalse);
      expect(shown.transactions, hasLength(1));
    });

    test('an entry the server already has is not shown twice', () {
      final entry = _entry();
      final saved = TransactionRecord(
        id: entry.id,
        type: 'expense',
        amount: 15000,
        fromAccountId: 'bkash',
        category: 'Bhara',
        occurredAt: entry.occurredAt,
        createdAt: entry.occurredAt,
      );
      final server = _snapshot(
        rules: [_rent()],
        transactions: [saved],
        occurrences: [
          RecurringOccurrence(
            ruleId: 'rent',
            occursOn: _day,
            skipped: false,
            transactionId: entry.id,
          ),
        ],
      );

      final shown = applyPendingMutations(server, [
        _queued(recurringAddMutation(entry)),
      ]);

      expect(shown.transactions, hasLength(1));
      expect(shown.recurringOccurrences, hasLength(1));
    });

    test('archiving an account pauses the rules using it', () {
      final shown = applyPendingMutations(_snapshot(rules: [_rent()]), [
        _queue.create('archive_account', {
          'account_id': 'bkash',
          'archived': true,
        }),
      ]);

      expect(shown.recurringRules.single.paused, isTrue);
      final state = shown.recurringOverview(DateTime(2027, 1, 6));
      expect(state.stateOf('rent')!.block, RecurringBlock.archivedAccount);
    });

    test('pausing, resuming and deleting show at once', () {
      final paused = applyPendingMutations(_snapshot(rules: [_rent()]), [
        _queued(recurringUpdateMutation(_rent(pausedAt: DateTime(2027, 1, 2)))),
      ]);
      expect(paused.recurringRules.single.paused, isTrue);

      final resumed = applyPendingMutations(
        _snapshot(rules: [_rent(pausedAt: DateTime(2027, 1, 2))]),
        [_queued(recurringUpdateMutation(_rent()))],
      );
      expect(resumed.recurringRules.single.paused, isFalse);

      final deleted = applyPendingMutations(
        _snapshot(
          rules: [_rent()],
          occurrences: [
            RecurringOccurrence(ruleId: 'rent', occursOn: _day, skipped: true),
          ],
        ),
        [_queued(recurringDeleteMutation('rent'))],
      );
      expect(deleted.recurringRules, isEmpty);
      expect(deleted.recurringOccurrences, isEmpty);
    });

    test('the dashboard copy keeps rules and dates', () {
      final snapshot = _snapshot(
        rules: [_rent()],
        occurrences: [
          RecurringOccurrence(ruleId: 'rent', occursOn: _day, skipped: true),
        ],
      );

      final read = DashboardSnapshot.fromJson(snapshot.toJson());

      expect(read.recurringAvailable, isTrue);
      expect(read.recurringRules.single.id, 'rent');
      expect(read.recurringRules.single.amount, 15000);
      expect(read.recurringOccurrences.single.occursOn, _day);
      expect(read.recurringOccurrences.single.skipped, isTrue);
    });
  });

  group('saving to the server', () {
    test('with migration 010 an entry is saved under its own id', () async {
      final server = _FakeServer();
      final repository = MoneyRepository(
        server.client,
        currentUserId: () => 'me',
      );
      addTearDown(server.client.dispose);
      final entry = _entry();

      await repository.addRecurringEntry(entry);

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'add_recurring');
      expect(call['p_mutation_id'], entry.id);
      final payload = call['p_payload'] as Map;
      expect(payload['rule_id'], 'rent');
      expect(payload['occurs_on'], '2027-01-05');
      expect(payload['amount'], 15000);
    });

    test('a new rule is saved under its own id', () async {
      final server = _FakeServer();
      final repository = MoneyRepository(
        server.client,
        currentUserId: () => 'me',
      );
      addTearDown(server.client.dispose);

      await repository.createRecurringRule(_rent());

      final call = server.rpcCalls.single;
      expect(call['p_kind'], 'create_recurring_rule');
      expect(call['p_mutation_id'], 'rent');
      expect((call['p_payload'] as Map)['frequency'], 'monthly');
    });

    for (final (name, error) in const [
      ('before migration 010', _unsupportedKind),
      ('before migration 003', _missingFunction),
    ]) {
      test('$name it says which update to run', () async {
        final server = _FakeServer(rpcError: error);
        final repository = MoneyRepository(
          server.client,
          currentUserId: () => 'me',
        );
        addTearDown(server.client.dispose);

        await expectLater(
          repository.skipRecurringDate(ruleId: 'rent', date: _day),
          throwsA(
            isA<DatabaseUpdateNeededException>().having(
              (exception) => exception.message,
              'message',
              needsMigration010,
            ),
          ),
        );
        // Nothing was written to a table instead.
        expect(server.tableWrites, isEmpty);
      });
    }
  });
}

/// Answers apply_money_mutation, or with [rpcError] as a server without it.
class _FakeServer {
  _FakeServer({this.rpcError});

  final Map<String, String>? rpcError;
  final rpcCalls = <Map<String, dynamic>>[];
  final tableWrites = <String>[];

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
      return _json(request, {'applied': true, 'duplicate': false}, 200);
    }
    if (request.method != 'GET') tableWrites.add(path.last);
    return _json(request, <Object>[], 200);
  }

  http.Response _json(http.Request request, Object body, int status) {
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
      request: request,
    );
  }
}
