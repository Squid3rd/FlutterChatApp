import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Terminal colour palettes. Each one is a full pair of [DevColors] token sets, one per brightness, so the
/// light / dark / system mode works the same with every palette.
///
/// The values are our own, only inspired by the classic editor themes they are named after. Every set must pass
/// WCAG AA (4.5:1) for each text role on `bg`, `panel` and `panelHi`, and for `onAccent` on `accent`;
/// `test/theme_test.dart` checks this. See DESIGN.md → "Palettes" before adding one.
enum DevPalette {
  devchat('devchat', 'ค่าเริ่มต้น: เขียวเทอร์มินัลบนพื้นเข้ม', dark: DevColors.dark, light: DevColors.light),
  dracula('dracula', 'ม่วงกับชมพูแบบ editor ยามดึก', dark: _draculaDark, light: _draculaLight),
  solarized('solarized', 'ฟ้าอมเขียว สบายตา อ่านได้นาน', dark: _solarizedDark, light: _solarizedLight),
  matrix('matrix', 'จอเขียวแบบเทอร์มินัลยุคแรก', dark: _matrixDark, light: _matrixLight);

  const DevPalette(this.label, this.description, {required this.dark, required this.light});

  /// Lowercase CLI name shown in the picker and stored in preferences.
  final String label;

  /// One Thai sentence that tells people what the palette looks like.
  final String description;

  final DevColors dark;
  final DevColors light;

  DevColors colors(Brightness brightness) => brightness == Brightness.dark ? dark : light;
}

const _draculaDark = DevColors(
  bg: Color(0xFF1E1F29),
  panel: Color(0xFF252633),
  panelHi: Color(0xFF2F3142),
  line: Color(0xFF3A3C50),
  text: Color(0xFFF2F2EC),
  muted: Color(0xFFBFC3D9),
  comment: Color(0xFF959BC4),
  accent: Color(0xFFC3A6FF),
  onAccent: Color(0xFF1B1430),
  keyword: Color(0xFF8BE9FD),
  func: Color(0xFFFF86C8),
  number: Color(0xFFFFB86C),
  string: Color(0xFFF1FA8C),
  danger: Color(0xFFFF6E6E),
);

const _draculaLight = DevColors(
  bg: Color(0xFFFAF8F2),
  panel: Color(0xFFF0EDE4),
  panelHi: Color(0xFFE6E2D6),
  line: Color(0xFFD8D3C4),
  text: Color(0xFF1F1D2B),
  muted: Color(0xFF4F4B66),
  comment: Color(0xFF5A5670),
  accent: Color(0xFF6A3FC9),
  onAccent: Color(0xFFFFFFFF),
  keyword: Color(0xFF0A6A80),
  func: Color(0xFFA8236F),
  number: Color(0xFF9A4600),
  string: Color(0xFF666200),
  danger: Color(0xFFBC2828),
);

const _solarizedDark = DevColors(
  bg: Color(0xFF00212B),
  panel: Color(0xFF002B36),
  panelHi: Color(0xFF073642),
  line: Color(0xFF0E4452),
  text: Color(0xFFE4E0CF),
  muted: Color(0xFFA9B7B9),
  comment: Color(0xFF8FA2A4),
  accent: Color(0xFF3FB8AE),
  onAccent: Color(0xFF00212B),
  keyword: Color(0xFF5AA9E8),
  func: Color(0xFFA3A5F2),
  number: Color(0xFFF08F52),
  string: Color(0xFFD9B230),
  danger: Color(0xFFF77A75),
);

const _solarizedLight = DevColors(
  bg: Color(0xFFFDF6E3),
  panel: Color(0xFFF5EEDA),
  panelHi: Color(0xFFEAE3CC),
  line: Color(0xFFDCD4BC),
  text: Color(0xFF073642),
  muted: Color(0xFF3F5B63),
  comment: Color(0xFF4C6166),
  accent: Color(0xFF1A6A63),
  onAccent: Color(0xFFFFFFFF),
  keyword: Color(0xFF1D5C99),
  func: Color(0xFF4F51A3),
  number: Color(0xFF9C3F0C),
  string: Color(0xFF735900),
  danger: Color(0xFFB02828),
);

const _matrixDark = DevColors(
  bg: Color(0xFF020805),
  panel: Color(0xFF06110A),
  panelHi: Color(0xFF0C1D12),
  line: Color(0xFF15301E),
  text: Color(0xFF9CFFB8),
  muted: Color(0xFF6FD892),
  comment: Color(0xFF55B076),
  accent: Color(0xFF39FF7A),
  onAccent: Color(0xFF021006),
  keyword: Color(0xFFB8FF6B),
  func: Color(0xFF5CF2C4),
  number: Color(0xFFE8FF8A),
  string: Color(0xFFFFD866),
  danger: Color(0xFFFF6B61),
);

const _matrixLight = DevColors(
  bg: Color(0xFFF1F8F1),
  panel: Color(0xFFE6F0E6),
  panelHi: Color(0xFFD9E7DA),
  line: Color(0xFFC6D8C8),
  text: Color(0xFF062B12),
  muted: Color(0xFF24543A),
  comment: Color(0xFF2B5A3E),
  accent: Color(0xFF0A7235),
  onAccent: Color(0xFFFFFFFF),
  keyword: Color(0xFF3B6400),
  func: Color(0xFF006A54),
  number: Color(0xFF566300),
  string: Color(0xFF7F5300),
  danger: Color(0xFFAD241C),
);
