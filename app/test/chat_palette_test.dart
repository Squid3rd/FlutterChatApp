import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/state/chat_store.dart';
import 'package:aurora_chat/state/theme_controller.dart';
import 'package:aurora_chat/ui/chat/command_palette.dart';
import 'package:aurora_chat/ui/chat/composer.dart';
import 'package:aurora_chat/ui/chat_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _t = '2026-01-01T00:00:00Z';

Map<String, dynamic> _user(String id, String name) => {'id': id, 'name': name, 'online': false, 'lastSeen': _t};

Map<String, dynamic> _message(String id, String conversationId, String sender, String text) => {
  'id': id,
  'conversationId': conversationId,
  'senderId': sender,
  'text': text,
  'createdAt': _t,
};

Map<String, dynamic> _direct(String id, Map<String, dynamic> peer) => {
  'id': id,
  'peer': peer,
  'lastMessage': _message('last-$id', id, peer['id'] as String, 'hello'),
  'unread': 0,
  'updatedAt': _t,
};

class _FakeApi extends ApiClient {
  _FakeApi() {
    token = 'test';
  }

  final reacted = <String>[];

  @override
  Future<List<Map<String, dynamic>>> conversations() async => [
    _direct('chat01', _user('u2', 'Bob')),
    _direct('chat02', _user('u3', 'Carol')),
  ];

  @override
  Future<List<Message>> messages(String conversationId, {String? before, int limit = 50}) async => [
    Message.fromJson(_message('m1-$conversationId', conversationId, 'u1', 'my **own** words')),
    Message.fromJson(_message('m2-$conversationId', conversationId, 'u2', 'from bob')),
  ];

  @override
  Future<void> markRead(String conversationId) async {}

  @override
  Future<List<User>> users({String query = ''}) async => [];

  @override
  Future<Message> toggleReaction(String messageId, String emoji) async {
    reacted.add('$messageId $emoji');
    return Message.fromJson(_message(messageId, 'chat01', 'u2', 'from bob'));
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('th'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late _FakeApi api;
  late ChatStore store;

  Future<void> settle(WidgetTester tester) async {
    // Spinners and the cursor animate forever, so pumpAndSettle would never return.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openChat(WidgetTester tester, {ThemeController? theme}) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = _FakeApi();
    store = ChatStore(
      api: api,
      me: User(id: 'u1', name: 'Me', online: true, lastSeen: DateTime(2026)),
    );
    await store.refreshConversations();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          if (theme != null) ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, extensions: const [DevColors.dark]),
          home: const ChatScreen(conversationId: 'chat01'),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  }

  Future<void> pressPaletteShortcut(WidgetTester tester, {bool mac = false}) async {
    final modifier = mac ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(modifier);
    await settle(tester);
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.descendant(of: find.byType(CommandPalette), matching: find.byType(TextField)), query);
    await settle(tester);
  }

  Future<void> pickWithEnter(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await settle(tester);
  }

  TextEditingController composer(WidgetTester tester) => tester.widget<Composer>(find.byType(Composer)).controller;

  group('in-chat palette', () {
    testWidgets('Ctrl+K opens it over the chat, filters, and a command goes into the composer', (tester) async {
      await openChat(tester);
      expect(find.byType(CommandPalette), findsNothing);

      await pressPaletteShortcut(tester);
      expect(find.byType(CommandPalette), findsOneWidget);
      expect(find.textContaining('command palette', findRichText: true), findsOneWidget);

      await search(tester, 'shrug');
      expect(find.text('/shrug [text]'), findsOneWidget);
      expect(find.text('/flip'), findsNothing);

      await pickWithEnter(tester);
      expect(find.byType(CommandPalette), findsNothing);
      expect(composer(tester).text, '/shrug ');
      await close(tester);
    });

    testWidgets('Cmd+K opens it too, and a search without matches says so', (tester) async {
      await openChat(tester);
      await pressPaletteShortcut(tester, mac: true);
      expect(find.byType(CommandPalette), findsOneWidget);

      await search(tester, 'zzzz');
      expect(find.textContaining('ไม่พบสิ่งที่ตรงกับ "zzzz"'), findsOneWidget);
      await pickWithEnter(tester);
      expect(find.byType(CommandPalette), findsOneWidget, reason: 'Enter with nothing to pick keeps it open');
      await close(tester);
    });

    testWidgets('arrow keys move the selection; react acts on the newest message', (tester) async {
      await openChat(tester);
      await pressPaletteShortcut(tester);
      await search(tester, 'react');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await pickWithEnter(tester);
      expect(api.reacted, ['m2-chat01 ${allowedReactions[1]}']);
      await close(tester);
    });

    testWidgets('edit last message puts my newest message in the composer in edit mode', (tester) async {
      await openChat(tester);
      await pressPaletteShortcut(tester);
      await search(tester, 'edit last');
      await pickWithEnter(tester);
      expect(composer(tester).text, 'my **own** words');
      expect(tester.widget<Composer>(find.byType(Composer)).editing?.id, 'm1-chat01');
      await close(tester);
    });

    testWidgets('jumps to another chat', (tester) async {
      await openChat(tester);
      await pressPaletteShortcut(tester);
      expect(find.text('cycle theme'), findsNothing, reason: 'no ThemeController provided here');
      await search(tester, 'carol');
      expect(find.text('@bob'), findsNothing, reason: 'the open chat is not offered');
      await tester.tap(find.text('@carol'));
      await settle(tester);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).conversationId, 'chat02');
      await close(tester);
    });
  });

  testWidgets('cycle theme switches to the next palette when a ThemeController is provided', (tester) async {
    final theme = ThemeController();
    await openChat(tester, theme: theme);
    await pressPaletteShortcut(tester);
    await search(tester, 'cycle theme');
    await pickWithEnter(tester);
    expect(theme.palette, DevPalette.values[1]);
    await close(tester);
    theme.dispose();
  });

  testWidgets('/theme switches the palette and says which one, without sending a message', (tester) async {
    final theme = ThemeController();
    await openChat(tester, theme: theme);
    await tester.enterText(find.byType(TextField).last, '/theme');
    tester.widget<Composer>(find.byType(Composer)).onSubmit('/theme');
    await settle(tester);
    expect(theme.palette, DevPalette.values[1]);
    expect(find.textContaining('theme → ${DevPalette.values[1].label}', findRichText: true), findsOneWidget);
    expect(composer(tester).text, isEmpty);
    await close(tester);
    theme.dispose();
  });

  group('rebuild scope', () {
    testWidgets('typing and presence update the chat without counting as content changes', (tester) async {
      await openChat(tester);
      final before = store.revision;

      store.socket.onEvent({'type': 'typing', 'conversationId': 'chat01', 'userId': 'u2'});
      await settle(tester);
      expect(find.text('typing…'), findsOneWidget, reason: 'header');
      expect(find.text('is typing '), findsOneWidget, reason: 'log');

      store.socket.onEvent({'type': 'presence', 'userId': 'u2', 'online': true, 'lastSeen': _t});
      await settle(tester);
      expect(store.revision, before);

      store.socket.onEvent({'type': 'message.new', 'message': _message('m3', 'chat01', 'u2', 'done typing')});
      await settle(tester);
      expect(store.revision, greaterThan(before));
      expect(find.text('done typing'), findsOneWidget);
      expect(find.text('is typing '), findsNothing, reason: 'a message from the typist ends typing');
      await close(tester);
    });

    testWidgets('repeated typing frames from the same person notify once', (tester) async {
      await openChat(tester);
      var notified = 0;
      store.addListener(() => notified++);
      for (var i = 0; i < 3; i++) {
        store.socket.onEvent({'type': 'typing', 'conversationId': 'chat01', 'userId': 'u2'});
      }
      expect(notified, 1);
      await settle(tester);
      await close(tester);
    });
  });
}
