import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Minimal neutral palette. One "ink" colour carries emphasis; green is reserved for presence.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.text,
    required this.muted,
    required this.faint,
    required this.ink,
    required this.onInk,
    required this.online,
    required this.danger,
  });

  final Color bg; // page background
  final Color surface; // peer bubbles, inputs, chips
  final Color surfaceAlt; // pressed / hovered surfaces
  final Color border; // hairlines
  final Color text;
  final Color muted;
  final Color faint;
  final Color ink; // primary emphasis: my bubbles, buttons, badges
  final Color onInk;
  final Color online;
  final Color danger;

  static const light = Palette(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF4F4F2),
    surfaceAlt: Color(0xFFEAEAE7),
    border: Color(0xFFE8E7E4),
    text: Color(0xFF161514),
    muted: Color(0xFF75716D),
    faint: Color(0xFFA9A59F),
    ink: Color(0xFF161514),
    onInk: Color(0xFFFFFFFF),
    online: Color(0xFF22B35E),
    danger: Color(0xFFD93A2B),
  );

  static const dark = Palette(
    bg: Color(0xFF0E0E0D),
    surface: Color(0xFF1B1B1A),
    surfaceAlt: Color(0xFF252524),
    border: Color(0xFF262625),
    text: Color(0xFFF4F4F2),
    muted: Color(0xFF9C9893),
    faint: Color(0xFF6B6863),
    ink: Color(0xFFF4F4F2),
    onInk: Color(0xFF0E0E0D),
    online: Color(0xFF3DD47A),
    danger: Color(0xFFFF6B5C),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surfaceAlt: l(surfaceAlt, other.surfaceAlt),
      border: l(border, other.border),
      text: l(text, other.text),
      muted: l(muted, other.muted),
      faint: l(faint, other.faint),
      ink: l(ink, other.ink),
      onInk: l(onInk, other.onInk),
      online: l(online, other.online),
      danger: l(danger, other.danger),
    );
  }
}

extension PaletteX on BuildContext {
  Palette get c => Theme.of(this).extension<Palette>()!;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: p.ink,
      brightness: brightness,
      primary: p.ink,
      onPrimary: p.onInk,
      surface: p.bg,
      onSurface: p.text,
      error: p.danger,
    ),
  );
  final text = GoogleFonts.ibmPlexSansThaiTextTheme(base.textTheme).apply(bodyColor: p.text, displayColor: p.text);
  return base.copyWith(
    extensions: [p],
    scaffoldBackgroundColor: p.bg,
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: p.surface,
    dividerColor: p.border,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.text,
      selectionColor: p.text.withValues(alpha: 0.15),
      selectionHandleColor: p.text,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: p.onInk),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 0,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      showDragHandle: true,
      dragHandleColor: p.border,
      dragHandleSize: const Size(36, 4),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.muted, strokeWidth: 2),
  );
}
