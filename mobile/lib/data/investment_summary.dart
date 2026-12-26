import '../core/date_times.dart';
import '../core/formatters.dart';
import '../models/money_models.dart';

/// One investment worked out from its entries: what went in, what came
/// back, its history and, for an active one with a current value, an
/// estimated profit or loss. Investment entries are never income or
/// spending, and the current value never changes an account balance.
class InvestmentSummary {
  const InvestmentSummary._({
    required this.investment,
    required this.history,
    required this.totalInvested,
    required this.totalReturned,
  });

  /// [investment] with its entries among [transactions].
  factory InvestmentSummary.of(
    Investment investment,
    Iterable<TransactionRecord> transactions,
  ) {
    final history = [
      for (final transaction in transactions)
        if (transaction.investmentId == investment.id &&
            _investmentTypes.contains(transaction.type))
          transaction,
    ]..sort(_newestFirst);
    var invested = 0.0;
    var returned = 0.0;
    for (final entry in history) {
      if (entry.type == 'invest') invested += entry.amount;
      if (entry.type == 'invest_return') returned += entry.amount;
    }
    return InvestmentSummary._(
      investment: investment,
      history: history,
      totalInvested: invested,
      totalReturned: returned,
    );
  }

  final Investment investment;

  /// Every invest, add-funds and return entry, newest first.
  final List<TransactionRecord> history;

  /// Every invest entry added up: the first one and the funds added later.
  final double totalInvested;

  /// Every return added up.
  final double totalReturned;

  bool get active => investment.active;

  /// Put in minus got back. Below 0 once more came back than went in.
  double get netInvested => totalInvested - totalReturned;

  /// Put in and not back yet. For an active investment this is money still
  /// invested, not a loss.
  double get stillInvested => netInvested > 0 ? netInvested : 0;

  /// Got back minus put in. Only a real profit or loss once it's closed.
  double get profitLoss => totalReturned - totalInvested;

  double get roi => totalInvested <= 0 ? 0 : profitLoss / totalInvested * 100;

  /// The oldest invest entry: the money it was opened with. Null without
  /// any.
  TransactionRecord? get openingEntry {
    for (final entry in history.reversed) {
      if (entry.type == 'invest') return entry;
    }
    return null;
  }

  /// The day money first went in.
  DateTime? get firstFunded => openingEntry?.displayDate;

  /// The newest return. A closed investment closed with it, unless it was
  /// closed from its menu later (the closing day itself isn't stored).
  DateTime? get lastReturn {
    for (final entry in history) {
      if (entry.type == 'invest_return') return entry.displayDate;
    }
    return null;
  }

  /// What the user typed it's worth, compared with what went in, for an
  /// active investment with a value. Null otherwise: a closed one has its
  /// real profit or loss instead.
  InvestmentEstimate? get estimate {
    final value = investment.currentValue;
    final asOf = investment.valueAsOf;
    if (!active || value == null || asOf == null) return null;
    return InvestmentEstimate.of(value: value, asOf: asOf, history: history);
  }

  /// What an entry is called in the history: the first deposit, more money
  /// added later, or a return.
  String entryTitle(TransactionRecord entry) {
    if (entry.type == 'invest_return') return 'Return';
    return entry.id == openingEntry?.id ? 'Invested' : 'Added funds';
  }
}

/// An estimated profit or loss: a value the user typed for a day, against
/// the money put in (minus what came back) up to that day. Entries dated
/// after it aren't counted, so a deposit made since doesn't show as a loss
/// until the value is updated.
class InvestmentEstimate {
  const InvestmentEstimate({
    required this.value,
    required this.asOf,
    required this.netPutIn,
    required this.laterEntries,
  });

  factory InvestmentEstimate.of({
    required double value,
    required DateTime asOf,
    required Iterable<TransactionRecord> history,
  }) {
    final day = dateOnly(asOf);
    var netPutIn = 0.0;
    var later = 0;
    for (final entry in history) {
      if (dateOnly(entry.displayDate).isAfter(day)) {
        later++;
        continue;
      }
      if (entry.type == 'invest') netPutIn += entry.amount;
      if (entry.type == 'invest_return') netPutIn -= entry.amount;
    }
    return InvestmentEstimate(
      value: value,
      asOf: day,
      netPutIn: netPutIn,
      laterEntries: later,
    );
  }

  final double value;

  /// The day [value] is from.
  final DateTime asOf;

  /// Put in minus got back, by the end of [asOf].
  final double netPutIn;

  /// How many entries are dated after [asOf], so aren't in this estimate.
  final int laterEntries;

  /// [value] minus [netPutIn].
  double get profitLoss => value - netPutIn;

  /// Whether it's a gain (or exactly even), to the paisa.
  bool get gain => (profitLoss * 100).round() >= 0;

  /// [profitLoss] as a percentage of [netPutIn]. Null when nothing (or less
  /// than nothing) is still put in, where a percentage means nothing.
  double? get percent => netPutIn > 0 ? profitLoss / netPutIn * 100 : null;
}

/// "+৳2,000 (+3.3%)", or "-৳500 (-1.2%)"; without a percentage when there
/// isn't one.
String formatEstimate(InvestmentEstimate estimate) {
  final money = formatSignedMoney(estimate.profitLoss);
  final percent = estimate.percent;
  if (percent == null) return money;
  return '$money (${formatSignedPercent(percent)})';
}

/// "+৳2,000", "-৳500" or "৳0".
String formatSignedMoney(double amount) {
  final paisa = (amount * 100).round();
  if (paisa == 0) return formatMoney(0);
  return '${paisa > 0 ? '+' : '-'}${formatMoney(amount.abs())}';
}

/// "+3.3%", "-1.2%" or "0.0%".
String formatSignedPercent(double percent) {
  final text = percent.abs().toStringAsFixed(1);
  if (text == '0.0') return '0.0%';
  return '${percent > 0 ? '+' : '-'}$text%';
}

const _investmentTypes = {'invest', 'invest_return'};

int _newestFirst(TransactionRecord a, TransactionRecord b) {
  final byDate = b.occurredAt.compareTo(a.occurredAt);
  if (byDate != 0) return byDate;
  return b.createdAt.compareTo(a.createdAt);
}
