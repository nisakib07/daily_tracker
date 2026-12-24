import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/offline_mutation_queue.dart';
import 'package:money_master/data/secure_cache_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _deletedReference = PostgrestException(
  message: 'insert or update violates foreign key constraint',
  code: '23503',
);
const _serverError = PostgrestException(
  message: 'Service Unavailable',
  code: '503',
);

void main() {
  test('a permanent failure is dead-lettered instead of blocking '
      'mutations queued after it', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');

    final poison = queue.create('delete_transaction', {'id': 'gone'});
    final healthy = queue.create('delete_transaction', {'id': 'ok'});
    await queue.enqueue(poison);
    await queue.enqueue(healthy);

    final executor = _FakeExecutor({poison.id: _deletedReference});

    final applied = await queue.drain(executor);

    expect(applied, 1);
    expect(executor.executed, [poison.id, healthy.id]);
    expect(queue.pendingCount, 0);
    expect(queue.failedCount, 1);
    final failed = queue.failedMutations.single;
    expect(failed.id, poison.id);
    expect(failed.attempts, 1);
    expect(
      failed.failureReason,
      'An account, person or investment it uses was deleted.',
    );
  });

  test('an offline failure stops draining and leaves the mutation at the '
      'head of the queue for the next attempt', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');

    final offline = queue.create('delete_transaction', {'id': 'a'});
    final later = queue.create('delete_transaction', {'id': 'b'});
    await queue.enqueue(offline);
    await queue.enqueue(later);

    for (final error in <Object>[
      TimeoutException('offline'),
      AuthRetryableFetchException(message: 'Failed host lookup'),
    ]) {
      final executor = _FakeExecutor({offline.id: error});
      final applied = await queue.drain(executor);

      expect(applied, 0);
      expect(executor.executed, [offline.id]);
      expect(queue.pendingCount, 2);
      expect(queue.failedCount, 0);
    }
    // Being offline is not counted against the mutation.
    await queue.drain(_FakeExecutor({}));
    expect(queue.pendingCount, 0);
  });

  test('a server error keeps the mutation queued in order until it has '
      'failed maxAttempts times, then moves it aside', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');

    final flaky = queue.create('money_out', {'amount': 250});
    final later = queue.create('money_out', {'amount': 40});
    await queue.enqueue(flaky);
    await queue.enqueue(later);

    final executor = _FakeExecutor({flaky.id: _serverError});
    for (
      var attempt = 1;
      attempt < OfflineMutationQueue.maxAttempts;
      attempt++
    ) {
      expect(await queue.drain(executor), 0);
      expect(queue.pendingCount, 2);
      expect(queue.failedCount, 0);
    }
    // The mutation behind it never ran while it was being retried.
    expect(executor.executed, everyElement(flaky.id));

    expect(await queue.drain(executor), 1);
    expect(executor.executed.last, later.id);
    expect(queue.pendingCount, 0);
    final failed = queue.failedMutations.single;
    expect(failed.id, flaky.id);
    expect(failed.attempts, OfflineMutationQueue.maxAttempts);
    expect(
      failed.failureReason,
      'The server refused it ${OfflineMutationQueue.maxAttempts} times.',
    );
  });

  test('an error without a code is retried rather than dropped at once', () {
    expect(
      isPermanentMutationError(const PostgrestException(message: 'oops')),
      isFalse,
    );
    expect(isPermanentMutationError(_serverError), isFalse);
    expect(isPermanentMutationError(_deletedReference), isTrue);
    expect(
      isPermanentMutationError(
        const PostgrestException(message: 'bad uuid', code: '22P02'),
      ),
      isTrue,
    );
    expect(
      isPermanentMutationError(
        const PostgrestException(
          message: 'No matching transaction was updated.',
          code: 'P0002',
        ),
      ),
      isTrue,
    );
  });

  test('retryFailed puts failed mutations back at the front, in their '
      'original order, with a fresh attempt count', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');

    final first = queue.create('money_out', {'amount': 1});
    final second = queue.create('money_out', {'amount': 2});
    await queue.enqueue(first);
    await queue.enqueue(second);
    await queue.drain(
      _FakeExecutor({
        first.id: _deletedReference,
        second.id: _deletedReference,
      }),
    );
    expect(queue.failedCount, 2);

    final pendingLater = queue.create('money_out', {'amount': 3});
    await queue.enqueue(pendingLater);

    await queue.retryFailed();
    expect(queue.failedCount, 0);
    expect(queue.pendingCount, 3);

    final executor = _FakeExecutor({});
    expect(await queue.drain(executor), 3);
    expect(executor.executed, [first.id, second.id, pendingLater.id]);
  });

  test('retryFailed with an id and discardFailed each touch one '
      'mutation, and both are persisted', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');

    final keep = queue.create('money_out', {'amount': 1});
    final retry = queue.create('money_out', {'amount': 2});
    final discard = queue.create('money_out', {'amount': 3});
    for (final mutation in [keep, retry, discard]) {
      await queue.enqueue(mutation);
    }
    await queue.drain(
      _FakeExecutor({
        keep.id: _deletedReference,
        retry.id: _deletedReference,
        discard.id: _deletedReference,
      }),
    );

    await queue.retryFailed(id: retry.id);
    await queue.discardFailed(discard.id);

    final reloaded = OfflineMutationQueue(store: store, key: 'test-queue');
    await reloaded.load();
    expect(reloaded.failedMutations.map((item) => item.id), [keep.id]);
    expect(reloaded.pendingCount, 1);
    final executor = _FakeExecutor({});
    await reloaded.drain(executor);
    expect(executor.executed, [retry.id]);
    expect(reloaded.failedMutations.single.attempts, 1);
  });

  test(
    'the failed list survives a fresh queue instance over the same store',
    () async {
      final store = MemoryDashboardCacheStore();
      final first = OfflineMutationQueue(store: store, key: 'test-queue');
      final poison = first.create('delete_transaction', {'id': 'gone'});
      await first.enqueue(poison);
      await first.drain(_FakeExecutor({poison.id: _deletedReference}));

      final second = OfflineMutationQueue(store: store, key: 'test-queue');
      await second.load();

      expect(second.pendingCount, 0);
      expect(second.failedCount, 1);
      expect(second.failedMutations.single.id, poison.id);
      expect(
        second.failedMutations.single.failureReason,
        'An account, person or investment it uses was deleted.',
      );
    },
  );

  test('mutations saved before attempts were tracked still load', () async {
    final store = MemoryDashboardCacheStore();
    await store.write(
      'test-queue',
      jsonEncode([
        {
          'id': 'old-1',
          'kind': 'money_in',
          'payload': {'amount': 10},
          'created_at': '2026-09-01T10:00:00.000',
        },
      ]),
    );

    final queue = OfflineMutationQueue(store: store, key: 'test-queue');
    await queue.load();

    expect(queue.pendingCount, 1);
    final executor = _FakeExecutor({'old-1': _serverError});
    await queue.drain(executor);
    expect(queue.pendingCount, 1);
    expect(queue.failedCount, 0);
  });

  test('a cancelled drain (signed out) stops before the next mutation and '
      'keeps the rest queued without counting a failure', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');
    final first = queue.create('delete_transaction', {'id': 'a'});
    final second = queue.create('delete_transaction', {'id': 'b'});
    final third = queue.create('delete_transaction', {'id': 'c'});
    for (final mutation in [first, second, third]) {
      await queue.enqueue(mutation);
    }

    var signedOut = false;
    // Signing out happens while the second one is being sent; the server
    // then refuses it, as it would without a session.
    final executor = _CallbackExecutor((mutation) {
      if (mutation.id != second.id) return;
      signedOut = true;
      throw const PostgrestException(message: 'denied', code: '42501');
    });

    final applied = await queue.drain(executor, isCancelled: () => signedOut);

    expect(applied, 1);
    expect(executor.executed, [first.id, second.id]);
    expect(queue.pendingMutations.map((item) => item.id), [
      second.id,
      third.id,
    ]);
    expect(queue.pendingMutations.first.attempts, 0);
    expect(queue.failedCount, 0);
  });

  test('a queue that could not be read is read again on the next load, '
      'not treated as empty', () async {
    final backing = MemoryDashboardCacheStore();
    final seeded = OfflineMutationQueue(store: backing, key: 'test-queue');
    await seeded.enqueue(seeded.create('money_in', {'amount': 10}));

    final store = _FlakyStore(backing)..failReads = 1;
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');

    await expectLater(queue.load(), throwsA(isA<StateError>()));
    await queue.load();

    expect(queue.pendingCount, 1);
  });

  test('a change that could not be saved on the phone is not kept in memory '
      'to sync later', () async {
    final store = _FlakyStore(MemoryDashboardCacheStore());
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');
    await queue.load();

    store.failWrites = 1;
    await expectLater(
      queue.enqueue(queue.create('money_in', {'amount': 10})),
      throwsA(isA<StateError>()),
    );

    expect(queue.pendingCount, 0);
  });

  test('clear (signing out) deletes the queue, and a sync still running '
      'cannot bring it back', () async {
    final store = MemoryDashboardCacheStore();
    final queue = OfflineMutationQueue(store: store, key: 'test-queue');
    final first = queue.create('money_out', {'amount': 10});
    final failed = queue.create('delete_transaction', {'id': 'gone'});
    await queue.enqueue(failed);
    await queue.drain(_FakeExecutor({failed.id: _deletedReference}));
    expect(queue.failedCount, 1);
    await queue.enqueue(first);
    await queue.enqueue(queue.create('money_out', {'amount': 20}));

    final sending = Completer<void>();
    final executor = _BlockingExecutor(sending.future);
    final drain = queue.drain(executor);
    await Future<void>.delayed(Duration.zero);
    expect(executor.started, [first.id]);

    await queue.clear();
    sending.complete();

    expect(await drain, 0);
    expect(executor.started, [first.id]);
    expect(queue.pendingCount, 0);
    expect(queue.failedCount, 0);
    expect(await store.read('test-queue'), isNull);
    expect(await store.read('test-queue.failed'), isNull);

    final reopened = OfflineMutationQueue(store: store, key: 'test-queue');
    await reopened.load();
    expect(reopened.pendingCount, 0);
    expect(reopened.failedCount, 0);
  });
}

/// Starts each mutation and finishes it only when [_release] completes.
class _BlockingExecutor implements IdempotentMoneyMutationExecutor {
  _BlockingExecutor(this._release);

  final Future<void> _release;
  final List<String> started = [];

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    started.add(mutation.id);
    await _release;
  }
}

class _CallbackExecutor implements IdempotentMoneyMutationExecutor {
  _CallbackExecutor(this._onExecute);

  final void Function(QueuedMoneyMutation mutation) _onExecute;
  final List<String> executed = [];

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    executed.add(mutation.id);
    _onExecute(mutation);
  }
}

/// A store whose next [failReads] reads and [failWrites] writes throw, like
/// an encryption key that can't be loaded for a moment.
class _FlakyStore implements DashboardCacheStore {
  _FlakyStore(this._inner);

  final DashboardCacheStore _inner;
  int failReads = 0;
  int failWrites = 0;

  @override
  Future<String?> read(String key) async {
    if (failReads > 0) {
      failReads--;
      throw StateError('key unavailable');
    }
    return _inner.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWrites > 0) {
      failWrites--;
      throw StateError('key unavailable');
    }
    await _inner.write(key, value);
  }

  @override
  Future<void> delete(String key) => _inner.delete(key);
}

class _FakeExecutor implements IdempotentMoneyMutationExecutor {
  _FakeExecutor(this._errors);

  final Map<String, Object> _errors;
  final List<String> executed = [];

  @override
  Future<void> executeMutation(QueuedMoneyMutation mutation) async {
    executed.add(mutation.id);
    final error = _errors[mutation.id];
    if (error != null) throw error;
  }
}
