import 'package:intl/intl.dart';

import '../models/money_models.dart';

/// The first day of [value]'s calendar month, in local time. Months are
/// local: an entry made at 02:30 on the 1st belongs to that month, not to
/// the one before (the "local month totals" fix).
DateTime monthOf(DateTime value) {
  final local = value.isUtc ? value.toLocal() : value;
  return DateTime(local.year, local.month);
}

/// [month] moved by [months]; a negative number goes back.
DateTime addMonths(DateTime month, int months) {
  return DateTime(month.year, month.month + months);
}

bool isSameMonth(DateTime a, DateTime b) {
  final first = monthOf(a);
  final second = monthOf(b);
  return first.year == second.year && first.month == second.month;
}

/// How many days [month] has.
int daysInMonth(DateTime month) {
  return DateTime(month.year, month.month + 1, 0).day;
}

int _monthKey(DateTime month) => month.year * 12 + month.month - 1;

DateTime _monthFromKey(int key) => DateTime(key ~/ 12, key % 12 + 1);

/// The category Analytics shows a spending entry under: its own, so
/// Mimi-time spending stays under Mimi, or "Uncategorized".
String analyticsCategoryOf(TransactionRecord transaction) {
  final category = (transaction.category ?? '').trim();
  return category.isEmpty ? 'Uncategorized' : category;
}

/// Real income and spending in one calendar month. Balance adjustments
/// (reconciles included), transfers, loans and investments are none of
/// these: see [TransactionRecord.countsAsIncome] and
/// [TransactionRecord.countsAsExpense].
class MonthTotals {
  const MonthTotals({
    required this.month,
    this.income = 0,
    this.expense = 0,
    this.entries = 0,
    this.spendingByCategory = const {},
  });

  /// The first day of the month.
  final DateTime month;
  final double income;
  final double expense;

  /// How many income and spending entries the month has.
  final int entries;

  /// Spending per category ([analyticsCategoryOf]).
  final Map<String, double> spendingByCategory;

  /// What was left: negative when spending was more than income.
  double get saved => income - expense;

  bool get isEmpty => entries == 0;

  double spentIn(String category) => spendingByCategory[category] ?? 0;
}

class _MonthBuilder {
  _MonthBuilder(this.month);

  final DateTime month;
  double income = 0;
  double expense = 0;
  final spending = <String, double>{};
  final entries = <TransactionRecord>[];

  void add(TransactionRecord transaction) {
    entries.add(transaction);
    if (transaction.countsAsIncome) {
      income += transaction.amount;
      return;
    }
    expense += transaction.amount;
    final category = analyticsCategoryOf(transaction);
    spending[category] = (spending[category] ?? 0) + transaction.amount;
  }

  MonthTotals build() {
    return MonthTotals(
      month: month,
      income: income,
      expense: expense,
      entries: entries.length,
      spendingByCategory: Map.unmodifiable(spending),
    );
  }
}

/// Income and spending month by month for the whole history.
///
/// Worked out in one pass when the data changes, then looked up: Analytics
/// used to filter the full history again for every figure on every build
/// (review 8.1), and with a month picker and trends that would be months
/// of history each time.
class MonthlyHistory {
  MonthlyHistory._(this._totals, this._entries)
    : _keys = (_totals.keys.toList()..sort());

  factory MonthlyHistory.fromTransactions(
    Iterable<TransactionRecord> transactions,
  ) {
    final builders = <int, _MonthBuilder>{};
    for (final transaction in transactions) {
      if (!transaction.countsAsIncome && !transaction.countsAsExpense) {
        continue;
      }
      final month = monthOf(transaction.displayDate);
      final builder = builders[_monthKey(month)] ??= _MonthBuilder(month);
      builder.add(transaction);
    }
    final totals = <int, MonthTotals>{};
    final entries = <int, List<TransactionRecord>>{};
    for (final item in builders.entries) {
      totals[item.key] = item.value.build();
      entries[item.key] = List.unmodifiable(item.value.entries);
    }
    return MonthlyHistory._(totals, entries);
  }

  final Map<int, MonthTotals> _totals;
  final Map<int, List<TransactionRecord>> _entries;
  final List<int> _keys;

  /// The earliest month with any income or spending, or null for none.
  DateTime? get firstMonth {
    return _keys.isEmpty ? null : _monthFromKey(_keys.first);
  }

  /// Every month with income or spending, oldest first.
  List<DateTime> get monthsWithData {
    return [for (final key in _keys) _monthFromKey(key)];
  }

  bool hasData(DateTime month) {
    return _totals.containsKey(_monthKey(monthOf(month)));
  }

  /// The month's totals; a month with nothing in it is all zeros.
  MonthTotals totalsFor(DateTime month) {
    final first = monthOf(month);
    return _totals[_monthKey(first)] ?? MonthTotals(month: first);
  }

  /// The month's income and spending entries.
  List<TransactionRecord> entriesIn(DateTime month) {
    return _entries[_monthKey(monthOf(month))] ?? const [];
  }

  /// [count] months ending with [last], oldest first. Months with nothing in
  /// them are there as zeros, so a chart never skips a month.
  List<MonthTotals> monthsEnding(DateTime last, int count) {
    final end = monthOf(last);
    return [
      for (var back = count - 1; back >= 0; back--)
        totalsFor(addMonths(end, -back)),
    ];
  }

  /// The month's totals counting only its first [day] days.
  MonthTotals totalsUpTo(DateTime month, int day) {
    final builder = _MonthBuilder(monthOf(month));
    for (final transaction in entriesIn(month)) {
      final date = transaction.displayDate;
      final local = date.isUtc ? date.toLocal() : date;
      if (local.day <= day) builder.add(transaction);
    }
    return builder.build();
  }

  /// The categories spent in during [months], biggest total first.
  static List<String> categoriesIn(Iterable<MonthTotals> months) {
    final totals = <String, double>{};
    for (final month in months) {
      for (final item in month.spendingByCategory.entries) {
        totals[item.key] = (totals[item.key] ?? 0) + item.value;
      }
    }
    final categories = totals.keys.toList();
    categories.sort((a, b) {
      final byAmount = totals[b]!.compareTo(totals[a]!);
      return byAmount != 0 ? byAmount : a.compareTo(b);
    });
    return categories;
  }
}

/// A month next to the month before it.
///
/// While the month is still in progress (it holds `now`), only the same
/// first days of the month before count, like for like: a part month
/// against a whole one looked like a big drop for most of every month
/// (review 4.1).
class MonthComparison {
  const MonthComparison._({
    required this.month,
    required this.previousMonth,
    required this.current,
    required this.previous,
    required this.previousDays,
  });

  factory MonthComparison.of(
    MonthlyHistory history,
    DateTime month, {
    required DateTime now,
  }) {
    final first = monthOf(month);
    final previousMonth = addMonths(first, -1);
    if (!isSameMonth(first, now)) {
      return MonthComparison._(
        month: first,
        previousMonth: previousMonth,
        current: history.totalsFor(first),
        previous: history.totalsFor(previousMonth),
        previousDays: null,
      );
    }
    final today = (now.isUtc ? now.toLocal() : now).day;
    final previousLength = daysInMonth(previousMonth);
    final days = today > previousLength ? previousLength : today;
    return MonthComparison._(
      month: first,
      previousMonth: previousMonth,
      current: history.totalsFor(first),
      previous: history.totalsUpTo(previousMonth, days),
      previousDays: days,
    );
  }

  final DateTime month;
  final DateTime previousMonth;
  final MonthTotals current;

  /// The month before: all of it, or its first [previousDays] days.
  final MonthTotals previous;

  /// How many days of the month before count, or null for all of it.
  final int? previousDays;

  /// What the change is measured against: "Nov", or "Nov 1–24" while the
  /// month is in progress.
  String get versusLabel {
    final name = DateFormat('MMM').format(previousMonth);
    final days = previousDays;
    if (days == null) return name;
    return days == 1 ? '$name 1' : '$name 1–$days';
  }

  String? get incomeChange {
    return changeVersus(current.income, previous.income, versusLabel);
  }

  String? get spendingChange {
    return changeVersus(current.expense, previous.expense, versusLabel);
  }

  String? categoryChange(String category) {
    return changeVersus(
      current.spentIn(category),
      previous.spentIn(category),
      versusLabel,
    );
  }
}

/// The whole-percent change from [before] to [now] (18 for +18%), or null
/// when there was nothing before to compare with.
int? percentChange(double now, double before) {
  if (before <= 0.005) return null;
  return ((now - before) / before * 100).round();
}

/// "+18% vs Nov", "-5% vs Nov", "Same as Nov" or "New vs Nov"; null when
/// both amounts are zero.
String? changeVersus(double now, double before, String versus) {
  if (now <= 0.005 && before <= 0.005) return null;
  final percent = percentChange(now, before);
  if (percent == null) return 'New vs $versus';
  if (percent == 0) return 'Same as $versus';
  return '${percent > 0 ? '+' : ''}$percent% vs $versus';
}

/// The first days of a month in which Analytics offers last month.
const earlyMonthDays = 7;

/// A month with fewer income and spending entries than this has "almost no
/// data" yet. The same number the health score needs.
const earlyMonthEntries = 5;

/// Whether to offer last month when Analytics opens: [now]'s month has
/// only just started, has almost nothing in it, and last month has entries.
bool shouldSuggestPreviousMonth(MonthlyHistory history, DateTime now) {
  final local = now.isUtc ? now.toLocal() : now;
  if (local.day > earlyMonthDays) return false;
  final current = monthOf(local);
  if (history.totalsFor(current).entries >= earlyMonthEntries) return false;
  return history.hasData(addMonths(current, -1));
}
