import 'package:material_ui/material_ui.dart';

class AppTheme {
  static const String spaceGroteskFont = 'SpaceGrotesk';
  static const String manropeFont = 'Manrope';

  static const Color ink = Color(0xFF14201D);
  static const Color mist = Color(0xFFF3F6F5);
  static const Color surfaceMuted = Color(0xFFEDF2F0);
  static const Color line = Color(0xFFDCE5E1);
  static const Color emerald = Color(0xFF0B8F6A);
  static const Color teal = Color(0xFF087D7B);
  static const Color amber = Color(0xFFE09A2D);
  static const Color blue = Color(0xFF3568D4);
  static const Color rose = Color(0xFFD94C5C);

  // Dark neon design tokens for the futuristic dashboard redesign.
  static const Color voidBlack = Color(0xFF05070C);
  static const Color nebula = Color(0xFF0D1220);
  static const Color nebulaAlt = Color(0xFF141B2E);
  static const Color glassBorder = Color(0x1FFFFFFF);
  static const Color glassBorderStrong = Color(0x3DFFFFFF);
  static const Color neonEmerald = Color(0xFF3CF2C0);
  static const Color neonViolet = Color(0xFF9B7BFF);
  static const Color neonCyan = Color(0xFF4FE0FF);
  static const Color neonAmber = Color(0xFFFFC15C);
  static const Color neonRose = Color(0xFFFF5C88);
  static const Color textOnDark = Color(0xFFF2F5FA);
  static const Color textMutedOnDark = Color(0xFF8A94AC);

  // Light ("daylight") counterparts of the neon tokens. The neon accents
  // are made to glow on near-black and fall to 1.4-2.5:1 on white, so the
  // light theme uses deep shades of the same hues: each reads at 4.5:1 or
  // better as text on white, on the light canvas and on its own 16% tint
  // (see test/light_theme_contrast_test.dart).
  static const Color dayEmerald = Color(0xFF036B4C);
  static const Color dayViolet = Color(0xFF6D28D9);
  static const Color dayCyan = Color(0xFF00629B);
  static const Color dayAmber = Color(0xFF875200);
  static const Color dayRose = Color(0xFFAE1F45);
  static const Color dayTeal = Color(0xFF0D6862);
  static const Color dayBlue = Color(0xFF2A56B8);
  static const Color dayCanvas = Color(0xFFF3F5FA);
  static const Color dayPanel = Color(0xFFFFFFFF);
  static const Color dayPanelAlt = Color(0xFFEDF1F7);
  static const Color dayBorder = Color(0xFFDCE2EC);
  static const Color dayBorderStrong = Color(0xFFB3BDCE);
  static const Color dayText = Color(0xFF121826);
  static const Color dayTextMuted = Color(0xFF586275);

  /// A cycle of the neon accents used to give list items (categories,
  /// people) a stable, distinct color by identity rather than everything
  /// sharing one flat tone - the same trick contact apps and pie charts
  /// use so a list is scannable by color, not just by reading every label.
  /// These are the dark theme's; [AppPalette.colorForLabel] gives the
  /// current theme's.
  static const List<Color> identityPalette = [
    neonEmerald,
    neonViolet,
    neonAmber,
    neonCyan,
    neonRose,
    teal,
  ];

  /// Deterministic: the same label always maps to the same color, so a
  /// category or person keeps its color across app restarts and screens.
  static Color colorForLabel(String label) {
    return identityPalette[identityIndexForLabel(label)];
  }

  /// Which entry of an identity palette [label] gets. Both themes use the
  /// same index, so a category keeps its hue when the theme changes.
  static int identityIndexForLabel(String label) {
    final normalized = label.trim().toLowerCase();
    if (normalized.isEmpty) return 0;
    final hash = normalized.codeUnits.fold<int>(0, (sum, unit) => sum + unit);
    return hash % identityPalette.length;
  }

  /// Daylight version of the neon glass design: the same type, shapes and
  /// accents as [dark], on light surfaces with deep accent shades.
  static ThemeData light() {
    const scheme = ColorScheme.light(
      brightness: Brightness.light,
      primary: dayEmerald,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFD3EEE3),
      onPrimaryContainer: Color(0xFF023D2C),
      secondary: dayViolet,
      onSecondary: Colors.white,
      secondaryContainer: Color(0xFFEAE2FC),
      onSecondaryContainer: Color(0xFF3A1786),
      tertiary: dayCyan,
      onTertiary: Colors.white,
      tertiaryContainer: Color(0xFFD5E8F5),
      onTertiaryContainer: Color(0xFF003857),
      error: dayRose,
      onError: Colors.white,
      errorContainer: Color(0xFFFBE2E8),
      onErrorContainer: Color(0xFF6A1229),
      surface: dayPanel,
      onSurface: dayText,
      onSurfaceVariant: dayTextMuted,
      surfaceContainerHighest: dayPanelAlt,
      outline: dayBorderStrong,
      outlineVariant: dayBorder,
      shadow: Color(0x1F121826),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: dayCanvas,
      splashFactory: InkSparkle.splashFactory,
      textTheme: _neonTextTheme(dayText),
      extensions: const [AppPalette.light],
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        toolbarHeight: 64,
        backgroundColor: Colors.transparent,
        foregroundColor: dayText,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          fontFamily: spaceGroteskFont,
          color: dayText,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: dayPanel,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: dayBorder),
        ),
      ),
      dividerTheme: const DividerThemeData(color: dayBorder, thickness: 1),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: dayText.withValues(alpha: 0.36),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: dayEmerald,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontFamily: manropeFont,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: dayText,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: const BorderSide(color: dayBorderStrong),
          textStyle: const TextStyle(
            fontFamily: manropeFont,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: dayCyan,
          textStyle: const TextStyle(
            fontFamily: manropeFont,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: dayText,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        elevation: 2,
        highlightElevation: 4,
        backgroundColor: dayEmerald,
        foregroundColor: Colors.white,
        shape: StadiumBorder(),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        elevation: 0,
        backgroundColor: dayPanel,
        indicatorColor: dayEmerald.withValues(alpha: 0.14),
        surfaceTintColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          return IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? dayEmerald
                : dayTextMuted,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return TextStyle(
            fontFamily: manropeFont,
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? dayText
                : dayTextMuted,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dayCanvas,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        labelStyle: const TextStyle(
          fontFamily: manropeFont,
          color: dayTextMuted,
          fontWeight: FontWeight.w600,
        ),
        hintStyle: const TextStyle(
          fontFamily: manropeFont,
          color: Color(0xFF636C80),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: dayBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: dayEmerald, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: dayRose),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: dayRose, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: dayPanel,
        // A light tint rather than a solid accent, so the label reads the
        // same whichever of the two label styles the chip picks.
        selectedColor: const Color(0xFFD3EEE3),
        disabledColor: dayPanelAlt,
        side: const BorderSide(color: dayBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
        labelStyle: const TextStyle(
          fontFamily: manropeFont,
          color: dayText,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        secondaryLabelStyle: const TextStyle(
          fontFamily: manropeFont,
          color: Color(0xFF023D2C),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: const WidgetStatePropertyAll(BorderSide(color: dayBorder)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: manropeFont,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dayPanel,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: dayBorder),
        ),
      ),
      // Inverse, as Material's light snack bars are: dark ink with white
      // text stands out over the light pages it floats on.
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dayText,
        actionTextColor: const Color(0xFF7FE0BC),
        contentTextStyle: const TextStyle(
          fontFamily: manropeFont,
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  /// Dark neon fintech theme: near-black canvas, glass surfaces, glowing
  /// emerald/violet/cyan accents. Currently scoped to the dashboard preview
  /// (applied locally via a `Theme` wrapper) ahead of a full app rollout.
  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      brightness: Brightness.dark,
      primary: neonEmerald,
      onPrimary: Color(0xFF04231A),
      primaryContainer: Color(0xFF123B30),
      onPrimaryContainer: neonEmerald,
      secondary: neonViolet,
      onSecondary: Color(0xFF1C1240),
      secondaryContainer: Color(0xFF241A4D),
      onSecondaryContainer: neonViolet,
      tertiary: neonCyan,
      onTertiary: Color(0xFF07303B),
      tertiaryContainer: Color(0xFF0F3A47),
      onTertiaryContainer: neonCyan,
      error: neonRose,
      errorContainer: Color(0xFF3B1424),
      onErrorContainer: neonRose,
      surface: nebula,
      onSurface: textOnDark,
      onSurfaceVariant: textMutedOnDark,
      outline: Color(0xFF3A4560),
      outlineVariant: glassBorder,
      shadow: Color(0xCC000000),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: voidBlack,
      splashFactory: InkSparkle.splashFactory,
      textTheme: _neonTextTheme(textOnDark),
      extensions: const [AppPalette.dark],
      appBarTheme: AppBarTheme(
        centerTitle: false,
        toolbarHeight: 64,
        backgroundColor: Colors.transparent,
        foregroundColor: textOnDark,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(
          fontFamily: spaceGroteskFont,
          color: textOnDark,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: nebula,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: glassBorder),
        ),
      ),
      dividerTheme: const DividerThemeData(color: glassBorder, thickness: 1),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: Colors.black.withValues(alpha: 0.62),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: neonEmerald,
          foregroundColor: const Color(0xFF04231A),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontFamily: manropeFont,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textOnDark,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: const BorderSide(color: glassBorderStrong),
          textStyle: const TextStyle(
            fontFamily: manropeFont,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: neonCyan,
          textStyle: const TextStyle(
            fontFamily: manropeFont,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: textOnDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        elevation: 0,
        highlightElevation: 0,
        backgroundColor: neonEmerald,
        foregroundColor: Color(0xFF04231A),
        shape: StadiumBorder(),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        elevation: 0,
        backgroundColor: nebula,
        indicatorColor: neonEmerald.withValues(alpha: 0.16),
        surfaceTintColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          return IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? neonEmerald
                : textMutedOnDark,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return TextStyle(
            fontFamily: manropeFont,
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? textOnDark
                : textMutedOnDark,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: nebulaAlt,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        labelStyle: const TextStyle(
          fontFamily: manropeFont,
          color: textMutedOnDark,
          fontWeight: FontWeight.w600,
        ),
        hintStyle: TextStyle(
          fontFamily: manropeFont,
          color: textMutedOnDark.withValues(alpha: 0.7),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: glassBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: neonEmerald, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: neonRose),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: neonRose, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: nebulaAlt,
        selectedColor: neonEmerald,
        disabledColor: nebula,
        side: const BorderSide(color: glassBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
        labelStyle: const TextStyle(
          fontFamily: manropeFont,
          color: textOnDark,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        secondaryLabelStyle: const TextStyle(
          fontFamily: manropeFont,
          color: Color(0xFF04231A),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: const WidgetStatePropertyAll(BorderSide(color: glassBorder)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: manropeFont,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: nebulaAlt,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: glassBorder),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: nebulaAlt,
        contentTextStyle: const TextStyle(
          fontFamily: manropeFont,
          color: textOnDark,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: glassBorder),
        ),
      ),
    );
  }

  static TextTheme _textTheme(Color color) {
    return TextTheme(
      displaySmall: TextStyle(
        color: color,
        fontSize: 34,
        height: 1.05,
        fontWeight: FontWeight.w800,
        letterSpacing: 0,
      ),
      headlineSmall: TextStyle(
        color: color,
        fontSize: 26,
        height: 1.12,
        fontWeight: FontWeight.w800,
        letterSpacing: 0,
      ),
      titleLarge: TextStyle(
        color: color,
        fontSize: 21,
        height: 1.2,
        fontWeight: FontWeight.w800,
        letterSpacing: 0,
      ),
      titleMedium: TextStyle(
        color: color,
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w800,
        letterSpacing: 0,
      ),
      titleSmall: TextStyle(
        color: color,
        fontSize: 14,
        height: 1.35,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
      bodyLarge: TextStyle(
        color: color,
        fontSize: 16,
        height: 1.45,
        letterSpacing: 0,
      ),
      bodyMedium: TextStyle(
        color: color,
        fontSize: 14,
        height: 1.45,
        letterSpacing: 0,
      ),
      bodySmall: TextStyle(
        color: color,
        fontSize: 12,
        height: 1.4,
        letterSpacing: 0,
      ),
      labelLarge: TextStyle(
        color: color,
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
      labelMedium: TextStyle(
        color: color,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
      labelSmall: TextStyle(
        color: color,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
      ),
    );
  }

  /// Same type scale as [_textTheme], with a technical display face for
  /// headlines/figures and a clean grotesk for body copy.
  static TextTheme _neonTextTheme(Color color) {
    final base = _textTheme(color);
    TextStyle display(TextStyle? style) => (style ?? const TextStyle())
        .copyWith(fontFamily: spaceGroteskFont, letterSpacing: -0.2);
    TextStyle body(TextStyle? style) =>
        (style ?? const TextStyle()).copyWith(fontFamily: manropeFont);

    return base.copyWith(
      displaySmall: display(base.displaySmall),
      headlineSmall: display(base.headlineSmall),
      titleLarge: display(base.titleLarge),
      titleMedium: display(base.titleMedium),
      titleSmall: body(base.titleSmall),
      bodyLarge: body(base.bodyLarge),
      bodyMedium: body(base.bodyMedium),
      bodySmall: body(base.bodySmall),
      labelLarge: body(base.labelLarge),
      labelMedium: body(base.labelMedium),
      labelSmall: body(base.labelSmall),
    );
  }
}

/// The colours widgets paint with, for the current theme: the accents
/// (income green, expense rose, transfer cyan and so on) and the surfaces
/// and text they sit on. Widgets read it with `context.palette`.
///
/// [dark] is exactly the neon tokens on [AppTheme]; [light] has deep shades
/// of the same hues that read on white. Use these rather than the
/// `AppTheme.neon*` constants, which only suit the dark theme.
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brightness,
    required this.emerald,
    required this.violet,
    required this.cyan,
    required this.amber,
    required this.rose,
    required this.teal,
    required this.blue,
    required this.danger,
    required this.onAccent,
    required this.canvas,
    required this.panel,
    required this.panelAlt,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textMuted,
    required this.foreground,
    required this.heroGradient,
    required this.headerGradient,
  });

  static const dark = AppPalette(
    brightness: Brightness.dark,
    emerald: AppTheme.neonEmerald,
    violet: AppTheme.neonViolet,
    cyan: AppTheme.neonCyan,
    amber: AppTheme.neonAmber,
    rose: AppTheme.neonRose,
    teal: AppTheme.teal,
    blue: AppTheme.blue,
    danger: AppTheme.rose,
    onAccent: Color(0xFF04231A),
    canvas: AppTheme.voidBlack,
    panel: AppTheme.nebula,
    panelAlt: AppTheme.nebulaAlt,
    border: AppTheme.glassBorder,
    borderStrong: AppTheme.glassBorderStrong,
    text: AppTheme.textOnDark,
    textMuted: AppTheme.textMutedOnDark,
    foreground: Color(0xFFFFFFFF),
    heroGradient: [Color(0xFF0F1A2E), Color(0xFF162447), Color(0xFF0D1220)],
    headerGradient: [Color(0xFF162447), Color(0xFF0D1220)],
  );

  static const light = AppPalette(
    brightness: Brightness.light,
    emerald: AppTheme.dayEmerald,
    violet: AppTheme.dayViolet,
    cyan: AppTheme.dayCyan,
    amber: AppTheme.dayAmber,
    rose: AppTheme.dayRose,
    teal: AppTheme.dayTeal,
    blue: AppTheme.dayBlue,
    danger: AppTheme.dayRose,
    onAccent: Color(0xFFFFFFFF),
    canvas: AppTheme.dayCanvas,
    panel: AppTheme.dayPanel,
    panelAlt: AppTheme.dayPanelAlt,
    border: AppTheme.dayBorder,
    borderStrong: AppTheme.dayBorderStrong,
    text: AppTheme.dayText,
    textMuted: AppTheme.dayTextMuted,
    foreground: AppTheme.dayText,
    heroGradient: [Color(0xFFFFFFFF), Color(0xFFEEF3FC), Color(0xFFF1F8F5)],
    headerGradient: [Color(0xFFFFFFFF), Color(0xFFEEF3FC)],
  );

  /// The current theme's palette. Falls back on the theme's brightness
  /// when the theme was built without one (plain `ThemeData` in tests).
  static AppPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppPalette>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  final Brightness brightness;

  /// Income, money in, success, the main action.
  final Color emerald;
  final Color violet;

  /// Transfers, information, links.
  final Color cyan;

  /// Warnings, budgets near their limit.
  final Color amber;

  /// Expenses, money out, errors.
  final Color rose;
  final Color teal;
  final Color blue;

  /// Fill of destructive confirm buttons (white label).
  final Color danger;

  /// Text and icons on a solid accent fill: dark ink on the neon accents,
  /// white on the deep light-theme ones.
  final Color onAccent;

  /// The page background.
  final Color canvas;

  /// Cards and panels on the canvas.
  final Color panel;

  /// A raised or inset panel: input fills, chips, panels inside panels.
  final Color panelAlt;

  /// Hairline borders of cards and panels.
  final Color border;

  /// Borders that need to stand out a little more.
  final Color borderStrong;
  final Color text;
  final Color textMuted;

  /// What the dark design used plain white for: the strongest text and
  /// faint overlays (`foreground.withValues(alpha: 0.04)`). Ink in light.
  final Color foreground;

  /// The dashboard's balance card.
  final List<Color> heroGradient;

  /// Header panels such as the one at the top of Settings.
  final List<Color> headerGradient;

  bool get isDark => brightness == Brightness.dark;

  /// Same order as [AppTheme.identityPalette].
  List<Color> get identity => [emerald, violet, amber, cyan, rose, teal];

  /// The theme's version of [AppTheme.colorForLabel]: the same label gets
  /// the same hue in both themes.
  Color colorForLabel(String label) =>
      identity[AppTheme.identityIndexForLabel(label)];

  /// Text the dark design showed as white at [darkAlpha] (captions on the
  /// balance card): the same in dark, the muted text colour in light,
  /// where ink at that alpha would be too faint to read.
  Color subtleForeground(double darkAlpha) =>
      isDark ? foreground.withValues(alpha: darkAlpha) : textMuted;

  @override
  AppPalette copyWith({
    Brightness? brightness,
    Color? emerald,
    Color? violet,
    Color? cyan,
    Color? amber,
    Color? rose,
    Color? teal,
    Color? blue,
    Color? danger,
    Color? onAccent,
    Color? canvas,
    Color? panel,
    Color? panelAlt,
    Color? border,
    Color? borderStrong,
    Color? text,
    Color? textMuted,
    Color? foreground,
    List<Color>? heroGradient,
    List<Color>? headerGradient,
  }) {
    return AppPalette(
      brightness: brightness ?? this.brightness,
      emerald: emerald ?? this.emerald,
      violet: violet ?? this.violet,
      cyan: cyan ?? this.cyan,
      amber: amber ?? this.amber,
      rose: rose ?? this.rose,
      teal: teal ?? this.teal,
      blue: blue ?? this.blue,
      danger: danger ?? this.danger,
      onAccent: onAccent ?? this.onAccent,
      canvas: canvas ?? this.canvas,
      panel: panel ?? this.panel,
      panelAlt: panelAlt ?? this.panelAlt,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      text: text ?? this.text,
      textMuted: textMuted ?? this.textMuted,
      foreground: foreground ?? this.foreground,
      heroGradient: heroGradient ?? this.heroGradient,
      headerGradient: headerGradient ?? this.headerGradient,
    );
  }

  @override
  AppPalette lerp(covariant ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    List<Color> mixAll(List<Color> a, List<Color> b) {
      if (a.length != b.length) return t < 0.5 ? a : b;
      return [for (var i = 0; i < a.length; i++) mix(a[i], b[i])];
    }

    return AppPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      emerald: mix(emerald, other.emerald),
      violet: mix(violet, other.violet),
      cyan: mix(cyan, other.cyan),
      amber: mix(amber, other.amber),
      rose: mix(rose, other.rose),
      teal: mix(teal, other.teal),
      blue: mix(blue, other.blue),
      danger: mix(danger, other.danger),
      onAccent: mix(onAccent, other.onAccent),
      canvas: mix(canvas, other.canvas),
      panel: mix(panel, other.panel),
      panelAlt: mix(panelAlt, other.panelAlt),
      border: mix(border, other.border),
      borderStrong: mix(borderStrong, other.borderStrong),
      text: mix(text, other.text),
      textMuted: mix(textMuted, other.textMuted),
      foreground: mix(foreground, other.foreground),
      heroGradient: mixAll(heroGradient, other.heroGradient),
      headerGradient: mixAll(headerGradient, other.headerGradient),
    );
  }
}

/// `context.palette.cyan` and so on: see [AppPalette].
extension AppPaletteContext on BuildContext {
  AppPalette get palette => AppPalette.of(this);
}
