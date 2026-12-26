import '../core/date_times.dart';

class Account {
  const Account({
    required this.id,
    required this.name,
    required this.type,
    required this.createdAt,
    this.archivedAt,
  });

  final String id;
  final String name;

  /// cash, wallet, card or bank (bank needs migration 006).
  final String type;
  final DateTime createdAt;

  /// When it was archived: hidden from the dashboard and from new entries,
  /// with its history kept. Null while it's in use.
  final DateTime? archivedAt;

  bool get archived => archivedAt != null;

  factory Account.fromJson(Map<String, dynamic> json) {
    return Account(
      id: _string(json['id']),
      name: _string(json['name']),
      type: _string(json['type']),
      createdAt: _dateTime(json['created_at']),
      // Only there from migration 006 on.
      archivedAt: _nullableDateTime(json['archived_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'created_at': createdAt.toIso8601String(),
      'archived_at': archivedAt?.toIso8601String(),
    };
  }
}

class Person {
  const Person({
    required this.id,
    required this.name,
    this.phone,
    this.note,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String? phone;
  final String? note;
  final DateTime createdAt;

  factory Person.fromJson(Map<String, dynamic> json) {
    return Person(
      id: _string(json['id']),
      name: _string(json['name']),
      phone: _nullableString(json['phone']),
      note: _nullableString(json['note']),
      createdAt: _dateTime(json['created_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'phone': phone,
      'note': note,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

class Investment {
  const Investment({
    required this.id,
    required this.name,
    this.description,
    required this.status,
    required this.createdAt,
    this.currentValue,
    this.valueAsOf,
  });

  final String id;
  final String name;
  final String? description;
  final String status;
  final DateTime createdAt;

  /// What it's worth, as the user last typed it (a DPS or share balance).
  /// Only an estimate: it never changes an account balance. Null when not
  /// set, or before scripts/011_investment_value.sql adds the column.
  final double? currentValue;

  /// The local calendar day [currentValue] is from.
  final DateTime? valueAsOf;

  bool get active => status == 'active';

  /// Whether a current value is set, with the day it's from.
  bool get hasValue => currentValue != null && valueAsOf != null;

  /// A copy with the given values. [clearDescription] empties the
  /// description and [clearValue] the current value and its day.
  Investment copyWith({
    String? name,
    String? description,
    bool clearDescription = false,
    String? status,
    double? currentValue,
    DateTime? valueAsOf,
    bool clearValue = false,
  }) {
    return Investment(
      id: id,
      name: name ?? this.name,
      description: clearDescription ? null : description ?? this.description,
      status: status ?? this.status,
      createdAt: createdAt,
      currentValue: clearValue ? null : currentValue ?? this.currentValue,
      valueAsOf: clearValue ? null : valueAsOf ?? this.valueAsOf,
    );
  }

  factory Investment.fromJson(Map<String, dynamic> json) {
    final value = json['current_value'];
    final asOf = parseSupabaseDate(json['value_as_of']);
    // Both or neither, as the table's check keeps them.
    final hasValue = value != null && asOf != null;
    return Investment(
      id: _string(json['id']),
      name: _string(json['name']),
      description: _nullableString(json['description']),
      status: _string(json['status'], fallback: 'active'),
      createdAt: _dateTime(json['created_at']),
      // Only there from migration 011 on.
      currentValue: hasValue ? _double(value) : null,
      valueAsOf: hasValue ? asOf : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'status': status,
      'created_at': createdAt.toIso8601String(),
      'current_value': currentValue,
      'value_as_of': valueAsOf == null ? null : toSupabaseDate(valueAsOf!),
    };
  }
}

class TransactionRecord {
  const TransactionRecord({
    required this.id,
    required this.type,
    required this.amount,
    this.fromAccountId,
    this.toAccountId,
    this.personId,
    this.investmentId,
    this.category,
    this.note,
    this.date,
    required this.occurredAt,
    required this.createdAt,
    this.pending = false,
  });

  /// Id prefix of transactions that were created offline and don't exist on
  /// the server yet, so they have no real id to edit or delete by.
  static const pendingIdPrefix = 'pending-';

  final String id;
  final String type;
  final double amount;
  final String? fromAccountId;
  final String? toAccountId;
  final String? personId;
  final String? investmentId;
  final String? category;
  final String? note;
  final DateTime? date;
  final DateTime occurredAt;
  final DateTime createdAt;

  /// Whether this row shows a change saved on this device that hasn't
  /// synced yet. Never stored; set only when pending changes are applied.
  final bool pending;

  /// False for a transaction created offline that the server hasn't
  /// assigned an id to yet.
  bool get existsOnServer => !id.startsWith(pendingIdPrefix);

  // occurred_at is the timestamp written by the app and preserves the
  // selected transaction day across timezone conversions. The legacy date
  // column can be a server-local date and may drift by one day.
  DateTime get displayDate => occurredAt;

  bool get isIncomeLike {
    return const {
      'income',
      'borrow',
      'receive',
      'invest_return',
    }.contains(type);
  }

  bool get isExpenseLike {
    return const {'expense', 'lend', 'repay', 'invest'}.contains(type);
  }

  /// The amount as it moves your money: negative when it leaves you
  /// (spending, lending, repaying, investing), positive otherwise. Activity
  /// and a person's loan history both show this.
  double get signedAmount => isExpenseLike ? -amount : amount;

  /// Category of the income/expense rows that correct an account's balance
  /// (the account form's adjustment, and how starting balances are
  /// entered).
  static const balanceAdjustmentCategory = 'Balance Adjustment';

  /// A correction to an account's balance. It changes the balance like any
  /// other transaction, but it isn't money earned or spent, so it's left
  /// out of Money in/out, budgets and analytics.
  bool get isBalanceAdjustment => category == balanceAdjustmentCategory;

  /// How the note of a reconcile adjustment starts, followed by the real
  /// balance the user typed ("Reconciled to ৳4,230"). There's no column
  /// for it, so the note is what tells it apart (see data/reconcile.dart).
  static const reconcileNotePrefix = 'Reconciled to ';

  /// A balance adjustment saved by reconciling the account with the
  /// balance its bank or wallet app showed. Still a balance adjustment, so
  /// still neither income nor spending.
  bool get isReconcileAdjustment =>
      isBalanceAdjustment && (note?.startsWith(reconcileNotePrefix) ?? false);

  /// Real income: what Money in, analytics and the health score count.
  bool get countsAsIncome => type == 'income' && !isBalanceAdjustment;

  /// Real spending: what Money out, budgets and analytics count.
  bool get countsAsExpense => type == 'expense' && !isBalanceAdjustment;

  factory TransactionRecord.fromJson(Map<String, dynamic> json) {
    final occurredAt = _dateTime(json['occurred_at']);
    return TransactionRecord(
      id: _string(json['id']),
      type: _string(json['type']),
      amount: _double(json['amount']),
      fromAccountId: _nullableString(json['from_account_id']),
      toAccountId: _nullableString(json['to_account_id']),
      personId: _nullableString(json['person_id']),
      investmentId: _nullableString(json['investment_id']),
      category: _nullableString(json['category']),
      note: _nullableString(json['note']),
      date: _nullableDateTime(json['date']),
      occurredAt: occurredAt,
      createdAt: _nullableDateTime(json['created_at']) ?? occurredAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type,
      'amount': amount,
      'from_account_id': fromAccountId,
      'to_account_id': toAccountId,
      'person_id': personId,
      'investment_id': investmentId,
      'category': category,
      'note': note,
      'date': date?.toIso8601String(),
      'occurred_at': toSupabaseTimestamp(occurredAt),
      'created_at': createdAt.toIso8601String(),
    };
  }
}

class Budget {
  const Budget({
    required this.id,
    required this.month,
    required this.category,
    required this.amount,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final DateTime month;
  final String category;
  final double amount;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory Budget.fromJson(Map<String, dynamic> json) {
    final createdAt = _dateTime(json['created_at']);
    return Budget(
      id: _string(json['id']),
      month: _dateTime(json['month']),
      category: _string(json['category']),
      amount: _double(json['amount']),
      createdAt: createdAt,
      updatedAt: _nullableDateTime(json['updated_at']) ?? createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'month': month.toIso8601String(),
      'category': category,
      'amount': amount,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }
}

/// How often a recurring entry repeats.
enum RecurringFrequency { monthly, weekly, yearly }

/// What happens on a recurring entry's date: [auto] adds the entry by
/// itself, [remind] asks (add or skip with one tap).
enum RecurringMode { auto, remind }

/// A repeating entry (rent, bills, DPS, salary...), from the
/// recurring_rules table (scripts/010_recurring.sql). Dates are local
/// calendar days at midnight.
class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.type,
    required this.amount,
    this.fromAccountId,
    this.toAccountId,
    this.category,
    this.note,
    required this.frequency,
    this.every = 1,
    this.dayOfMonth,
    this.weekday,
    this.monthOfYear,
    required this.startsOn,
    this.endsOn,
    this.endAfter,
    required this.mode,
    this.pausedAt,
    required this.activeFrom,
    required this.createdAt,
    this.pending = false,
  });

  final String id;

  /// expense, income or transfer.
  final String type;
  final double amount;
  final String? fromAccountId;
  final String? toAccountId;
  final String? category;
  final String? note;
  final RecurringFrequency frequency;

  /// Every this many months, weeks or years.
  final int every;

  /// 1-31 for monthly and yearly. 31 means the last day of a shorter month.
  final int? dayOfMonth;

  /// 1 (Monday) to 7 (Sunday), for weekly.
  final int? weekday;

  /// 1-12, for yearly.
  final int? monthOfYear;
  final DateTime startsOn;

  /// The last day it may happen on, if it ends on a date.
  final DateTime? endsOn;

  /// How many times it happens in all, if it ends after a number of times.
  final int? endAfter;
  final RecurringMode mode;

  /// When it was paused; null while it runs.
  final DateTime? pausedAt;

  /// No date before this one is added or asked about. Moved forward when a
  /// paused rule is resumed or its schedule changes.
  final DateTime activeFrom;
  final DateTime createdAt;

  /// Whether this shows a change made on this phone that hasn't synced.
  final bool pending;

  bool get paused => pausedAt != null;

  bool get isTransfer => type == 'transfer';

  bool get isIncome => type == 'income';

  /// What it's called on screen: its note, or else its category.
  String get title {
    final text = note?.trim() ?? '';
    if (text.isNotEmpty) return text;
    final name = category?.trim() ?? '';
    if (name.isNotEmpty) return name;
    return isTransfer ? 'Transfer' : 'Recurring entry';
  }

  /// The accounts it uses.
  Iterable<String> get accountIds => [?fromAccountId, ?toAccountId];

  RecurringRule copyWith({
    String? id,
    double? amount,
    RecurringMode? mode,
    DateTime? pausedAt,
    bool clearPausedAt = false,
    DateTime? activeFrom,
    bool? pending,
  }) {
    return RecurringRule(
      id: id ?? this.id,
      type: type,
      amount: amount ?? this.amount,
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      category: category,
      note: note,
      frequency: frequency,
      every: every,
      dayOfMonth: dayOfMonth,
      weekday: weekday,
      monthOfYear: monthOfYear,
      startsOn: startsOn,
      endsOn: endsOn,
      endAfter: endAfter,
      mode: mode ?? this.mode,
      pausedAt: clearPausedAt ? null : pausedAt ?? this.pausedAt,
      activeFrom: activeFrom ?? this.activeFrom,
      createdAt: createdAt,
      pending: pending ?? this.pending,
    );
  }

  factory RecurringRule.fromJson(Map<String, dynamic> json) {
    final startsOn =
        parseSupabaseDate(json['starts_on']) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return RecurringRule(
      id: _string(json['id']),
      type: _string(json['type'], fallback: 'expense'),
      amount: _double(json['amount']),
      fromAccountId: _nullableString(json['from_account_id']),
      toAccountId: _nullableString(json['to_account_id']),
      category: _nullableString(json['category']),
      note: _nullableString(json['note']),
      frequency: RecurringFrequency.values.firstWhere(
        (value) => value.name == json['frequency'],
        orElse: () => RecurringFrequency.monthly,
      ),
      every: _int(json['repeat_every']) ?? 1,
      dayOfMonth: _int(json['day_of_month']),
      weekday: _int(json['weekday']),
      monthOfYear: _int(json['month_of_year']),
      startsOn: startsOn,
      endsOn: parseSupabaseDate(json['ends_on']),
      endAfter: _int(json['end_after']),
      mode: json['mode'] == 'auto' ? RecurringMode.auto : RecurringMode.remind,
      pausedAt: _nullableDateTime(json['paused_at']),
      activeFrom: parseSupabaseDate(json['active_from']) ?? startsOn,
      createdAt:
          _nullableDateTime(json['created_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  /// The columns as the table has them (also the cache's copy).
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      ...toPayload(),
      'paused_at': pausedAt == null ? null : toSupabaseTimestamp(pausedAt!),
      'created_at': toSupabaseTimestamp(createdAt),
    };
  }

  /// What create_recurring_rule and update_recurring_rule send: every
  /// column, set rather than added to, so sending it twice is harmless.
  Map<String, dynamic> toPayload() {
    return {
      'type': type,
      'amount': amount,
      'from_account_id': fromAccountId,
      'to_account_id': toAccountId,
      'category': category,
      'note': note,
      'frequency': frequency.name,
      'repeat_every': every,
      'day_of_month': dayOfMonth,
      'weekday': weekday,
      'month_of_year': monthOfYear,
      'starts_on': toSupabaseDate(startsOn),
      'ends_on': endsOn == null ? null : toSupabaseDate(endsOn!),
      'end_after': endAfter,
      'mode': mode.name,
      'paused': paused,
      'active_from': toSupabaseDate(activeFrom),
    };
  }
}

/// A date of a recurring entry that was dealt with: added or skipped. Each
/// date is dealt with once (the table's key is the rule and the date).
class RecurringOccurrence {
  const RecurringOccurrence({
    required this.ruleId,
    required this.occursOn,
    required this.skipped,
    this.transactionId,
    this.pending = false,
  });

  final String ruleId;
  final DateTime occursOn;
  final bool skipped;
  final String? transactionId;

  /// Whether this was done on this phone and hasn't synced yet.
  final bool pending;

  factory RecurringOccurrence.fromJson(Map<String, dynamic> json) {
    return RecurringOccurrence(
      ruleId: _string(json['rule_id']),
      occursOn:
          parseSupabaseDate(json['occurs_on']) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      skipped: json['action'] == 'skipped',
      transactionId: _nullableString(json['transaction_id']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'rule_id': ruleId,
      'occurs_on': toSupabaseDate(occursOn),
      'action': skipped ? 'skipped' : 'added',
      'transaction_id': transactionId,
    };
  }
}

String _string(Object? value, {String fallback = ''}) {
  if (value == null) return fallback;
  return value.toString();
}

String? _nullableString(Object? value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}

double _double(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

int? _int(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

DateTime _dateTime(Object? value) {
  return parseLocalDateTime(value);
}

DateTime? _nullableDateTime(Object? value) {
  return parseNullableLocalDateTime(value);
}
