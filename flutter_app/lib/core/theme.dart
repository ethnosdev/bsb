// ignore_for_file: use_full_hex_values_for_flutter_colors

import "package:material_ui/material_ui.dart";

export 'app_theme_presets.dart';
export 'custom_theme_config.dart';

class MaterialTheme {
  final TextTheme textTheme;

  const MaterialTheme(this.textTheme);

  static ColorScheme lightScheme() {
    return const ColorScheme(
      brightness: Brightness.light,
      primary: Color(4287123996),
      surfaceTint: Color(4287123996),
      onPrimary: Color(4294967295),
      primaryContainer: Color(4294958273),
      onPrimaryContainer: Color(4281210112),
      secondary: Color(4285815107),
      onSecondary: Color(4294967295),
      secondaryContainer: Color(4294958273),
      onSecondaryContainer: Color(4280948487),
      tertiary: Color(4284178999),
      onTertiary: Color(4294967295),
      tertiaryContainer: Color(4292929457),
      onTertiaryContainer: Color(4279836160),
      error: Color(4290386458),
      onError: Color(4294967295),
      errorContainer: Color(4294957782),
      onErrorContainer: Color(4282449922),
      surface: Color(4294965493),
      onSurface: Color(4280424980),
      onSurfaceVariant: Color(4283515963),
      outline: Color(4286805097),
      outlineVariant: Color(4292264886),
      shadow: Color(4278190080),
      scrim: Color(4278190080),
      inverseSurface: Color(4281806632),
      inversePrimary: Color(4294948730),
      primaryFixed: Color(4294958273),
      onPrimaryFixed: Color(4281210112),
      primaryFixedDim: Color(4294948730),
      onPrimaryFixedVariant: Color(4285217541),
      secondaryFixed: Color(4294958273),
      onSecondaryFixed: Color(4280948487),
      secondaryFixedDim: Color(4293116069),
      onSecondaryFixedVariant: Color(4284105262),
      tertiaryFixed: Color(4292929457),
      onTertiaryFixed: Color(4279836160),
      tertiaryFixedDim: Color(4291021719),
      onTertiaryFixedVariant: Color(4282599970),
      surfaceDim: Color(4293318605),
      surfaceBright: Color(4294965493),
      surfaceContainerLowest: Color(4294967295),
      surfaceContainerLow: Color(4294963688),
      surfaceContainer: Color(4294700001),
      surfaceContainerHigh: Color(4294305243),
      surfaceContainerHighest: Color(4293910742),
    );
  }

  ThemeData light() {
    return theme(lightScheme());
  }

  static ColorScheme darkScheme() {
    return const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(4294948730),
      surfaceTint: Color(4294948730),
      onPrimary: Color(4283180800),
      primaryContainer: Color(4285217541),
      onPrimaryContainer: Color(4294958273),
      secondary: Color(4293116069),
      onSecondary: Color(4282461209),
      secondaryContainer: Color(4284105262),
      onSecondaryContainer: Color(4294958273),
      tertiary: Color(4291021719),
      onTertiary: Color(4281152270),
      tertiaryContainer: Color(4282599970),
      onTertiaryContainer: Color(4292929457),
      error: Color(4294948011),
      onError: Color(4285071365),
      errorContainer: Color(4287823882),
      onErrorContainer: Color(4294957782),
      surface: Color(4279833100),
      onSurface: Color(4293910742),
      onSurfaceVariant: Color(4292264886),
      outline: Color(4288581250),
      outlineVariant: Color(4283515963),
      shadow: Color(4278190080),
      scrim: Color(4278190080),
      inverseSurface: Color(4293910742),
      inversePrimary: Color(4287123996),
      primaryFixed: Color(4294958273),
      onPrimaryFixed: Color(4281210112),
      primaryFixedDim: Color(4294948730),
      onPrimaryFixedVariant: Color(4285217541),
      secondaryFixed: Color(4294958273),
      onSecondaryFixed: Color(4280948487),
      secondaryFixedDim: Color(4293116069),
      onSecondaryFixedVariant: Color(4284105262),
      tertiaryFixed: Color(4292929457),
      onTertiaryFixed: Color(4279836160),
      tertiaryFixedDim: Color(4291021719),
      onTertiaryFixedVariant: Color(4282599970),
      surfaceDim: Color(4279833100),
      surfaceBright: Color(4282464049),
      surfaceContainerLowest: Color(4279504136),
      surfaceContainerLow: Color(4280424980),
      surfaceContainer: Color(4280688152),
      surfaceContainerHigh: Color(4281411618),
      surfaceContainerHighest: Color(4282135340),
    );
  }

  ThemeData dark() {
    return theme(darkScheme());
  }

  static PopupMenuThemeData _popupMenuTheme(
    TextTheme textTheme,
    ColorScheme colorScheme,
  ) {
    final baseStyle = textTheme.labelLarge ?? const TextStyle();
    final menuTextStyle = baseStyle.copyWith(
      fontSize: 20.0,
      fontWeight: FontWeight.w400,
      color: colorScheme.onSurface,
    );
    return PopupMenuThemeData(
      textStyle: menuTextStyle,
      labelTextStyle: WidgetStatePropertyAll(menuTextStyle),
    );
  }

  ThemeData theme(ColorScheme colorScheme) {
    final appliedTextTheme = textTheme.apply(
      bodyColor: colorScheme.onSurface,
      displayColor: colorScheme.onSurface,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: colorScheme.brightness,
      colorScheme: colorScheme,
      textTheme: appliedTextTheme,
      popupMenuTheme: _popupMenuTheme(appliedTextTheme, colorScheme),
      extensions: [
        ScriptureTheme(
          wordsOfJesusColor: ScriptureTheme.defaultWordsOfJesusColor(
            colorScheme.brightness,
          ),
          verseNumberColor: ScriptureTheme.defaultVerseNumberColor(colorScheme),
        ),
      ],
      scaffoldBackgroundColor: colorScheme.surface,
      canvasColor: colorScheme.surface,
    );
  }

  static ThemeData buildTheme({
    required ColorScheme colorScheme,
    String fontFamily = 'Charis',
    Color? wordsOfJesusColor,
    Color? verseNumberColor,
  }) {
    final effectiveWordsOfJesusColor =
        wordsOfJesusColor ??
        ScriptureTheme.defaultWordsOfJesusColor(colorScheme.brightness);
    final effectiveVerseNumberColor =
        verseNumberColor ?? ScriptureTheme.defaultVerseNumberColor(colorScheme);

    final baseTextTheme = colorScheme.brightness == Brightness.dark
        ? ThemeData.dark().textTheme
        : ThemeData.light().textTheme;
    final textTheme = baseTextTheme.apply(
      fontFamily: fontFamily,
      bodyColor: colorScheme.onSurface,
      displayColor: colorScheme.onSurface,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: colorScheme.brightness,
      colorScheme: colorScheme,
      textTheme: textTheme,
      popupMenuTheme: _popupMenuTheme(textTheme, colorScheme),
      extensions: [
        ScriptureTheme(
          wordsOfJesusColor: effectiveWordsOfJesusColor,
          verseNumberColor: effectiveVerseNumberColor,
        ),
      ],
      scaffoldBackgroundColor: colorScheme.surface,
      canvasColor: colorScheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: colorScheme.surface,
        selectedItemColor: colorScheme.onSurface,
        unselectedItemColor: colorScheme.onSurface,
      ),
    );
  }
}

/// Theme extension for scripture-specific custom styling, such as Words of Jesus
/// and verse number colors.
@immutable
class ScriptureTheme extends ThemeExtension<ScriptureTheme> {
  final Color wordsOfJesusColor;
  final Color verseNumberColor;

  const ScriptureTheme({
    required this.wordsOfJesusColor,
    this.verseNumberColor = const Color(0xFF7E756B),
  });

  /// Standard red / soft-coral color used for Words of Jesus when not customized.
  static Color defaultWordsOfJesusColor(Brightness brightness) {
    return brightness == Brightness.dark
        ? const Color(0xFFFF8A80)
        : const Color(0xFFB71C1C);
  }

  /// Default subtle color for verse numbers derived from [colorScheme].
  static Color defaultVerseNumberColor(ColorScheme colorScheme) {
    return defaultVerseNumberColorFor(
      textColor: colorScheme.onSurface,
      backgroundColor: colorScheme.surface,
    );
  }

  /// Computes the default subtle verse number color by blending [textColor]
  /// 40% toward [backgroundColor] (matching 60% text opacity on an opaque
  /// surface while remaining an opaque color for custom palettes).
  static Color defaultVerseNumberColorFor({
    required Color textColor,
    required Color backgroundColor,
  }) {
    return Color.lerp(textColor, backgroundColor, 0.40)!;
  }

  @override
  ScriptureTheme copyWith({Color? wordsOfJesusColor, Color? verseNumberColor}) {
    return ScriptureTheme(
      wordsOfJesusColor: wordsOfJesusColor ?? this.wordsOfJesusColor,
      verseNumberColor: verseNumberColor ?? this.verseNumberColor,
    );
  }

  @override
  ScriptureTheme lerp(ThemeExtension<ScriptureTheme>? other, double t) {
    if (other is! ScriptureTheme) return this;
    return ScriptureTheme(
      wordsOfJesusColor:
          Color.lerp(wordsOfJesusColor, other.wordsOfJesusColor, t) ??
          wordsOfJesusColor,
      verseNumberColor:
          Color.lerp(verseNumberColor, other.verseNumberColor, t) ??
          verseNumberColor,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScriptureTheme &&
          runtimeType == other.runtimeType &&
          wordsOfJesusColor == other.wordsOfJesusColor &&
          verseNumberColor == other.verseNumberColor;

  @override
  int get hashCode => Object.hash(wordsOfJesusColor, verseNumberColor);
}
