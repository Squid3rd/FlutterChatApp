# Stream C — terminal themes (frontend-engineer #2)

## What shipped

- **C1** Theme mode `system` / `light` / `dark` plus palettes `devchat` (default), `dracula`, `solarized`, `matrix`.
  Each palette has a full dark and light `DevColors` set (8 sets total). The choice is saved in
  `shared_preferences` (`theme_mode_v1`, `theme_palette_v1`). The picker lives in Profile → `// appearance` and shows
  a live `PaletteSwatch` preview for each palette in the current brightness.
- **C2** `ThemeController` (ChangeNotifier) in `app/lib/state/theme_controller.dart`: `mode`, `palette`, `load()`,
  `setMode()`, `setPalette()`, `cycle()`. `cycle()` moves to the next palette and wraps around; it does not change the mode.
  It is provided in `main()` with `MultiProvider`, above `MaterialApp`, so every route can reach it.
  Stream B can call `context.read<ThemeController>().cycle()`.

## Files

| File | Change |
|---|---|
| `app/lib/design/palettes.dart` (new) | `DevPalette` enum + 6 new token sets |
| `app/lib/design/palette_swatch.dart` (new) | `PaletteSwatch` mini-terminal preview |
| `app/lib/design/tokens.dart` | devchat light tokens retuned to pass AA; `Motion.of` falls back to the platform setting above `MaterialApp` |
| `app/lib/design/theme.dart` | `buildDevTheme(brightness, {palette})` |
| `app/lib/design/design.dart`, `gallery.dart` | exports; gallery `// palettes` section (dark + light swatches) |
| `app/lib/state/theme_controller.dart` (new) | controller + persistence |
| `app/lib/main.dart` | awaits `theme.load()` before `runApp`; `themeMode`/palette from the controller; theme cross-fade via `Motion.of` |
| `app/lib/ui/theme_picker.dart` (new), `app/lib/ui/profile_screen.dart` | picker + `// appearance` section |
| `app/DESIGN.md` | "Palettes and theme mode" section, `PaletteSwatch` row, checklist line |
| `app/test/theme_test.dart` (new) | contrast per palette × brightness, controller, picker, all-palette screen renders |
| `app/test/launch_test.dart`, `app/test/widget_test.dart` | provide `ThemeController`; gallery test surface 4000→5000px (gallery grew) |

## Decisions

- **Default stays dark devchat**, so nothing changes for existing users until they pick.
- **No flash at startup**: `main()` already awaits date formatting, so it also awaits `ThemeController.load()` (one
  prefs read). If storage fails, the default is used and the error is logged with `debugPrint`.
- **devchat light tokens changed** (`accent`, `comment`, `keyword`, `number`, `string`, `danger`). The old values
  failed AA on `panel` and `panelHi` (accent was 3.5:1 on panelHi, onAccent on accent 4.4:1). Dark devchat is unchanged.
- **Contrast scope**: all text roles on `bg` / `panel` / `panelHi`, and `onAccent` on `accent`. `line` is a decorative
  1px rule and is not checked (it is about 1.3–1.6:1 in every palette, the same as before).
- The profile screen shows `// appearance` only when a `ThemeController` is in the tree. `main.dart` always provides
  one. This lets the existing `ux_test` helpers, which belong to another stream, keep pumping `ProfileScreen` on its own.
- The picker is in `lib/ui/` because it reads app state. `PaletteSwatch` is in `lib/design/` because it is a pure
  token preview and the gallery uses it too.

## Follow-ups

- Stream B: wire a "cycle theme" action in the palette to `ThemeController.cycle()`.
- The other `ThemeData(extensions: [DevColors.dark])` test helpers could move to `buildDevTheme` later. Out of scope.
- A `/theme <name>` slash command (W8) could call `setPalette`. That needs `lib/chat/commands.dart`, which this
  stream does not own.
