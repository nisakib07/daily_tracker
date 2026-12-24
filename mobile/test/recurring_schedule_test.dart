import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/recurring.dart';
import 'package:money_master/models/money_models.dart';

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

RecurringRule _rule({
  String id = 'rent',
  String type = 'expense',
  double amount = 15000,
  String? from = 'bkash',
  String? to,
  String? category = 'Bhara',
  String? note = 'Rent',
  RecurringFrequency frequency = RecurringFrequency.monthly,
  int every = 1,
  int? day,
  int? weekday,
  int? month,
  required DateTime starts,
  DateTime? endsOn,
  int? endAfter,
  RecurringMode mode = RecurringMode.remind,
  DateTime? pausedAt,
  DateTime? activeFrom,
}) {
  return RecurringRule(
    id: id,
    type: type,
    amount: amount,
    fromAccountId: from,
    toAccountId: to,
    category: category,
    note: note,
    frequency: frequency,
    every: every,
    dayOfMonth: day,
    weekday: weekday,
    monthOfYear: month,
    startsOn: starts,
    endsOn: endsOn,
    endAfter: endAfter,
    mode: mode,
    pausedAt: pausedAt,
    activeFrom: activeFrom ?? starts,
    createdAt: _created,
  );
}

RecurringOverview _overview(
  List<RecurringRule> rules, {
  required DateTime today,
  List<RecurringOccurrence> occurrences = const [],
  List<Account>? accounts,
}) {
  return RecurringOverview.build(
    rules: rules,
    occurrences: occurrences,
    accounts: accounts ?? [_bkash, _cash],
    today: today,
  );
}

final _uuidV5 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  group('schedule', () {
    test('day 31 falls on the last day of shorter months', () {
      final rule = _rule(day: 31, starts: DateTime(2027, 1, 1));

      expect(recurringDates(rule, through: DateTime(2027, 4, 30)).toList(), [
        DateTime(2027, 1, 31),
        DateTime(2027, 2, 28),
        DateTime(2027, 3, 31),
        DateTime(2027, 4, 30),
      ]);
      final leap = _rule(day: 31, starts: DateTime(2028, 2, 1));
      expect(recurringFirstDate(leap), DateTime(2028, 2, 29));
      // The short month doesn't move the dates after it.
      expect(recurringDate(leap, 1), DateTime(2028, 3, 31));
    });

    test('a start after the day begins the next month', () {
      final rule = _rule(day: 5, starts: DateTime(2026, 12, 24));

      expect(recurringFirstDate(rule), DateTime(2027, 1, 5));
      expect(recurringDate(rule, 1), DateTime(2027, 2, 5));
    });

    test('every 3 months', () {
      final rule = _rule(day: 10, every: 3, starts: DateTime(2026, 12, 1));

      expect(recurringDates(rule, through: DateTime(2027, 7, 1)).toList(), [
        DateTime(2026, 12, 10),
        DateTime(2027, 3, 10),
        DateTime(2027, 6, 10),
      ]);
    });

    test('every 2 weeks on Friday', () {
      // December 24, 2026 is a Thursday.
      final rule = _rule(
        frequency: RecurringFrequency.weekly,
        every: 2,
        weekday: DateTime.friday,
        starts: DateTime(2026, 12, 24),
      );

      expect(recurringDates(rule, through: DateTime(2027, 1, 31)).toList(), [
        DateTime(2026, 12, 25),
        DateTime(2027, 1, 8),
        DateTime(2027, 1, 22),
      ]);
    });

    test('yearly on February 29 is February 28 in other years', () {
      final rule = _rule(
        frequency: RecurringFrequency.yearly,
        month: 2,
        day: 29,
        starts: DateTime(2028, 1, 1),
      );

      expect(recurringDates(rule, through: DateTime(2032, 12, 31)).toList(), [
        DateTime(2028, 2, 29),
        DateTime(2029, 2, 28),
        DateTime(2030, 2, 28),
        DateTime(2031, 2, 28),
        DateTime(2032, 2, 29),
      ]);
    });

    test('a yearly date already past this year is next year', () {
      final rule = _rule(
        frequency: RecurringFrequency.yearly,
        month: 3,
        day: 14,
        starts: DateTime(2026, 12, 24),
      );

      expect(recurringFirstDate(rule), DateTime(2027, 3, 14));
    });

    test('it ends after a number of times', () {
      final rule = _rule(day: 5, endAfter: 3, starts: DateTime(2027, 1, 1));

      expect(recurringDates(rule, through: DateTime(2028, 1, 1)).toList(), [
        DateTime(2027, 1, 5),
        DateTime(2027, 2, 5),
        DateTime(2027, 3, 5),
      ]);
      expect(recurringDate(rule, 3), isNull);
    });

    test('it ends on a date', () {
      final rule = _rule(
        day: 5,
        endsOn: DateTime(2027, 3, 15),
        starts: DateTime(2027, 1, 1),
      );

      final dates = recurringDates(rule, through: DateTime(2028, 1, 1));
      expect(dates, hasLength(3));
      expect(
        recurringNextDate(rule, from: DateTime(2027, 3, 6)),
        isNull,
        reason: 'nothing is left after the last date',
      );
    });

    test('the next date skips dates already dealt with', () {
      final rule = _rule(day: 5, starts: DateTime(2027, 1, 1));

      final next = recurringNextDate(
        rule,
        from: DateTime(2027, 1, 1),
        handled: {DateTime(2027, 1, 5)},
      );

      expect(next, DateTime(2027, 2, 5));
    });

    test('the preview starts from today or the rule start', () {
      final rule = _rule(day: 5, starts: DateTime(2026, 1, 1));

      expect(recurringPreview(rule, today: DateTime(2027, 1, 6)), [
        DateTime(2027, 2, 5),
        DateTime(2027, 3, 5),
        DateTime(2027, 4, 5),
      ]);
    });
  });

  group('ids', () {
    test('an entry has the same id on every phone and every try', () {
      final id = recurringEntryId('rent', DateTime(2027, 1, 5));

      expect(id, matches(_uuidV5));
      expect(recurringEntryId('rent', DateTime(2027, 1, 5, 23, 59)), id);
      expect(recurringEntryId('rent', DateTime(2027, 2, 5)), isNot(id));
      expect(recurringEntryId('internet', DateTime(2027, 1, 5)), isNot(id));
      expect(recurringSkipId('rent', DateTime(2027, 1, 5)), isNot(id));
      expect(recurringSkipId('rent', DateTime(2027, 1, 5)), matches(_uuidV5));
    });

    test('the entry, its mutation and its transaction share the id', () {
      final rule = _rule(day: 5, starts: DateTime(2027, 1, 1));
      final entry = RecurringEntry.of(
        rule,
        DateTime(2027, 1, 5),
        now: DateTime(2027, 1, 9, 21, 30),
      );

      final mutation = recurringAddMutation(entry);

      expect(entry.id, recurringEntryId('rent', DateTime(2027, 1, 5)));
      expect(mutation.id, entry.id);
      expect(mutation.kind, 'add_recurring');
      expect(mutation.payload['occurs_on'], '2027-01-05');
      expect(recurringCreateMutation(rule).id, rule.id);
      expect(
        recurringSkipMutation('rent', DateTime(2027, 1, 5)).id,
        recurringSkipId('rent', DateTime(2027, 1, 5)),
      );
      expect(recurringMutationKinds, contains('skip_recurring'));
    });
  });

  group('entries', () {
    test('an entry is dated on its day at the time it was added', () {
      final rule = _rule(day: 5, starts: DateTime(2027, 1, 1));

      final entry = RecurringEntry.of(
        rule,
        DateTime(2027, 1, 5),
        now: DateTime(2027, 1, 9, 21, 30, 15),
      );

      expect(entry.occurredAt, DateTime(2027, 1, 5, 21, 30, 15));
      final payload = entry.toPayload();
      expect(payload['type'], 'expense');
      expect(payload['amount'], 15000);
      expect(payload['from_account_id'], 'bkash');
      expect(payload['category'], 'Bhara');
      expect(payload['note'], 'Rent');
      expect(payload['occurred_at'], endsWith('Z'));
    });

    test('a transfer is filed under Transfer', () {
      final rule = _rule(
        type: 'transfer',
        from: 'bkash',
        to: 'cash',
        category: null,
        note: 'Pocket money',
        day: 1,
        starts: DateTime(2027, 1, 1),
      );

      final entry = RecurringEntry.of(
        rule,
        DateTime(2027, 1, 1),
        now: DateTime(2027, 1, 1, 9),
      );

      expect(entry.category, 'Transfer');
      expect(entry.toAccountId, 'cash');
    });
  });

  group('what is due', () {
    final today = DateTime(2027, 1, 7);

    test('a reminder is due on its day and stays due until dealt with', () {
      final rent = _rule(day: 5, starts: DateTime(2026, 12, 1));

      final overview = _overview([rent], today: today);

      expect(overview.reminders.map((item) => item.date), [
        DateTime(2026, 12, 5),
        DateTime(2027, 1, 5),
      ]);
      expect(overview.automatic, isEmpty);
      final state = overview.stateOf('rent')!;
      expect(state.runs, isTrue);
      expect(state.nextDate, DateTime(2026, 12, 5));
    });

    test('dates already added or skipped are not due', () {
      final rent = _rule(day: 5, starts: DateTime(2026, 12, 1));

      final overview = _overview(
        [rent],
        today: today,
        occurrences: [
          RecurringOccurrence(
            ruleId: 'rent',
            occursOn: DateTime(2026, 12, 5),
            skipped: false,
          ),
          RecurringOccurrence(
            ruleId: 'rent',
            occursOn: DateTime(2027, 1, 5),
            skipped: true,
          ),
        ],
      );

      expect(overview.reminders, isEmpty);
      expect(overview.stateOf('rent')!.nextDate, DateTime(2027, 2, 5));
    });

    test('automatic ones are listed to add, oldest first', () {
      final dps = _rule(
        id: 'dps',
        note: 'DPS',
        day: 7,
        mode: RecurringMode.auto,
        starts: DateTime(2026, 12, 1),
      );

      final overview = _overview([dps], today: today);

      expect(overview.automatic.map((item) => item.date), [
        DateTime(2026, 12, 7),
        DateTime(2027, 1, 7),
      ]);
      expect(overview.reminders, isEmpty);
      expect(overview.hasBacklog, isFalse);
    });

    test('nothing before its active-from date is due', () {
      final rent = _rule(
        day: 5,
        starts: DateTime(2026, 12, 1),
        activeFrom: DateTime(2027, 1, 6),
      );

      final overview = _overview([rent], today: today);

      expect(overview.reminders, isEmpty);
      expect(overview.stateOf('rent')!.nextDate, DateTime(2027, 2, 5));
    });

    test('a paused one is not due', () {
      final rent = _rule(
        day: 5,
        starts: DateTime(2026, 12, 1),
        pausedAt: DateTime(2026, 12, 20),
      );

      final overview = _overview([rent], today: today);

      expect(overview.reminders, isEmpty);
      expect(overview.stateOf('rent')!.block, RecurringBlock.paused);
    });

    test('an archived account pauses it and says which', () {
      final rent = _rule(day: 5, starts: DateTime(2026, 12, 1));
      final archived = Account(
        id: 'bkash',
        name: 'bKash',
        type: 'wallet',
        createdAt: _created,
        archivedAt: DateTime(2027, 1, 1),
      );

      final overview = _overview(
        [rent],
        today: today,
        accounts: [archived, _cash],
      );

      final state = overview.stateOf('rent')!;
      expect(state.block, RecurringBlock.archivedAccount);
      expect(state.blockingAccountName, 'bKash');
      expect(state.runs, isFalse);
      expect(overview.reminders, isEmpty);
    });

    test('a deleted account pauses it', () {
      final rent = _rule(day: 5, starts: DateTime(2026, 12, 1));

      final overview = _overview([rent], today: today, accounts: [_cash]);

      expect(overview.stateOf('rent')!.block, RecurringBlock.missingAccount);
      expect(overview.reminders, isEmpty);
    });

    test('a finished one is ended and listed last', () {
      final once = _rule(
        id: 'once',
        note: 'Fee',
        day: 1,
        endAfter: 1,
        starts: DateTime(2026, 12, 1),
      );
      final rent = _rule(day: 5, starts: DateTime(2027, 1, 6));

      final overview = _overview(
        [once, rent],
        today: today,
        occurrences: [
          RecurringOccurrence(
            ruleId: 'once',
            occursOn: DateTime(2026, 12, 1),
            skipped: false,
          ),
        ],
      );

      expect(overview.stateOf('once')!.ended, isTrue);
      expect(overview.rules.map((state) => state.rule.id), ['rent', 'once']);
    });

    test('more than 12 automatic entries waiting is a backlog', () {
      final weekly = _rule(
        id: 'bazar',
        note: 'Bazar',
        frequency: RecurringFrequency.weekly,
        weekday: DateTime.thursday,
        mode: RecurringMode.auto,
        starts: DateTime(2026, 10, 1),
      );

      final overview = _overview([weekly], today: today);

      expect(overview.automatic.length, greaterThan(recurringBacklogLimit));
      expect(overview.hasBacklog, isTrue);
    });
  });

  group('changing a rule', () {
    final today = DateTime(2027, 1, 7);

    test('resuming starts from today, with nothing caught up', () {
      final rent = _rule(day: 5, starts: DateTime(2026, 6, 1));

      final from = recurringActiveFrom(rule: rent, today: today, resumed: true);

      expect(from, today);
    });

    test('a new schedule after a date was dealt with starts tomorrow', () {
      final rent = _rule(day: 10, starts: DateTime(2026, 6, 1));

      expect(
        recurringActiveFrom(
          rule: rent,
          today: today,
          scheduleChanged: true,
          anyHandled: true,
        ),
        DateTime(2027, 1, 8),
      );
      expect(
        recurringActiveFrom(rule: rent, today: today, scheduleChanged: true),
        DateTime(2026, 6, 1),
      );
    });

    test('only date changes count as a new schedule', () {
      final rent = _rule(day: 5, starts: DateTime(2026, 6, 1));

      expect(
        recurringScheduleChanged(rent, rent.copyWith(amount: 16000)),
        isFalse,
      );
      expect(
        recurringScheduleChanged(
          rent,
          _rule(day: 10, starts: DateTime(2026, 6, 1)),
        ),
        isTrue,
      );
    });
  });

  group('words', () {
    test('schedules read as sentences', () {
      expect(
        describeRecurringSchedule(_rule(day: 5, starts: DateTime(2027))),
        'Monthly on the 5th',
      );
      expect(
        describeRecurringSchedule(_rule(day: 31, starts: DateTime(2027))),
        'Monthly on the last day',
      );
      expect(
        describeRecurringSchedule(
          _rule(day: 1, every: 3, starts: DateTime(2027)),
        ),
        'Every 3 months on the 1st',
      );
      expect(
        describeRecurringSchedule(
          _rule(
            frequency: RecurringFrequency.weekly,
            every: 2,
            weekday: DateTime.friday,
            starts: DateTime(2027),
          ),
        ),
        'Every 2 weeks on Friday',
      );
      expect(
        describeRecurringSchedule(
          _rule(
            frequency: RecurringFrequency.yearly,
            month: 3,
            day: 14,
            starts: DateTime(2027),
          ),
        ),
        'Yearly on 14 March',
      );
      expect(
        describeRecurringEnd(
          _rule(day: 5, endAfter: 12, starts: DateTime(2027)),
        ),
        '12 times',
      );
      const ordinals = {
        1: '1st',
        2: '2nd',
        3: '3rd',
        4: '4th',
        11: '11th',
        12: '12th',
        13: '13th',
        21: '21st',
        22: '22nd',
        23: '23rd',
        31: '31st',
      };
      for (final entry in ordinals.entries) {
        expect(ordinalDay(entry.key), entry.value);
      }
    });

    test('dates near today are named', () {
      final today = DateTime(2027, 1, 7);

      expect(recurringDateLabel(DateTime(2027, 1, 7), today), 'Today');
      expect(recurringDateLabel(DateTime(2027, 1, 6), today), 'Yesterday');
      expect(recurringDateLabel(DateTime(2027, 1, 8), today), 'Tomorrow');
      expect(recurringDateLabel(DateTime(2027, 1, 15), today), 'Fri, Jan 15');
    });
  });

  group('stored rules', () {
    test('a rule reads back as it was saved', () {
      final rule = _rule(
        day: 31,
        every: 2,
        endsOn: DateTime(2028, 12, 31),
        mode: RecurringMode.auto,
        pausedAt: DateTime.utc(2027, 1, 2, 3),
        activeFrom: DateTime(2027, 1, 6),
        starts: DateTime(2026, 12, 1),
      );

      final json = rule.toJson();
      final read = RecurringRule.fromJson(json);

      expect(json['starts_on'], '2026-12-01');
      expect(json['active_from'], '2027-01-06');
      expect(json['paused'], isTrue);
      expect(read.id, 'rent');
      expect(read.type, 'expense');
      expect(read.amount, 15000);
      expect(read.fromAccountId, 'bkash');
      expect(read.category, 'Bhara');
      expect(read.note, 'Rent');
      expect(read.frequency, RecurringFrequency.monthly);
      expect(read.every, 2);
      expect(read.dayOfMonth, 31);
      expect(read.startsOn, DateTime(2026, 12, 1));
      expect(read.endsOn, DateTime(2028, 12, 31));
      expect(read.mode, RecurringMode.auto);
      expect(read.paused, isTrue);
      expect(read.activeFrom, DateTime(2027, 1, 6));
    });

    test('an occurrence reads back as it was saved', () {
      final occurrence = RecurringOccurrence(
        ruleId: 'rent',
        occursOn: DateTime(2027, 1, 5),
        skipped: true,
      );

      final read = RecurringOccurrence.fromJson(occurrence.toJson());

      expect(read.ruleId, 'rent');
      expect(read.occursOn, DateTime(2027, 1, 5));
      expect(read.skipped, isTrue);
    });
  });
}
