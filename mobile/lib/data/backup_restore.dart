import 'dart:convert';

import 'package:intl/intl.dart';

import '../core/date_times.dart';
import 'money_repository.dart';
import 'preferences_sync.dart';
import 'quick_add_shortcut_store.dart';

/// Restoring a full backup (Settings > Your data > Restore from backup):
/// reading and checking the file ([parseBackup]), comparing it with what's
/// saved ([planRestore]), and adding back what's missing ([runRestore]).
///
/// A restore only ever adds. Every row is matched by its id: one that's
/// already saved is left exactly as it is, and nothing is deleted. So
/// restoring the same file twice adds nothing the second time, and a
/// restore that stopped partway (the connection dropped) is finished by
/// running it again. Rows keep their ids and timestamps, so balances, which
/// are worked out from the transactions, come back exactly; starting
/// balances and reconciles are Balance Adjustment transactions and come
/// back as they were.

/// The backup format `backupJson` (data_export.dart) writes, and the only one
/// this app reads.
const backupFormatVersion = 1;

/// Bigger than any backup: a file this size is something else.
const maxBackupFileBytes = 50 * 1024 * 1024;

/// How many rows go to the server in one request. A backup with fewer is
/// restored in one request, all or nothing; a bigger one in parts, with
/// progress shown after each.
const restoreRowsPerRequest = 500;

/// Why a file can't be restored, in words to show as they are.
class BackupFormatException implements Exception {
  const BackupFormatException(this.message);

  final String message;

  static const notABackup =
      "This file isn't a Money Master backup. Choose the .json file that "
      'Full backup made.';

  static const tooBig =
      'This file is too big to be a Money Master backup. Choose the .json '
      'file that Full backup made.';

  static const newerVersion =
      'This backup was made by a newer version of Money Master. Update the '
      'app, then try again.';

  @override
  String toString() => message;
}

/// The tables a backup holds, in the order they're restored: each one only
/// refers to tables before it.
enum BackupTable {
  accounts('account', 'accounts'),
  people('person', 'people'),
  investments('investment', 'investments'),
  transactions('transaction', 'transactions'),
  budgets('budget', 'budgets');

  const BackupTable(this.singular, this.plural);

  final String singular;
  final String plural;

  /// "1 person", "1,234 transactions".
  String count(int value) =>
      '${formatCount(value)} ${value == 1 ? singular : plural}';

  /// "People", for headings.
  String get title => '${plural[0].toUpperCase()}${plural.substring(1)}';
}

final NumberFormat _countFormat = NumberFormat.decimalPattern('en_US');

/// 1234 as "1,234".
String formatCount(int value) => _countFormat.format(value);

/// A backup file, read and checked. Its rows are already in the shape the
/// server takes: known columns only, ids in lower case, timestamps in UTC
/// (through date_times.dart), and no user_id (whoever restores owns them).
class BackupContents {
  BackupContents({
    required this.exportedAt,
    required this.rows,
    this.ownerIds = const {},
    this.preferences = const {},
  });

  /// When the backup was made (local time), if the file says.
  final DateTime? exportedAt;

  /// Each table's rows, by table.
  final Map<BackupTable, List<Map<String, dynamic>>> rows;

  /// The user_id values the file's rows carry: whose account it came from.
  final Set<String> ownerIds;

  /// Categories, built-in categories removed, and quick-add shortcuts, in
  /// the shape [PreferencesSync] keeps them. Only the lists the file has:
  /// backups made before they were included only have custom categories.
  final Map<String, dynamic> preferences;

  List<Map<String, dynamic>> operator [](BackupTable table) =>
      rows[table] ?? const [];

  int get rowCount =>
      BackupTable.values.fold(0, (total, table) => total + this[table].length);
}

/// Reads [text] as a backup. Throws [BackupFormatException] with a message
/// for the user when it isn't one, is from a newer version, or is damaged;
/// a file with any bad row is refused whole rather than half restored.
BackupContents parseBackup(String text) {
  final Object? decoded;
  try {
    // A byte-order mark, as some editors add, isn't part of the JSON.
    decoded = jsonDecode(text.startsWith('\uFEFF') ? text.substring(1) : text);
  } on FormatException {
    throw const BackupFormatException(BackupFormatException.notABackup);
  }
  if (decoded is! Map) {
    throw const BackupFormatException(BackupFormatException.notABackup);
  }
  final version = decoded['version'];
  final data = decoded['data'];
  if (version is! num || data is! Map) {
    throw const BackupFormatException(BackupFormatException.notABackup);
  }
  if (version > backupFormatVersion) {
    throw const BackupFormatException(BackupFormatException.newerVersion);
  }
  if (version != backupFormatVersion) {
    throw const BackupFormatException(BackupFormatException.notABackup);
  }
  // The website's backups have no investments; every backup has these two.
  if (data['accounts'] is! List || data['transactions'] is! List) {
    throw const BackupFormatException(BackupFormatException.notABackup);
  }

  final owners = <String>{};
  final rows = <BackupTable, List<Map<String, dynamic>>>{};
  for (final table in BackupTable.values) {
    final list = data[table.plural];
    if (list == null) {
      rows[table] = [];
      continue;
    }
    if (list is! List) {
      throw BackupFormatException(
        'This backup is damaged: its ${table.plural} are missing.',
      );
    }
    final seen = <String>{};
    final parsed = <Map<String, dynamic>>[];
    for (var index = 0; index < list.length; index++) {
      final row = _RowReader(table, index, list[index]);
      final value = row.read();
      // The same row twice is harmless; keep the first.
      if (!seen.add(value['id'] as String)) continue;
      parsed.add(value);
      if (row.owner case final owner?) owners.add(owner);
    }
    rows[table] = parsed;
  }

  return BackupContents(
    exportedAt: parseNullableLocalDateTime(decoded['exportedAt']),
    rows: rows,
    ownerIds: owners,
    preferences: _preferencesIn(data),
  );
}

/// Reads one row of a backup, refusing it (and so the file) when a value
/// the database needs is missing or can't be right.
class _RowReader {
  _RowReader(this.table, this.index, Object? raw)
    : _readable = raw is Map,
      _row = raw is Map ? Map<String, dynamic>.from(raw) : const {};

  final BackupTable table;
  final int index;

  /// False when the row isn't a JSON object at all.
  final bool _readable;
  final Map<String, dynamic> _row;

  String? get owner {
    final value = _row['user_id'];
    return value is String && value.isNotEmpty ? value.toLowerCase() : null;
  }

  Never _damaged(String problem) {
    throw BackupFormatException(
      'This backup is damaged: ${table.singular} ${formatCount(index + 1)} '
      'in it $problem. Nothing was restored.',
    );
  }

  Map<String, dynamic> read() {
    if (!_readable) _damaged('is not readable');
    return switch (table) {
      BackupTable.accounts => {
        'id': _id('id'),
        'name': _text('name', 'has no name'),
        'type': _oneOf('type', const {
          'cash',
          'wallet',
          'card',
          'bank',
        }, 'has an unknown account type'),
        'created_at': _timestamp('created_at'),
        'archived_at': _timestamp('archived_at'),
      },
      BackupTable.people => {
        'id': _id('id'),
        'name': _text('name', 'has no name'),
        'phone': _optionalText('phone'),
        'note': _optionalText('note'),
        'created_at': _timestamp('created_at'),
      },
      BackupTable.investments => {
        'id': _id('id'),
        'name': _text('name', 'has no name'),
        'description': _optionalText('description'),
        'status': _row['status'] == null
            ? 'active'
            : _oneOf('status', const {
                'active',
                'closed',
              }, 'has an unknown status'),
        'created_at': _timestamp('created_at'),
        ..._investmentValue(),
      },
      BackupTable.transactions => _transaction(),
      BackupTable.budgets => {
        'id': _id('id'),
        'month': _month(),
        'category': _text('category', 'has no category'),
        'amount': _amount(allowZero: true),
        'created_at': _timestamp('created_at'),
        'updated_at': _timestamp('updated_at'),
      },
    };
  }

  Map<String, dynamic> _transaction() {
    final occurredAt = _timestamp('occurred_at');
    if (occurredAt == null) _damaged('has no date');
    return {
      'id': _id('id'),
      'type': _oneOf('type', const {
        'income',
        'expense',
        'transfer',
        'lend',
        'borrow',
        'repay',
        'receive',
        'invest',
        'invest_return',
      }, 'has an unknown type'),
      'amount': _amount(allowZero: false),
      'from_account_id': _optionalId('from_account_id'),
      'to_account_id': _optionalId('to_account_id'),
      'person_id': _optionalId('person_id'),
      'investment_id': _optionalId('investment_id'),
      'category': _optionalText('category'),
      'note': _optionalText('note'),
      'occurred_at': occurredAt,
      'created_at': _timestamp('created_at') ?? occurredAt,
    };
  }

  /// An investment's current value and the day it's from (migration 011),
  /// only when the row has both: older backups have neither, and a value
  /// without its day can't be told apart from today's.
  Map<String, dynamic> _investmentValue() {
    final raw = _row['current_value'];
    final asOf = parseSupabaseDate(_row['value_as_of']);
    if (raw == null || asOf == null) return const {};
    final value = raw is num ? raw : num.tryParse(raw.toString());
    if (value == null || !value.isFinite || value < 0) {
      _damaged('has a value that is not readable');
    }
    return {'current_value': value, 'value_as_of': toSupabaseDate(asOf)};
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  String _id(String key) {
    final value = _row[key];
    if (value is! String || !_uuid.hasMatch(value)) _damaged('has no id');
    return value.toLowerCase();
  }

  String? _optionalId(String key) {
    final value = _row[key];
    if (value == null || value == '') return null;
    if (value is! String || !_uuid.hasMatch(value)) {
      _damaged('points at something with a damaged id');
    }
    return value.toLowerCase();
  }

  String _text(String key, String problem) {
    final value = _row[key];
    if (value is! String || value.trim().isEmpty) _damaged(problem);
    return value;
  }

  String? _optionalText(String key) {
    final value = _row[key];
    if (value == null) return null;
    final text = value.toString();
    return text.isEmpty ? null : text;
  }

  String _oneOf(String key, Set<String> allowed, String problem) {
    final value = _row[key];
    if (value is! String || !allowed.contains(value)) _damaged(problem);
    return value;
  }

  /// A timestamp in UTC, as every write to the server is (date_times.dart).
  String? _timestamp(String key) {
    final value = _row[key];
    if (value == null || value == '') return null;
    final parsed = parseNullableLocalDateTime(value);
    if (parsed == null) _damaged('has a date that is not readable');
    return toSupabaseTimestamp(parsed);
  }

  num _amount({required bool allowZero}) {
    final value = _row['amount'];
    final amount = value is num ? value : num.tryParse(value?.toString() ?? '');
    if (amount == null ||
        !amount.isFinite ||
        amount < 0 ||
        (!allowZero && amount == 0)) {
      _damaged('has no valid amount');
    }
    return amount;
  }

  /// A budget's month as the date column takes it: "2026-09-01".
  String _month() {
    final value = _row['month'];
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})',
    ).firstMatch(value is String ? value : '');
    if (match == null) _damaged('has no month');
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      _damaged('has no month');
    }
    return DateFormat('yyyy-MM-dd').format(date);
  }
}

/// The file's categories and shortcuts in [PreferencesSync]'s shape.
Map<String, dynamic> _preferencesIn(Map<dynamic, dynamic> data) {
  List<String>? strings(Object? group, String kind) {
    if (group is! Map) return null;
    final list = group[kind];
    if (list is! List) return null;
    return [
      for (final item in list)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
  }

  final custom = data['customCategories'];
  final hidden = data['hiddenCategories'];
  final shortcuts = data['quickAddShortcuts'];
  return {
    'income_categories': ?strings(custom, 'income'),
    'expense_categories': ?strings(custom, 'expense'),
    'hidden_income_categories': ?strings(hidden, 'income'),
    'hidden_expense_categories': ?strings(hidden, 'expense'),
    if (shortcuts is List)
      'quick_add_shortcuts': [
        for (final item in shortcuts)
          if (item is Map)
            if (QuickAddShortcut.fromJson(Map<String, dynamic>.from(item))
                case final shortcut?)
              shortcut.toJson(),
      ],
  };
}

/// What restoring the categories and shortcuts would add to this phone's.
class PreferenceAdditions {
  const PreferenceAdditions({
    this.categories = 0,
    this.hiddenCategories = 0,
    this.shortcuts = 0,
  });

  /// The user's own categories, income and expense.
  final int categories;

  /// Built-in categories the user had removed when the backup was made.
  final int hiddenCategories;

  final int shortcuts;

  bool get isEmpty => categories + hiddenCategories + shortcuts == 0;

  /// "2 categories, 1 quick-add shortcut", or null when there's nothing.
  String? get summary {
    final parts = [
      if (categories > 0)
        '${formatCount(categories)} '
            '${categories == 1 ? 'category' : 'categories'}',
      if (hiddenCategories > 0)
        '${formatCount(hiddenCategories)} removed built-in '
            '${hiddenCategories == 1 ? 'category' : 'categories'}',
      if (shortcuts > 0)
        '${formatCount(shortcuts)} quick-add '
            '${shortcuts == 1 ? 'shortcut' : 'shortcuts'}',
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }
}

/// What [fromBackup] would add to the phone's categories and shortcuts
/// ([phone], as [PreferencesSync.phoneCopy] reads them), using the same
/// merge [PreferencesSync.addFromBackup] does.
PreferenceAdditions preferenceAdditions({
  required Map<String, dynamic> phone,
  required Map<String, dynamic> fromBackup,
}) {
  final merged = addMissingPreferences(phone: phone, fromBackup: fromBackup);
  int added(String key, String Function(Object? item) idOf) {
    final before = {
      for (final item in (phone[key] as List?) ?? const []) idOf(item),
    };
    return ((merged[key] as List?) ?? const [])
        .where((item) => !before.contains(idOf(item)))
        .length;
  }

  String category(Object? item) => item.toString().trim().toLowerCase();
  String shortcut(Object? item) => item is Map ? '${item['id']}' : '';

  return PreferenceAdditions(
    categories:
        added('income_categories', category) +
        added('expense_categories', category),
    hiddenCategories:
        added('hidden_income_categories', category) +
        added('hidden_expense_categories', category),
    shortcuts: added('quick_add_shortcuts', shortcut),
  );
}

/// How a backup compares with what's saved: what restoring it would add.
class RestorePlan {
  const RestorePlan({
    required this.backup,
    required this.toAdd,
    required this.alreadySaved,
    this.transactionsMissingLinks = 0,
    this.accountNamesInUse = const [],
    this.fromAnotherAccount = false,
    this.preferences = const PreferenceAdditions(),
  });

  final BackupContents backup;

  /// The rows to send, per table, in the order they're restored.
  final Map<BackupTable, List<Map<String, dynamic>>> toAdd;

  /// How many rows of each table are saved already (by id; for budgets,
  /// also one already set for that month and category).
  final Map<BackupTable, int> alreadySaved;

  /// Transactions left out because an account, person or investment they
  /// use is neither in the backup nor saved.
  final int transactionsMissingLinks;

  /// Names of accounts to add that a saved account already has (as with
  /// the Cash, bKash and Card a new sign-up starts with). Both are kept.
  final List<String> accountNamesInUse;

  /// Whether the backup's rows name a different user than the one signed
  /// in. Rows still saved in that account can't be added to this one.
  final bool fromAnotherAccount;

  final PreferenceAdditions preferences;

  int inBackup(BackupTable table) => backup[table].length;

  int adding(BackupTable table) => toAdd[table]?.length ?? 0;

  int saved(BackupTable table) => alreadySaved[table] ?? 0;

  /// Rows that restoring would add, in all tables.
  int get rowsToAdd =>
      BackupTable.values.fold(0, (total, table) => total + adding(table));

  bool get nothingToAdd => rowsToAdd == 0 && preferences.isEmpty;
}

/// Compares [backup] with [saved] (the server's data, fresh: changes
/// waiting to sync aren't rows yet) for the user [userId], and with the
/// phone's categories and shortcuts ([phonePreferences]).
RestorePlan planRestore(
  BackupContents backup,
  DashboardSnapshot saved, {
  required String userId,
  Map<String, dynamic> phonePreferences = const {},
}) {
  Set<String> ids(Iterable<String> values) => {
    for (final value in values) value.toLowerCase(),
  };

  final savedIds = {
    BackupTable.accounts: ids(saved.accounts.map((item) => item.id)),
    BackupTable.people: ids(saved.people.map((item) => item.id)),
    BackupTable.investments: ids(saved.investments.map((item) => item.id)),
    BackupTable.transactions: ids(saved.transactions.map((item) => item.id)),
    BackupTable.budgets: ids(saved.budgets.map((item) => item.id)),
  };
  String budgetKey(String month, String category) => '$month|$category';
  final budgetsSet = {
    for (final budget in saved.budgets)
      budgetKey(DateFormat('yyyy-MM-dd').format(budget.month), budget.category),
  };

  final toAdd = <BackupTable, List<Map<String, dynamic>>>{};
  final alreadySaved = <BackupTable, int>{};
  for (final table in BackupTable.values) {
    final adding = <Map<String, dynamic>>[];
    var present = 0;
    for (final row in backup[table]) {
      final there =
          savedIds[table]!.contains(row['id']) ||
          (table == BackupTable.budgets &&
              budgetsSet.contains(
                budgetKey(row['month'] as String, row['category'] as String),
              ));
      if (there) {
        present++;
      } else {
        adding.add(row);
      }
    }
    toAdd[table] = adding;
    alreadySaved[table] = present;
  }

  // A transaction can only point at what will exist once its turn comes.
  Set<String> known(BackupTable table) => {
    ...savedIds[table]!,
    for (final row in backup[table]) row['id'] as String,
  };
  final accounts = known(BackupTable.accounts);
  final people = known(BackupTable.people);
  final investments = known(BackupTable.investments);
  bool linksExist(Map<String, dynamic> row) {
    bool has(String key, Set<String> within) {
      final id = row[key];
      return id == null || within.contains(id);
    }

    return has('from_account_id', accounts) &&
        has('to_account_id', accounts) &&
        has('person_id', people) &&
        has('investment_id', investments);
  }

  final transactions = toAdd[BackupTable.transactions]!;
  final linked = transactions.where(linksExist).toList();
  toAdd[BackupTable.transactions] = linked;

  final savedNames = {
    for (final account in saved.accounts) account.name.trim().toLowerCase(),
  };
  final namesInUse = [
    for (final row in toAdd[BackupTable.accounts]!)
      if (savedNames.contains((row['name'] as String).trim().toLowerCase()))
        row['name'] as String,
  ];

  final owner = userId.toLowerCase();
  return RestorePlan(
    backup: backup,
    toAdd: toAdd,
    alreadySaved: alreadySaved,
    transactionsMissingLinks: transactions.length - linked.length,
    accountNamesInUse: namesInUse,
    fromAnotherAccount: backup.ownerIds.any((id) => id != owner),
    preferences: preferenceAdditions(
      phone: phonePreferences,
      fromBackup: backup.preferences,
    ),
  );
}

/// Rows for one request to the server, at most [restoreRowsPerRequest].
class RestoreChunk {
  const RestoreChunk(this._rows);

  final Map<BackupTable, List<Map<String, dynamic>>> _rows;

  List<Map<String, dynamic>> operator [](BackupTable table) =>
      _rows[table] ?? const [];

  int get size =>
      BackupTable.values.fold(0, (total, table) => total + this[table].length);

  /// The table with the most rows here, to say what's being added.
  BackupTable get mainTable => BackupTable.values.reduce(
    (best, table) => this[table].length > this[best].length ? table : best,
  );

  /// What restore_backup (scripts/009_restore_backup.sql) takes.
  Map<String, dynamic> toJson() => {
    for (final table in BackupTable.values) table.plural: this[table],
  };
}

/// [plan]'s rows in requests of at most [rowsPerRequest], in the order
/// they're restored, so no request refers to a row a later one brings.
List<RestoreChunk> restoreChunks(
  RestorePlan plan, {
  int rowsPerRequest = restoreRowsPerRequest,
}) {
  final chunks = <RestoreChunk>[];
  var current = <BackupTable, List<Map<String, dynamic>>>{};
  var size = 0;
  for (final table in BackupTable.values) {
    for (final row in plan.toAdd[table] ?? const <Map<String, dynamic>>[]) {
      current.putIfAbsent(table, () => []).add(row);
      size++;
      if (size == rowsPerRequest) {
        chunks.add(RestoreChunk(current));
        current = {};
        size = 0;
      }
    }
  }
  if (size > 0) chunks.add(RestoreChunk(current));
  return chunks;
}

/// How many rows a restore added.
class RestoreCounts {
  const RestoreCounts({this.added = const {}, this.transactionsLeftOut = 0});

  /// What restore_backup answers.
  factory RestoreCounts.fromServer(Object? answer) {
    final map = answer is Map ? answer : const {};
    int count(String key) {
      final value = map[key];
      return value is num ? value.toInt() : 0;
    }

    return RestoreCounts(
      added: {
        for (final table in BackupTable.values) table: count(table.plural),
      },
      transactionsLeftOut: count('transactions_left_out'),
    );
  }

  final Map<BackupTable, int> added;

  /// Transactions the server didn't add because an account, person or
  /// investment they use isn't the signed-in user's.
  final int transactionsLeftOut;

  int operator [](BackupTable table) => added[table] ?? 0;

  int get total =>
      BackupTable.values.fold(0, (total, table) => total + this[table]);

  RestoreCounts operator +(RestoreCounts other) => RestoreCounts(
    added: {
      for (final table in BackupTable.values) table: this[table] + other[table],
    },
    transactionsLeftOut: transactionsLeftOut + other.transactionsLeftOut,
  );

  /// "3 accounts, 1,234 transactions", or null when nothing was added.
  String? get summary {
    final parts = [
      for (final table in BackupTable.values)
        if (this[table] > 0) table.count(this[table]),
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }
}

/// Sends restore requests to the server.
abstract interface class BackupRestorer {
  /// Adds the rows of [chunk] that aren't saved, matched by id, for the
  /// signed-in user; never changes or deletes a saved row.
  Future<RestoreCounts> restoreChunk(RestoreChunk chunk);
}

/// How far a restore has got: [done] of [total] rows sent, and the table
/// being added now.
class RestoreProgress {
  const RestoreProgress({
    required this.done,
    required this.total,
    required this.table,
  });

  final int done;
  final int total;
  final BackupTable table;

  double get fraction => total == 0 ? 1 : done / total;
}

/// A restore that stopped partway: [added] got through before [cause].
/// Running it again adds the rest, since what's saved is skipped.
class RestoreStoppedException implements Exception {
  const RestoreStoppedException({required this.added, required this.cause});

  final RestoreCounts added;
  final Object cause;

  @override
  String toString() => 'RestoreStoppedException: $cause';
}

/// Sends [plan]'s rows to [restorer] in requests of at most
/// [rowsPerRequest], reporting progress before each one and when done.
/// Throws [RestoreStoppedException] if a request fails.
Future<RestoreCounts> runRestore(
  RestorePlan plan,
  BackupRestorer restorer, {
  void Function(RestoreProgress progress)? onProgress,
  int rowsPerRequest = restoreRowsPerRequest,
}) async {
  final chunks = restoreChunks(plan, rowsPerRequest: rowsPerRequest);
  final total = plan.rowsToAdd;
  var done = 0;
  var added = const RestoreCounts();
  for (final chunk in chunks) {
    onProgress?.call(
      RestoreProgress(done: done, total: total, table: chunk.mainTable),
    );
    try {
      added += await restorer.restoreChunk(chunk);
    } catch (error) {
      throw RestoreStoppedException(added: added, cause: error);
    }
    done += chunk.size;
  }
  if (chunks.isNotEmpty) {
    onProgress?.call(
      RestoreProgress(done: done, total: total, table: chunks.last.mainTable),
    );
  }
  return added;
}
