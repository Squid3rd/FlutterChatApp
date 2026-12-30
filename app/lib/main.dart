import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'services/api_client.dart';
import 'state/chat_store.dart';
import 'state/session.dart';
import 'state/theme_controller.dart';
import 'design/design.dart';
import 'ui/auth_screen.dart';
import 'ui/home_screen.dart';
import 'ui/start_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('th');

  final theme = ThemeController();
  await theme.load(); // before the first frame, so the saved theme is the first one drawn

  final session = Session(ApiClient());
  unawaited(session.restore()); // StartScreen shows until this settles
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: theme),
      ],
      child: const AuroraApp(),
    ),
  );
}

class AuroraApp extends StatelessWidget {
  const AuroraApp({super.key});

  @override
  Widget build(BuildContext context) {
    // ThemeController sits above MaterialApp (and so above the Navigator): every route can switch the theme.
    final theme = context.watch<ThemeController>();
    return MaterialApp(
      title: 'Aurora Chat',
      debugShowCheckedModeBanner: false,
      theme: buildDevTheme(Brightness.light, palette: theme.palette),
      darkTheme: buildDevTheme(Brightness.dark, palette: theme.palette),
      themeMode: theme.mode,
      themeAnimationDuration: Motion.of(context, Motion.base),
      themeAnimationCurve: Motion.enter,
      // ChatStore lives above the Navigator so every route (chat screens, sheets) can reach it.
      builder: (context, child) {
        final session = context.watch<Session>();
        final p = context.dev;
        final dark = Theme.of(context).brightness == Brightness.dark;
        final overlay = (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: p.bg,
        );
        final Widget app = !session.isLoggedIn
            ? child!
            : ChangeNotifierProvider(
                key: ValueKey(session.me!.id),
                create: (_) => ChatStore(api: session.api, me: session.me!)..start(),
                child: child,
              );
        return AnnotatedRegion<SystemUiOverlayStyle>(value: overlay, child: app);
      },
      home: const _Root(),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    // No AnimatedSwitcher here: the outgoing HomeScreen would outlive the ChatStore on logout.
    // Each screen fades in on its own instead.
    final session = context.watch<Session>();
    final Widget screen = session.isLoggedIn
        ? const HomeScreen()
        : session.launch == LaunchPhase.done
        ? const AuthScreen()
        : const StartScreen();
    return _FadeIn(key: ValueKey(screen.runtimeType), child: screen);
  }
}

class _FadeIn extends StatelessWidget {
  const _FadeIn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 250),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, t, child) => Opacity(opacity: t, child: child),
  );
}
