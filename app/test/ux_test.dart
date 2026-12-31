import 'dart:async';

import 'package:aurora_chat/chat/markup.dart';
import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/state/tips.dart';
import 'package:aurora_chat/ui/chat/composer.dart';
import 'package:aurora_chat/ui/chat/message_extras.dart';
import 'package:aurora_chat/ui/chat_screen.dart';
import 'package:aurora_chat/ui/group_screens.dart';
import 'package:aurora_chat/ui/help_screen.dart';
import 'package:aurora_chat/ui/home_screen.dart';
import 'package:aurora_chat/ui/profile_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _t = '2026-01-01T00:00:00Z';
const _tipsKey = 'tips_seen_v1_u1';

Map<String, dynamic> _user(String id, String name) => {'id': id, 'name': name, 'online': true, 'lastSeen': _t};

Map<String, dynamic> _message(String id, String sender, String text) => {
  'id': id,
  'conversationId': 'chat01',
  'senderId': sender,
  'text': text,
  'createdAt': _t,
};

Map<String, dynamic> _direct({int unread = 0}) => {
  'id': 'chat01',
  'peer': _user('u2', 'Bob'),
  'lastMessage': _message('m1', 'u2', 'hi there'),
  'unread': unread,
  'updatedAt': _t,
};

final _soloGroup = {
  'id': 'chat01',
  'group': true,
  'name': 'backend',
  'ownerId': 'u1',
  'inviteCode': 'ABCDEFGHIJKLMNOPQRSTUVWX23',
  'members': [_user('u1', 'Me')],
  'lastMessage': null,
  'unread': 0,
  'updatedAt': _t,
};

User _person(String id, String name) => User(id: id, name: name, online: false, lastSeen: DateTime(2026));

class _FakeApi extends ApiClient {
  _FakeApi({List<Map<String, dynamic>>? chats}) : chats = chats ?? [_direct()] {
    token = 'test';
  }

  List<Map<String, dynamic>> chats;
  List<Map<String, dynamic>> log = [_message('m1', 'u2', 'hi there'), _message('m2', 'u1', 'mine')];
  bool offline = false;
  int conversationCalls = 0, messageCalls = 0;

  /// Search answers by query. A missing query waits forever.
  Map<String, List<User>> people = {'': []};
  Completer<Message>? pendingEdit;
  final reacted = <String>[];
  final repliedTo = <String?>[];

  @override
  Future<Message> toggleReaction(String messageId, String emoji) async {
    reacted.add(emoji);
    return Message.fromJson(log.last);
  }

  void _check() {
    if (offline) throw ApiException('offline');
  }

  @override
  Future<List<Map<String, dynamic>>> conversations() async {
    conversationCalls++;
    _check();
    return chats;
  }

  @override
  Future<List<Message>> messages(String conversationId, {String? before, int limit = 50}) async {
    messageCalls++;
    _check();
    return log.map(Message.fromJson).toList();
  }

  @override
  Future<void> markRead(String conversationId) async {}

  @override
  Future<User> updateProfile({required String name, required String bio}) async =>
      throw ApiException('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ ลองใหม่อีกครั้ง');

  @override
  Future<List<User>> users({String query = ''}) async {
    _check();
    return people[query] ?? await Completer<List<User>>().future;
  }

  @override
  Future<Message> editMessage(String messageId, String text) => (pendingEdit = Completer<Message>()).future;

  @override
  Future<Message> sendMessage(String conversationId, String text, String clientId, {String? replyTo}) async {
    repliedTo.add(replyTo);
    return Message.fromJson({..._message('sent${repliedTo.length}', 'u1', text), 'clientId': clientId});
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('th'));

  late _FakeApi api;
  late ChatStore store;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> settle(WidgetTester tester) async {
    // Cursors and spinners animate forever, so pumpAndSettle would never return.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget screen, {_FakeApi? withApi, Size size = const Size(360, 640)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The test font is 1em wide; JetBrains Mono is 0.6em. This gives real line lengths at 360px.
    tester.platformDispatcher.textScaleFactorTestValue = 0.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    api = withApi ?? _FakeApi();
    store = ChatStore(api: api, me: _person('u1', 'Me'));
    await store.refreshConversations();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, extensions: const [DevColors.dark]),
          home: screen,
        ),
      ),
    );
    await settle(tester);
  }

  /// Every test ends here, so a layout overflow at 360px fails it.
  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  }

  Finder text(String s) => find.textContaining(s, findRichText: true);
  Finder button(String label) => find.byWidgetPredicate((w) => w is DevButton && w.label == label);
  Future<void> press(WidgetTester tester, String label) async {
    await tester.tap(button(label).last);
    await settle(tester);
  }

  TextEditingController composer(WidgetTester tester) => tester.widget<Composer>(find.byType(Composer)).controller;
  Future<void> type(WidgetTester tester, String s) async {
    await tester.enterText(find.byType(TextField).last, s);
    await settle(tester);
  }

  const chat = ChatScreen(conversationId: 'chat01');
  const longPressTip = 'กดค้างที่ข้อความ เพื่อ react';
  const codeTip = 'กำลังส่งโค้ด?';

  group('DevButton width', () {
    testWidgets('fits its content unless expanded, and keeps its width while loading', (tester) async {
      Future<double> width({
        bool expand = false,
        bool loading = false,
        DevButtonKind kind = DevButtonKind.primary,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: const [DevColors.dark]),
            home: Center(
              child: DevButton(label: 'go', kind: kind, expand: expand, loading: loading, onPressed: () {}),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        final size = tester.getSize(find.byType(DevButton));
        expect(size.height, 44);
        return size.width;
      }

      for (final kind in [DevButtonKind.primary, DevButtonKind.ghost]) {
        final w = await width(kind: kind);
        expect(w, lessThan(120));
        expect(await width(kind: kind, loading: true), w);
        expect(await width(kind: kind, expand: true), 800);
      }
    });
  });

  group('load errors', () {
    testWidgets('home shows an error instead of "no chats", and retry recovers', (tester) async {
      await open(tester, const HomeScreen(), withApi: _FakeApi()..offline = true);
      expect(text('โหลดรายการแชทไม่สำเร็จ'), findsOneWidget);
      expect(text('ยังไม่มีแชท'), findsNothing);
      expect(find.text('0 chats'), findsNothing);

      api.offline = false;
      await press(tester, 'retry');
      expect(text('โหลดรายการแชทไม่สำเร็จ'), findsNothing);
      expect(find.text('Bob'), findsOneWidget);

      api.offline = true;
      await store.refreshConversations();
      await settle(tester);
      expect(text('โหลดรายการแชทไม่สำเร็จ'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget, reason: 'old data stays');
      await close(tester);
    });

    testWidgets('home does not claim "no chats" when a refresh of an empty list fails', (tester) async {
      await open(tester, const HomeScreen(), withApi: _FakeApi(chats: []));
      expect(text('ยังไม่มีแชท'), findsOneWidget);
      api.offline = true;
      await store.refreshConversations();
      await settle(tester);
      expect(text('ยังไม่มีแชท'), findsNothing);
      expect(button('retry'), findsOneWidget);
      await close(tester);
    });

    testWidgets('chat shows an error, stays unread, and retry recovers', (tester) async {
      await open(tester, const SizedBox(), withApi: _FakeApi(chats: [_direct(unread: 1)]));
      api.offline = true;
      tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(builder: (_) => chat));
      await settle(tester);
      expect(text('โหลดข้อความไม่สำเร็จ'), findsOneWidget);
      expect(store.conversationsFailed, isFalse);
      expect(store.conversation('chat01')!.unread, 1);

      api.offline = false;
      await press(tester, 'retry');
      expect(text('โหลดข้อความไม่สำเร็จ'), findsNothing);
      expect(find.text('hi there'), findsOneWidget);
      expect(store.conversation('chat01')!.unread, 0);

      api.offline = true;
      await store.loadMessages('chat01');
      await settle(tester);
      expect(text('โหลดข้อความไม่สำเร็จ'), findsOneWidget);
      expect(find.text('hi there'), findsOneWidget);
      await close(tester);
    });

    test('the first successful connect reloads only what failed, once', () async {
      final api = _FakeApi()..offline = true;
      final store = ChatStore(api: api, me: _person('u1', 'Me'));
      await store.refreshConversations();
      await store.loadMessages('chat01');
      expect(store.conversationsFailed && store.messagesFailed('chat01'), isTrue);

      api.offline = false;
      store.socket.onConnected(missedEvents: false);
      await pumpEventQueue();
      expect(store.conversationsFailed || store.messagesFailed('chat01'), isFalse);
      expect((api.conversationCalls, api.messageCalls), (2, 2));

      store.socket.onConnected(missedEvents: false);
      await pumpEventQueue();
      expect((api.conversationCalls, api.messageCalls), (2, 2));
      store.dispose();

      final healthyApi = _FakeApi();
      final healthy = ChatStore(api: healthyApi, me: _person('u1', 'Me'));
      await healthy.refreshConversations();
      healthy.socket.onConnected(missedEvents: false);
      await pumpEventQueue();
      expect(healthyApi.conversationCalls, 1);
      healthy.dispose();
    });

    testWidgets('a chat is unread until its messages show, whichever load brings them', (tester) async {
      final api = _SlowMessagesApi(chats: [_direct(unread: 1)]);
      await open(tester, chat, withApi: api);
      unawaited(store.loadMessages('chat01')); // a reconnect, while the first load is still open
      api.loads[0].completeError(ApiException('offline'));
      await settle(tester);
      expect(store.conversation('chat01')!.unread, 1);
      expect(find.byType(LoadErrorBar), findsNothing);

      api.loads[1].complete([Message.fromJson(_message('m1', 'u2', 'hi there'))]);
      await settle(tester);
      expect(store.conversation('chat01')!.unread, 0);
      expect(find.text('1 new message'), findsOneWidget);
      await close(tester);
    });

    testWidgets('leaving a chat before it loads keeps it unread', (tester) async {
      final api = _SlowMessagesApi(chats: [_direct(unread: 1)]);
      await open(tester, const Scaffold(), withApi: api);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => chat));
      await settle(tester);
      nav.pop();
      await settle(tester);
      api.loads.single.complete([Message.fromJson(_message('m1', 'u2', 'hi there'))]);
      await settle(tester);
      expect(store.conversation('chat01')!.unread, 1);
      await close(tester);
    });

    test('an older failure does not override a newer success', () async {
      final api = _SlowApi();
      final store = ChatStore(api: api, me: _person('u1', 'Me'));
      final first = store.refreshConversations();
      final second = store.refreshConversations();
      api.calls[1].complete([_direct()]);
      await second;
      api.calls[0].completeError(ApiException('late'));
      await first;
      expect(store.conversationsFailed, isFalse);
      store.dispose();
    });
  });

  group('people search', () {
    testWidgets('palette teaches before searching and reports no match after', (tester) async {
      await open(tester, const HomeScreen(), withApi: _FakeApi(chats: [])..people = {'': [], 'z': [], 'zed': []});
      expect(button('join with invite'), findsOneWidget);
      expect(button('new group'), findsOneWidget);
      await press(tester, 'new chat');
      expect(text('พิมพ์ชื่อเพื่อนอย่างน้อย 2 ตัวอักษร'), findsOneWidget);
      expect(text('esc ปิด'), findsNothing, reason: 'no keyboard here');
      await type(tester, 'z');
      expect(text('พิมพ์ชื่อเพื่อนอย่างน้อย 2 ตัวอักษร'), findsOneWidget);
      await type(tester, 'zed');
      expect(text('ไม่พบ "zed"'), findsOneWidget);
      expect(text('พิมพ์ชื่อเพื่อน'), findsNothing);
      await close(tester);
    });

    testWidgets('palette error can be retried', (tester) async {
      await open(tester, const HomeScreen());
      api.offline = true;
      await press(tester, '+ new');
      expect(text('error: offline'), findsOneWidget);
      api
        ..offline = false
        ..people = {
          '': [_person('u3', 'Cat')],
        };
      await press(tester, 'retry');
      expect(find.text('Cat'), findsOneWidget);
      await close(tester);
    });

    testWidgets('Enter does nothing until the results match the query', (tester) async {
      await open(tester, const HomeScreen());
      api.people = {
        '': [_person('u3', 'Cat')],
      };
      await press(tester, '+ new');
      expect(find.text('Cat'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'dan'); // no answer for this one yet
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Cat'), findsNothing);
      final field = tester.widget<TextField>(find.byType(TextField).last);
      expect(field.focusNode!.hasFocus, isTrue, reason: 'the user keeps typing');

      api.people['dana'] = [_person('u4', 'Dana')];
      await type(tester, 'dana');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settle(tester);
      expect(find.byType(BottomSheet), findsNothing);
      await close(tester);
    });

    testWidgets('a home search without matches continues in the palette', (tester) async {
      await open(
        tester,
        const HomeScreen(),
        withApi: _FakeApi()
          ..people = {
            'dana': [_person('u4', 'Dana')],
          },
      );
      await type(tester, 'dana');
      expect(find.text('ไม่พบแชท'), findsOneWidget);
      await press(tester, 'search people');
      expect(find.text('Dana'), findsOneWidget);
      await close(tester);
    });

    testWidgets('group member search teaches too', (tester) async {
      await open(tester, const CreateGroupScreen(), withApi: _FakeApi()..people = {'': [], 'zed': []});
      expect(text('พิมพ์ชื่อเพื่อนอย่างน้อย 2 ตัวอักษร'), findsOneWidget);
      await type(tester, 'zed');
      expect(text('ไม่พบ "zed"'), findsOneWidget);
      await close(tester);
    });
  });

  testWidgets('an empty group with only me offers the invite', (tester) async {
    await open(tester, chat, withApi: _FakeApi(chats: [_soloGroup])..log = []);
    expect(text('ห้องพร้อมแล้ว'), findsOneWidget);
    expect(button(copyInviteLabel), findsOneWidget);
    await close(tester);
  });

  group('tips', () {
    testWidgets('message tip shows once and is remembered', (tester) async {
      await open(tester, chat);
      expect(text(longPressTip), findsOneWidget);
      await type(tester, 'a\nb');
      expect(text(codeTip), findsNothing, reason: 'one tip per visit');
      await press(tester, 'got it');
      expect(text(longPressTip), findsNothing);
      expect(text(codeTip), findsNothing);
      expect((await SharedPreferences.getInstance()).getStringList(_tipsKey), [Tips.messageActions]);
      await close(tester);

      await open(tester, chat);
      expect(text(longPressTip), findsNothing);
      await close(tester);
    });

    testWidgets('opening the message menu counts as seen', (tester) async {
      await open(tester, chat);
      await tester.longPress(find.text('mine'));
      await settle(tester);
      expect(find.text('delete'), findsOneWidget);
      expect(store.tips.shouldShow(Tips.messageActions), isFalse);
      await close(tester);
    });

    testWidgets('hide tips hides all; help shows them again', (tester) async {
      await open(tester, chat);
      await press(tester, 'hide tips');
      await type(tester, 'a\nb');
      expect(text(codeTip), findsNothing);
      await close(tester);

      await open(tester, const HelpScreen(), size: const Size(360, 2400));
      await press(tester, 'show tips again');
      expect(find.text('✓ จะแสดงคำแนะนำอีกครั้ง'), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getStringList(_tipsKey), isNull);
      await close(tester);

      await open(tester, chat);
      expect(text(longPressTip), findsOneWidget);
      await close(tester);
    });

    testWidgets('hidden while editing and while commands are listed', (tester) async {
      SharedPreferences.setMockInitialValues({
        _tipsKey: [Tips.messageActions],
      });
      await open(tester, chat);
      await tester.longPress(find.text('mine'));
      await settle(tester);
      await tester.tap(find.text('edit'));
      await settle(tester);
      await type(tester, 'a\nb');
      expect(text(codeTip), findsNothing);
      await close(tester);

      SharedPreferences.setMockInitialValues({});
      await open(tester, chat);
      await type(tester, '/');
      expect(text(longPressTip), findsNothing);
      await type(tester, '');
      expect(text(longPressTip), findsOneWidget);
      await close(tester);
    });

    testWidgets('code tip wraps the text without changing it', (tester) async {
      SharedPreferences.setMockInitialValues({
        _tipsKey: [Tips.messageActions],
      });
      await open(tester, chat);
      const code = '  if (x) {\n    y();\n  }\n';
      await type(tester, code);
      expect(text(codeTip), findsOneWidget);
      await press(tester, 'wrap as code');
      expect(composer(tester).text, '```\n$code\n```');
      expect(text(codeTip), findsNothing);
      await tester.tap(find.bySemanticsLabel(RegExp('^ส่งข้อความ')));
      await settle(tester);
      expect(store.tips.shouldShow(Tips.sendCode), isFalse);
      await close(tester);
    });

    testWidgets('Esc closes the tip; a mouse gets the hover copy; the tip fits one row on wide screens', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      await open(tester, chat, size: const Size(1280, 800));
      expect(text('ชี้เมาส์ที่ข้อความ'), findsOneWidget);
      expect(tester.getSize(find.byType(HintBar)).height, lessThan(70));
      await tester.tap(find.byType(TextField));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(text('ชี้เมาส์ที่ข้อความ'), findsNothing);
      await close(tester);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Esc does not use up a tip there was no room to show', (tester) async {
      await open(tester, chat, size: const Size(360, 300));
      expect(text(longPressTip), findsNothing);
      await tester.tap(find.byType(TextField));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(store.tips.shouldShow(Tips.messageActions), isTrue);
      await close(tester);
    });

    testWidgets('works without animations', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(tester, chat);
      await tester.tap(button('got it'));
      await tester.pump();
      await tester.pump();
      expect(text(longPressTip), findsNothing);
      await close(tester);
    });

    test('broken storage only means tips are forgotten on restart', () async {
      SharedPreferences.setMockInitialValues({_tipsKey: 42});
      final tips = Tips('u1');
      await tips.load();
      expect(tips.shouldShow(Tips.sendCode), isTrue);
      await tips.markSeen(Tips.sendCode);
      expect(tips.shouldShow(Tips.sendCode), isFalse);
    });

    test('wrapAsCode moves the cursor with the text', () {
      expect(wrapAsCode('a\nb', 1), (text: '```\na\nb\n```', cursor: 5));
      expect(wrapAsCode('a\nb', -1).cursor, 7);
      expect((parseBlocks(wrapAsCode('  a\nb', 0).text).single as CodeBlock).code, '  a\nb');
    });
  });

  group('replies', () {
    Map<String, dynamic> answering(String id, String text, Map<String, dynamic> original) => {
      ..._message(id, 'u1', text),
      'replyTo': {'id': original['id'], 'senderId': original['senderId'], 'text': original['text']},
    };
    Finder quoteOf(String s) => find.descendant(of: find.byType(QuoteLine), matching: text(s));

    testWidgets('reply from the long-press menu sends the original with the message', (tester) async {
      await open(tester, chat);
      await tester.longPress(find.text('hi there'));
      await settle(tester);
      await tester.tap(find.text('reply'));
      await settle(tester);
      expect(quoteOf('bob hi there'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(QuoteLine), findsNothing);

      await tester.longPress(find.text('hi there'));
      await settle(tester);
      await tester.tap(find.text('reply'));
      await settle(tester);
      await type(tester, 'hello back');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(api.repliedTo, ['m1']);
      expect(store.messages('chat01')!.last.replyTo?.id, 'm1');
      expect(find.byType(QuoteLine), findsOneWidget, reason: 'in the log, no longer in the composer');

      await type(tester, 'something else');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(api.repliedTo, ['m1', null]);
      await close(tester);
    });

    testWidgets('editing hides the reply and gives it back', (tester) async {
      await open(tester, chat);
      Future<void> pick(String message, String action) async {
        await tester.longPress(find.text(message).first);
        await settle(tester);
        await tester.tap(find.text(action));
        await settle(tester);
      }

      await pick('hi there', 'reply');
      await type(tester, 'draft');
      await pick('mine', 'edit');
      expect(find.byType(QuoteLine), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(QuoteLine), findsOneWidget);
      expect(composer(tester).text, 'draft');
      await close(tester);
    });

    testWidgets('tapping a quote goes to the original far up the log', (tester) async {
      final api = _FakeApi();
      final first = _message('m000', 'u2', 'the original');
      api.log = [
        first,
        for (var i = 1; i < 45; i++) _message('m${'$i'.padLeft(3, '0')}', 'u2', 'line $i\nmore'),
        answering('m900', 'the answer', first),
      ];
      await open(tester, chat, withApi: api);
      expect(find.text('the original'), findsNothing);
      await tester.tap(find.byType(QuoteLine));
      await settle(tester);
      await settle(tester);
      expect(find.text('the original').hitTestable(), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await close(tester);
    });

    testWidgets('a quote whose original is gone says so instead of scrolling forever', (tester) async {
      final api = _FakeApi();
      api.log = [answering('m900', 'the answer', _message('m000', 'u2', 'lost'))];
      await open(tester, chat, withApi: api);
      await tester.tap(find.byType(QuoteLine));
      await settle(tester);
      expect(text('ไปที่ข้อความนั้นไม่ได้'), findsOneWidget);
      await close(tester);
    });
  });

  group('editing', () {
    Future<void> startEdit(WidgetTester tester) async {
      await tester.longPress(find.text('mine'));
      await settle(tester);
      await tester.tap(find.text('edit'));
      await settle(tester);
    }

    Future<void> submit(WidgetTester tester) async {
      await tester.tap(find.bySemanticsLabel(RegExp('^บันทึกการแก้ไข')));
      await tester.pump();
    }

    Message edited(String text) => Message.fromJson(_message('m2', 'u1', text));

    testWidgets('a failed save keeps the text; success brings the draft back', (tester) async {
      await open(tester, chat);
      await type(tester, 'my draft');
      await startEdit(tester);
      expect(composer(tester).text, 'mine');
      await type(tester, 'better');
      await submit(tester);
      api.pendingEdit!.completeError(ApiException('offline'));
      await settle(tester);
      expect(text('บันทึกการแก้ไขไม่สำเร็จ ข้อความยังอยู่ในช่องพิมพ์\noffline'), findsOneWidget);
      expect(composer(tester).text, 'better');
      expect(find.textContaining('editing'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(find.byType(Composer))).clearSnackBars();
      await settle(tester);
      await submit(tester);
      api.pendingEdit!.complete(edited('better'));
      await settle(tester);
      expect(composer(tester).text, 'my draft');
      expect(find.textContaining('editing'), findsNothing);
      await close(tester);
    });

    testWidgets('cancel brings the draft back, and a late answer does not touch new text', (tester) async {
      await open(tester, chat);
      await type(tester, 'my draft');
      await startEdit(tester);
      await type(tester, 'better');
      await submit(tester);
      await tester.tap(find.byTooltip('ยกเลิกการแก้ไข'));
      await settle(tester);
      expect(composer(tester).text, 'my draft');
      await type(tester, 'something new');
      api.pendingEdit!.complete(edited('better'));
      await settle(tester);
      expect(composer(tester).text, 'something new');
      await close(tester);
    });

    testWidgets('typed edit text is only discarded after asking', (tester) async {
      await open(
        tester,
        chat,
        withApi: _FakeApi()..log = [_message('m2', 'u1', 'mine'), _message('m3', 'u1', 'second')],
      );
      Future<void> edit(String message) async {
        await tester.longPress(find.text(message));
        await settle(tester);
        await tester.tap(find.text('edit'));
        await settle(tester);
      }

      await type(tester, 'my draft');
      await edit('mine');
      await edit('second'); // nothing typed yet, so no question
      expect(composer(tester).text, 'second');
      await type(tester, 'second, better');
      await edit('mine');
      expect(find.byType(Dialog), findsOneWidget);
      await press(tester, 'cancel');
      expect(composer(tester).text, 'second, better');

      await tester.tap(find.byTooltip('ยกเลิกการแก้ไข'));
      await settle(tester);
      expect(find.byType(Dialog), findsOneWidget);
      await press(tester, 'cancel');
      await edit('mine');
      await press(tester, 'discard');
      expect(composer(tester).text, 'mine');
      await tester.tap(find.byTooltip('ยกเลิกการแก้ไข'));
      await settle(tester);
      expect(composer(tester).text, 'my draft');
      await close(tester);
    });

    testWidgets('text typed while saving is kept in edit mode', (tester) async {
      await open(tester, chat);
      await startEdit(tester);
      await type(tester, 'better');
      await submit(tester);
      await type(tester, 'better still');
      api.pendingEdit!.complete(edited('better'));
      await settle(tester);
      expect(composer(tester).text, 'better still');
      expect(find.textContaining('editing'), findsOneWidget);
      await close(tester);
    });

    testWidgets('leaving the chat while a save fails is safe', (tester) async {
      await open(tester, const Scaffold());
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => chat));
      await settle(tester);
      await startEdit(tester);
      await type(tester, 'better');
      await submit(tester);
      nav.pop();
      await settle(tester);
      api.pendingEdit!.completeError(ApiException('offline'));
      await settle(tester);
      expect(text('ข้อความยังเป็นแบบเดิม'), findsOneWidget);
      await close(tester);
    });
  });

  testWidgets('a failed message has a 44px retry target', (tester) async {
    await open(tester, chat);
    store.messages('chat01')!.last.status = MessageStatus.failed;
    await store.refreshUsers();
    await settle(tester);
    final target = find.ancestor(of: find.textContaining('แตะเพื่อลองใหม่'), matching: find.byType(DevPressable)).first;
    expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
    await close(tester);
  });

  testWidgets('long press works on the whole row of a short message', (tester) async {
    await open(tester, chat);
    for (final onHeader in [false, true]) {
      final words = tester.getRect(find.text('mine'));
      final point = Offset(340, onHeader ? words.top - 8 : words.center.dy);
      await tester.longPressAt(point);
      await settle(tester);
      expect(find.text('delete'), findsOneWidget, reason: 'header: $onHeader');
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await settle(tester);
    }
    await close(tester);
  });

  testWidgets('links, code copy, (edited), reactions and scrolling work inside a long-press row', (tester) async {
    final rich = {
      ..._message('m2', 'u1', 'https://go.dev\n```\nx\n```'),
      'editedAt': _t,
      'edits': [
        {'text': 'old', 'at': _t},
      ],
      'reactions': [
        {
          'emoji': '🚀',
          'userIds': ['u2'],
        },
      ],
    };
    final api = _FakeApi()..log = [for (var i = 0; i < 20; i++) _message('m1$i', 'u2', 'line $i'), rich];
    await open(tester, chat, withApi: api);
    await tester.tap(find.text('copy'));
    await settle(tester);
    expect(find.text('✓ copied'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('https://go.dev'));
    await settle(tester);
    expect(text('copied: https://go.dev'), findsOneWidget);
    await tester.tap(find.text('🚀'));
    await settle(tester);
    expect(api.reacted, ['🚀']);
    await tester.tap(find.text('(edited)'));
    await settle(tester);
    expect(find.text('- old'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    final before = tester.getTopLeft(find.text('line 19')).dy;
    await tester.dragFrom(tester.getCenter(find.text('line 19')), const Offset(0, 100));
    await settle(tester);
    expect(tester.getTopLeft(find.text('line 19')).dy, greaterThan(before));
    await close(tester);
  });

  testWidgets('a failed profile save leaves save on screen, and editing clears the error', (tester) async {
    await open(tester, const ProfileScreen());
    await tester.enterText(find.byType(TextField).first, 'New Name');
    await settle(tester);
    await tester.ensureVisible(button('save'));
    await press(tester, 'save');
    expect(text('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้'), findsOneWidget);
    expect(tester.getRect(button('save')).right, lessThanOrEqualTo(360));
    await tester.enterText(find.byType(TextField).first, 'New Name 2');
    await settle(tester);
    expect(text('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้'), findsNothing);
    await close(tester);
  });

  testWidgets('leaving unsaved profile edits asks first', (tester) async {
    await open(tester, const Scaffold());
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const ProfileScreen()));
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, 'New Name');
    await settle(tester);

    await tester.binding.handlePopRoute(); // system back
    await settle(tester);
    expect(text('ยังไม่ได้บันทึกการแก้ไข'), findsOneWidget);
    await press(tester, 'cancel');
    expect(find.text('New Name'), findsOneWidget);

    await tester.tap(find.byTooltip('กลับ'));
    await settle(tester);
    await press(tester, 'discard');
    expect(find.byType(ProfileScreen), findsNothing);

    nav.push(MaterialPageRoute<void>(builder: (_) => const ProfileScreen()));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(ProfileScreen), findsNothing, reason: 'nothing to lose, no question');
    await close(tester);
  });

  testWidgets('help opens from home and lists commands', (tester) async {
    await open(tester, const HomeScreen());
    await press(tester, '?');
    expect(find.byType(HelpScreen), findsOneWidget);
    expect(find.text('// messages'), findsOneWidget);
    await tester.scrollUntilVisible(
      text('/lgtm'),
      200,
      scrollable: find.descendant(of: find.byType(HelpScreen), matching: find.byType(Scrollable)).first,
    );
    await close(tester);
  });

  test('phones do not count as having a keyboard', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(hasHardwareKeyboard, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(hasHardwareKeyboard, isTrue);
  });
}

/// Leaves message loads open until the test answers them.
class _SlowMessagesApi extends _FakeApi {
  _SlowMessagesApi({super.chats});
  final loads = <Completer<List<Message>>>[];

  @override
  Future<List<Message>> messages(String conversationId, {String? before, int limit = 50}) {
    loads.add(Completer());
    return loads.last.future;
  }
}

class _SlowApi extends _FakeApi {
  final calls = <Completer<List<Map<String, dynamic>>>>[];

  @override
  Future<List<Map<String, dynamic>>> conversations() {
    calls.add(Completer());
    return calls.last.future;
  }
}
