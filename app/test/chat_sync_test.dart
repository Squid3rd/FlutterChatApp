import 'dart:async';
import 'dart:math';

import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/services/socket_service.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/ui/chat/connection_notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _t = '2026-01-01T00:00:00Z';

/// Like a Mongo ObjectID, ids sort in the order the messages were stored.
String _id(int n) => 'm${n.toString().padLeft(4, '0')}';

Map<String, dynamic> _json(int n, {String sender = 'u2', String? text, bool deleted = false}) => {
  'id': _id(n),
  'conversationId': 'c1',
  'senderId': sender,
  'text': text ?? 'text $n',
  'createdAt': _t,
  'deleted': deleted,
};

List<Message> _page(int from, int to) => [for (var n = from; n <= to; n++) Message.fromJson(_json(n))];

/// Message requests stay open until the test answers them.
class _Api extends ApiClient {
  _Api() {
    token = 'test';
  }

  final requests = <({String? before, Completer<List<Message>> answer})>[];
  final readMarks = <String>[];
  int unread = 0;
  bool inGroup = true;

  @override
  Future<List<Message>> messages(String conversationId, {String? before, int limit = 50}) {
    requests.add((before: before, answer: Completer()));
    return requests.last.answer.future;
  }

  @override
  Future<List<Map<String, dynamic>>> conversations() async => [
    if (inGroup)
      {
        'id': 'c1',
        'group': true,
        'name': 'team',
        'members': [
          for (final id in ['u1', 'u2']) {'id': id, 'name': id, 'lastSeen': _t},
        ],
        'unread': unread,
        'updatedAt': _t,
      },
  ];

  @override
  Future<List<User>> users({String query = ''}) async => [];

  @override
  Future<void> markRead(String conversationId) async => readMarks.add(conversationId);

  /// Thrown by REST sends when set; otherwise they never answer.
  Object? sendError;

  @override
  Future<Message> sendMessage(String conversationId, String text, String clientId, {String? replyTo}) =>
      sendError != null ? Future.error(sendError!) : Completer<Message>().future;
}

/// A socket the server closes right after accepting it, with [closeCode] and [closeReason].
class _ClosedByServer implements WebSocketChannel {
  _ClosedByServer(this.closeCode, [this.closeReason]) {
    scheduleMicrotask(_events.close);
  }

  @override
  final int closeCode;

  @override
  final String? closeReason;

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

/// Makes every reconnect wait as short as it may.
class _LowestRandom implements Random {
  @override
  int nextInt(int max) => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Makes every reconnect wait as long as it may.
class _HighestRandom implements Random {
  @override
  int nextInt(int max) => max - 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Channel implements WebSocketChannel {
  _Channel(this.ready);

  @override
  final Future<void> ready;

  @override
  final Stream<dynamic> stream = StreamController<dynamic>().stream; // stays open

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

void main() {
  late _Api api;
  late ChatStore store;

  setUp(() async {
    api = _Api();
    store = ChatStore(
      api: api,
      me: User(id: 'u1', name: 'Me', online: true, lastSeen: DateTime(2026)),
    );
    await store.refreshConversations();
  });
  tearDown(() => store.dispose());

  void event(Map<String, dynamic> e) => store.socket.onEvent(e);
  void arrives(int n, {String sender = 'u2', String? clientId}) =>
      event({'type': 'message.new', 'message': _json(n, sender: sender), 'clientId': clientId});
  List<String> ids() => [for (final m in store.messages('c1')!) m.id];
  List<String> range(int from, int to) => [for (var n = from; n <= to; n++) _id(n)];
  Future<void> answer(int request, List<Message> page) async {
    api.requests[request].answer.complete(page);
    await pumpEventQueue();
  }

  Future<void> loaded(List<Message> page) {
    store.loadMessages('c1');
    return answer(api.requests.length - 1, page);
  }

  group('reloading messages', () {
    test('keeps what arrived, was confirmed, edited or deleted while the request was open', () async {
      await loaded(_page(1, 3));
      store.loadMessages('c1');
      store.send('c1', 'mine');
      final mine = store.messages('c1')!.last;
      arrives(5, sender: 'u1', clientId: mine.clientId);
      arrives(4); // stored just before mine, delivered just after
      event({'type': 'message.updated', 'message': _json(1, text: 'edited')});
      event({'type': 'message.updated', 'message': _json(2, text: '', deleted: true)});
      await answer(1, _page(1, 3));

      expect(ids(), range(1, 5));
      expect(store.messages('c1')!.last, same(mine));
      expect(store.messages('c1')![0].text, 'edited');
      expect(store.messages('c1')![1].deleted, isTrue);
    });

    test('a first load does not undo a delete it has not seen', () async {
      store.loadMessages('c1');
      event({'type': 'message.updated', 'message': _json(2, text: '', deleted: true)});
      await answer(0, _page(1, 3));
      expect(store.messages('c1')![1].deleted, isTrue);
    });

    test('updates known messages, drops ones the server no longer has, keeps unsent ones last', () async {
      await loaded(_page(1, 4));
      final second = store.messages('c1')![1];
      store.send('c1', 'waiting');
      await loaded([
        Message.fromJson(_json(1)),
        Message.fromJson(_json(2, text: 'edited while offline')),
        Message.fromJson(_json(4)),
        Message.fromJson(_json(5)),
      ]);
      expect(ids().take(4), [_id(1), _id(2), _id(4), _id(5)]);
      expect(store.messages('c1')![1], same(second));
      expect(second.text, 'edited while offline');
      expect(store.messages('c1')!.last.text, 'waiting');
      expect(store.messages('c1'), hasLength(5));
    });

    test('a message reloaded before its confirmation is not shown twice', () async {
      await loaded(_page(1, 2));
      store.send('c1', 'mine');
      final mine = store.messages('c1')!.last;
      await loaded(_page(1, 4)); // 3 is mine, already stored
      arrives(3, sender: 'u1', clientId: mine.clientId);
      expect(ids(), range(1, 4));
      expect(store.messages('c1')![2], same(mine));
    });

    test('a send whose confirmation was lost is found by its client id, not shown as a failed copy', () async {
      await loaded(_page(1, 2));
      store.send('c1', 'mine');
      final mine = store.messages('c1')!.last..status = MessageStatus.failed;
      await loaded([
        ..._page(1, 2),
        Message.fromJson({..._json(3, sender: 'u1', text: 'mine'), 'clientId': mine.clientId}),
        ..._page(4, 4),
      ]);
      expect(ids(), range(1, 4));
      expect(store.messages('c1')![2], same(mine));
      expect(mine.status, MessageStatus.sent);
    });

    test('a client id from someone else does not confirm our message', () async {
      store.send('c1', 'mine');
      final mine = store.messages('c1')!.last;
      await loaded([
        Message.fromJson({..._json(1), 'clientId': mine.clientId}),
      ]);
      expect(store.messages('c1'), hasLength(2));
      expect(mine.status, MessageStatus.sending);
    });

    test('confirming a resend does not put an old message in the preview', () async {
      await loaded(_page(1, 1));
      store.send('c1', 'mine');
      final mine = store.messages('c1')!.last..status = MessageStatus.failed;
      arrives(3);
      arrives(2, sender: 'u1', clientId: mine.clientId); // stored at the first attempt, before 3
      expect(mine.status, MessageStatus.sent);
      expect(store.messages('c1'), hasLength(3));
      expect(store.conversation('c1')!.lastMessage!.id, _id(3));
    });

    test('a quote follows edits and deletes of the original, also during a load', () async {
      final reply = {
        ..._json(2, sender: 'u1'),
        'replyTo': {'id': _id(1), 'senderId': 'u2', 'text': 'text 1'},
      };
      Quote? quote() => store.messages('c1')!.last.replyTo;
      void update(Map<String, dynamic> m) => store.socket.onEvent({'type': 'message.updated', 'message': m});

      unawaited(store.loadMessages('c1'));
      update(_json(1, text: 'edited'));
      await answer(0, [Message.fromJson(_json(1)), Message.fromJson(reply)]);
      expect(quote()!.text, 'edited');

      update(_json(1, text: '', deleted: true));
      expect((quote()!.deleted, quote()!.text), (true, ''));

      update({..._json(2, sender: 'u1', text: ''), 'deleted': true});
      expect(quote(), isNull);
    });

    test('late events do not bring deleted text back', () async {
      Map<String, dynamic> reply({String quoted = 'secret'}) => {
        ..._json(2, sender: 'u1'),
        'replyTo': {'id': _id(1), 'senderId': 'u2', 'text': quoted},
      };
      void update(Map<String, dynamic> m) => event({'type': 'message.updated', 'message': m});
      final gone = _json(1, text: '', deleted: true);

      await loaded([Message.fromJson(_json(1, text: 'secret')), Message.fromJson(reply())]);
      update(gone);
      update(reply()); // a reaction to the reply, rendered before the delete
      update(_json(1, text: 'secret'));
      final [original, answering] = store.messages('c1')!;
      expect((original.deleted, original.text), (true, ''));
      expect((answering.replyTo!.deleted, answering.replyTo!.text), (true, ''));
    });

    test('an unsent reply learns from a reload that its original was deleted', () async {
      await loaded([Message.fromJson(_json(1, text: 'secret'))]);
      store.send('c1', 'answer', replyTo: store.messages('c1')!.single);
      expect(store.messages('c1')!.last.replyTo!.text, 'secret');
      await loaded([Message.fromJson(_json(1, text: '', deleted: true))]);
      expect(store.messages('c1')!.last.replyTo!.deleted, isTrue);
    });

    test('loading older history twice at once waits for the same page', () async {
      await loaded(_page(51, 100));
      var done = 0;
      store.loadOlder('c1').then((_) => done++);
      store.loadOlder('c1').then((_) => done++);
      expect(api.requests, hasLength(2));
      await pumpEventQueue();
      expect(done, 0);
      await answer(1, _page(1, 50));
      expect(done, 2);
      expect(ids(), range(1, 100));
    });

    test('an older answer that comes last is ignored', () async {
      store.loadMessages('c1');
      store.loadMessages('c1');
      await answer(1, _page(1, 4));
      await answer(0, _page(1, 2));
      expect(ids(), range(1, 4));
    });

    test('a message brought by one load survives an older answer to another', () async {
      store.loadMessages('c1');
      store.loadMessages('c1');
      await answer(0, _page(1, 3));
      arrives(3);
      await answer(1, _page(1, 2));
      expect(ids(), range(1, 3));
    });

    test('an answer after leaving the group brings nothing back', () async {
      await loaded(_page(1, 2));
      store.loadMessages('c1');
      event({'type': 'conversation.removed', 'conversationId': 'c1'});
      await answer(1, _page(1, 2));
      expect(store.messages('c1'), isNull);
    });
  });

  group('loaded history', () {
    test('stays while no event was missed', () async {
      store.socket.connected.value = true;
      await loaded(_page(51, 100));
      store.loadOlder('c1');
      expect(api.requests.last.before, _id(51));
      await answer(1, _page(21, 50));
      expect(store.hasMore('c1'), isFalse);
      await loaded(_page(61, 110));
      expect(ids(), range(21, 110));
      expect(store.hasMore('c1'), isFalse);
    });

    test('is loaded again after a disconnect, so old edits and deletes are not missed', () async {
      store.socket.connected.value = true;
      await loaded(_page(51, 100));
      store.loadOlder('c1');
      await answer(1, _page(1, 50));
      store.socket.connected.value = false;
      store.socket.connected.value = true;
      await loaded(_page(51, 100));
      expect(ids(), range(51, 100));
      expect(store.hasMore('c1'), isTrue);
      store.loadOlder('c1');
      expect(api.requests.last.before, _id(51));
    });

    test('goes when messages in between are missing, and can be loaded again', () async {
      await loaded(_page(1, 40));
      await loaded(_page(101, 150));
      expect(ids(), range(101, 150));
      expect(store.hasMore('c1'), isTrue);
      store.loadOlder('c1');
      expect(api.requests.last.before, _id(101));
    });

    test('a message that arrived after a gap does not hide the gap', () async {
      await loaded(_page(1, 40)); // no socket: anything may be missed from here on
      arrives(120);
      await loaded(_page(101, 150));
      expect(ids(), range(101, 150));
    });

    test('messages followed live connect the pages', () async {
      store.socket.connected.value = true;
      await loaded(_page(1, 40));
      for (var n = 41; n <= 90; n++) {
        arrives(n);
      }
      await loaded(_page(42, 91));
      expect(ids(), range(1, 91));
    });

    test('a page of old messages does not overwrite what happened meanwhile', () async {
      store.socket.connected.value = true;
      await loaded(_page(51, 100));
      store.loadOlder('c1');
      await loaded(_page(51, 100));
      event({'type': 'message.updated', 'message': _json(50, text: '', deleted: true)});
      await answer(1, _page(1, 50));
      expect(ids(), range(1, 100));
      expect(store.messages('c1')![49].deleted, isTrue);
    });

    test('a page of old messages is dropped when its history was', () async {
      await loaded(_page(51, 100));
      store.loadOlder('c1');
      await loaded(_page(201, 250));
      await answer(1, _page(1, 50));
      expect(ids(), range(201, 250));
    });
  });

  group('read marks', () {
    test('go over REST without a socket, only for the open chat, only once it is loaded', () async {
      api.unread = 2;
      await store.refreshConversations();
      store.activeConversationId = 'c1';
      store.loadMessages('c1');
      arrives(3);
      expect(api.readMarks, isEmpty);
      await answer(0, _page(1, 3));
      expect(api.readMarks, ['c1']);
      expect(store.conversation('c1')!.unread, 0);

      // A list read before the mark must not bring the badge back in the open chat.
      await store.refreshConversations();
      expect(store.conversation('c1')!.unread, 0);

      store.activeConversationId = null;
      api.readMarks.clear();
      await loaded(_page(1, 3));
      arrives(4);
      expect(api.readMarks, isEmpty);
      expect(store.conversation('c1')!.unread, 1);
    });
  });

  group('refused sends', () {
    Message pending() {
      store.send('c1', 'hi');
      return store.messages('c1')!.last;
    }

    test('a rate-limited send fails at once, says when to retry, and can be retried', () async {
      await loaded(_page(1, 1));
      final m = pending();
      event({
        'type': 'error',
        'error': 'sending too fast, try again in 4 s',
        'code': 'rate_limited',
        'retryAfter': 4,
        'clientId': m.clientId,
      });
      expect(m.status, MessageStatus.failed);
      expect(store.messages('c1')!.last.text, 'error: ส่งเร็วเกินไป ลองใหม่ใน 4 วินาที');

      store.retry(m);
      expect(m.status, MessageStatus.sending);
    });

    test('other refused sends show the translated reason; errors without a clientId change nothing', () async {
      await loaded(_page(1, 1));
      final m = pending();
      event({'type': 'error', 'error': 'not a member'});
      expect(m.status, MessageStatus.sending);
      event({'type': 'error', 'error': 'message is empty', 'clientId': m.clientId});
      expect(m.status, MessageStatus.failed);
      expect(store.messages('c1')!.last.text, 'error: ข้อความว่างอยู่ พิมพ์ข้อความก่อนส่ง');
    });

    test('a send to a chat we left (lookup error with clientId) fails at once with the Thai reason', () async {
      await loaded(_page(1, 1));
      final m = pending();
      event({'type': 'error', 'error': 'conversation not found', 'clientId': m.clientId});
      expect(m.status, MessageStatus.failed);
      expect(store.messages('c1')!.last.text, 'error: ไม่พบแชทนี้ หรือคุณไม่ได้อยู่ในแชทนี้แล้ว');
    });

    test('a REST send answered 429 fails with the same explanation', () async {
      await loaded(_page(1, 1));
      api.sendError = ApiException(rateLimitedText(7), 429, const Duration(seconds: 7));
      final m = pending();
      await pumpEventQueue();
      expect(m.status, MessageStatus.failed);
      expect(store.messages('c1')!.last.text, 'error: ส่งเร็วเกินไป ลองใหม่ใน 7 วินาที');
    });
  });

  group('connecting', () {
    // testWidgets for its fake clock.
    testWidgets('only a connect at the first attempt cannot have missed events', (tester) async {
      final outcomes = [false, true, true];
      final missed = <bool>[];
      SocketService service() => SocketService(
        ticket: () async => 'ticket',
        onRevoked: () {},
        onEvent: (_) {},
        onConnected: ({required missedEvents}) => missed.add(missedEvents),
        open: (_) => _Channel(outcomes.removeAt(0) ? Future.value() : Future.error('refused')),
      );
      final late = service()..connect();
      await tester.pump();
      expect(missed, isEmpty);
      await tester.pump(reconnectCeiling(0));
      expect(missed, [true]);
      late.dispose();

      final prompt = service()..connect();
      await tester.pump();
      expect(missed, [true, false]);
      prompt.dispose();
    });

    testWidgets('waits the whole jittered delay before trying again', (tester) async {
      var opens = 0;
      final socket = SocketService(
        ticket: () async => 'ticket',
        onRevoked: () {},
        onEvent: (_) {},
        onConnected: ({required missedEvents}) {},
        random: _HighestRandom(),
        open: (_) {
          opens++;
          return _Channel(Future.error('refused'));
        },
      )..connect();
      await tester.pump();
      expect(opens, 1);
      await tester.pump(reconnectCeiling(0) - const Duration(milliseconds: 1));
      expect(opens, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(opens, 2);
      await tester.pump(reconnectCeiling(1));
      expect(opens, 3, reason: 'the second wait doubles');
      socket.dispose();
    });

    test('a 1008 close is told apart by its reason; other closes are no refusal', () {
      expect(refusalFor(closePolicyViolation, closeReasonTooManyConnections), SocketRefusal.tooManyConnections);
      expect(refusalFor(closePolicyViolation, closeReasonTooManyFrames), SocketRefusal.tooManyFrames);
      expect(refusalFor(closePolicyViolation, null), SocketRefusal.tooManyConnections);
      expect(refusalFor(1013, closeReasonTooManyFrames), isNull);
      expect(refusalFor(null, null), isNull);
    });

    testWidgets('too many sockets (1008) waits longer, shows a notice, and the notice goes once accepted', (
      tester,
    ) async {
      final channels = <WebSocketChannel>[
        _ClosedByServer(closePolicyViolation, closeReasonTooManyConnections),
        _Channel(Future.value()),
      ];
      final socket = SocketService(
        ticket: () async => 'ticket',
        onRevoked: () {},
        onEvent: (_) {},
        onConnected: ({required missedEvents}) {},
        random: _LowestRandom(),
        open: (_) => channels.removeAt(0),
      )..connect();
      await tester.pump();
      expect(socket.refusal.value, SocketRefusal.tooManyConnections);
      expect(socket.connected.value, isFalse);

      await tester.pump(refusedExtraDelay - const Duration(milliseconds: 1));
      expect(channels, hasLength(1), reason: 'no hot loop: even the luckiest retry waits the extra delay');
      await tester.pump(const Duration(milliseconds: 1));
      expect(channels, isEmpty);
      expect(socket.connected.value, isTrue);
      expect(socket.refusal.value, SocketRefusal.tooManyConnections, reason: 'the server may still close it');

      await tester.pump(const Duration(seconds: 10));
      expect(socket.refusal.value, isNull);
      socket.dispose();
    });

    testWidgets('a frame flood (1008 too many frames) backs off as long and reports its own refusal', (tester) async {
      final channels = <WebSocketChannel>[
        _ClosedByServer(closePolicyViolation, closeReasonTooManyFrames),
        _Channel(Future.value()),
      ];
      final socket = SocketService(
        ticket: () async => 'ticket',
        onRevoked: () {},
        onEvent: (_) {},
        onConnected: ({required missedEvents}) {},
        random: _LowestRandom(),
        open: (_) => channels.removeAt(0),
      )..connect();
      await tester.pump();
      expect(socket.refusal.value, SocketRefusal.tooManyFrames);

      await tester.pump(refusedExtraDelay - const Duration(milliseconds: 1));
      expect(channels, hasLength(1), reason: 'backs off like the socket cap');
      await tester.pump(const Duration(milliseconds: 1));
      expect(socket.connected.value, isTrue);
      await tester.pump(const Duration(seconds: 10));
      expect(socket.refusal.value, isNull);
      socket.dispose();
    });

    testWidgets('a slow-client close (1013) reconnects as usual and reports missed events', (tester) async {
      final missed = <bool>[];
      final channels = <WebSocketChannel>[_ClosedByServer(1013), _Channel(Future.value())];
      final socket = SocketService(
        ticket: () async => 'ticket',
        onRevoked: () {},
        onEvent: (_) {},
        onConnected: ({required missedEvents}) => missed.add(missedEvents),
        random: _LowestRandom(),
        open: (_) => channels.removeAt(0),
      )..connect();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(missed, [false, true], reason: 'the second connect resyncs');
      expect(socket.refusal.value, isNull);
      socket.dispose();
    });

    test('a late first connect fetches what was sent before it', () async {
      store.activeConversationId = 'c1';
      await loaded(_page(1, 2));
      store.socket.connected.value = true;
      store.socket.onConnected(missedEvents: false); // slow, but at the first attempt
      expect(api.requests, hasLength(2));
      await answer(1, _page(1, 3));
      expect(ids(), range(1, 3));
      store.socket.onConnected(missedEvents: false);
      expect(api.requests, hasLength(2));
      store.socket.onConnected(missedEvents: true);
      expect(api.requests, hasLength(3));
    });
  });
  group('refusal notice', () {
    Future<void> showNotice(WidgetTester tester) => tester.pumpWidget(
      ChangeNotifierProvider<ChatStore>.value(
        value: store,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, extensions: const [DevColors.dark]),
          home: const Scaffold(body: SocketRefusalNotice()),
        ),
      ),
    );

    testWidgets('names the cause of each refusal in Thai, and nothing without one', (tester) async {
      await showNotice(tester);
      expect(find.byType(Text), findsNothing);

      store.socket.refusal.value = SocketRefusal.tooManyConnections;
      await tester.pump();
      expect(find.text('! $tooManyConnectionsText'), findsOneWidget);

      store.socket.refusal.value = SocketRefusal.tooManyFrames;
      await tester.pump();
      expect(find.text('! $tooManyFramesText'), findsOneWidget);
      expect(find.text('! $tooManyConnectionsText'), findsNothing);
    });
  });
}
