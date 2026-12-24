import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/financial_health.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/analytics/analytics_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';

void main() {
  // The 24th: the score is about November, compared with October.
  final now = DateTime(2026, 12, 24, 10);

  test('the score is for the last complete calendar month', () {
    final health = calculateFinancialHealth(
      transactions: [
        ..._steadyMonth(2026, 10),
        ..._steadyMonth(2026, 11),
        // December so far: rent paid before the salary. It doesn't count.
        _expense(DateTime(2026, 12, 1), 30000, 'Rent'),
      ],
      budgets: const [],
      currentBalance: 100000,
      outstandingDebt: 0,
      now: now,
    );

    expect(health.month, DateTime(2026, 11));
    expect(health.hasEnoughData, isTrue);
    // November: 50000 in, 25000 out, a 50% savings rate.
    expect(health.savingsRate.status, 'Excellent');
    expect(health.spendingConsistency.status, 'Very stable');
    expect(health.incomeStability.status, 'Very stable');
  });

  test('salary on the 1st is one salary a month, whatever the day', () {
    // Rolling 30-day windows held one salary on some days and two or none
    // on others; a calendar month always holds exactly one.
    for (final day in [1, 2, 15, 28, 31]) {
      final health = calculateFinancialHealth(
        transactions: [..._steadyMonth(2026, 10), ..._steadyMonth(2026, 11)],
        budgets: const [],
        currentBalance: 100000,
        outstandingDebt: 0,
        now: DateTime(2026, 12, day),
      );
      expect(health.incomeStability.status, 'Very stable', reason: '$day');
      expect(health.savingsRate.status, 'Excellent', reason: '$day');
    }
  });

  test('spending with no income is the worst savings score, not Fair', () {
    final health = calculateFinancialHealth(
      transactions: [
        for (var day = 1; day <= 6; day++)
          _expense(DateTime(2026, 11, day), 500, 'Food'),
      ],
      budgets: const [],
      currentBalance: 10000,
      outstandingDebt: 0,
      now: now,
    );

    expect(health.savingsRate.measured, isTrue);
    expect(health.savingsRate.status, 'No income');
    expect(health.savingsRate.score, 0);
  });

  test('no budgets is left out of the score, not worth 12 of 20', () {
    final withoutBudgets = calculateFinancialHealth(
      transactions: [..._steadyMonth(2026, 10), ..._steadyMonth(2026, 11)],
      budgets: const [],
      currentBalance: 100000,
      outstandingDebt: 0,
      now: now,
    );
    expect(withoutBudgets.budgetAdherence.measured, isFalse);
    expect(withoutBudgets.budgetAdherence.status, 'No budgets');
    // Every measured part is at its best, so the score is 100: a missing
    // budget doesn't drag it down to a middling value.
    expect(withoutBudgets.overall, 100);

    final kept = calculateFinancialHealth(
      transactions: [..._steadyMonth(2026, 10), ..._steadyMonth(2026, 11)],
      budgets: [_budget(DateTime(2026, 11), 'Food', 30000)],
      currentBalance: 100000,
      outstandingDebt: 0,
      now: now,
    );
    expect(kept.budgetAdherence.measured, isTrue);
    expect(kept.budgetAdherence.status, 'Excellent');
  });

  test('one transaction is not enough for a grade', () {
    final health = calculateFinancialHealth(
      transactions: [_income(DateTime(2026, 11, 1), 50000)],
      budgets: const [],
      currentBalance: 50000,
      outstandingDebt: 0,
      now: now,
    );

    expect(health.hasEnoughData, isFalse);
    expect(health.savingsRate.measured, isFalse);
    expect(health.grade, 'F');
    expect(
      health.message,
      'Add a few weeks of transactions to unlock a meaningful score.',
    );
  });

  test('a first month in progress says when the score starts', () {
    final health = calculateFinancialHealth(
      transactions: [
        for (var day = 1; day <= 6; day++)
          _expense(DateTime(2026, 12, day), 500, 'Food'),
      ],
      budgets: const [],
      currentBalance: 10000,
      outstandingDebt: 0,
      now: now,
    );

    expect(health.hasEnoughData, isFalse);
    expect(health.message, contains('December 2026 is over'));
  });

  test('the cushion counts days of the scored month\'s spending', () {
    final health = calculateFinancialHealth(
      transactions: [..._steadyMonth(2026, 10), ..._steadyMonth(2026, 11)],
      budgets: const [],
      // November spending was 25000 over 30 days, about 833 a day, so
      // 20000 lasts 24 days.
      currentBalance: 20000,
      outstandingDebt: 0,
      now: now,
    );
    expect(health.financialCushion.status, 'Fair');

    final owing = calculateFinancialHealth(
      transactions: [..._steadyMonth(2026, 10), ..._steadyMonth(2026, 11)],
      budgets: const [],
      currentBalance: 20000,
      outstandingDebt: 25000,
      now: now,
    );
    expect(owing.financialCushion.status, 'In the red');
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('the health card names its month ($label)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final account = Account(
        id: 'cash',
        name: 'Cash',
        type: 'cash',
        createdAt: DateTime(2026),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: AnalyticsSheet(
            now: now,
            snapshot: DashboardSnapshot(
              accounts: [account],
              people: const [],
              investments: const [],
              budgets: const [],
              transactions: [
                ..._steadyMonth(2026, 10),
                ..._steadyMonth(2026, 11),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('analytics-health-month')))
            .data,
        'For November 2026',
      );
      expect(find.text('No budgets'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}

/// A month with a 50000 salary on the 1st and 1000 of food on 25 days.
List<TransactionRecord> _steadyMonth(int year, int month) {
  return [
    _income(DateTime(year, month, 1, 9), 50000),
    for (var day = 1; day <= 25; day++)
      _expense(DateTime(year, month, day, 13), 1000, 'Food'),
  ];
}

var _count = 0;

TransactionRecord _income(DateTime at, double amount) {
  _count++;
  return TransactionRecord(
    id: 'income-$_count',
    type: 'income',
    amount: amount,
    toAccountId: 'cash',
    category: 'Salary',
    occurredAt: at,
    createdAt: at,
  );
}

TransactionRecord _expense(DateTime at, double amount, String category) {
  _count++;
  return TransactionRecord(
    id: 'expense-$_count',
    type: 'expense',
    amount: amount,
    fromAccountId: 'cash',
    category: category,
    occurredAt: at,
    createdAt: at,
  );
}

Budget _budget(DateTime month, String category, double amount) {
  return Budget(
    id: '$category-${month.month}',
    month: month,
    category: category,
    amount: amount,
    createdAt: month,
    updatedAt: month,
  );
}
