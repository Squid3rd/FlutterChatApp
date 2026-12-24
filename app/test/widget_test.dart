import 'package:aurora_chat/models.dart';
import 'package:aurora_chat/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('avatar initials', () {
    expect(Avatar.initials('Alice Smith'), 'AS');
    expect(Avatar.initials('  bob  '), 'B');
    expect(Avatar.initials('สมชาย ใจดี'), 'สใ');
    expect(Avatar.initials(''), '?');
  });

  test('conversation json parsing', () {
    final (c, peer) = Conversation.fromJson({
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
    expect(peer.online, isTrue);
    expect(c.unread, 3);
    expect(c.lastMessage!.text, 'hi');
  });
}
