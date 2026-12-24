import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/app_config.dart';
import 'category_store.dart';
import 'quick_add_shortcut_store.dart';

/// Where the account's copy of the preferences lives.
abstract interface class AccountPreferencesStore {
  /// The signed-in user's id, or null when signed out.
  String? get userId;

  /// The account's copy, fetched fresh from the server. Throws when offline.
  Future<Map<String, dynamic>?> fetch();

  Future<void> save(Map<String, dynamic> preferences);
}

/// Keeps them in the user's Supabase auth metadata: no table is needed, and
/// only that user can read or change it.
class SupabaseAccountPreferencesStore implements AccountPreferencesStore {
  static const metadataKey = 'money_master_preferences';

  GoTrueClient get _auth => Supabase.instance.client.auth;

  @override
  String? get userId => _auth.currentUser?.id;

  @override
  Future<Map<String, dynamic>?> fetch() async {
    final response = await _auth.getUser();
    final value = response.user?.userMetadata?[metadataKey];
    return value is Map ? Map<String, dynamic>.from(value) : null;
  }

  @override
  Future<void> save(Map<String, dynamic> preferences) async {
    // Supabase merges `data` into the existing metadata key by key.
    await _auth.updateUser(UserAttributes(data: {metadataKey: preferences}));
  }
}

/// Keeps custom categories and quick-add shortcuts in the user's account as
/// well as on this phone, so they survive reinstalling the app and follow
/// the account to a new phone. They used to live only on the phone.
///
/// The phone's copy is always written first, so everything works offline.
/// Each sync then fetches the account's copy and merges the two item by
/// item ([mergePreferences]): what this phone added, removed or renamed
/// since it last synced is applied to the account's copy, and what other
/// phones did meanwhile is kept. (Before, the newer copy replaced the other
/// whole, so a category or shortcut added on one phone was erased by an
/// edit made on another.)
class PreferencesSync {
  // ignore: prefer_initializing_formals
  PreferencesSync({AccountPreferencesStore? account}) : _account = account;

  /// Uses the Supabase account when the app is configured for it; in tests
  /// and without Supabase keys it only keeps the phone's copy.
  static PreferencesSync instance = PreferencesSync(
    account: AppConfig.hasSupabaseConfig
        ? SupabaseAccountPreferencesStore()
        : null,
  );

  static const _updatedAtKey = 'dmt_preferences_updated_at';
  static const _ownerKey = 'dmt_preferences_owner';
  static const _unsyncedKey = 'dmt_preferences_unsynced';

  /// The copy this phone and the account last agreed on: what the next
  /// merge compares both sides with to see what each changed.
  static const baseKey = 'dmt_preferences_base';

  /// How long fetching or saving the account's copy may take before the
  /// sync is left for next time, as when offline.
  static const timeout = Duration(seconds: 15);

  final AccountPreferencesStore? _account;

  // The sync in flight, if any. Syncs run one at a time, each merging with
  // what the last one saved. Cleared when none is running, so no finished
  // future is kept (widget tests run each test in its own zone, and a
  // future from an earlier test's zone would never resume a later one).
  Future<void>? _syncing;

  /// Call after the phone's copy changed.
  Future<void> localChanged() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _updatedAtKey,
      DateTime.now().toUtc().toIso8601String(),
    );
    await prefs.setBool(_unsyncedKey, true);
    final userId = _account?.userId;
    if (userId != null) await prefs.setString(_ownerKey, userId);
    await _oneAtATime(() => _sync(prefs));
  }

  /// Brings the phone's copy and the account's copy together. Call when
  /// someone signs in and whenever the app starts signed in.
  Future<void> pull() async {
    final account = _account;
    if (account == null || account.userId == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(baseKey) == null && _syncedBeforeMerging(prefs)) {
      // Updated from a version that didn't keep a base: the phone's copy is
      // still the one it last synced, so it is the base.
      await prefs.setString(baseKey, jsonEncode(_readLocal(prefs)));
    }
    await _oneAtATime(() => _sync(prefs));
  }

  /// Signing out: removes this phone's copy of categories and quick-add
  /// shortcuts when the account already has it, so it doesn't stay behind
  /// (the next sign-in brings it back from the account). A copy with changes
  /// the account hasn't got yet stays; it is never uploaded into another
  /// account (see the owner check in [_sync]).
  Future<void> forgetSyncedCopy() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_unsyncedKey) ?? false) return;
    await Future.wait([
      for (final key in const [
        CategoryStore.incomeKey,
        CategoryStore.expenseKey,
        CategoryStore.hiddenIncomeKey,
        CategoryStore.hiddenExpenseKey,
        QuickAddShortcutStore.key,
        baseKey,
        _ownerKey,
        _updatedAtKey,
        _unsyncedKey,
      ])
        prefs.remove(key),
    ]);
  }

  /// This phone's categories, removed built-ins and quick-add shortcuts, in
  /// the shape they're synced in.
  Future<Map<String, dynamic>> phoneCopy() async {
    return _readLocal(await SharedPreferences.getInstance());
  }

  /// Restoring a backup: adds the categories, removed built-ins and quick-add
  /// shortcuts in [fromBackup] that this phone doesn't have
  /// ([addMissingPreferences]; nothing is removed, and a shortcut on both
  /// keeps this phone's version), then syncs them to the account. Returns
  /// whether anything was added.
  Future<bool> addFromBackup(Map<String, dynamic> fromBackup) async {
    final prefs = await SharedPreferences.getInstance();
    // Read, merged and written without awaiting in between, like a sync,
    // so a sync finishing meanwhile can't be lost.
    final phone = _readLocal(prefs);
    final merged = addMissingPreferences(phone: phone, fromBackup: fromBackup);
    if (_sameJson(merged, phone)) return false;
    await _writeLocal(prefs, merged);
    await localChanged();
    return true;
  }

  Future<void> _oneAtATime(Future<void> Function() sync) async {
    // Without an account there is nothing to sync with.
    if (_account?.userId == null) return;
    final previous = _syncing;
    final done = Completer<void>();
    _syncing = done.future;
    try {
      if (previous != null) await previous;
      await sync();
    } finally {
      done.complete();
      if (identical(_syncing, done.future)) _syncing = null;
    }
  }

  Future<void> _sync(SharedPreferences prefs) async {
    final account = _account;
    final userId = account?.userId;
    if (account == null || userId == null) return;

    final Map<String, dynamic>? remote;
    try {
      remote = await account.fetch().timeout(timeout);
    } catch (_) {
      return; // Offline: the phone's copy is merged on the next sync.
    }
    if (account.userId != userId) return; // Signed out meanwhile.

    final owner = prefs.getString(_ownerKey);
    if (owner != null && owner != userId) {
      // Left behind by someone else who signed in on this phone. Never
      // upload it into this account.
      final content = _content(remote ?? const {});
      await _writeLocal(prefs, content);
      await _markSynced(prefs, userId, content, remote?['updated_at']);
      return;
    }

    // Nothing awaits between reading the phone's copy and writing the
    // merged one, so a change made on this phone meanwhile can't be lost.
    final local = _readLocal(prefs);
    final Map<String, dynamic> merged;
    if (remote == null) {
      // Nothing in the account yet: it gets what this phone has.
      merged = local;
    } else {
      final base = _readBase(prefs) ?? const <String, dynamic>{};
      merged = mergePreferences(base: base, local: local, remote: remote);
    }
    await _writeLocal(prefs, merged);

    var updatedAt = remote?['updated_at'];
    final needsUpload = remote == null
        ? _hasContent(merged)
        : !_sameJson(merged, _content(remote));
    if (needsUpload) {
      updatedAt = DateTime.now().toUtc().toIso8601String();
      final copy = {...merged, 'updated_at': updatedAt};
      try {
        await account.save(copy).timeout(timeout);
      } catch (_) {
        // Stays unsynced: the next sync merges with the account again.
        await prefs.setBool(_unsyncedKey, true);
        await prefs.setString(_ownerKey, userId);
        return;
      }
    }
    await _markSynced(prefs, userId, merged, updatedAt);
  }

  /// Whether the phone's copy was in step with the account's under the
  /// version before merging (synced, with no change made since).
  bool _syncedBeforeMerging(SharedPreferences prefs) {
    return prefs.getString(_updatedAtKey) != null &&
        !(prefs.getBool(_unsyncedKey) ?? false);
  }

  Future<void> _markSynced(
    SharedPreferences prefs,
    String userId,
    Map<String, dynamic> content,
    Object? updatedAt,
  ) async {
    await prefs.setString(_ownerKey, userId);
    await prefs.setBool(_unsyncedKey, false);
    await prefs.setString(baseKey, jsonEncode(content));
    if (updatedAt is String) {
      await prefs.setString(_updatedAtKey, updatedAt);
    } else {
      await prefs.remove(_updatedAtKey);
    }
  }

  Map<String, dynamic>? _readBase(SharedPreferences prefs) {
    try {
      final decoded = jsonDecode(prefs.getString(baseKey) ?? '');
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  bool _hasContent(Map<String, dynamic> preferences) {
    return preferences.values.any((value) => value is List && value.isNotEmpty);
  }

  Map<String, dynamic> _readLocal(SharedPreferences prefs) {
    List<dynamic> shortcuts;
    try {
      final decoded = jsonDecode(
        prefs.getString(QuickAddShortcutStore.key) ?? '[]',
      );
      shortcuts = decoded is List ? decoded : const [];
    } on FormatException {
      shortcuts = const [];
    }
    return {
      'income_categories':
          prefs.getStringList(CategoryStore.incomeKey) ?? const <String>[],
      'expense_categories':
          prefs.getStringList(CategoryStore.expenseKey) ?? const <String>[],
      'hidden_income_categories':
          prefs.getStringList(CategoryStore.hiddenIncomeKey) ??
          const <String>[],
      'hidden_expense_categories':
          prefs.getStringList(CategoryStore.hiddenExpenseKey) ??
          const <String>[],
      'quick_add_shortcuts': shortcuts,
    };
  }

  /// Starts every write before awaiting any, so the phone's copy changes all
  /// at once (each write updates the in-memory copy when it starts).
  Future<void> _writeLocal(
    SharedPreferences prefs,
    Map<String, dynamic> preferences,
  ) {
    final shortcuts = preferences['quick_add_shortcuts'];
    return Future.wait([
      prefs.setStringList(
        CategoryStore.incomeKey,
        _strings(preferences['income_categories']),
      ),
      prefs.setStringList(
        CategoryStore.expenseKey,
        _strings(preferences['expense_categories']),
      ),
      // Built-in categories the user removed. Copies saved before categories
      // could be removed don't have these, which means nothing is hidden.
      prefs.setStringList(
        CategoryStore.hiddenIncomeKey,
        _strings(preferences['hidden_income_categories']),
      ),
      prefs.setStringList(
        CategoryStore.hiddenExpenseKey,
        _strings(preferences['hidden_expense_categories']),
      ),
      prefs.setString(
        QuickAddShortcutStore.key,
        jsonEncode(shortcuts is List ? shortcuts : const []),
      ),
    ]);
  }
}

const _categoryKeys = [
  'income_categories',
  'expense_categories',
  'hidden_income_categories',
  'hidden_expense_categories',
];

const _shortcutsKey = 'quick_add_shortcuts';

/// Merges this phone's preferences ([local]) with the account's ([remote]),
/// item by item. [base] is the copy both last agreed on: comparing each side
/// with it shows what that side added, removed or changed since.
///
/// * Added on either side: kept.
/// * Removed on either side: removed, even if the other side kept it.
///   Renaming a category removes the old name and adds the new one.
/// * A shortcut changed on one side: that side's version. Changed on both:
///   this phone's. A change of spelling only ("fees" to "Fees") works the
///   same way.
///
/// This phone's order is kept, with items added elsewhere at the end. A list
/// missing from [remote] (saved by an older version) counts as unchanged
/// there. With an empty [base], as on a phone that never synced, nothing is
/// removed: the result has everything from both.
Map<String, dynamic> mergePreferences({
  required Map<String, dynamic> base,
  required Map<String, dynamic> local,
  required Map<String, dynamic> remote,
}) {
  Object? remoteValue(String key) =>
      remote.containsKey(key) ? remote[key] : base[key];

  final merged = <String, dynamic>{};
  for (final key in _categoryKeys) {
    merged[key] = _mergeItems<String>(
      base: _strings(base[key]),
      local: _strings(local[key]),
      remote: _strings(remoteValue(key)),
      idOf: (name) => name.trim().toLowerCase(),
      same: (a, b) => a == b,
    );
  }
  merged[_shortcutsKey] = _mergeItems<Map<String, dynamic>>(
    base: _maps(base[_shortcutsKey]),
    local: _maps(local[_shortcutsKey]),
    remote: _maps(remoteValue(_shortcutsKey)),
    idOf: (shortcut) => shortcut['id']?.toString() ?? '',
    same: _sameJson,
  );
  return merged;
}

/// [phone]'s preferences plus whatever [fromBackup] has that they don't, as
/// a restore adds them: [mergePreferences] with nothing as the base, so no
/// item is removed and an item on both sides keeps the phone's version.
Map<String, dynamic> addMissingPreferences({
  required Map<String, dynamic> phone,
  required Map<String, dynamic> fromBackup,
}) {
  return mergePreferences(
    base: const <String, dynamic>{},
    local: phone,
    remote: fromBackup,
  );
}

List<T> _mergeItems<T>({
  required List<T> base,
  required List<T> local,
  required List<T> remote,
  required String Function(T item) idOf,
  required bool Function(T a, T b) same,
}) {
  Map<String, T> byId(List<T> items) {
    final found = <String, T>{};
    for (final item in items) {
      final id = idOf(item);
      if (id.isNotEmpty) found[id] = item;
    }
    return found;
  }

  final inBase = byId(base);
  final inLocal = byId(local);
  final inRemote = byId(remote);

  final merged = <T>[];
  final seen = <String>{};
  for (final item in [...local, ...remote]) {
    final id = idOf(item);
    if (id.isEmpty || !seen.add(id)) continue;
    final before = inBase[id];
    final here = inLocal[id];
    final there = inRemote[id];
    // Was there before, and one side no longer has it: removed.
    if (before != null && (here == null || there == null)) continue;
    if (here == null) {
      merged.add(there as T);
    } else if (there == null) {
      merged.add(here);
    } else {
      // Both have it: changed on the other side only, take that version.
      final changedThereOnly = before != null && same(here, before);
      merged.add(changedThereOnly ? there : here);
    }
  }
  return merged;
}

List<String> _strings(Object? value) {
  return value is List ? value.whereType<String>().toList() : <String>[];
}

List<Map<String, dynamic>> _maps(Object? value) {
  final maps = <Map<String, dynamic>>[];
  if (value is! List) return maps;
  for (final item in value) {
    if (item is Map) maps.add(Map<String, dynamic>.from(item));
  }
  return maps;
}

/// The synced lists of [preferences], without its updated_at.
Map<String, dynamic> _content(Map<String, dynamic> preferences) {
  final content = <String, dynamic>{};
  for (final key in [..._categoryKeys, _shortcutsKey]) {
    if (preferences.containsKey(key)) content[key] = preferences[key];
  }
  return content;
}

bool _sameJson(Object? a, Object? b) {
  return jsonEncode(_canonical(a)) == jsonEncode(_canonical(b));
}

/// [value] with map keys sorted and numbers as doubles, so equal data
/// encodes the same however it was stored (120 and 120.0 alike).
Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  if (value is num) return value.toDouble();
  return value;
}
