import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/api_client.dart';
import '../services/socket_service.dart';

/// All chat state for the logged-in user: conversations, messages, presence, typing.
class ChatStore extends ChangeNotifier {
  ChatStore({required this.api, required this.me}) {
    users[me.id] = me;
    socket = SocketService(token: api.token!, onEvent: _onEvent, onReconnected: _resync);
    socket.connected.addListener(notifyListeners);
  }

  final ApiClient api;
  final User me;
  late final SocketService socket;

  final Map<String, User> users = {};
  final Map<String, Conversation> _conversations = {};
  final Map<String, List<Message>> _messages = {};
  final Map<String, bool> _hasMore = {};

  /// conversation id → who is typing there, and until when to show it. Latest typist wins.
  final Map<String, ({String userId, DateTime until})> _typing = {};

  /// Names of people who left a group, by user id.
  final Map<String, String> _formerNames = {};
  final Set<String> _loadingOlder = {};

  bool loadingConversations = true;
  String? error;
  String? activeConversationId;
  Timer? _typingSweep;
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  bool get connected => socket.connected.value;

  List<Conversation> get conversations {
    final list = _conversations.values.where((c) => c.isGroup || c.lastMessage != null).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// People online right now (excluding me), for the home screen strip.
  List<User> get onlineUsers =>
      users.values.where((u) => u.online && u.id != me.id).toList()..sort((a, b) => a.name.compareTo(b.name));

  Conversation? conversation(String id) => _conversations[id];
  User? user(String id) => users[id];
  List<Message>? messages(String conversationId) => _messages[conversationId];
  bool hasMore(String conversationId) => _hasMore[conversationId] ?? true;
  bool isTyping(String conversationId) => (_typing[conversationId]?.until.isAfter(DateTime.now())) ?? false;
  User? typingUser(String conversationId) => isTyping(conversationId) ? users[_typing[conversationId]!.userId] : null;

  String nameOf(String userId) => users[userId]?.name ?? _formerNames[userId] ?? 'someone';
  String senderOf(Message m) => m.botName ?? nameOf(m.senderId);
  String titleOf(Conversation c) => c.isGroup ? c.name : nameOf(c.peerId);

  Future<void> start() async {
    unawaited(socket.connect());
    await Future.wait([refreshConversations(), refreshUsers()]);
  }

  Future<void> refreshConversations() async {
    // Only groups known before the request can be judged stale; one may be joined while it's in flight.
    final known = _conversations.keys.toSet();
    try {
      final list = await api.conversations();
      final ids = {for (final j in list) _merge(j).id};
      // Groups we were removed from while offline. The backend lists at most 200 conversations.
      if (list.length < 200) {
        _conversations.removeWhere((id, c) => c.isGroup && known.contains(id) && !ids.contains(id));
      }
      error = null;
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      loadingConversations = false;
      _notify();
    }
  }

  Future<void> refreshUsers() async {
    try {
      for (final u in await api.users()) {
        _upsert(u);
      }
      _notify();
    } on ApiException catch (_) {
      // Non-critical: the online strip just stays empty.
    }
  }

  /// Stores a conversation from the backend together with the people in it.
  Conversation _merge(Map<String, dynamic> json) {
    final (c, people) = Conversation.fromJson(json);
    people.forEach(_upsert);
    _formerNames.addAll(Conversation.formerNames(json));
    return _conversations[c.id] = c;
  }

  /// Keeps one User object per id so every screen (and Session.me) sees updates.
  User _upsert(User u) {
    final existing = users[u.id];
    if (existing == null) return users[u.id] = u;
    existing
      ..name = u.name
      ..bio = u.bio
      ..online = u.online
      ..lastSeen = u.lastSeen;
    return existing;
  }

  Future<void> updateProfile({required String name, required String bio}) async {
    _upsert(await api.updateProfile(name: name, bio: bio));
    _notify();
  }

  Future<void> changePassword(String current, String next) => api.changePassword(current, next);

  Future<List<User>> searchUsers(String q) async {
    final found = await api.users(query: q);
    return found.map(_upsert).toList();
  }

  /// Opens (or creates) the 1:1 conversation with [userId].
  Future<Conversation> openWith(String userId) async {
    final c = _merge(await api.openConversation(userId));
    _notify();
    return c;
  }

  // ---------- groups ----------

  Future<Conversation> createGroup(String name, List<String> userIds) async {
    final c = _merge(await api.createGroup(name, userIds));
    _notify();
    return c;
  }

  Future<InvitePreview> previewInvite(String code) => api.previewInvite(code);

  Future<Conversation> joinInvite(String code) async {
    final c = _merge(await api.joinInvite(code));
    _notify();
    return c;
  }

  Future<void> resetInvite(String conversationId) async {
    _merge(await api.resetInvite(conversationId));
    _notify();
  }

  Future<void> removeMember(String conversationId, String userId) async {
    await api.removeMember(conversationId, userId);
    if (userId == me.id) {
      _forget(conversationId);
    } else {
      await refreshConversations();
    }
  }

  void _forget(String conversationId) {
    _conversations.remove(conversationId);
    _messages.remove(conversationId);
    _typing.remove(conversationId);
    _notify();
  }

  Future<void> loadMessages(String conversationId) async {
    try {
      final list = await api.messages(conversationId);
      // Keep any optimistic messages still in flight.
      final pending = (_messages[conversationId] ?? []).where((m) => m.status != MessageStatus.sent);
      _messages[conversationId] = [...list, ...pending];
      _hasMore[conversationId] = list.length >= 50;
      _notify();
    } on ApiException catch (e) {
      error = e.message;
      _notify();
    }
  }

  Future<void> loadOlder(String conversationId) async {
    final current = _messages[conversationId];
    if (current == null || current.isEmpty || !hasMore(conversationId)) return;
    if (!_loadingOlder.add(conversationId)) return;
    try {
      final oldest = current.firstWhere((m) => m.status == MessageStatus.sent, orElse: () => current.first);
      final older = await api.messages(conversationId, before: oldest.id);
      _messages[conversationId] = [...older, ...current];
      _hasMore[conversationId] = older.length >= 50;
      _notify();
    } on ApiException catch (_) {
    } finally {
      _loadingOlder.remove(conversationId);
    }
  }

  void send(String conversationId, String text) {
    text = text.trim();
    if (text.isEmpty) return;
    final clientId = 'c${DateTime.now().microsecondsSinceEpoch}${Random().nextInt(1 << 20)}';
    final msg = Message(
      id: clientId,
      clientId: clientId,
      conversationId: conversationId,
      senderId: me.id,
      text: text,
      createdAt: DateTime.now(),
      status: MessageStatus.sending,
    );
    (_messages[conversationId] ??= []).add(msg);
    _touchConversation(conversationId, msg);
    _notify();
    _deliver(msg);
  }

  void retry(Message msg) {
    msg.status = MessageStatus.sending;
    _notify();
    _deliver(msg);
  }

  void _deliver(Message msg) {
    final viaSocket = socket.send({
      'type': 'message.send',
      'conversationId': msg.conversationId,
      'text': msg.text,
      'clientId': msg.clientId,
    });
    if (viaSocket) {
      // If no echo arrives in time, mark as failed so the user can retry.
      Timer(const Duration(seconds: 10), () {
        if (msg.status == MessageStatus.sending) {
          msg.status = MessageStatus.failed;
          _notify();
        }
      });
      return;
    }
    api
        .sendMessage(msg.conversationId, msg.text, msg.clientId!)
        .then(
          (saved) => _applyIncoming(saved, msg.clientId),
          onError: (_) {
            msg.status = MessageStatus.failed;
            _notify();
          },
        );
  }

  /// Tells the peer we're typing (throttled to one frame per 2s).
  void typing(String conversationId) {
    final now = DateTime.now();
    if (now.difference(_lastTypingSent) < const Duration(seconds: 2)) return;
    _lastTypingSent = now;
    socket.send({'type': 'typing', 'conversationId': conversationId});
  }

  // ---------- reactions, edits, deletes ----------

  Future<void> react(Message m, String emoji) async {
    if (m.isSystem || m.status != MessageStatus.sent) return;
    _applyUpdate(await api.toggleReaction(m.id, emoji));
  }

  Future<void> edit(Message m, String text) async {
    text = text.trim();
    if (text.isEmpty || text == m.text) return;
    _applyUpdate(await api.editMessage(m.id, text));
  }

  Future<void> delete(Message m) async => _applyUpdate(await api.deleteMessage(m.id));

  /// Adds a local-only line to a conversation (command output, errors). It disappears on reload.
  void addSystemLine(String conversationId, String text) {
    (_messages[conversationId] ??= []).add(
      Message(
        id: 'sys${DateTime.now().microsecondsSinceEpoch}',
        conversationId: conversationId,
        senderId: Message.systemSender,
        text: text,
        createdAt: DateTime.now(),
      ),
    );
    _notify();
  }

  void _applyUpdate(Message updated) {
    final existing = _messages[updated.conversationId]?.where((x) => x.id == updated.id).firstOrNull;
    existing?.applyFrom(updated);
    final c = _conversations[updated.conversationId];
    if (c?.lastMessage?.id == updated.id) c!.lastMessage!.applyFrom(updated);
    _notify();
  }

  void markRead(String conversationId) {
    final c = _conversations[conversationId];
    if (c != null && c.unread > 0) {
      c.unread = 0;
      _notify();
    }
    socket.send({'type': 'read', 'conversationId': conversationId});
  }

  // ---------- realtime events ----------

  void _onEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'message.new':
        _applyIncoming(Message.fromJson(e['message'] as Map<String, dynamic>), e['clientId'] as String?);
      case 'typing':
        final cid = e['conversationId'] as String;
        _typing[cid] = (userId: e['userId'] as String, until: DateTime.now().add(const Duration(seconds: 4)));
        _typingSweep ??= Timer.periodic(const Duration(seconds: 1), (_) => _sweepTyping());
        _notify();
      case 'read':
        final c = _conversations[e['conversationId']];
        if (c == null) return;
        final at = DateTime.parse(e['at'] as String).toLocal();
        if (e['userId'] == me.id) {
          c.unread = 0;
        } else {
          c.peerLastRead = at;
        }
        _notify();
      case 'presence':
        final u = users[e['userId']];
        if (u == null) {
          refreshUsers();
          return;
        }
        u.online = e['online'] as bool;
        u.lastSeen = DateTime.parse(e['lastSeen'] as String).toLocal();
        _notify();
      case 'message.updated':
        _applyUpdate(Message.fromJson(e['message'] as Map<String, dynamic>));
      case 'conversation.updated':
        refreshConversations();
      case 'conversation.removed':
        _forget(e['conversationId'] as String);
      case 'user.updated':
        _upsert(User.fromJson(e['user'] as Map<String, dynamic>));
        _notify();
      case 'error':
        debugPrint('server error: ${e['error']}');
    }
  }

  void _applyIncoming(Message m, String? clientId) {
    final list = _messages[m.conversationId];
    if (list != null) {
      final pendingIdx = clientId == null ? -1 : list.indexWhere((x) => x.clientId == clientId);
      if (pendingIdx >= 0) {
        list[pendingIdx]
          ..id = m.id
          ..createdAt = m.createdAt
          ..status = MessageStatus.sent;
      } else if (!list.any((x) => x.id == m.id)) {
        list.add(m);
      }
    }
    final mine = m.senderId == me.id;
    if (_typing[m.conversationId]?.userId == m.senderId) _typing.remove(m.conversationId);

    final c = _conversations[m.conversationId];
    if (c == null) {
      // A brand new conversation started by someone else.
      refreshConversations();
      return;
    }
    _touchConversation(m.conversationId, m);
    if (!mine) {
      if (activeConversationId == m.conversationId) {
        markRead(m.conversationId);
      } else {
        c.unread++;
      }
    }
    _notify();
  }

  void _touchConversation(String conversationId, Message m) {
    final c = _conversations[conversationId];
    if (c == null) return;
    c.lastMessage = m;
    c.updatedAt = m.createdAt;
  }

  void _sweepTyping() {
    final now = DateTime.now();
    final before = _typing.length;
    _typing.removeWhere((_, t) => t.until.isBefore(now));
    if (_typing.length != before) _notify();
    if (_typing.isEmpty) {
      _typingSweep?.cancel();
      _typingSweep = null;
    }
  }

  /// After a reconnect, refetch anything we may have missed.
  void _resync() {
    refreshConversations();
    refreshUsers();
    final active = activeConversationId;
    if (active != null) loadMessages(active);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _typingSweep?.cancel();
    socket.connected.removeListener(notifyListeners);
    socket.dispose();
    super.dispose();
  }
}
