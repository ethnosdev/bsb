import 'package:bsb/app_state.dart';
import 'package:bsb/core/theme.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scripture/usfm.dart';

/// Builds a [UsfmParagraphStyle] applying full-opacity verse numbers,
/// optional Words of Jesus coloring from [ScriptureTheme], and optional
/// italics for translator-added (`\add`) words.
UsfmParagraphStyle buildScriptureParagraphStyle(
  BuildContext context, {
  required ParagraphFormat format,
  required TextStyle baseStyle,
  required bool wordsOfJesusInRed,
  required bool addedWordsInItalics,
}) {
  final theme = Theme.of(context);
  final scriptureTheme = theme.extension<ScriptureTheme>();
  final verseNumberColor =
      scriptureTheme?.verseNumberColor ??
      ScriptureTheme.defaultVerseNumberColor(theme.colorScheme);

  final base = UsfmParagraphStyle.usfmDefaults(
    format: format == ParagraphFormat.p ? ParagraphFormat.m : format,
    baseStyle: baseStyle,
    addedWordStyle: addedWordsInItalics ? null : const TextStyle(),
  );
  final styled = base.copyWith(
    verseNumberStyle: base.verseNumberStyle.copyWith(color: verseNumberColor),
  );

  if (!wordsOfJesusInRed) {
    return styled;
  }

  final wordsColor =
      scriptureTheme?.wordsOfJesusColor ??
      (getIt.isRegistered<AppState>()
          ? getIt<AppState>().getWordsOfJesusColor(theme.brightness)
          : ScriptureTheme.defaultWordsOfJesusColor(theme.brightness));

  return styled.copyWith(
    wordsOfJesusStyle: styled.textStyle.copyWith(color: wordsColor),
  );
}
