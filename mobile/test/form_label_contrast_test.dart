import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:money_master/shared/widgets/app_form_page.dart';

/// WCAG contrast ratio between two opaque colours.
double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  // Every colour a form passes as its accent (save button fill), plus the
  // darker accents, which should keep white labels.
  const accents = {
    'neonEmerald': AppTheme.neonEmerald,
    'neonViolet': AppTheme.neonViolet,
    'neonCyan': AppTheme.neonCyan,
    'neonAmber': AppTheme.neonAmber,
    'neonRose': AppTheme.neonRose,
    'teal': AppTheme.teal,
    'blue': AppTheme.blue,
    'amber': AppTheme.amber,
  };

  for (final entry in accents.entries) {
    test('the label on ${entry.key} has at least 4.5:1 contrast', () {
      final label = appFormLabelColor(entry.value);
      expect(_contrast(entry.value, label), greaterThanOrEqualTo(4.5));
    });
  }

  test('the neon accents get dark labels and the dark accents white', () {
    expect(appFormLabelColor(AppTheme.neonEmerald), appFormDarkLabel);
    expect(appFormLabelColor(AppTheme.neonRose), appFormDarkLabel);
    expect(appFormLabelColor(AppTheme.neonViolet), appFormDarkLabel);
    expect(appFormLabelColor(AppTheme.teal), Colors.white);
    expect(appFormLabelColor(AppTheme.blue), Colors.white);
  });

  testWidgets('the save button uses the readable label colour', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Column(
            children: [
              const Spacer(),
              AppFormActionBar(
                accent: AppTheme.neonRose,
                saveLabel: 'Add Expense',
                isSaving: false,
                onCancel: () {},
                onSave: () {},
              ),
            ],
          ),
        ),
      ),
    );

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add Expense'),
    );
    final foreground = button.style?.foregroundColor?.resolve({});
    expect(foreground, appFormDarkLabel);
    expect(tester.takeException(), isNull);
  });
}
