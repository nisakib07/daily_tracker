import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/features/settings/settings_sheet.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('security switches are named for screen readers at $label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, size);

      final lock = find.byKey(const ValueKey('settings-app-lock-toggle'));
      await _scrollTo(tester, lock);
      expect(tester.getSemantics(lock).label, contains('App lock'));

      final reminder = find.byKey(
        const ValueKey('settings-daily-reminder-toggle'),
      );
      await _scrollTo(tester, reminder);
      expect(tester.getSemantics(reminder).label, contains('Daily reminder'));
      expect(
        tester.getSemantics(reminder).label,
        contains("Get a nudge to log today's spending"),
      );

      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }
}

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const SettingsSheet(email: 'user@example.com'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('settings-scroll-view')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}
