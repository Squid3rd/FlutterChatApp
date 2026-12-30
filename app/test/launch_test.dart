import 'dart:async';
import 'dart:convert';

import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/main.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/state/session.dart';
import 'package:aurora_chat/state/theme_controller.dart';
import 'package:aurora_chat/ui/auth_screen.dart';
import 'package:aurora_chat/ui/home_screen.dart';
import 'package:aurora_chat/ui/start_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _user = {'id': 'u1', 'name': 'Ada', 'email': 'a@x.dev', 'lastSeen': '2026-01-01T00:00:00Z'};

http.Response _json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status);

/// A backend whose `/api/me` answers wait in [meCalls] until the test completes them.
class _Backend {
  final meCalls = <Completer<http.Response>>[];

  late final session = Session(
    ApiClient(
      MockClient((req) async {
        switch (req.url.path) {
          case '/api/me':
            final call = Completer<http.Response>();
            meCalls.add(call);
            return call.future;
          case '/api/auth/login':
            return _json({
              'token': 'fresh',
              'user': {..._user, 'id': 'u2'},
            });
          default:
            return _json([]);
        }
      }),
    ),
  );

  void answer(http.Response res) => meCalls.last.complete(res);
  void goOffline() => meCalls.last.completeError(http.ClientException('refused'));
}

Future<String?> _savedToken() async => (await SharedPreferences.getInstance()).getString('auth_token');

/// The start screen animates forever, so pumpAndSettle would never return.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

DevButton _button(WidgetTester tester, String label) =>
    tester.widget(find.byWidgetPredicate((w) => w is DevButton && w.label == label));

void main() {
  late _Backend backend;

  setUp(() {
    SharedPreferences.setMockInitialValues({'auth_token': 'saved'});
    GoogleFonts.config.httpClient = MockClient((_) => Completer<http.Response>().future);
    backend = _Backend();
  });

  Future<void> launch(WidgetTester tester) async {
    // The test font is far wider than JetBrains Mono and would overflow the auth screen's buttons.
    tester.platformDispatcher.textScaleFactorTestValue = 0.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    unawaited(backend.session.restore());
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: backend.session),
          ChangeNotifierProvider(create: (_) => ThemeController()),
        ],
        child: const AuroraApp(),
      ),
    );
    await _settle(tester);
  }

  final offlineText = find.textContaining('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ คุณยังไม่ได้ออกจากระบบ');

  testWidgets('launch offline, then retry, ends logged in with the chat store above the navigator', (tester) async {
    await launch(tester);
    expect(find.byType(StartScreen), findsOneWidget, reason: 'drawn while the server has not answered');
    expect(offlineText, findsNothing);

    backend.goOffline();
    await _settle(tester);
    expect(offlineText, findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    expect(await _savedToken(), 'saved');

    await tester.tap(find.text('retry'));
    await _settle(tester);
    expect(_button(tester, 'retry').loading, isTrue);
    expect(_button(tester, 'logout').onPressed, isNull);

    backend.answer(_json(_user));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    final navigator = tester.element(find.byType(Navigator).first);
    expect(navigator.read<ChatStore>().me.id, 'u1');
  });

  testWidgets('a proxy error page at launch keeps the login', (tester) async {
    await launch(tester);
    backend.answer(http.Response('<html>502 Bad Gateway</html>', 502));
    await _settle(tester);
    expect(offlineText, findsOneWidget);
    expect(await _savedToken(), 'saved');
  });

  testWidgets('a 401 from a proxy keeps the login', (tester) async {
    await launch(tester);
    backend.answer(http.Response('<html>401 Unauthorized</html>', 401));
    await _settle(tester);
    expect(offlineText, findsOneWidget);
    expect(await _savedToken(), 'saved');
  });

  testWidgets('a rejected token goes to login and is forgotten', (tester) async {
    await launch(tester);
    backend.answer(_json({'error': 'invalid or expired token'}, 401));
    await _settle(tester);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(await _savedToken(), isNull);
  });

  testWidgets('without a saved token the login form comes up without asking the server', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await launch(tester);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(backend.meCalls, isEmpty);
    expect(find.textContaining('connecting'), findsNothing);
  });

  testWidgets('logging out from the offline screen forgets the token', (tester) async {
    await launch(tester);
    backend.goOffline();
    await _settle(tester);
    await tester.tap(find.text('logout'));
    await _settle(tester);
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('logout')).last);
    await _settle(tester);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(await _savedToken(), isNull);
  });

  group('session races', () {
    Future<void> pendingRestore() async {
      unawaited(backend.session.restore());
      await pumpEventQueue();
      expect(backend.meCalls, hasLength(1));
    }

    test('restore is not started twice', () async {
      await pendingRestore();
      await backend.session.restore();
      expect(backend.meCalls, hasLength(1));
    });

    test('a late success does not undo a logout', () async {
      await pendingRestore();
      await backend.session.logout();
      backend.answer(_json(_user));
      await pumpEventQueue();
      expect(backend.session.isLoggedIn, isFalse);
      expect(backend.session.launch, LaunchPhase.done);
      expect(await _savedToken(), isNull);
    });

    test('a late 401 does not drop a newer login', () async {
      await pendingRestore();
      await backend.session.login('a@x.dev', 'secret1');
      backend.answer(_json({'error': 'invalid or expired token'}, 401));
      await pumpEventQueue();
      expect(backend.session.me?.id, 'u2');
      expect(backend.session.token, 'fresh');
      expect(await _savedToken(), 'fresh');
    });
  });
}
