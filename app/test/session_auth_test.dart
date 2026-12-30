import 'dart:async';
import 'dart:convert';

import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/services/socket_service.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/state/session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _t = '2026-01-01T00:00:00Z';
const _me = {'id': 'u1', 'name': 'Me', 'email': 'me@x.dev', 'lastSeen': _t};

http.Response _json(int status, Object? body, {Map<String, String> headers = const {}}) =>
    http.Response.bytes(body == null ? [] : utf8.encode(jsonEncode(body)), status, headers: headers);

/// A backend that answers by path. Unknown paths get a 500 (which must never sign anyone out).
class _Backend {
  final routes = <String, FutureOr<http.Response> Function(http.Request)>{
    '/api/auth/login': (_) => _json(200, {'token': 'old', 'user': _me}),
  };
  final calls = <String>[];

  ApiClient client() => ApiClient(
    MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      final route = routes[req.url.path];
      return route == null ? _json(500, {'error': 'something went wrong'}) : await route(req);
    }),
  );
}

/// Opens and stays open, or closes right away with [closeCode].
class _Channel implements WebSocketChannel {
  _Channel({this.closeCode}) {
    if (closeCode != null) scheduleMicrotask(_events.close);
  }

  @override
  final int? closeCode;

  @override
  String? get closeReason => null;

  final _events = StreamController<dynamic>();

  @override
  Future<void> get ready => Future.value();

  @override
  Stream<dynamic> get stream => _events.stream;

  @override
  final WebSocketSink sink = _Sink();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sink implements WebSocketSink {
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Stands in for a connect: fetching a ticket records which token the socket belongs to.
Future<void> opened(ChatStore store) => store.socket.ticket().then((_) {}, onError: (_) {});

void main() {
  late _Backend backend;
  late Session session;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    backend = _Backend();
    session = Session(backend.client());
    await session.login('me@x.dev', 'password1');
  });

  group('socket tickets', () {
    testWidgets('every connect fetches a fresh ticket first and sends only the ticket', (tester) async {
      final order = <String>[];
      final uris = <Uri>[];
      var tickets = 0;
      final socket = SocketService(
        ticket: () async {
          order.add('ticket');
          return 'tk${++tickets}';
        },
        onEvent: (_) {},
        onConnected: ({required missedEvents}) {},
        onRevoked: () {},
        open: (uri) {
          order.add('open');
          uris.add(uri);
          return _Channel(closeCode: uris.length == 1 ? 1006 : null);
        },
      )..connect();
      await tester.pump();
      await tester.pump(reconnectCeiling(0));
      expect(order, ['ticket', 'open', 'ticket', 'open']);
      expect(uris.map((u) => u.queryParameters), [
        {'ticket': 'tk1'},
        {'ticket': 'tk2'},
      ]);
      socket.dispose();
    });

    testWidgets('a 429 from the ticket call waits at least Retry-After', (tester) async {
      var opens = 0;
      var calls = 0;
      final socket = SocketService(
        ticket: () async {
          if (++calls == 1) throw ApiException('busy', 429, const Duration(seconds: 30));
          return 'tk';
        },
        onEvent: (_) {},
        onConnected: ({required missedEvents}) {},
        onRevoked: () {},
        open: (_) {
          opens++;
          return _Channel();
        },
      )..connect();
      await tester.pump();
      await tester.pump(const Duration(seconds: 29));
      expect(opens, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(opens, 1);
      socket.dispose();
    });

    testWidgets('a 4001 close reports the revocation and does not reconnect', (tester) async {
      var opens = 0;
      var revoked = 0;
      final socket = SocketService(
        ticket: () async => 'tk',
        onEvent: (_) {},
        onConnected: ({required missedEvents}) {},
        onRevoked: () => revoked++,
        open: (_) {
          opens++;
          return _Channel(closeCode: closeSessionRevoked);
        },
      )..connect();
      await tester.pump();
      expect(revoked, 1);
      expect(socket.connected.value, isFalse);
      await tester.pump(const Duration(minutes: 1));
      expect(opens, 1);
      socket.dispose();
    });
  });

  group('signing out', () {
    test('a revoked socket signs out with the Thai notice', () async {
      final store = ChatStore(api: session.api, me: session.me!);
      addTearDown(store.dispose);
      await opened(store);
      store.socket.onRevoked();
      await pumpEventQueue();
      expect(session.isLoggedIn, isFalse);
      expect(session.takeNotice(), sessionRevokedText);
      expect(session.takeNotice(), isNull, reason: 'shown once');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('auth_token'), isNull);
    });

    test('a 401 on an authenticated call signs out; a 500 does not', () async {
      await expectLater(session.api.me(), throwsA(isA<ApiException>()));
      expect(session.isLoggedIn, isTrue, reason: '500');

      backend.routes['/api/me'] = (_) => _json(401, {'error': 'invalid or expired token'});
      await expectLater(session.api.me(), throwsA(isA<ApiException>()));
      expect(session.isLoggedIn, isFalse);
      expect(session.takeNotice(), contains('login ใหม่'));
    });

    test('a wrong password at login is not a sign-out', () async {
      await session.logout();
      backend.routes['/api/auth/login'] = (_) => _json(401, {'error': 'wrong email or password'});
      await expectLater(session.login('me@x.dev', 'nope'), throwsA(isA<ApiException>()));
      expect(session.takeNotice(), isNull);
    });

    test('logout all devices revokes on the server, then signs out without a notice', () async {
      backend.routes['/api/auth/logout-all'] = (_) => _json(204, null);
      await session.logoutAll();
      expect(backend.calls, contains('POST /api/auth/logout-all'));
      expect(session.isLoggedIn, isFalse);
      expect(session.takeNotice(), isNull);
    });

    test('a sign-out hook that throws still signs out and forgets the token', () async {
      final logs = <String?>[];
      final printBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) => logs.add(message);
      addTearDown(() => debugPrint = printBefore);
      session.onSigningOut = () async => throw StateError('navigator locked');

      await session.logout();

      expect(session.isLoggedIn, isFalse);
      expect(session.api.token, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('auth_token'), isNull);
      expect(logs.single, contains('sign-out hook failed'));
      expect(logs.single, isNot(contains('old')), reason: 'the token never goes to the log');
    });
  });

  group('password change', () {
    test('stores the new token, even when the 4001 for the old one arrives first', () async {
      final answer = Completer<http.Response>();
      backend.routes['/api/me/password'] = (_) => answer.future;
      final store = ChatStore(api: session.api, me: session.me!);
      addTearDown(store.dispose);
      await opened(store);

      final change = store.changePassword('password1', 'password2');
      store.socket.onRevoked(); // the server closed the old socket before answering
      answer.complete(_json(200, {'token': 'new', 'user': _me}));
      await change;
      await pumpEventQueue();

      expect(session.isLoggedIn, isTrue);
      expect(session.api.token, 'new');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('auth_token'), 'new');
      await pumpEventQueue();
      expect(backend.calls, contains('POST /api/ws/ticket'), reason: 'reconnects with a ticket for the new token');
    });

    test('a failed change keeps the old token', () async {
      backend.routes['/api/me/password'] = (_) => _json(403, {'error': 'current password is incorrect'});
      final store = ChatStore(api: session.api, me: session.me!);
      addTearDown(store.dispose);
      await opened(store);
      await expectLater(store.changePassword('wrong', 'password2'), throwsA(isA<ApiException>()));
      expect(session.api.token, 'old');
      expect(session.isLoggedIn, isTrue, reason: 'a 403 is not a sign-out');
    });
  });
}
