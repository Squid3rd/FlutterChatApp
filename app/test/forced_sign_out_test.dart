import 'dart:async';
import 'dart:convert';

import 'package:aurora_chat/main.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/state/session.dart';
import 'package:aurora_chat/state/theme_controller.dart';
import 'package:aurora_chat/ui/auth_screen.dart';
import 'package:aurora_chat/ui/chat_screen.dart';
import 'package:aurora_chat/ui/profile_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _t = '2026-01-01T00:00:00Z';
const _me = {'id': 'u1', 'name': 'Me', 'email': 'me@x.dev', 'lastSeen': _t};
const _bob = {'id': 'u2', 'name': 'Bob', 'lastSeen': _t};
const _expired = {'error': 'invalid or expired token'};

http.Response _json(int status, Object? body) =>
    http.Response.bytes(body == null ? [] : utf8.encode(jsonEncode(body)), status);

/// A backend that answers by path. Unknown paths get a 500, which never signs anyone out.
class _Backend {
  final routes = <String, FutureOr<http.Response> Function(http.Request)>{
    '/api/auth/login': (_) => _json(200, {'token': 'old', 'user': _me}),
    '/api/conversations': (_) => _json(200, [
      {'id': 'chat01', 'peer': _bob, 'unread': 0, 'updatedAt': _t},
    ]),
    '/api/conversations/chat01/messages': (_) => _json(200, []),
    '/api/conversations/chat01/read': (_) => _json(204, null),
  };

  /// `path token` for every call, the token being the bearer it carried.
  final calls = <String>[];

  bool _revoked = false;

  /// From now on every call answers 401, as after a revocation on the server.
  void revokeEverything() => _revoked = true;

  ApiClient client() => ApiClient(
    MockClient((req) async {
      calls.add('${req.url.path} ${req.headers['Authorization']?.replaceFirst('Bearer ', '')}');
      if (_revoked) return _json(401, _expired);
      final route = routes[req.url.path];
      return route == null ? _json(500, {'error': 'something went wrong'}) : await route(req);
    }),
  );
}

void main() {
  setUpAll(() => initializeDateFormatting('th'));

  late _Backend backend;
  late Session session;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.httpClient = MockClient((_) => Completer<http.Response>().future);
    backend = _Backend();
    session = Session(backend.client());
    await session.login('me@x.dev', 'password1');
  });

  /// Spinners and the cursor animate forever, so pumpAndSettle would never return.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> launch(WidgetTester tester) async {
    // The test font is far wider than JetBrains Mono and would overflow the buttons.
    tester.platformDispatcher.textScaleFactorTestValue = 0.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: session),
          ChangeNotifierProvider(create: (_) => ThemeController()),
        ],
        child: const AuroraApp(),
      ),
    );
    await settle(tester);
  }

  Future<void> push(WidgetTester tester, Widget screen) async {
    unawaited(
      tester.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute(builder: (_) => screen)),
    );
    await settle(tester);
    expect(find.byWidget(screen), findsOneWidget);
  }

  void expectSignedOutCleanly(WidgetTester tester) {
    expect(tester.takeException(), isNull);
    expect(session.isLoggedIn, isFalse);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(ChatScreen), findsNothing);
    expect(find.byType(ProfileScreen), findsNothing);
  }

  group('a forced sign-out with screens pushed', () {
    testWidgets('a 401 while a chat is open ends on the login screen with the notice', (tester) async {
      await launch(tester);
      await push(tester, const ChatScreen(conversationId: 'chat01'));

      backend.revokeEverything();
      await expectLater(session.api.me(), throwsA(isA<ApiException>()));
      await settle(tester);

      expectSignedOutCleanly(tester);
      expect(find.textContaining('login ใหม่'), findsOneWidget);
    });

    testWidgets('a revoked socket (4001) while a chat is open ends on the login screen', (tester) async {
      await launch(tester);
      await push(tester, const ChatScreen(conversationId: 'chat01'));

      final store = Provider.of<ChatStore>(tester.element(find.byType(ChatScreen)), listen: false);
      await store.socket.ticket().then((_) {}, onError: (_) {}); // records the token this socket belongs to
      store.socket.onRevoked();
      await settle(tester);

      expectSignedOutCleanly(tester);
      expect(find.textContaining(sessionRevokedText), findsOneWidget);
    });

    testWidgets('logout all devices from the profile ends on the login screen', (tester) async {
      backend.routes['/api/auth/logout-all'] = (_) => _json(204, null);
      await launch(tester);
      await push(tester, const ProfileScreen());

      await tester.ensureVisible(find.text('logout all devices'));
      await tester.tap(find.text('logout all devices'));
      await settle(tester);
      await tester.tap(find.text('logout all'));
      await settle(tester);

      expectSignedOutCleanly(tester);
      expect(backend.calls, contains('/api/auth/logout-all old'));
    });
  });

  group('a 401 during our own password change', () {
    test('waits for the new token and retries instead of signing out', () async {
      final answer = Completer<http.Response>();
      backend.routes['/api/me/password'] = (_) => answer.future;
      backend.routes['/api/conversations/chat01/read'] = (req) =>
          req.headers['Authorization'] == 'Bearer new' ? _json(204, null) : _json(401, _expired);

      final change = session.api.changePassword('password1', 'password2');
      final read = session.api.markRead('chat01'); // sent with the old token, which the server already revoked
      await pumpEventQueue();
      expect(session.isLoggedIn, isTrue, reason: 'the 401 waits for the change');

      answer.complete(_json(200, {'token': 'new', 'user': _me}));
      await change;
      await read;

      expect(session.isLoggedIn, isTrue);
      expect(session.takeNotice(), isNull);
      expect(
        backend.calls,
        containsAllInOrder(['/api/conversations/chat01/read old', '/api/conversations/chat01/read new']),
      );
    });

    test('a failed change lets the 401 sign out as usual', () async {
      backend.routes['/api/me/password'] = (_) => _json(403, {'error': 'current password is incorrect'});
      backend.routes['/api/conversations/chat01/read'] = (_) => _json(401, _expired);

      final change = session.api.changePassword('wrong', 'password2');
      final read = session.api.markRead('chat01');
      await expectLater(change, throwsA(isA<ApiException>()));
      await expectLater(read, throwsA(isA<ApiException>()));

      expect(session.isLoggedIn, isFalse);
    });
  });
}
