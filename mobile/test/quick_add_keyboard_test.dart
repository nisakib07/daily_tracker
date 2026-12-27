import 'dart:convert';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/data/quick_add_shortcut_store.dart';
import 'package:money_master/features/transactions/transaction_entry_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:money_master/shared/widgets/app_form_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The app's own fonts, so labels, chips and fields have their real sizes:
  // whether a label is cut short or a field fits above the keyboard depends
  // on them.
  setUpAll(() async {
    final manrope = FontLoader(AppTheme.manropeFont)
      ..addFont(rootBundle.load('assets/fonts/Manrope-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Manrope-Bold.ttf'))
      ..addFont(rootBundle.load('assets/fonts/Manrope-ExtraBold.ttf'));
    final spaceGrotesk = FontLoader(AppTheme.spaceGroteskFont)
      ..addFont(rootBundle.load('assets/fonts/SpaceGrotesk-Bold.ttf'));
    await Future.wait([manrope.load(), spaceGrotesk.load()]);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({
      QuickAddShortcutStore.key: jsonEncode(_shortcuts),
    });
  });

  const phones = [
    (size: Size(360, 800), keyboard: 300.0, dark: true),
    (size: Size(320, 568), keyboard: 250.0, dark: false),
  ];

  for (final phone in phones) {
    final label =
        '${phone.size.width.toInt()}x${phone.size.height.toInt()} '
        'with the keyboard up';

    testWidgets('quick add sits above the amount, both in sight ($label)', (
      tester,
    ) async {
      await _open(
        tester,
        phone.size,
        keyboard: phone.keyboard,
        dark: phone.dark,
      );

      expect(_amountHasFocus(tester), isTrue);
      _expectInSight(tester, _quickAddRow);
      _expectInSight(tester, _amount);
      expect(
        tester.getRect(_quickAddRow).bottom,
        lessThanOrEqualTo(tester.getRect(_amount).top),
      );

      // One row that scrolls sideways, not a block of wrapped chips.
      final rowMiddle = tester.getCenter(find.text('Rickshaw')).dy;
      for (final shortcut in _shortcuts) {
        final chip = find.text(shortcut['subCategory']! as String);
        expect(tester.getCenter(chip).dy, moreOrLessEquals(rowMiddle));
      }
      expect(
        tester.getRect(find.text('Mobile recharge')).left,
        greaterThan(phone.size.width),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a shortcut with an amount puts the keyboard away ($label)', (
      tester,
    ) async {
      await _open(
        tester,
        phone.size,
        keyboard: phone.keyboard,
        dark: phone.dark,
      );
      expect(_amountHasFocus(tester), isTrue);

      await tester.tap(find.text('Rickshaw'));
      await tester.pumpAndSettle();

      expect(_amountHasFocus(tester), isFalse);
      expect(_hasFocus(tester, 'Note'), isFalse);
      expect(_text(tester, 'Amount'), '30');
      expect(_text(tester, 'Note'), 'Rickshaw');
      expect(find.text('Transport'), findsOneWidget);
      expect(find.textContaining('Card'), findsOneWidget);
      // Only Save is left to tap.
      final save = tester.widget<FilledButton>(_save);
      expect(save.onPressed, isNotNull);
      expect(_save.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a shortcut without an amount waits in the amount ($label)', (
      tester,
    ) async {
      await _open(
        tester,
        phone.size,
        keyboard: phone.keyboard,
        dark: phone.dark,
      );
      await tester.tap(find.text('Rickshaw'));
      await tester.pumpAndSettle();
      expect(_amountHasFocus(tester), isFalse);

      await tester.tap(find.text('Lunch'));
      await tester.pumpAndSettle();

      expect(_amountHasFocus(tester), isTrue);
      expect(_text(tester, 'Amount'), isEmpty);
      expect(_text(tester, 'Note'), 'Lunch');
      expect(find.text('Food'), findsOneWidget);
      _expectInSight(tester, _quickAddRow);
      _expectInSight(tester, _amount);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Save and add another comes back to the amount ($label)', (
      tester,
    ) async {
      final source = _Recorder();
      await _open(
        tester,
        phone.size,
        keyboard: phone.keyboard,
        dark: phone.dark,
        source: source,
      );

      await tester.enterText(_amount, '120');
      // Typing the note scrolls the form down to it.
      await tester.enterText(find.widgetWithText(TextFormField, 'Note'), 'Tea');
      await tester.pumpAndSettle();
      await tester.tap(_saveAndAddAnother);
      await tester.pumpAndSettle();

      expect(source.saved, ['120.0 cash Food']);
      expect(_amountHasFocus(tester), isTrue);
      expect(_text(tester, 'Amount'), isEmpty);
      _expectInSight(tester, _quickAddRow);
      _expectInSight(tester, _amount);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('scrolling the shortcuts sideways keeps the keyboard up', (
    tester,
  ) async {
    await _open(tester, const Size(360, 800), keyboard: 300);
    expect(_amountHasFocus(tester), isTrue);

    await tester.drag(
      find.byKey(const ValueKey('quick-add-scroll')),
      const Offset(-1000, 0),
    );
    await tester.pumpAndSettle();

    expect(_amountHasFocus(tester), isTrue);
    final last = find.text('Mobile recharge');
    expect(tester.getRect(last).right, lessThanOrEqualTo(360));
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(_amountHasFocus(tester), isFalse);
    expect(_text(tester, 'Amount'), '50');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the amount still opens the keyboard with no shortcuts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _open(tester, const Size(320, 568), keyboard: 250);

    expect(_quickAddRow, findsNothing);
    expect(_amountHasFocus(tester), isTrue);
    _expectInSight(tester, _amount);
    expect(tester.takeException(), isNull);
  });

  testWidgets('income opens on the amount too', (tester) async {
    await _open(
      tester,
      const Size(320, 568),
      keyboard: 250,
      kind: TransactionEntryKind.income,
    );

    expect(_quickAddRow, findsNothing);
    expect(_amountHasFocus(tester), isTrue);
    _expectInSight(tester, _amount);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('the action bar is one row with whole labels ($label)', (
      tester,
    ) async {
      await _open(tester, size);

      final bar = tester.getRect(find.byType(AppFormActionBar));
      final middle = tester.getCenter(_save).dy;
      for (final button in [_cancel, _saveAndAddAnother, _save]) {
        final rect = tester.getRect(button);
        expect(rect.left, greaterThanOrEqualTo(bar.left));
        expect(rect.right, lessThanOrEqualTo(bar.right));
        expect(rect.top, greaterThanOrEqualTo(bar.top));
        expect(rect.bottom, lessThanOrEqualTo(bar.bottom));
        expect(tester.getCenter(button).dy, moreOrLessEquals(middle));
      }
      // About one button high, not two rows.
      expect(bar.height, lessThan(100));

      expect(_cutShort(tester, _saveAndAddAnother, 'Add another'), isFalse);
      expect(_cutShort(tester, _save, 'Add Expense'), isFalse);
      if (size.width < 360) {
        // No room for a Cancel label: an icon that says Cancel instead.
        expect(_tooltip('Cancel'), findsOneWidget);
        expect(find.bySemanticsLabel('Cancel'), findsOneWidget);
      } else {
        expect(_cutShort(tester, _cancel, 'Cancel'), isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the one-row bar keeps whole labels on income at 320', (
    tester,
  ) async {
    await _open(
      tester,
      const Size(320, 568),
      kind: TransactionEntryKind.income,
    );

    expect(_cutShort(tester, _saveAndAddAnother, 'Add another'), isFalse);
    expect(_cutShort(tester, _save, 'Add Income'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add another waits while saving and when saving is off', (
    tester,
  ) async {
    Future<void> pumpBar({required bool isSaving, required bool canSave}) {
      return tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                AppFormActionBar(
                  accent: AppTheme.blue,
                  saveLabel: 'Add Expense',
                  isSaving: isSaving,
                  canSave: canSave,
                  onCancel: () {},
                  onSave: () {},
                  onSaveAndAddAnother: () {},
                ),
              ],
            ),
          ),
        ),
      );
    }

    OutlinedButton another() => tester.widget(_saveAndAddAnother);

    await pumpBar(isSaving: false, canSave: true);
    expect(another().onPressed, isNotNull);
    await pumpBar(isSaving: true, canSave: true);
    expect(another().onPressed, isNull);
    expect(tester.widget<OutlinedButton>(_cancel).onPressed, isNull);
    await pumpBar(isSaving: false, canSave: false);
    expect(another().onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('forms without Add another keep their Cancel and Save bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Column(
            children: [
              const Spacer(),
              AppFormActionBar(
                accent: AppTheme.neonEmerald,
                saveLabel: 'Save Changes',
                isSaving: false,
                onCancel: () {},
                onSave: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save Changes'), findsOneWidget);
    expect(_cancel, findsNothing);
    expect(_saveAndAddAnother, findsNothing);
    expect(tester.takeException(), isNull);
  });
}

final _quickAddRow = find.byKey(const ValueKey('quick-add-row'));
final _amount = find.widgetWithText(TextFormField, 'Amount');
final _cancel = find.byKey(const ValueKey('form-cancel'));
final _saveAndAddAnother = find.byKey(
  const ValueKey('form-save-and-add-another'),
);
final _save = find.byKey(const ValueKey('form-save'));

/// A tooltip by its message. find.byTooltip only sees a tooltip that reaches
/// the semantics tree, and these leave the label to their icon so it isn't
/// read twice.
Finder _tooltip(String message) {
  return find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == message,
  );
}

/// Whole on the screen: below the app bar and above the action bar, which
/// sits on the keyboard.
void _expectInSight(WidgetTester tester, Finder finder) {
  final rect = tester.getRect(finder);
  final top = tester.getRect(find.byType(AppBar)).bottom;
  final bottom = tester.getRect(find.byType(AppFormActionBar)).top;
  final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
  expect(rect.top, greaterThanOrEqualTo(top));
  expect(rect.bottom, lessThanOrEqualTo(bottom));
  expect(rect.left, greaterThanOrEqualTo(0));
  expect(rect.right, lessThanOrEqualTo(width));
}

/// Whether [label] inside [button] was shortened with an ellipsis.
bool _cutShort(WidgetTester tester, Finder button, String label) {
  final text = find.descendant(of: button, matching: find.text(label));
  expect(text, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  return paragraph.didExceedMaxLines;
}

String _text(WidgetTester tester, String label) {
  return tester
      .widget<TextFormField>(find.widgetWithText(TextFormField, label))
      .controller!
      .text;
}

bool _hasFocus(WidgetTester tester, String label) {
  final editable = tester.widget<EditableText>(
    find.descendant(
      of: find.widgetWithText(TextFormField, label),
      matching: find.byType(EditableText),
    ),
  );
  return editable.focusNode.hasFocus;
}

bool _amountHasFocus(WidgetTester tester) => _hasFocus(tester, 'Amount');

Future<void> _open(
  WidgetTester tester,
  Size size, {
  double keyboard = 0,
  bool dark = false,
  TransactionEntryKind kind = TransactionEntryKind.expense,
  MoneyDataSource? source,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: TransactionEntrySheet(
        kind: kind,
        accounts: _accounts,
        dataSource: source,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _shortcuts = <Map<String, Object>>[
  _shortcut('qa-rickshaw', 'Transport', 'Rickshaw', 'card', amount: 30),
  _shortcut('qa-lunch', 'Food', 'Lunch', 'cash'),
  _shortcut('qa-tea', 'Food', 'Morning tea', 'cash', amount: 15),
  _shortcut('qa-bus', 'Transport', 'Bus fare', 'cash'),
  _shortcut('qa-dinner', 'Food', 'Dinner', 'cash'),
  _shortcut('qa-snacks', 'Food', 'Snacks', 'cash', amount: 40),
  _shortcut('qa-recharge', 'Bills', 'Mobile recharge', 'cash', amount: 50),
];

Map<String, Object> _shortcut(
  String id,
  String category,
  String name,
  String accountId, {
  num? amount,
}) {
  return {
    'id': id,
    'category': category,
    'subCategory': name,
    'accountId': accountId,
    'amount': ?amount,
  };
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
  AccountBalance(
    account: Account(
      id: 'card',
      name: 'Card',
      type: 'card',
      createdAt: DateTime(2026, 1, 1),
    ),
    balance: 2500,
  ),
];

class _Recorder implements MoneyDataSource {
  final saved = <String>[];

  @override
  Future<void> createMoneyOut({
    required double amount,
    required String accountId,
    required String category,
    required DateTime occurredAt,
    String? note,
  }) async {
    saved.add('$amount $accountId $category');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
