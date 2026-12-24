import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:money_master/shared/widgets/app_messages.dart';

void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('a new message replaces the one showing ($label)', (
      tester,
    ) async {
      await _pump(tester, size, {
        'Save': (context) => showAppMessage(context, 'Saved'),
        'Delete': (context) => showAppMessage(context, 'Deleted'),
      });

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsOneWidget);

      // Well before the first message's 4 seconds are up.
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsNothing);
      expect(find.text('Deleted'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('messages sent quickly show only the newest ($label)', (
      tester,
    ) async {
      await _pump(tester, size, {
        'One': (context) => showAppMessage(context, 'First'),
        'Two': (context) => showAppMessage(context, 'Second'),
        'Three': (context) => showAppMessage(context, 'Third'),
      });

      await tester.tap(find.text('One'));
      await tester.pump();
      await tester.tap(find.text('Two'));
      await tester.pump();
      await tester.tap(find.text('Three'));
      await tester.pumpAndSettle();
      expect(find.text('Third'), findsOneWidget);
      expect(find.text('First'), findsNothing);
      expect(find.text('Second'), findsNothing);

      // Nothing was left waiting behind it.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a message with an Undo still works ($label)', (tester) async {
      var undone = 0;
      await _pump(tester, size, {
        'Save': (context) => showAppMessage(context, 'Saved'),
        'Delete': (context) => showAppMessage(
          context,
          'Deleted',
          action: SnackBarAction(label: 'Undo', onPressed: () => undone++),
        ),
      });

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Saved'), findsNothing);
      expect(find.text('Deleted'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(undone, 1);
      expect(find.text('Deleted'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  Size size,
  Map<String, void Function(BuildContext context)> buttons,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in buttons.entries)
                  TextButton(
                    onPressed: () => entry.value(context),
                    child: Text(entry.key),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
