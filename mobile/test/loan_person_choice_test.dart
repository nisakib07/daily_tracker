import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/people/people_entry_sheets.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';

void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('Give Loan makes you pick the person at $label', (
      tester,
    ) async {
      final recorder = _LoanRecorder();
      await _pump(
        tester,
        size,
        LoanEntrySheet(
          action: LoanAction.lend,
          accounts: _accounts,
          people: [_abir, _zara],
          dataSource: recorder,
        ),
      );

      final person = find.byType(DropdownButton<String>).last;
      expect(tester.widget<DropdownButton<String>>(person).value, isNull);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        '2000',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Give Loan'));
      await tester.pumpAndSettle();
      expect(find.text('Select a person'), findsOneWidget);
      expect(recorder.people, isEmpty);

      await tester.ensureVisible(person);
      await tester.pumpAndSettle();
      await tester.tap(person);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zara').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Give Loan'));
      await tester.pumpAndSettle();

      expect(recorder.people, ['zara']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('with one person, that person is already chosen', (tester) async {
    final recorder = _LoanRecorder();
    await _pump(
      tester,
      const Size(320, 568),
      LoanEntrySheet(
        action: LoanAction.borrow,
        accounts: _accounts,
        people: [_zara],
        dataSource: recorder,
      ),
    );

    await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '500');
    await tester.tap(find.widgetWithText(FilledButton, 'Borrow Money'));
    await tester.pumpAndSettle();

    expect(recorder.people, ['zara']);
  });

  testWidgets('a person passed in is chosen', (tester) async {
    final recorder = _LoanRecorder();
    await _pump(
      tester,
      const Size(320, 568),
      LoanEntrySheet(
        action: LoanAction.lend,
        accounts: _accounts,
        people: [_abir, _zara],
        initialPersonId: 'zara',
        dataSource: recorder,
      ),
    );

    await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '500');
    await tester.tap(find.widgetWithText(FilledButton, 'Give Loan'));
    await tester.pumpAndSettle();

    expect(recorder.people, ['zara']);
  });
}

Future<void> _pump(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: child));
  await tester.pumpAndSettle();
}

class _LoanRecorder implements MoneyDataSource {
  final people = <String>[];

  @override
  Future<void> createLoanTransaction({
    required String type,
    required double amount,
    required String accountId,
    required String personId,
    required DateTime occurredAt,
    String? note,
  }) async {
    people.add(personId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _now = DateTime(2026, 7, 7, 10, 30);

final _accounts = [
  AccountBalance(
    account: Account(id: 'cash', name: 'Cash', type: 'cash', createdAt: _now),
    balance: 1000,
  ),
];

final _abir = Person(id: 'abir', name: 'Abir', createdAt: _now);
final _zara = Person(id: 'zara', name: 'Zara', createdAt: _now);
