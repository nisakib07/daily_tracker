import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/data/money_repository.dart';
import 'package:money_master/features/accounts/account_edit_sheet.dart';
import 'package:money_master/models/money_models.dart';
import 'package:money_master/shared/theme/app_theme.dart';

void main() {
  testWidgets('Edit Account fits a narrow phone with large values', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AccountEditSheet(accountBalance: _accountBalance),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Edit Account'), findsWidgets);
    expect(find.text('Balance Adjustment'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Save Changes'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Matching a real balance (the section's first mode).
    await tester.enterText(
      find.byKey(const ValueKey('account-real-balance-field')),
      '-987654321',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reconcile-preview')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('account-adjust-amount-field')),
      '987654321',
    );
    await tester.pumpAndSettle();

    expect(find.text('New balance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

final _accountBalance = AccountBalance(
  account: Account(
    id: 'account-1',
    name: 'Primary household account with a very long display name',
    type: 'cash',
    createdAt: DateTime(2026, 7, 10),
  ),
  balance: 123456789,
);
