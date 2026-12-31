// Plain data models mirroring the Go backend's JSON.

class User {
  User({
    required this.id,
    required this.name,
    this.email = '',
    required this.online,
    required this.lastSeen,
    this.bio = '',
  });

  final String id;
  String name;

  /// Only set for the logged-in user; the backend never exposes other people's addresses.
  final String email;
  String bio;
  bool online;
  DateTime lastSeen;

  factory User.fromJson(Map<String, dynamic> j) => User(
    id: j['id'] as String,
    name: j['name'] as String,
    email: j['email'] as String? ?? '',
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

/// The message a reply answers, as it was last seen.
class Quote {
  Quote({required this.id, required this.senderId, required String text, this.botName, this.deleted = false})
    : text = deleted ? '' : String.fromCharCodes(text.runes.take(_maxLength));

  Quote.of(Message m) : this(id: m.id, senderId: m.senderId, botName: m.botName, text: m.text, deleted: m.deleted);

  /// As much as the server sends; one line of it is shown.
  static const _maxLength = 200;

  final String id;
  final String senderId;
  final String? botName;
  final String text;
  final bool deleted;

  factory Quote.fromJson(Map<String, dynamic> j) => Quote(
    id: j['id'] as String,
    senderId: j['senderId'] as String,
    botName: j['botName'] as String?,
    text: j['text'] as String? ?? '',
    deleted: j['deleted'] as bool? ?? false,
  );
}

class Message {
  Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.text,
    required this.createdAt,
    this.status = MessageStatus.sent,
    this.botName,
    this.clientId,
    this.replyTo,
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

  /// Set when a webhook sent this; [senderId] is then the webhook, not a user.
  final String? botName;
  String text;
  DateTime createdAt;
  MessageStatus status;

  /// Our own id for a message we sent, known to the server too. It tells an unconfirmed message from a lost one.
  final String? clientId;

  /// Null when this is not a reply, or was deleted.
  Quote? replyTo;
  List<Reaction> reactions;

  /// Previous versions, oldest first.
  List<MessageEdit> edits;
  DateTime? editedAt;
  bool deleted;

  bool get isSystem => senderId == systemSender;

  /// Copies server-side mutable state (after a reaction, edit or delete).
  void applyFrom(Message o) {
    if (deleted && !o.deleted) return; // an older state that arrived late: deleting is final
    text = o.text;
    reactions = o.reactions;
    edits = o.edits;
    editedAt = o.editedAt;
    deleted = o.deleted;
    final quote = replyTo;
    replyTo = o.deleted ? null : (quote != null && quote.deleted ? quote : o.replyTo ?? quote);
  }

  factory Message.fromJson(Map<String, dynamic> j) => Message(
    id: j['id'] as String,
    conversationId: j['conversationId'] as String,
    senderId: j['senderId'] as String,
    text: j['text'] as String? ?? '',
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    botName: j['botName'] as String?,
    clientId: j['clientId'] as String?,
    replyTo: j['replyTo'] == null ? null : Quote.fromJson(j['replyTo'] as Map<String, dynamic>),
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
    this.isGroup = false,
    this.name = '',
    this.ownerId,
    this.inviteCode,
    this.memberIds = const [],
  });

  final String id;

  /// The other person in a 1:1 chat; empty for groups.
  final String peerId;

  final bool isGroup;
  final String name;
  final String? ownerId;
  final String? inviteCode;
  final List<String> memberIds;
  Message? lastMessage;
  int unread;
  DateTime? peerLastRead;
  DateTime updatedAt;

  /// Returns the conversation plus the people embedded in it: the peer, or a group's members.
  static (Conversation, List<User>) fromJson(Map<String, dynamic> j) {
    final isGroup = j['group'] as bool? ?? false;
    final people = [
      if (isGroup)
        for (final m in (j['members'] as List?) ?? const []) User.fromJson(m as Map<String, dynamic>)
      else
        User.fromJson(j['peer'] as Map<String, dynamic>),
    ];
    final last = j['lastMessage'];
    final read = j['peerLastRead'];
    return (
      Conversation(
        id: j['id'] as String,
        peerId: isGroup ? '' : people.single.id,
        lastMessage: last == null ? null : Message.fromJson(last as Map<String, dynamic>),
        unread: (j['unread'] as num?)?.toInt() ?? 0,
        peerLastRead: read == null ? null : DateTime.parse(read as String).toLocal(),
        updatedAt: DateTime.parse(j['updatedAt'] as String).toLocal(),
        isGroup: isGroup,
        name: j['name'] as String? ?? '',
        ownerId: j['ownerId'] as String?,
        inviteCode: j['inviteCode'] as String?,
        memberIds: isGroup ? [for (final u in people) u.id] : const [],
      ),
      people,
    );
  }

  /// Names of people who left a group, for labelling their old messages.
  static Map<String, String> formerNames(Map<String, dynamic> j) => {
    for (final u in (j['former'] as List?) ?? const []) u['id'] as String: u['name'] as String,
  };
}

/// Lets scripts and CI post into a group.
class Webhook {
  Webhook({required this.id, required this.name, this.path});
  final String id;
  final String name;

  /// Secret URL path. Only known right after creation; the backend can't show it again.
  final String? path;

  factory Webhook.fromJson(Map<String, dynamic> j) =>
      Webhook(id: j['id'] as String, name: j['name'] as String, path: j['path'] as String?);
}

/// What an invite leads to, shown before joining.
class InvitePreview {
  InvitePreview({required this.name, required this.members, required this.joined});
  final String name;
  final int members;
  final bool joined;
}
