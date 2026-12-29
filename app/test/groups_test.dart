import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/ui/chat_screen.dart';
import 'package:aurora_chat/ui/group_screens.dart';
import 'package:aurora_chat/ui/home_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

const _t = '2026-01-01T00:00:00Z';

Map<String, dynamic> _user(String id, String name) => {'id': id, 'name': name, 'online': true, 'lastSeen': _t};

Map<String, dynamic> _message(String id, String sender, String text) => {
  'id': id,
  'conversationId': 'group1',
  'senderId': sender,
  'text': text,
  'createdAt': _t,
};

Map<String, dynamic> _group({bool empty = false, String owner = 'u1'}) => {
  'id': 'group1',
  'group': true,
  'name': 'backend',
  'ownerId': owner,
  'inviteCode': 'ABCDEFGHIJKLMNOPQRSTUVWX23',
  'members': [_user('u1', 'Me'), _user('u2', 'Bob'), _user('u3', 'Cat')],
  'former': [
    {'id': 'u9', 'name': 'Gone', 'lastSeen': _t},
  ],
  'lastMessage': empty ? null : _message('m2', 'u3', 'from cat'),
  'unread': 0,
  'updatedAt': _t,
};

class _FakeApi extends ApiClient {
  _FakeApi(this.list) {
    token = 'test';
  }
  List<Map<String, dynamic>> list;

  @override
  Future<List<Map<String, dynamic>>> conversations() async => list;

  final hooks = <Webhook>[];

  @override
  Future<void> markRead(String conversationId) async {}

  @override
  Future<List<Webhook>> webhooks(String conversationId) async => [...hooks];

  @override
  Future<Webhook> createWebhook(String conversationId, String name) async {
    hooks.add(Webhook(id: 'h1', name: name));
    return Webhook(id: 'h1', name: name, path: '/api/hooks/TOKEN');
  }

  @override
  Future<void> deleteWebhook(String conversationId, String webhookId) async => hooks.clear();

  @override
  Future<List<Message>> messages(String conversationId, {String? before, int limit = 50}) async => [
    Message.fromJson(_message('m0', 'u9', 'from someone who left')),
    Message.fromJson({..._message('mb', 'h1', 'build passed'), 'botName': 'Bob'}),
    Message.fromJson(_message('m1', 'u2', 'from bob')),
    Message.fromJson(_message('m2', 'u3', 'from cat')),
  ];
}

ChatStore _store(_FakeApi api) => ChatStore(
  api: api,
  me: User(id: 'u1', name: 'Me', online: true, lastSeen: DateTime(2026)),
);

Widget _app(ChatStore store, Widget home) => ChangeNotifierProvider.value(
  value: store,
  child: MaterialApp(
    theme: ThemeData(brightness: Brightness.dark, extensions: const [DevColors.dark]),
    home: home,
  ),
);

void main() {
  setUpAll(() => initializeDateFormatting('th'));

  test('a refresh drops groups we were removed from', () async {
    final api = _FakeApi([_group()]);
    final store = _store(api);
    addTearDown(store.dispose);
    await store.refreshConversations();
    expect(store.conversations.single.name, 'backend');
    api.list = [];
    await store.refreshConversations();
    expect(store.conversations, isEmpty);
  });

  testWidgets('home lists a group, including one without messages', (tester) async {
    for (final empty in [true, false]) {
      final store = _store(_FakeApi([_group(empty: empty)]));
      await store.refreshConversations();
      await tester.pumpWidget(_app(store, HomeScreen(key: ValueKey(empty))));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('backend'), findsOneWidget);
      expect(find.textContaining(empty ? '// new group' : 'cat› from cat', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    }
  });

  testWidgets('group chat labels each sender, and closes when we are removed', (tester) async {
    final api = _FakeApi([_group()]);
    final store = _store(api);
    await store.refreshConversations();
    await tester.pumpWidget(_app(store, const ChatScreen(conversationId: 'group1')));
    await tester.pump(const Duration(seconds: 1));
    for (final handle in ['bob', 'cat', 'gone']) {
      expect(find.textContaining('$handle  ', findRichText: true), findsOneWidget, reason: handle);
    }
    // A webhook named like a member is still marked as a bot.
    expect(find.textContaining('bob [bot]  ', findRichText: true), findsOneWidget);
    expect(find.text('3 members'), findsOneWidget);
    expect(tester.takeException(), isNull);

    api.list = [];
    await store.refreshConversations();
    await tester.pump();
    expect(find.text('คุณไม่ได้อยู่ในแชทนี้แล้ว'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('only the owner can remove members and reset the invite', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final owner in ['u1', 'u2']) {
      final store = _store(_FakeApi([_group(owner: owner)]));
      await store.refreshConversations();
      await tester.pumpWidget(_app(store, GroupInfoScreen(key: ValueKey(owner), conversationId: 'group1')));
      await tester.pump();
      expect(find.text('remove'), owner == 'u1' ? findsNWidgets(2) : findsNothing);
      expect(find.text('reset invite'), owner == 'u1' ? findsOneWidget : findsNothing);
      expect(find.text('new webhook'), owner == 'u1' ? findsOneWidget : findsNothing);
      expect(find.text('leave group'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    }
  });

  testWidgets('creating a webhook shows its URL once; deleting removes it', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _store(_FakeApi([_group()]));
    await store.refreshConversations();
    await tester.pumpWidget(_app(store, const GroupInfoScreen(conversationId: 'group1')));
    await tester.pump();

    Future<void> press(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await press('new webhook');
    await press('create');
    expect(find.textContaining('ตั้งชื่อ'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'GitHub CI');
    await press('create');
    expect(find.textContaining('/api/hooks/TOKEN'), findsOneWidget);
    await tester.binding.handlePopRoute(); // system back must not lose the URL
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('/api/hooks/TOKEN'), findsOneWidget);
    await press('done');
    expect(find.textContaining('/api/hooks/TOKEN'), findsNothing);
    expect(find.text('GitHub CI'), findsOneWidget);
    await press('delete');
    await press('delete'); // the confirmation dialog
    expect(find.text('GitHub CI'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
