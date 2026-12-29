import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/ui/chat/composer.dart';
import 'package:aurora_chat/ui/chat/message_extras.dart';
import 'package:aurora_chat/ui/chat/rich_message.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(Widget child) => MaterialApp(
  theme: ThemeData(brightness: Brightness.dark, extensions: const [DevColors.dark]),
  home: Scaffold(body: child),
);

Message _msg({String text = 'hello', List<Reaction>? reactions, List<MessageEdit>? edits}) => Message(
  id: 'm1',
  conversationId: 'c1',
  senderId: 'u1',
  text: text,
  createdAt: DateTime(2026, 12, 25, 10),
  reactions: reactions,
  edits: edits,
  editedAt: edits == null ? null : DateTime(2026, 12, 25, 11),
);

void main() {
  setUpAll(() => initializeDateFormatting('th'));

  testWidgets('RichMessage renders code blocks and inline markup', (tester) async {
    await tester.pumpWidget(
      _app(const RichMessage('try **this**:\n```go\nfunc main() {}\n```\nsee https://go.dev', style: TextStyle())),
    );
    expect(find.text('go'), findsOneWidget); // language tag
    expect(find.text('copy'), findsOneWidget);
    await tester.tap(find.text('copy'));
    await tester.pump();
    expect(find.text('✓ copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ReactionBar toggles and HoverActions render', (tester) async {
    final toggled = <String>[];
    final m = _msg(
      reactions: [
        Reaction('🚀', ['u1', 'u2']),
        Reaction('LGTM', ['u2']),
      ],
    );
    final actions = MessageActions(onReact: toggled.add, onCopy: () {}, onEdit: () {}, onDelete: () {});
    await tester.pumpWidget(
      _app(
        Padding(
          padding: const EdgeInsets.all(40),
          child: HoverActions(
            actions: actions,
            child: ReactionBar(message: m, meId: 'u1', onToggle: toggled.add, nameOf: (id) => id),
          ),
        ),
      ),
    );
    await tester.tap(find.text('🚀').first); // first = the chip; the hover toolbar has one too
    expect(toggled, ['🚀']);
    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EditHistoryDialog shows a diff per edit', (tester) async {
    final m = _msg(
      text: 'v3',
      edits: [MessageEdit('v1', DateTime(2026, 12, 25, 10, 5)), MessageEdit('v2', DateTime(2026, 12, 25, 10, 6))],
    );
    await tester.pumpWidget(_app(EditHistoryDialog(message: m)));
    expect(find.text('- v1'), findsOneWidget);
    expect(find.text('+ v2'), findsOneWidget);
    expect(find.text('- v2'), findsOneWidget);
    expect(find.text('+ v3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Composer suggests slash commands and completes with Tab', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    final submitted = <String>[];
    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.bottomCenter,
          child: Composer(
            controller: controller,
            focus: focus,
            peerHandle: 'ken',
            onSubmit: submitted.add,
            onTyping: () {},
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '/ro');
    await tester.pump();
    expect(find.textContaining('/roll [sides]', findRichText: true), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(controller.text, '/roll ');

    await tester.enterText(find.byType(TextField), 'hi there');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(submitted, ['hi there']);
    expect(tester.takeException(), isNull);
  });
}
