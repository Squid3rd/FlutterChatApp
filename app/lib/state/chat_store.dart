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
  final Map<String, DateTime> _typingUntil = {};
  final Set<String> _loadingOlder = {};

  bool loadingConversations = true;
  String? error;
  String? activeConversationId;
  Timer? _typingSweep;
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  bool get connected => socket.connected.value;

  List<Conversation> get conversations {
    final list = _conversations.values.where((c) => c.lastMessage != null).toList()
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
  bool isTyping(String conversationId) => (_typingUntil[conversationId]?.isAfter(DateTime.now())) ?? false;

  Future<void> start() async {
    unawaited(socket.connect());
    await Future.wait([refreshConversations(), refreshUsers()]);
  }

  Future<void> refreshConversations() async {
    try {
      final list = await api.conversations();
      for (final (c, peer) in list) {
        _conversations[c.id] = c;
        users[peer.id] = peer;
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
        users[u.id] = u;
      }
      _notify();
    } on ApiException catch (_) {
      // Non-critical: the online strip just stays empty.
    }
  }

  Future<List<User>> searchUsers(String q) async {
    final found = await api.users(query: q);
    for (final u in found) {
      users[u.id] = u;
    }
    return found;
  }

  /// Opens (or creates) the 1:1 conversation with [userId].
  Future<Conversation> openWith(String userId) async {
    final (c, peer) = await api.openConversation(userId);
    users[peer.id] = peer;
    _conversations.putIfAbsent(c.id, () => c);
    _notify();
    return _conversations[c.id]!;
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
        _typingUntil[cid] = DateTime.now().add(const Duration(seconds: 4));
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
    if (!mine) _typingUntil.remove(m.conversationId);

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
    final before = _typingUntil.length;
    _typingUntil.removeWhere((_, until) => until.isBefore(now));
    if (_typingUntil.length != before) _notify();
    if (_typingUntil.isEmpty) {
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
