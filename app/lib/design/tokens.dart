// devchat design tokens. Every colour, size and duration used by the UI comes from here.
// See DESIGN.md for the rules on how to use them.

import 'package:material_ui/material_ui.dart';

/// Colour roles, named after what they mean in a code editor rather than how they look.
@immutable
class DevColors extends ThemeExtension<DevColors> {
  const DevColors({
    required this.bg,
    required this.panel,
    required this.panelHi,
    required this.line,
    required this.text,
    required this.muted,
    required this.comment,
    required this.accent,
    required this.onAccent,
    required this.keyword,
    required this.func,
    required this.number,
    required this.string,
    required this.danger,
  });

  final Color bg; // editor background
  final Color panel; // sidebars, inputs, title bars
  final Color panelHi; // hover / pressed / selected rows
  final Color line; // 1px borders and rules
  final Color text; // primary text
  final Color muted; // secondary text
  final Color comment; // tertiary text, timestamps, `// labels`
  final Color accent; // the one action colour: prompt, cursor, primary button, "you"
  final Color onAccent;
  final Color keyword; // syntax colours, used for user handles and highlights
  final Color func;
  final Color number;
  final Color string;
  final Color danger;

  /// Colours a user's handle/identicon can take. Picked deterministically per user id.
  List<Color> get handles => [keyword, func, number, string];

  /// The `devchat` palette. Other palettes live in `palettes.dart`.
  static const dark = DevColors(
    bg: Color(0xFF0C0F14),
    panel: Color(0xFF12161D),
    panelHi: Color(0xFF1A202A),
    line: Color(0xFF222935),
    text: Color(0xFFD6DCE4),
    muted: Color(0xFF9AA5B4),
    comment: Color(0xFF7E8A9B),
    accent: Color(0xFF4AE38A),
    onAccent: Color(0xFF06140C),
    keyword: Color(0xFF6CB6FF),
    func: Color(0xFFC49BFF),
    number: Color(0xFFFFAB5E),
    string: Color(0xFFF2CC60),
    danger: Color(0xFFFF6E66),
  );

  static const light = DevColors(
    bg: Color(0xFFFBFAF7),
    panel: Color(0xFFF2F0EA),
    panelHi: Color(0xFFE8E5DC),
    line: Color(0xFFDDD9CE),
    text: Color(0xFF1E232B),
    muted: Color(0xFF555D69),
    comment: Color(0xFF5B6270),
    accent: Color(0xFF0A7440),
    onAccent: Color(0xFFFFFFFF),
    keyword: Color(0xFF1F5FBF),
    func: Color(0xFF7A3FD1),
    number: Color(0xFF9A4806),
    string: Color(0xFF735800),
    danger: Color(0xFFB12D26),
  );

  @override
  DevColors copyWith() => this;

  @override
  DevColors lerp(DevColors? o, double t) {
    if (o == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return DevColors(
      bg: l(bg, o.bg),
      panel: l(panel, o.panel),
      panelHi: l(panelHi, o.panelHi),
      line: l(line, o.line),
      text: l(text, o.text),
      muted: l(muted, o.muted),
      comment: l(comment, o.comment),
      accent: l(accent, o.accent),
      onAccent: l(onAccent, o.onAccent),
      keyword: l(keyword, o.keyword),
      func: l(func, o.func),
      number: l(number, o.number),
      string: l(string, o.string),
      danger: l(danger, o.danger),
    );
  }
}

/// 4-pt spacing scale. Use these instead of raw numbers.
abstract final class Space {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

/// Corners stay small and sharp — this is a terminal, not a toy.
abstract final class Radii {
  static const double sm = 4;
  static const double md = 6;
  static const double lg = 10;
}

/// Type scale (monospace). Sizes only; colour and weight are applied at use site.
abstract final class TypeScale {
  static const double caption = 11.5;
  static const double small = 12.5;
  static const double body = 14;
  static const double bodyLg = 15;
  static const double title = 18;
  static const double display = 26;
}

/// Motion: short, purposeful, and switched off when the OS asks for reduced motion.
abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const base = Duration(milliseconds: 200);
  static const slow = Duration(milliseconds: 320);
  static const flash = Duration(milliseconds: 900); // new-line highlight fade

  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const pop = Curves.easeOutBack;

  /// Returns [d], or zero when the platform requests reduced motion.
  /// Above `MaterialApp` there is no MediaQuery yet, so the platform setting is read directly.
  static Duration of(BuildContext context, Duration d) {
    final reduce =
        MediaQuery.maybeDisableAnimationsOf(context) ??
        View.maybeOf(context)?.platformDispatcher.accessibilityFeatures.disableAnimations ??
        false;
    return reduce ? Duration.zero : d;
  }
}

extension DevContext on BuildContext {
  DevColors get dev => Theme.of(this).extension<DevColors>()!;

  /// Stable colour for a user id, from the handle palette.
  Color handleColor(String userId) {
    final h = userId.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x3fffffff);
    final palette = dev.handles;
    return palette[(h * 7 + (h >> 7)) % palette.length];
  }
}
