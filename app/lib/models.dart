// Plain data models mirroring the Go backend's JSON.

class User {
  User({required this.id, required this.name, required this.email, required this.online, required this.lastSeen});

  final String id;
  final String name;
  final String email;
  bool online;
  DateTime lastSeen;

  factory User.fromJson(Map<String, dynamic> j) => User(
    id: j['id'] as String,
    name: j['name'] as String,
    email: j['email'] as String,
    online: j['online'] as bool? ?? false,
    lastSeen: DateTime.parse(j['lastSeen'] as String).toLocal(),
  );
}

enum MessageStatus { sending, sent, failed }

class Message {
  Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.text,
    required this.createdAt,
    this.status = MessageStatus.sent,
    this.clientId,
  });

  /// Server id, or the client id while the message is still in flight.
  String id;
  final String conversationId;
  final String senderId;
  final String text;
  DateTime createdAt;
  MessageStatus status;
  final String? clientId;

  factory Message.fromJson(Map<String, dynamic> j, {String? clientId}) => Message(
    id: j['id'] as String,
    conversationId: j['conversationId'] as String,
    senderId: j['senderId'] as String,
    text: j['text'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    clientId: clientId,
  );
}

class Conversation {
  Conversation({
    required this.id,
    required this.peerId,
    required this.lastMessage,
    required this.unread,
    required this.peerLastRead,
    required this.updatedAt,
  });

  final String id;
  final String peerId;
  Message? lastMessage;
  int unread;
  DateTime? peerLastRead;
  DateTime updatedAt;

  /// Returns the conversation plus the embedded peer user.
  static (Conversation, User) fromJson(Map<String, dynamic> j) {
    final peer = User.fromJson(j['peer'] as Map<String, dynamic>);
    final last = j['lastMessage'];
    final read = j['peerLastRead'];
    return (
      Conversation(
        id: j['id'] as String,
        peerId: peer.id,
        lastMessage: last == null ? null : Message.fromJson(last as Map<String, dynamic>),
        unread: (j['unread'] as num?)?.toInt() ?? 0,
        peerLastRead: read == null ? null : DateTime.parse(read as String).toLocal(),
        updatedAt: DateTime.parse(j['updatedAt'] as String).toLocal(),
      ),
      peer,
    );
  }
}
