// Plain data models mirroring the Go backend's JSON.

class User {
  User({
    required this.id,
    required this.name,
    required this.email,
    required this.online,
    required this.lastSeen,
    this.bio = '',
  });

  final String id;
  String name;
  final String email;
  String bio;
  bool online;
  DateTime lastSeen;

  factory User.fromJson(Map<String, dynamic> j) => User(
    id: j['id'] as String,
    name: j['name'] as String,
    email: j['email'] as String,
    bio: j['bio'] as String? ?? '',
    online: j['online'] as bool? ?? false,
    lastSeen: DateTime.parse(j['lastSeen'] as String).toLocal(),
  );
}

enum MessageStatus { sending, sent, failed }

/// Reactions the backend accepts, in display order.
const allowedReactions = ['👍', '🚀', '👀', '❤️', '😂', 'LGTM'];

class Reaction {
  Reaction(this.emoji, this.userIds);
  final String emoji;
  final List<String> userIds;
}

class MessageEdit {
  MessageEdit(this.text, this.at);
  final String text;
  final DateTime at;
}

class Message {
  Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.text,
    required this.createdAt,
    this.status = MessageStatus.sent,
    this.clientId,
    List<Reaction>? reactions,
    List<MessageEdit>? edits,
    this.editedAt,
    this.deleted = false,
  }) : reactions = reactions ?? [],
       edits = edits ?? [];

  /// Sender id for local-only lines (command output, easter eggs). Never sent to the server.
  static const systemSender = '__system__';

  /// Server id, or the client id while the message is still in flight.
  String id;
  final String conversationId;
  final String senderId;
  String text;
  DateTime createdAt;
  MessageStatus status;
  final String? clientId;
  List<Reaction> reactions;

  /// Previous versions, oldest first.
  List<MessageEdit> edits;
  DateTime? editedAt;
  bool deleted;

  bool get isSystem => senderId == systemSender;

  /// Copies server-side mutable state (after a reaction, edit or delete).
  void applyFrom(Message o) {
    text = o.text;
    reactions = o.reactions;
    edits = o.edits;
    editedAt = o.editedAt;
    deleted = o.deleted;
  }

  factory Message.fromJson(Map<String, dynamic> j, {String? clientId}) => Message(
    id: j['id'] as String,
    conversationId: j['conversationId'] as String,
    senderId: j['senderId'] as String,
    text: j['text'] as String? ?? '',
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    clientId: clientId,
    reactions: [
      for (final r in (j['reactions'] as List?) ?? const [])
        Reaction(r['emoji'] as String, [for (final id in r['userIds'] as List) id as String]),
    ],
    edits: [
      for (final e in (j['edits'] as List?) ?? const [])
        MessageEdit(e['text'] as String, DateTime.parse(e['at'] as String).toLocal()),
    ],
    editedAt: j['editedAt'] == null ? null : DateTime.parse(j['editedAt'] as String).toLocal(),
    deleted: j['deleted'] as bool? ?? false,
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
