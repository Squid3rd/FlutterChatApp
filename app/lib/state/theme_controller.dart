import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/palettes.dart';

/// The chosen theme mode (system / light / dark) and terminal palette, remembered on this device.
///
/// Provided above the Navigator in `main.dart`, so any route can read or change it.
/// Storage is best effort: when it fails, the choice lasts until the app closes.
class ThemeController extends ChangeNotifier {
  /// devchat is dark-first; people opt in to light or to following the OS.
  static const defaultMode = ThemeMode.dark;

  static const modeKey = 'theme_mode_v1';
  static const paletteKey = 'theme_palette_v1';

  ThemeMode get mode => _mode;
  ThemeMode _mode = defaultMode;

  DevPalette get palette => _palette;
  DevPalette _palette = DevPalette.devchat;

  /// Reads the saved choice. `main` awaits this before the first frame so the app never flashes the wrong theme.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _mode = _byName(ThemeMode.values, prefs.getString(modeKey)) ?? _mode;
      _palette = _byName(DevPalette.values, prefs.getString(paletteKey)) ?? _palette;
    } catch (e) {
      debugPrint('theme: load failed: $e');
    }
    notifyListeners();
  }

  Future<void> setMode(ThemeMode mode) async {
    if (mode == _mode) return;
    _mode = mode;
    notifyListeners();
    await _save(modeKey, mode.name);
  }

  Future<void> setPalette(DevPalette palette) async {
    if (palette == _palette) return;
    _palette = palette;
    notifyListeners();
    await _save(paletteKey, palette.name);
  }

  /// Switches to the next palette, wrapping around. Meant for a "cycle theme" shortcut or palette action.
  Future<void> cycle() => setPalette(DevPalette.values[(_palette.index + 1) % DevPalette.values.length]);

  Future<void> _save(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (e) {
      debugPrint('theme: save failed: $e');
    }
  }

  static T? _byName<T extends Enum>(List<T> values, String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}
