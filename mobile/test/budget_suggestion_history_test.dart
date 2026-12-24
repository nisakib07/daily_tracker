import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/budget_advisor.dart';
import 'package:money_master/models/money_models.dart';

void main() {
  group('suggestBudgets with little history or fixed costs', () {
    test('under a month, rent and salary paid once are not scaled up', () {
      final suggestion = suggestBudgets(
        transactions: [
          _ago('salary', 'income', 40000, 20, 'Salary'),
          _ago('rent', 'expense', 15000, 18, 'Rent'),
          for (var day = 1; day <= 20; day++)
            _ago('food-$day', 'expense', 300, day, 'Food'),
        ],
      );

      expect(suggestion.hasEnoughData, isTrue);
      // Food is bought every day, so 20 days of it is scaled to a month
      // (6000 -> 9000). Rent paid once stays one rent, not one and a half.
      expect(suggestion.amounts, {'Rent': 15000, 'Food': 9000});
      expect(suggestion.summary, contains('Based on 20 days'));
      expect(suggestion.summary, contains('already keep you'));
    });

    test('rent is kept and only the rest is cut', () {
      final suggestion = suggestBudgets(
        transactions: [
          _ago('salary', 'income', 30000, 25, 'Salary'),
          _ago('rent', 'expense', 15000, 20, 'House Rent'),
          for (var day = 1; day <= 30; day++)
            _ago('food-$day', 'expense', 500, day, 'Food'),
        ],
      );

      // Target spending is 24000. Rent takes 15000 of it, so food gets
      // the other 9000 instead of both being cut by the same share.
      expect(suggestion.amounts, {'House Rent': 15000, 'Food': 9000});
      expect(suggestion.summary, contains('capping total spending'));
      expect(suggestion.summary, contains('House Rent stays as it is'));
    });

    test('no category is cut by more than half', () {
      final suggestion = suggestBudgets(
        transactions: [
          _ago('salary', 'income', 20000, 25, 'Salary'),
          _ago('rent', 'expense', 15000, 20, 'Rent'),
          for (var day = 1; day <= 30; day++)
            _ago('food-$day', 'expense', 500, day, 'Food'),
        ],
      );

      expect(suggestion.amounts, {'Rent': 15000, 'Food': 7500});
      expect(suggestion.summary, contains('more than half'));
    });

    test('fixed costs are told apart by whole words', () {
      expect(isFixedCostCategory('Rent'), isTrue);
      expect(isFixedCostCategory('Electricity bill'), isTrue);
      expect(isFixedCostCategory('School fees'), isTrue);
      expect(isFixedCostCategory('Bills'), isTrue);
      expect(isFixedCostCategory('Food'), isFalse);
      expect(isFixedCostCategory('Parenting'), isFalse);
      expect(isFixedCostCategory('Gaming'), isFalse);
    });

    test('a Banglish rent is kept like an English one', () {
      final suggestion = suggestBudgets(
        transactions: [
          _ago('salary', 'income', 30000, 25, 'Beton'),
          _ago('rent', 'expense', 15000, 20, 'Basha bhara'),
          for (var day = 1; day <= 30; day++)
            _ago('food-$day', 'expense', 500, day, 'Bazar'),
        ],
      );

      expect(suggestion.amounts, {'Basha bhara': 15000, 'Bazar': 9000});
      expect(suggestion.summary, contains('Basha bhara stays as it is'));
    });

    test('a recurring expense is kept whatever its name', () {
      final transactions = [
        _ago('salary', 'income', 30000, 25, 'Salary'),
        _ago('flat', 'expense', 15000, 20, 'Flat'),
        for (var day = 1; day <= 30; day++)
          _ago('food-$day', 'expense', 500, day, 'Food'),
      ];

      final plain = suggestBudgets(transactions: transactions);
      final recurring = suggestBudgets(
        transactions: transactions,
        fixedCategories: {'Flat'},
      );

      expect(plain.amounts['Flat'], lessThan(15000));
      expect(recurring.amounts, {'Flat': 15000, 'Food': 9000});
    });
  });

  group('fixed costs in Banglish and Bangla', () {
    test('rent', () {
      _expectFixedCost(true, [
        'Bhara',
        'Basha bhara',
        'basha vara',
        'Basa vhara',
        'Bashabhara',
        'Ghor Bhara',
        'ভাড়া',
        'বাসা ভাড়া',
        'বাসাভাড়া',
        'ভাড়ার টাকা',
        'বাসাভাড়ার খরচ',
      ]);
    });

    test('bills and utilities', () {
      _expectFixedCost(true, [
        'Bidyut',
        'BIDDUT',
        'Current bill',
        'Current',
        'বিদ্যুৎ',
        'বিদ্যুৎ বিল',
        'বিদ্যুতের বিল',
        'Gas',
        'গ্যাস',
        'গ্যাসের বিল',
        'Gas cylinder',
        'Pani',
        'Paani bill',
        'পানি',
        'পানির বিল',
        'Net',
        'Net bill',
        'Wifi',
        'Wi-Fi',
        'Internet',
        'ইন্টারনেট',
        'নেট বিল',
        'ওয়াইফাই',
        'বিল',
        'বিলের টাকা',
      ]);
    });

    test('instalments, savings schemes, school and salaries paid out', () {
      _expectFixedCost(true, [
        'DPS',
        'ডিপিএস',
        'Kisti',
        'Bike kisti',
        'Kistir taka',
        'কিস্তি',
        'কিস্তির টাকা',
        'School fee',
        'Coaching',
        'স্কুল',
        'স্কুলের বেতন',
        'Beton',
        "Bua'r beton",
        'বেতন',
        'বুয়ার বেতন',
        'Driver salary',
      ]);
    });

    test('Bangla typed with other code points matches the same', () {
      // ড় as one letter, and as ড plus a dot below.
      _expectFixedCost(true, [
        'ভা\u09DCা',
        'ভা\u09A1\u09BCা',
        'বাসাভা\u09A1\u09BCার',
      ]);
      // ৎ as one letter, and as ত, hasant and a zero-width joiner.
      _expectFixedCost(true, ['বিদ্যু\u09CE', 'বিদ্যু\u09A4\u09CD\u200D']);
    });

    test('look-alikes are not fixed costs', () {
      _expectFixedCost(false, [
        'Netflix',
        'Rickshaw bhara',
        'Bus vara',
        'CNG bhara',
        'Gari bhara',
        'Car rent',
        'বাস ভাড়া',
        'রিকশা ভাড়া',
        'গাড়িভাড়া',
        'গাড়ির ভাড়া',
        'Pani puri',
        'Water bottle',
        'Gas er oshudh',
        'Gari gas',
        'Gastric',
        'গ্যাস্ট্রিক',
        'বিলাসিতা',
        'জাপানি খাবার',
        'Mosquito net',
        'Varanasi trip',
        'Bazar',
        'Paan',
        'টিউশনি',
        '',
      ]);
    });
  });

  group('spending tips and Mimi time', () {
    final now = DateTime(2026, 12, 24);
    final thisMonth = DateTime(2026, 12, 10);
    final lastMonth = DateTime(2026, 11, 10);

    test('food bought during Mimi time counts as food', () {
      final suggestions = suggestSpendingCuts(
        now: now,
        transactions: [
          _on('salary', 'income', 20000, thisMonth, 'Salary'),
          _on('food', 'expense', 1000, thisMonth, 'Food'),
          _on('mimi-1', 'expense', 3000, thisMonth, 'Mimi', 'Food · lunch'),
          // With no note typed, the note is just what it was for.
          _on('mimi-2', 'expense', 2000, thisMonth, 'Mimi', 'Food'),
          _on('last-food', 'expense', 1000, lastMonth, 'Food'),
        ],
      );

      final food = suggestions.firstWhere((item) => item.category == 'Food');
      // 6000 this month against 1000 last month.
      expect(food.estimatedMonthlySaving, 5000);
      expect(suggestions.where((item) => item.category == 'Mimi'), isEmpty);
    });

    test('a Mimi expense for something unknown stays Mimi', () {
      const known = {'Food', 'Transport'};
      expect(
        spendingCategoryOf(
          _on('a', 'expense', 10, thisMonth, 'Mimi', 'Gift · for her'),
          knownCategories: known,
        ),
        'Mimi',
      );
      expect(
        spendingCategoryOf(
          _on('b', 'expense', 10, thisMonth, 'Mimi', 'food · snacks'),
          knownCategories: known,
        ),
        'Food',
      );
      expect(
        spendingCategoryOf(
          _on('c', 'expense', 10, thisMonth, 'Transport'),
          knownCategories: known,
        ),
        'Transport',
      );
    });
  });
}

TransactionRecord _ago(
  String id,
  String type,
  double amount,
  int daysAgo,
  String category,
) {
  return _on(
    id,
    type,
    amount,
    DateTime.now().subtract(Duration(days: daysAgo)),
    category,
  );
}

TransactionRecord _on(
  String id,
  String type,
  double amount,
  DateTime date,
  String category, [
  String? note,
]) {
  final income = type == 'income';
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    toAccountId: income ? 'cash' : null,
    fromAccountId: income ? null : 'cash',
    category: category,
    note: note,
    occurredAt: date,
    createdAt: date,
  );
}

void _expectFixedCost(bool fixed, List<String> names) {
  for (final name in names) {
    expect(isFixedCostCategory(name), fixed, reason: name);
  }
}
