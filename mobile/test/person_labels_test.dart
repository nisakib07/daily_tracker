import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/core/person_labels.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/people/people_entry_sheets.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';

void main() {
  group('personLabels', () {
    test('a unique name is shown as it is', () {
      expect(personLabels([_abir, _rahimPhone]), {
        'abir': 'Abir',
        'rahim-1': 'Rahim',
      });
    });

    test('a shared name gets the phone, note or day added', () {
      final labels = personLabels([
        _rahimPhone,
        _rahimNote,
        _rahimPlain,
        _abir,
      ]);
      expect(labels['rahim-1'], 'Rahim · 01711-000000');
      expect(labels['rahim-2'], 'Rahim · Office');
      expect(labels['rahim-3'], 'Rahim · added 5 Mar 2026');
      expect(labels['abir'], 'Abir');
    });

    test('names match ignoring case and spaces', () {
      final labels = personLabels([
        _rahimPhone,
        Person(
          id: 'rahim-4',
          name: ' rahim ',
          note: 'Cousin',
          createdAt: DateTime(2026, 4, 1),
        ),
      ]);
      expect(labels['rahim-1'], 'Rahim · 01711-000000');
      expect(labels['rahim-4'], 'rahim · Cousin');
    });

    test('the same detail falls back to the order they were added', () {
      final first = Person(
        id: 'b',
        name: 'Sumi',
        createdAt: DateTime(2026, 1, 1, 9),
      );
      final second = Person(
        id: 'a',
        name: 'Sumi',
        createdAt: DateTime(2026, 1, 1, 18),
      );
      expect(personLabels([second, first]), {'b': 'Sumi (1)', 'a': 'Sumi (2)'});
    });

    test('a taken name is found, but not the person being edited', () {
      final people = [_abir, _rahimPhone];
      expect(personNameTaken(people, '  RAHIM '), isTrue);
      expect(personNameTaken(people, 'Rahim', exceptId: 'rahim-1'), isFalse);
      expect(personNameTaken(people, 'Karim'), isFalse);
      expect(personNameTaken(people, '   '), isFalse);
    });
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('loan history signs match Activity ($label)', (tester) async {
      await _pump(
        tester,
        size,
        PersonHistorySheet(
          person: _abir,
          transactions: [
            _loan('lend', 'lend', 500),
            _loan('repay', 'repay', 100),
            _loan('borrow', 'borrow', 300),
            _loan('receive', 'receive', 200),
          ],
        ),
      );

      // Money that left you is negative and rose, as in Activity; money
      // that came in is positive and emerald.
      _expectAmount(tester, 'lend', '-৳500', AppPalette.light.rose);
      _expectAmount(tester, 'repay', '-৳100', AppPalette.light.rose);
      _expectAmount(tester, 'borrow', '৳300', AppPalette.light.emerald);
      _expectAmount(tester, 'receive', '৳200', AppPalette.light.emerald);
      expect(tester.takeException(), isNull);
    });

    testWidgets('loan history title tells namesakes apart ($label)', (
      tester,
    ) async {
      await _pump(
        tester,
        size,
        PersonHistorySheet(
          person: _rahimNote,
          people: [_abir, _rahimPhone, _rahimNote],
          transactions: const [],
        ),
      );
      expect(_pageTitle('Rahim · Office'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('loan history title keeps a unique name plain ($label)', (
      tester,
    ) async {
      await _pump(
        tester,
        size,
        PersonHistorySheet(
          person: _abir,
          people: [_abir, _rahimPhone, _rahimNote],
          transactions: const [],
        ),
      );
      expect(_pageTitle('Abir'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('people with the same name differ in the loan form ($label)', (
      tester,
    ) async {
      await _pump(
        tester,
        size,
        LoanEntrySheet(
          action: LoanAction.lend,
          accounts: _accounts,
          people: [_rahimPhone, _rahimNote],
        ),
      );

      final person = find.byType(DropdownButton<String>).last;
      await tester.ensureVisible(person);
      await tester.pumpAndSettle();
      await tester.tap(person);
      await tester.pumpAndSettle();
      expect(find.text('Rahim · 01711-000000'), findsWidgets);
      expect(find.text('Rahim · Office'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lending more than the account holds warns ($label)', (
      tester,
    ) async {
      await _pump(
        tester,
        size,
        LoanEntrySheet(
          action: LoanAction.lend,
          accounts: _accounts,
          people: [_abir],
        ),
      );

      final notice = find.byKey(const ValueKey('overspend-notice'));
      final amount = find.widgetWithText(TextFormField, 'Amount');
      await tester.enterText(amount, '800');
      await tester.pump();
      expect(notice, findsNothing);

      await tester.enterText(amount, '1500');
      await tester.pump();
      expect(notice, findsOneWidget);
      expect(
        find.textContaining('৳500 more than Cash has (৳1,000)'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Add Person points out a name already used ($label)', (
      tester,
    ) async {
      await _pump(tester, size, PersonEntrySheet(people: [_abir]));

      final notice = find.byKey(const ValueKey('person-duplicate-name'));
      final name = find.widgetWithText(TextFormField, 'Name');
      await tester.enterText(name, 'Karim');
      await tester.pump();
      expect(notice, findsNothing);

      await tester.enterText(name, 'abir ');
      await tester.pump();
      expect(notice, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('editing a person doesn\'t flag their own name', (tester) async {
    await _pump(
      tester,
      const Size(320, 568),
      PersonEditSheet(person: _abir, people: [_abir, _rahimPhone]),
    );

    final notice = find.byKey(const ValueKey('person-duplicate-name'));
    expect(notice, findsNothing);
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Rahim');
    await tester.pump();
    expect(notice, findsOneWidget);
  });
}

Finder _pageTitle(String text) =>
    find.descendant(of: find.byType(AppBar), matching: find.text(text));

void _expectAmount(WidgetTester tester, String id, String text, Color color) {
  final amount = tester.widget<Text>(
    find.byKey(ValueKey('person-history-amount-$id')),
  );
  expect(amount.data, text, reason: id);
  expect(amount.style?.color, color, reason: id);
}

Future<void> _pump(WidgetTester tester, Size size, Widget child) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: child));
  await tester.pumpAndSettle();
}

TransactionRecord _loan(String id, String type, double amount) {
  final incoming = type == 'borrow' || type == 'receive';
  return TransactionRecord(
    id: id,
    type: type,
    amount: amount,
    toAccountId: incoming ? 'cash' : null,
    fromAccountId: incoming ? null : 'cash',
    personId: 'abir',
    occurredAt: DateTime(2026, 7, 7),
    createdAt: DateTime(2026, 7, 7),
  );
}

final _accounts = [
  AccountBalance(
    account: Account(
      id: 'cash',
      name: 'Cash',
      type: 'cash',
      createdAt: DateTime(2026, 1, 1),
    ),
    balance: 1000,
  ),
];

final _abir = Person(id: 'abir', name: 'Abir', createdAt: DateTime(2026, 1, 1));

final _rahimPhone = Person(
  id: 'rahim-1',
  name: 'Rahim',
  phone: '01711-000000',
  createdAt: DateTime(2026, 1, 2),
);

final _rahimNote = Person(
  id: 'rahim-2',
  name: 'Rahim',
  note: 'Office',
  createdAt: DateTime(2026, 2, 1),
);

final _rahimPlain = Person(
  id: 'rahim-3',
  name: 'Rahim',
  createdAt: DateTime(2026, 3, 5, 12),
);
