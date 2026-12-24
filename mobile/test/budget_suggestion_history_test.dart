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
