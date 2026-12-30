import 'dart:async';
import 'dart:math' as math;

import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/design/gallery.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/state/theme_controller.dart';
import 'package:aurora_chat/ui/auth_screen.dart';
import 'package:aurora_chat/ui/home_screen.dart';
import 'package:aurora_chat/ui/profile_screen.dart';
import 'package:aurora_chat/ui/theme_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WCAG 2.x relative luminance.
double _luminance(Color c) {
  double channel(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final (hi, lo) = (math.max(_luminance(a), _luminance(b)), math.min(_luminance(a), _luminance(b)));
  return (hi + 0.05) / (lo + 0.05);
}

const _aa = 4.5;

/// The first frame starts the theme cross-fade; the second lands after it ends.
Future<void> _finishThemeAnimation(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

class _FakeApi extends ApiClient {
  _FakeApi() {
    token = 'test';
  }

  @override
  Future<List<Map<String, dynamic>>> conversations() async => [
    {
      'id': 'c1',
      'peer': {'id': 'u2', 'name': 'Bob', 'email': 'b@x.dev', 'online': true, 'lastSeen': '2026-01-01T00:00:00Z'},
      'lastMessage': {
        'id': 'm1',
        'conversationId': 'c1',
        'senderId': 'u2',
        'text': 'hi',
        'createdAt': '2026-01-01T00:00:00Z',
      },
      'unread': 2,
      'peerLastRead': null,
      'updatedAt': '2026-01-01T00:00:00Z',
    },
  ];

  @override
  Future<void> markRead(String conversationId) async {}
}

/// Wires the theme the same way `AuroraApp` does.
Widget _themedApp(ThemeController theme, Widget home, {ChatStore? store}) {
  final Widget app = ListenableBuilder(
    listenable: theme,
    builder: (context, _) => MaterialApp(
      theme: buildDevTheme(Brightness.light, palette: theme.palette),
      darkTheme: buildDevTheme(Brightness.dark, palette: theme.palette),
      themeMode: theme.mode,
      home: home,
    ),
  );
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: theme),
      if (store != null) ChangeNotifierProvider.value(value: store),
    ],
    child: app,
  );
}

void main() {
  setUpAll(() => initializeDateFormatting('th'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.httpClient = MockClient((_) => Completer<http.Response>().future);
  });

  group('palette contrast (WCAG AA)', () {
    for (final palette in DevPalette.values) {
      for (final b in Brightness.values) {
        test('${palette.label} ${b.name}: every text role on every surface is at least 4.5:1', () {
          final c = palette.colors(b);
          final texts = {
            'text': c.text,
            'muted': c.muted,
            'comment': c.comment,
            'accent': c.accent,
            'keyword': c.keyword,
            'func': c.func,
            'number': c.number,
            'string': c.string,
            'danger': c.danger,
          };
          final surfaces = {'bg': c.bg, 'panel': c.panel, 'panelHi': c.panelHi};
          final failures = [
            for (final t in texts.entries)
              for (final s in surfaces.entries)
                if (_contrast(t.value, s.value) < _aa)
                  '${t.key}/${s.key} ${_contrast(t.value, s.value).toStringAsFixed(2)}',
            if (_contrast(c.onAccent, c.accent) < _aa)
              'onAccent/accent ${_contrast(c.onAccent, c.accent).toStringAsFixed(2)}',
          ];
          expect(failures, isEmpty);
        });
      }
    }
  });

  group('ThemeController', () {
    test('defaults to dark devchat when nothing is saved', () async {
      final theme = ThemeController();
      await theme.load();
      expect(theme.mode, ThemeMode.dark);
      expect(theme.palette, DevPalette.devchat);
    });

    test('restores a saved choice and ignores unknown values', () async {
      SharedPreferences.setMockInitialValues({
        ThemeController.modeKey: 'light',
        ThemeController.paletteKey: 'no-such-palette',
      });
      final theme = ThemeController();
      await theme.load();
      expect(theme.mode, ThemeMode.light);
      expect(theme.palette, DevPalette.devchat);
    });

    test('cycle walks every palette and wraps around, saving each step', () async {
      final theme = ThemeController();
      final seen = <DevPalette>[];
      for (var i = 0; i < DevPalette.values.length; i++) {
        await theme.cycle();
        seen.add(theme.palette);
      }
      expect(seen, [...DevPalette.values.skip(1), DevPalette.values.first]);
      expect((await SharedPreferences.getInstance()).getString(ThemeController.paletteKey), 'devchat');
    });
  });

  testWidgets('picker switches mode and palette live and persists them', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 0.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final theme = ThemeController();
    await tester.pumpWidget(_themedApp(theme, const Scaffold(body: SingleChildScrollView(child: ThemePicker()))));
    BuildContext picker() => tester.element(find.byType(ThemePicker));
    expect(Theme.of(picker()).brightness, Brightness.dark);

    await tester.tap(find.text('○ light'));
    await _finishThemeAnimation(tester);
    expect(Theme.of(picker()).brightness, Brightness.light);
    expect(find.text('● light'), findsOneWidget);

    await tester.tap(find.text('dracula'));
    await _finishThemeAnimation(tester);
    expect(picker().dev.bg, DevPalette.dracula.light.bg);
    expect(picker().dev.accent, DevPalette.dracula.light.accent);

    final restored = ThemeController();
    await restored.load();
    expect(restored.mode, ThemeMode.light);
    expect(restored.palette, DevPalette.dracula);
    expect(tester.takeException(), isNull);
  });

  // Debug-mode renders of the main screens in every palette and brightness, so layout asserts fail here.
  for (final palette in DevPalette.values) {
    for (final mode in [ThemeMode.dark, ThemeMode.light]) {
      testWidgets('${palette.label} ${mode.name}: main screens render without errors', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 0.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final theme = ThemeController();
        await theme.setMode(mode);
        await theme.setPalette(palette);
        final store = ChatStore(
          api: _FakeApi(),
          me: User(id: 'u1', name: 'Me', online: true, lastSeen: DateTime(2026)),
        );
        await store.refreshConversations();

        final screens = <String, Widget>{
          'auth': const AuthScreen(),
          'home': const HomeScreen(),
          'profile': const ProfileScreen(),
          'gallery': const DesignGallery(),
        };
        for (final MapEntry(key: name, value: screen) in screens.entries) {
          await tester.pumpWidget(
            _themedApp(
              theme,
              KeyedSubtree(key: ValueKey(name), child: screen),
              store: store,
            ),
          );
          await tester.pump(const Duration(seconds: 1));
          expect(tester.takeException(), isNull, reason: name);
          final colors = tester.element(find.byWidget(screen)).dev;
          expect(colors.bg, palette.colors(mode == ThemeMode.dark ? Brightness.dark : Brightness.light).bg);
          if (name == 'profile') expect(find.text('// appearance'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
        store.dispose();
      });
    }
  }
}
