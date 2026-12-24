import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../core/date_times.dart';
import '../core/formatters.dart';
import '../models/money_models.dart';

/// Recurring entries (scripts/010_recurring.sql): when each one happens,
/// which dates are due, and the entries they add. Pure Dart, so it's the
/// same on every phone and easy to test. Every date here is a local
/// calendar day at midnight.

/// Namespace of the ids recurring entries get (UUID v5). Never change it:
/// an entry added before the change would be added again under a new id.
const recurringIdNamespace = 'c8d3b6f2-5a41-4f0e-9e2b-7d6a1c4e9b30';

/// The mutation id (and so the transaction id, see scripts/004) of the
/// entry [ruleId] adds on [date]. The same on every phone and every try,
/// so a date is never added twice: the server ignores a mutation id it
/// has seen, and the offline queue keeps one copy.
String recurringEntryId(String ruleId, DateTime date) {
  return const Uuid().v5(
    recurringIdNamespace,
    '$ruleId:${toSupabaseDate(date)}',
  );
}

/// The mutation id of skipping [date] of [ruleId].
String recurringSkipId(String ruleId, DateTime date) {
  return const Uuid().v5(
    recurringIdNamespace,
    'skip:$ruleId:${toSupabaseDate(date)}',
  );
}

/// More automatic entries than this waiting at once (after weeks away, or
/// a rule that started long ago) are not added until the user says so.
const recurringBacklogLimit = 12;

/// Safety stop for walking a schedule: weekly for almost 200 years.
const _maxDates = 10000;

/// [day] of [month] in [year], or that month's last day when it's shorter
/// (day 31 in April is April 30). [month] may run past 12.
DateTime _dayIn(int year, int month, int day) {
  final first = DateTime(year, month);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, day > last ? last : day);
}

int _dayOfMonth(RecurringRule rule) =>
    (rule.dayOfMonth ?? rule.startsOn.day).clamp(1, 31);

/// The first date on [rule]'s schedule on or after its start.
DateTime recurringFirstDate(RecurringRule rule) {
  final start = dateOnly(rule.startsOn);
  switch (rule.frequency) {
    case RecurringFrequency.monthly:
      final day = _dayOfMonth(rule);
      final date = _dayIn(start.year, start.month, day);
      return date.isBefore(start)
          ? _dayIn(start.year, start.month + 1, day)
          : date;
    case RecurringFrequency.weekly:
      final weekday = (rule.weekday ?? start.weekday).clamp(1, 7);
      return DateTime(
        start.year,
        start.month,
        start.day + (weekday - start.weekday) % 7,
      );
    case RecurringFrequency.yearly:
      final month = (rule.monthOfYear ?? start.month).clamp(1, 12);
      final day = _dayOfMonth(rule);
      final date = _dayIn(start.year, month, day);
      return date.isBefore(start) ? _dayIn(start.year + 1, month, day) : date;
  }
}

/// The date [index] on [rule]'s schedule (0 is the first), or null when
/// the rule has ended by then.
DateTime? recurringDate(RecurringRule rule, int index) {
  if (index < 0) return null;
  final endAfter = rule.endAfter;
  if (endAfter != null && index >= endAfter) return null;
  final first = recurringFirstDate(rule);
  final step = rule.every < 1 ? 1 : rule.every;
  final date = switch (rule.frequency) {
    RecurringFrequency.monthly => _dayIn(
      first.year,
      first.month + index * step,
      _dayOfMonth(rule),
    ),
    RecurringFrequency.weekly => DateTime(
      first.year,
      first.month,
      first.day + 7 * step * index,
    ),
    RecurringFrequency.yearly => _dayIn(
      first.year + index * step,
      first.month,
      _dayOfMonth(rule),
    ),
  };
  final endsOn = rule.endsOn;
  if (endsOn != null && date.isAfter(dateOnly(endsOn))) return null;
  return date;
}

/// [rule]'s dates from [from] (or its first) through [through].
Iterable<DateTime> recurringDates(
  RecurringRule rule, {
  DateTime? from,
  required DateTime through,
}) sync* {
  final last = dateOnly(through);
  final earliest = from == null ? null : dateOnly(from);
  for (var index = 0; index < _maxDates; index++) {
    final date = recurringDate(rule, index);
    if (date == null || date.isAfter(last)) return;
    if (earliest != null && date.isBefore(earliest)) continue;
    yield date;
  }
}

/// The first date of [rule] from [from] on that isn't in [handled], or
/// null when it has ended.
DateTime? recurringNextDate(
  RecurringRule rule, {
  required DateTime from,
  Set<DateTime> handled = const {},
}) {
  final earliest = dateOnly(from);
  for (var index = 0; index < _maxDates; index++) {
    final date = recurringDate(rule, index);
    if (date == null) return null;
    if (date.isBefore(earliest) || handled.contains(date)) continue;
    return date;
  }
  return null;
}

/// The next few dates of a rule being set up, for the form's preview.
List<DateTime> recurringPreview(
  RecurringRule rule, {
  required DateTime today,
  int count = 3,
}) {
  final from = dateOnly(rule.activeFrom).isAfter(dateOnly(today))
      ? rule.activeFrom
      : today;
  final dates = <DateTime>[];
  for (var index = 0; index < _maxDates && dates.length < count; index++) {
    final date = recurringDate(rule, index);
    if (date == null) break;
    if (date.isBefore(dateOnly(from))) continue;
    dates.add(date);
  }
  return dates;
}

/// A date of a rule that's due: today or overdue, and not dealt with yet.
class RecurringDue {
  const RecurringDue(this.rule, this.date);

  final RecurringRule rule;
  final DateTime date;

  /// The same date of the same rule, on every phone.
  String get key => '${rule.id}:${toSupabaseDate(date)}';
}

/// Why a rule isn't adding or asking right now.
enum RecurringBlock { none, paused, archivedAccount, missingAccount }

/// One rule as the Recurring screen shows it.
class RecurringRuleState {
  const RecurringRuleState({
    required this.rule,
    required this.block,
    required this.nextDate,
    required this.dueDates,
    this.blockingAccountName,
  });

  final RecurringRule rule;
  final RecurringBlock block;

  /// Its first date not dealt with yet (today or before when it's due), or
  /// null when it has ended.
  final DateTime? nextDate;

  /// Dates due now (today or before), oldest first.
  final List<DateTime> dueDates;

  /// The archived account that paused it.
  final String? blockingAccountName;

  bool get ended => nextDate == null;

  bool get runs => block == RecurringBlock.none && !ended;
}

/// Every rule's state, and what's due, worked out once per snapshot.
class RecurringOverview {
  RecurringOverview._({
    required this.rules,
    required this.reminders,
    required this.automatic,
  });

  /// No rules (or no table yet).
  static final empty = RecurringOverview._(
    rules: const [],
    reminders: const [],
    automatic: const [],
  );

  factory RecurringOverview.build({
    required List<RecurringRule> rules,
    required List<RecurringOccurrence> occurrences,
    required List<Account> accounts,
    required DateTime today,
  }) {
    if (rules.isEmpty) return empty;
    final day = dateOnly(today);
    final handled = recurringHandledDates(occurrences);
    final accountsById = {for (final account in accounts) account.id: account};
    final states = <RecurringRuleState>[];
    final reminders = <RecurringDue>[];
    final automatic = <RecurringDue>[];

    for (final rule in rules) {
      var block = RecurringBlock.none;
      String? blockingName;
      for (final id in rule.accountIds) {
        final account = accountsById[id];
        if (account == null) {
          block = RecurringBlock.missingAccount;
        } else if (account.archived && block == RecurringBlock.none) {
          block = RecurringBlock.archivedAccount;
          blockingName = account.name;
        }
      }
      if (block == RecurringBlock.none && rule.paused) {
        block = RecurringBlock.paused;
      }

      final done = handled[rule.id] ?? const <DateTime>{};
      final next = recurringNextDate(
        rule,
        from: rule.activeFrom,
        handled: done,
      );
      final due = <DateTime>[];
      if (block == RecurringBlock.none && next != null && !next.isAfter(day)) {
        for (final date in recurringDates(
          rule,
          from: rule.activeFrom,
          through: day,
        )) {
          if (!done.contains(date)) due.add(date);
        }
      }
      states.add(
        RecurringRuleState(
          rule: rule,
          block: block,
          nextDate: next,
          dueDates: due,
          blockingAccountName: blockingName,
        ),
      );
      final list = rule.mode == RecurringMode.auto ? automatic : reminders;
      for (final date in due) {
        list.add(RecurringDue(rule, date));
      }
    }

    int byDate(RecurringDue a, RecurringDue b) {
      final dates = a.date.compareTo(b.date);
      return dates != 0 ? dates : a.rule.title.compareTo(b.rule.title);
    }

    reminders.sort(byDate);
    automatic.sort(byDate);
    states.sort((a, b) {
      // Running ones first, soonest first; then paused; then ended.
      int rank(RecurringRuleState state) => state.ended
          ? 2
          : state.block == RecurringBlock.none
          ? 0
          : 1;
      final ranks = rank(a).compareTo(rank(b));
      if (ranks != 0) return ranks;
      final aDate = a.nextDate, bDate = b.nextDate;
      if (aDate != null && bDate != null && aDate != bDate) {
        return aDate.compareTo(bDate);
      }
      return a.rule.title.toLowerCase().compareTo(b.rule.title.toLowerCase());
    });
    return RecurringOverview._(
      rules: states,
      reminders: reminders,
      automatic: automatic,
    );
  }

  /// Every rule, running ones first by their next date.
  final List<RecurringRuleState> rules;

  /// Remind-mode dates due today or overdue, oldest first.
  final List<RecurringDue> reminders;

  /// Automatic dates due today or missed, oldest first, not added yet.
  final List<RecurringDue> automatic;

  /// Too many automatic entries are waiting to add them without asking.
  bool get hasBacklog => automatic.length > recurringBacklogLimit;

  RecurringRuleState? stateOf(String ruleId) {
    for (final state in rules) {
      if (state.rule.id == ruleId) return state;
    }
    return null;
  }
}

/// Dates already added or skipped, by rule.
Map<String, Set<DateTime>> recurringHandledDates(
  Iterable<RecurringOccurrence> occurrences,
) {
  final handled = <String, Set<DateTime>>{};
  for (final occurrence in occurrences) {
    handled
        .putIfAbsent(occurrence.ruleId, () => <DateTime>{})
        .add(dateOnly(occurrence.occursOn));
  }
  return handled;
}

/// The entry a rule adds on a date: what add_recurring sends.
class RecurringEntry {
  const RecurringEntry({
    required this.ruleId,
    required this.date,
    required this.type,
    required this.amount,
    required this.occurredAt,
    this.fromAccountId,
    this.toAccountId,
    this.category,
    this.note,
  });

  /// [rule]'s entry for [date] as the rule has it, at [now]'s time of day
  /// (so a few added together keep their order in Activity).
  factory RecurringEntry.of(
    RecurringRule rule,
    DateTime date, {
    required DateTime now,
  }) {
    return RecurringEntry(
      ruleId: rule.id,
      date: dateOnly(date),
      type: rule.type,
      amount: rule.amount,
      fromAccountId: rule.fromAccountId,
      toAccountId: rule.toAccountId,
      category: rule.isTransfer ? 'Transfer' : rule.category,
      note: rule.note,
      occurredAt: DateTime(
        date.year,
        date.month,
        date.day,
        now.hour,
        now.minute,
        now.second,
      ),
    );
  }

  final String ruleId;

  /// The rule's date this entry is for.
  final DateTime date;
  final String type;
  final double amount;
  final String? fromAccountId;
  final String? toAccountId;
  final String? category;
  final String? note;

  /// When the money moved: the transaction's date.
  final DateTime occurredAt;

  /// The mutation id, and so the transaction's id.
  String get id => recurringEntryId(ruleId, date);

  Map<String, dynamic> toPayload() {
    return {
      'rule_id': ruleId,
      'occurs_on': toSupabaseDate(date),
      'type': type,
      'amount': amount,
      'from_account_id': fromAccountId,
      'to_account_id': toAccountId,
      'category': category,
      'note': note,
      'occurred_at': toSupabaseTimestamp(occurredAt),
    };
  }
}

/// A recurring change as apply_money_mutation takes it. [id] is the
/// mutation id when it has to be a given one (null: a new random one).
typedef RecurringMutation = ({
  String kind,
  String? id,
  Map<String, dynamic> payload,
});

/// Adds [rule]; the rule's id is the mutation id.
RecurringMutation recurringCreateMutation(RecurringRule rule) => (
  kind: 'create_recurring_rule',
  id: rule.id,
  payload: rule.toPayload(),
);

/// Saves every value of [rule].
RecurringMutation recurringUpdateMutation(RecurringRule rule) => (
  kind: 'update_recurring_rule',
  id: null,
  payload: {'rule_id': rule.id, ...rule.toPayload()},
);

RecurringMutation recurringDeleteMutation(String ruleId) => (
  kind: 'delete_recurring_rule',
  id: null,
  payload: {'rule_id': ruleId},
);

/// Adds [entry] under its own id ([RecurringEntry.id]).
RecurringMutation recurringAddMutation(RecurringEntry entry) => (
  kind: 'add_recurring',
  id: entry.id,
  payload: entry.toPayload(),
);

RecurringMutation recurringSkipMutation(String ruleId, DateTime date) => (
  kind: 'skip_recurring',
  id: recurringSkipId(ruleId, date),
  payload: {'rule_id': ruleId, 'occurs_on': toSupabaseDate(date)},
);

/// The mutation kinds above.
const recurringMutationKinds = {
  'create_recurring_rule',
  'update_recurring_rule',
  'delete_recurring_rule',
  'add_recurring',
  'skip_recurring',
};

/// Where a rule's dates start once it's resumed or its schedule changed:
/// nothing before it is added or asked about, so nothing is caught up
/// twice. Resumed: from today. Schedule changed after a date was already
/// dealt with: from tomorrow, so this month's rent paid on the 5th isn't
/// due again because the day moved to the 10th. A rule with no date dealt
/// with yet keeps its start.
DateTime recurringActiveFrom({
  required RecurringRule rule,
  required DateTime today,
  bool resumed = false,
  bool scheduleChanged = false,
  bool anyHandled = false,
}) {
  final start = dateOnly(rule.startsOn);
  final day = dateOnly(today);
  DateTime later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;
  if (scheduleChanged && anyHandled) {
    return later(start, DateTime(day.year, day.month, day.day + 1));
  }
  if (scheduleChanged) return start;
  if (resumed) return later(dateOnly(rule.activeFrom), later(start, day));
  return dateOnly(rule.activeFrom);
}

/// Whether [a] and [b] fall on different dates.
bool recurringScheduleChanged(RecurringRule a, RecurringRule b) {
  return a.frequency != b.frequency ||
      a.every != b.every ||
      a.dayOfMonth != b.dayOfMonth ||
      a.weekday != b.weekday ||
      a.monthOfYear != b.monthOfYear ||
      dateOnly(a.startsOn) != dateOnly(b.startsOn);
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// "Monday" for 1 ... "Sunday" for 7.
String weekdayName(int weekday) => _weekdays[(weekday - 1).clamp(0, 6)];

/// "1st", "2nd", "23rd", "11th".
String ordinalDay(int day) {
  final teen = day % 100 >= 11 && day % 100 <= 13;
  final suffix = teen
      ? 'th'
      : switch (day % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$day$suffix';
}

/// "Monthly on the 5th", "Every 3 months on the last day", "Every 2 weeks
/// on Friday", "Yearly on 14 March".
String describeRecurringSchedule(RecurringRule rule) {
  final every = rule.every < 1 ? 1 : rule.every;
  final day = _dayOfMonth(rule);
  final dayText = day == 31 ? 'the last day' : 'the ${ordinalDay(day)}';
  switch (rule.frequency) {
    case RecurringFrequency.monthly:
      return every == 1
          ? 'Monthly on $dayText'
          : 'Every $every months on $dayText';
    case RecurringFrequency.weekly:
      final name = weekdayName(rule.weekday ?? rule.startsOn.weekday);
      return every == 1 ? 'Weekly on $name' : 'Every $every weeks on $name';
    case RecurringFrequency.yearly:
      final month = DateFormat(
        'MMMM',
      ).format(DateTime(2000, rule.monthOfYear ?? rule.startsOn.month));
      final date = day >= 29 && (rule.monthOfYear ?? 0) == 2
          ? 'the last day of February'
          : '$day $month';
      return every == 1 ? 'Yearly on $date' : 'Every $every years on $date';
  }
}

/// "Until 5 Dec 2027", "12 times", or empty when it never ends.
String describeRecurringEnd(RecurringRule rule) {
  final endsOn = rule.endsOn;
  if (endsOn != null) return 'Until ${DateFormat('d MMM yyyy').format(endsOn)}';
  final times = rule.endAfter;
  if (times != null) return times == 1 ? 'Once' : '$times times';
  return '';
}

/// "Today", "Yesterday", "Tomorrow", "Fri, Dec 5", or "Fri, Dec 5, 2025"
/// in another year.
String recurringDateLabel(DateTime date, DateTime today) {
  final day = dateOnly(date);
  final now = dateOnly(today);
  final difference = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (difference == 0) return 'Today';
  if (difference == -1) return 'Yesterday';
  if (difference == 1) return 'Tomorrow';
  return day.year == now.year
      ? DateFormat('EEE, MMM d').format(day)
      : DateFormat('EEE, MMM d, yyyy').format(day);
}

/// "Rent ৳15,000" for a summary of entries added.
String recurringEntryLabel(RecurringRule rule, double amount) {
  return '${rule.title} ${formatMoney(amount)}';
}
