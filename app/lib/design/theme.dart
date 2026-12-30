import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'palettes.dart';
import 'tokens.dart';

/// Builds the app theme from the tokens of [palette] for [brightness].
///
/// One family: JetBrains Mono for Latin/code, with IBM Plex Sans Thai as the fallback for Thai glyphs.
ThemeData buildDevTheme(Brightness brightness, {DevPalette palette = DevPalette.devchat}) {
  final c = palette.colors(brightness);
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: c.accent,
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      surface: c.bg,
      onSurface: c.text,
      error: c.danger,
    ),
  );
  final thai = GoogleFonts.ibmPlexSansThai().fontFamily!;
  final text = GoogleFonts.jetBrainsMonoTextTheme(base.textTheme)
      .apply(bodyColor: c.text, displayColor: c.text, fontFamilyFallback: [thai]);

  return base.copyWith(
    extensions: [c],
    scaffoldBackgroundColor: c.bg,
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: c.panelHi,
    focusColor: c.panelHi,
    dividerColor: c.line,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.accent,
      selectionColor: c.accent.withValues(alpha: 0.25),
      selectionHandleColor: c.accent,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.panelHi,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: c.line),
      ),
      textStyle: text.bodySmall?.copyWith(color: c.text),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.panelHi,
      contentTextStyle: text.bodyMedium?.copyWith(color: c.text),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.md),
        side: BorderSide(color: c.line),
      ),
      elevation: 0,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.panel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.lg)),
        side: BorderSide(color: c.line),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
  );
}
