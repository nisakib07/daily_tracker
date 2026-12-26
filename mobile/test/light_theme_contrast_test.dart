import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:money_master/shared/widgets/app_form_page.dart';

/// WCAG contrast ratio between two colours. A translucent [foreground] is
/// first laid over [background], as it is on screen.
double _contrast(Color foreground, Color background) {
  final shown = Color.alphaBlend(foreground, background);
  final first = shown.computeLuminance();
  final second = background.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

/// [color] at [alpha] over [background]: the tinted chips, badges and
/// icon tiles the app draws behind accent text and icons.
Color _tint(Color color, double alpha, Color background) =>
    Color.alphaBlend(color.withValues(alpha: alpha), background);

const _light = AppPalette.light;

/// Every accent widgets use as text, figures and icons.
final _lightAccents = <String, Color>{
  'emerald': _light.emerald,
  'violet': _light.violet,
  'cyan': _light.cyan,
  'amber': _light.amber,
  'rose': _light.rose,
  'teal': _light.teal,
  'blue': _light.blue,
  'danger': _light.danger,
};

/// The surfaces that text sits on in light mode.
final _lightSurfaces = <String, Color>{
  'panel': _light.panel,
  'canvas': _light.canvas,
  'panelAlt': _light.panelAlt,
  for (final (index, stop) in _light.heroGradient.indexed)
    'hero gradient $index': stop,
  for (final (index, stop) in _light.headerGradient.indexed)
    'header gradient $index': stop,
};

void main() {
  group('dark palette is unchanged', () {
    test('accents and surfaces keep the neon values', () {
      const dark = AppPalette.dark;
      expect(dark.brightness, Brightness.dark);
      expect(dark.emerald, const Color(0xFF3CF2C0));
      expect(dark.violet, const Color(0xFF9B7BFF));
      expect(dark.cyan, const Color(0xFF4FE0FF));
      expect(dark.amber, const Color(0xFFFFC15C));
      expect(dark.rose, const Color(0xFFFF5C88));
      expect(dark.teal, const Color(0xFF087D7B));
      expect(dark.blue, const Color(0xFF3568D4));
      expect(dark.danger, const Color(0xFFD94C5C));
      expect(dark.onAccent, const Color(0xFF04231A));
      expect(dark.canvas, const Color(0xFF05070C));
      expect(dark.panel, const Color(0xFF0D1220));
      expect(dark.panelAlt, const Color(0xFF141B2E));
      expect(dark.border, const Color(0x1FFFFFFF));
      expect(dark.borderStrong, const Color(0x3DFFFFFF));
      expect(dark.text, const Color(0xFFF2F5FA));
      expect(dark.textMuted, const Color(0xFF8A94AC));
      expect(dark.foreground, Colors.white);
      expect(dark.heroGradient, const [
        Color(0xFF0F1A2E),
        Color(0xFF162447),
        Color(0xFF0D1220),
      ]);
      expect(dark.headerGradient, const [
        Color(0xFF162447),
        Color(0xFF0D1220),
      ]);
    });

    test('matches the AppTheme neon tokens', () {
      const dark = AppPalette.dark;
      expect(dark.emerald, AppTheme.neonEmerald);
      expect(dark.violet, AppTheme.neonViolet);
      expect(dark.cyan, AppTheme.neonCyan);
      expect(dark.amber, AppTheme.neonAmber);
      expect(dark.rose, AppTheme.neonRose);
      expect(dark.panel, AppTheme.nebula);
      expect(dark.panelAlt, AppTheme.nebulaAlt);
      expect(dark.canvas, AppTheme.voidBlack);
      expect(dark.border, AppTheme.glassBorder);
      expect(dark.borderStrong, AppTheme.glassBorderStrong);
      expect(dark.text, AppTheme.textOnDark);
      expect(dark.textMuted, AppTheme.textMutedOnDark);
      expect(dark.identity, AppTheme.identityPalette);
    });

    test('captions on the balance card stay white at their alpha', () {
      expect(
        AppPalette.dark.subtleForeground(0.58),
        Colors.white.withValues(alpha: 0.58),
      );
    });

    test('the dark theme carries the dark palette', () {
      final theme = AppTheme.dark();
      expect(theme.brightness, Brightness.dark);
      expect(theme.extension<AppPalette>(), same(AppPalette.dark));
      expect(theme.scaffoldBackgroundColor, AppTheme.voidBlack);
      expect(theme.colorScheme.primary, AppTheme.neonEmerald);
      expect(theme.colorScheme.surface, AppTheme.nebula);
      expect(theme.colorScheme.onSurface, AppTheme.textOnDark);
      expect(theme.textTheme.bodyMedium?.color, AppTheme.textOnDark);
    });

    test('labels keep the same hue in both themes', () {
      for (final label in ['Food', 'Transport', 'Rent', 'Onil Bhai', '']) {
        expect(
          AppPalette.dark.colorForLabel(label),
          AppTheme.colorForLabel(label),
        );
        final index = AppTheme.identityPalette.indexOf(
          AppTheme.colorForLabel(label),
        );
        expect(AppPalette.light.colorForLabel(label), _light.identity[index]);
      }
    });
  });

  group('light palette contrast', () {
    test('the light theme carries the light palette', () {
      final theme = AppTheme.light();
      expect(theme.brightness, Brightness.light);
      expect(theme.extension<AppPalette>(), same(AppPalette.light));
      expect(theme.scaffoldBackgroundColor, _light.canvas);
    });

    test('accents used as text read at 4.5:1 on every light surface', () {
      for (final accent in _lightAccents.entries) {
        for (final surface in _lightSurfaces.entries) {
          expect(
            _contrast(accent.value, surface.value),
            greaterThanOrEqualTo(4.5),
            reason: '${accent.key} on ${surface.key}',
          );
        }
      }
    });

    test('accents read at 4.5:1 on their own tinted chips and badges', () {
      for (final accent in _lightAccents.entries) {
        for (final surface in [_light.panel, _light.canvas]) {
          for (final alpha in [0.08, 0.12, 0.16]) {
            final chip = _tint(accent.value, alpha, surface);
            expect(
              _contrast(accent.value, chip),
              greaterThanOrEqualTo(4.5),
              reason: '${accent.key} on its $alpha tint',
            );
          }
        }
      }
    });

    test('icons, chart marks and figures clear 3:1', () {
      for (final accent in _light.identity) {
        for (final surface in _lightSurfaces.values) {
          expect(_contrast(accent, surface), greaterThanOrEqualTo(3));
        }
      }
    });

    test('labels on accent fills (buttons, badges) read at 4.5:1', () {
      for (final accent in _lightAccents.entries) {
        expect(
          _contrast(_light.onAccent, accent.value),
          greaterThanOrEqualTo(4.5),
          reason: 'onAccent on ${accent.key}',
        );
        expect(
          _contrast(appFormLabelColor(accent.value), accent.value),
          greaterThanOrEqualTo(4.5),
          reason: 'form label on ${accent.key}',
        );
      }
    });

    test('body text and muted text read on every light surface', () {
      for (final surface in _lightSurfaces.entries) {
        expect(
          _contrast(_light.text, surface.value),
          greaterThanOrEqualTo(7),
          reason: 'text on ${surface.key}',
        );
        expect(
          _contrast(_light.textMuted, surface.value),
          greaterThanOrEqualTo(4.5),
          reason: 'muted text on ${surface.key}',
        );
        expect(
          _contrast(_light.subtleForeground(0.58), surface.value),
          greaterThanOrEqualTo(4.5),
          reason: 'caption on ${surface.key}',
        );
      }
    });

    test('the neon accents would fail on the light canvas', () {
      // Why light mode needs its own shades: these were the text colours.
      for (final neon in [
        AppTheme.neonEmerald,
        AppTheme.neonCyan,
        AppTheme.neonAmber,
      ]) {
        expect(_contrast(neon, _light.canvas), lessThan(2));
      }
    });
  });

  group('light theme components', () {
    final theme = AppTheme.light();
    final scheme = theme.colorScheme;

    test('colour scheme pairs read at 4.5:1', () {
      final pairs = {
        'onPrimary/primary': (scheme.onPrimary, scheme.primary),
        'onSecondary/secondary': (scheme.onSecondary, scheme.secondary),
        'onTertiary/tertiary': (scheme.onTertiary, scheme.tertiary),
        'onError/error': (scheme.onError, scheme.error),
        'onSurface/surface': (scheme.onSurface, scheme.surface),
        'onSurfaceVariant/surface': (scheme.onSurfaceVariant, scheme.surface),
        'onSurfaceVariant/surfaceContainerHighest': (
          scheme.onSurfaceVariant,
          scheme.surfaceContainerHighest,
        ),
        'onPrimaryContainer/primaryContainer': (
          scheme.onPrimaryContainer,
          scheme.primaryContainer,
        ),
        'onSecondaryContainer/secondaryContainer': (
          scheme.onSecondaryContainer,
          scheme.secondaryContainer,
        ),
        'onTertiaryContainer/tertiaryContainer': (
          scheme.onTertiaryContainer,
          scheme.tertiaryContainer,
        ),
        'onErrorContainer/errorContainer': (
          scheme.onErrorContainer,
          scheme.errorContainer,
        ),
        'primary/canvas': (scheme.primary, theme.scaffoldBackgroundColor),
        'error/surface': (scheme.error, scheme.surface),
      };
      for (final pair in pairs.entries) {
        expect(
          _contrast(pair.value.$1, pair.value.$2),
          greaterThanOrEqualTo(4.5),
          reason: pair.key,
        );
      }
    });

    test('filled buttons and the FAB read at 4.5:1', () {
      final style = theme.filledButtonTheme.style!;
      final background = style.backgroundColor!.resolve({})!;
      final foreground = style.foregroundColor!.resolve({})!;
      expect(_contrast(foreground, background), greaterThanOrEqualTo(4.5));

      final fab = theme.floatingActionButtonTheme;
      expect(
        _contrast(fab.foregroundColor!, fab.backgroundColor!),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('text buttons and outlined buttons read on the surfaces', () {
      final text = theme.textButtonTheme.style!.foregroundColor!.resolve({})!;
      final outlined = theme.outlinedButtonTheme.style!.foregroundColor!
          .resolve({})!;
      for (final surface in _lightSurfaces.values) {
        expect(_contrast(text, surface), greaterThanOrEqualTo(4.5));
        expect(_contrast(outlined, surface), greaterThanOrEqualTo(4.5));
      }
    });

    test('chip labels read at 4.5:1 selected or not', () {
      final chips = theme.chipTheme;
      final label = chips.labelStyle!.color!;
      final selectedLabel = chips.secondaryLabelStyle!.color!;
      expect(
        _contrast(label, chips.backgroundColor!),
        greaterThanOrEqualTo(4.5),
      );
      // Either style may end up on the selected fill.
      expect(_contrast(label, chips.selectedColor!), greaterThanOrEqualTo(4.5));
      expect(
        _contrast(selectedLabel, chips.selectedColor!),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('snack bars read at 4.5:1', () {
      final snackBar = theme.snackBarTheme;
      final background = snackBar.backgroundColor!;
      expect(
        _contrast(snackBar.contentTextStyle!.color!, background),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(snackBar.actionTextColor!, background),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('navigation bar icons and labels read on the bar', () {
      final bar = theme.navigationBarTheme;
      final background = bar.backgroundColor!;
      for (final states in [
        <WidgetState>{},
        {WidgetState.selected},
      ]) {
        final icon = bar.iconTheme!.resolve(states)!.color!;
        final label = bar.labelTextStyle!.resolve(states)!.color!;
        expect(_contrast(icon, background), greaterThanOrEqualTo(3));
        expect(_contrast(label, background), greaterThanOrEqualTo(4.5));
      }
    });

    test('input labels and hints read on the input fill', () {
      final inputs = theme.inputDecorationTheme;
      final fill = inputs.fillColor!;
      expect(
        _contrast(inputs.labelStyle!.color!, fill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(inputs.hintStyle!.color!, fill),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('palette lookup', () {
    test('lerp runs from one palette to the other', () {
      final start = AppPalette.dark.lerp(AppPalette.light, 0);
      final end = AppPalette.dark.lerp(AppPalette.light, 1);
      expect(start.brightness, Brightness.dark);
      expect(start.emerald, isSameColorAs(AppPalette.dark.emerald));
      expect(end.brightness, Brightness.light);
      expect(end.emerald, isSameColorAs(AppPalette.light.emerald));
      expect(end.heroGradient, hasLength(_light.heroGradient.length));
      for (final (index, stop) in end.heroGradient.indexed) {
        expect(stop, isSameColorAs(_light.heroGradient[index]));
      }
    });

    testWidgets('context.palette follows the theme', (tester) async {
      Future<AppPalette> paletteUnder(ThemeData theme) async {
        late AppPalette palette;
        await tester.pumpWidget(
          Theme(
            data: theme,
            child: Builder(
              builder: (context) {
                palette = context.palette;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        return palette;
      }

      expect(await paletteUnder(AppTheme.light()), same(AppPalette.light));
      expect(await paletteUnder(AppTheme.dark()), same(AppPalette.dark));
      // A theme built without the palette falls back on its brightness.
      expect(
        await paletteUnder(ThemeData(brightness: Brightness.dark)),
        same(AppPalette.dark),
      );
      expect(await paletteUnder(ThemeData()), same(AppPalette.light));
    });
  });
}
