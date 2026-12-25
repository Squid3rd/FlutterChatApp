import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'services/api_client.dart';
import 'state/chat_store.dart';
import 'state/session.dart';
import 'design/design.dart';
import 'ui/auth_screen.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('th');

  final session = Session(ApiClient());
  await session.restore();
  runApp(ChangeNotifierProvider.value(value: session, child: const AuroraApp()));
}

class AuroraApp extends StatelessWidget {
  const AuroraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Aurora Chat',
      debugShowCheckedModeBanner: false,
      theme: buildDevTheme(Brightness.light),
      darkTheme: buildDevTheme(Brightness.dark),
      // devchat is dark-first. Switch to ThemeMode.system to follow the OS (light tokens exist).
      themeMode: ThemeMode.dark,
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
    final loggedIn = context.watch<Session>().isLoggedIn;
    return _FadeIn(key: ValueKey(loggedIn), child: loggedIn ? const HomeScreen() : const AuthScreen());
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
