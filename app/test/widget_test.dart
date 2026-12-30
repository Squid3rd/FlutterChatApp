import 'package:aurora_chat/design/design.dart';
import 'package:aurora_chat/design/gallery.dart';
import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/ui/home_screen.dart' show handleOf;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('handleOf turns names into prompt handles', () {
    expect(handleOf('Mild Chanya'), 'mild_chanya');
    expect(handleOf('  Ken  Arthit '), 'ken_arthit');
    expect(handleOf('สมชาย ใจดี'), 'สมชาย_ใจดี');
  });

  test('user json parsing includes bio (defaults to empty)', () {
    final withBio = User.fromJson({
      'id': 'u1',
      'name': 'Ada',
      'email': 'a@x.dev',
      'bio': 'shipping code',
      'online': true,
      'lastSeen': '2026-01-01T00:00:00Z',
    });
    expect(withBio.bio, 'shipping code');
    final noBio = User.fromJson({'id': 'u2', 'name': 'B', 'email': 'b@x.dev', 'lastSeen': '2026-01-01T00:00:00Z'});
    expect(noBio.bio, '');
    expect(noBio.online, isFalse);
  });

  test('conversation json parsing', () {
    final (c, people) = Conversation.fromJson({
      'id': 'c1',
      'peer': {'id': 'u2', 'name': 'Bob', 'email': 'b@x.dev', 'online': true, 'lastSeen': '2026-01-01T00:00:00Z'},
      'lastMessage': {
        'id': 'm1',
        'conversationId': 'c1',
        'senderId': 'u2',
        'text': 'hi',
        'createdAt': '2026-01-01T00:00:00Z',
      },
      'unread': 3,
      'peerLastRead': null,
      'updatedAt': '2026-01-01T00:00:00Z',
    });
    expect(c.peerId, 'u2');
    expect(people.single.online, isTrue);
    expect(c.unread, 3);
    expect(c.lastMessage!.text, 'hi');
  });

  testWidgets('design system renders in both themes', (tester) async {
    final u = User(id: '65f0c0ffee0000000000aaaa', name: 'ada', email: 'a@x', online: true, lastSeen: DateTime(2026));
    for (final b in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: b, extensions: [b == Brightness.dark ? DevColors.dark : DevColors.light]),
          home: Scaffold(
            body: Column(
              children: [
                Identicon(user: u),
                DevButton(label: 'go', onPressed: () {}),
                const DevTag('3'),
                const CommentLabel('label'),
              ],
            ),
          ),
        ),
      );
      expect(find.text('go'), findsOneWidget);
      expect(find.text('// label'), findsOneWidget);
    }
  });

  // Renders every component in debug mode, so layout/decoration assertions fail here, not on a device.
  for (final b in Brightness.values) {
    testWidgets('design gallery renders without errors ($b)', (tester) async {
      tester.view.physicalSize = const Size(1200, 5000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: b, extensions: [b == Brightness.dark ? DevColors.dark : DevColors.light]),
          home: const DesignGallery(),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('// buttons'), findsOneWidget);
    });
  }
}
