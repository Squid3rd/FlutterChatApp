import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models.dart';
import '../services/api_client.dart';
import '../services/socket_service.dart';
import 'tips.dart';

/// All chat state for the logged-in user: conversations, messages, presence, typing.
class ChatStore extends ChangeNotifier {
  ChatStore({required this.api, required this.me}) {
    users[me.id] = me;
    socket = SocketService(ticket: _ticket, onEvent: _onEvent, onConnected: _onConnected, onRevoked: _onRevoked);
    socket.connected.addListener(_onConnectionChanged);
    socket.refusal.addListener(_notify);
  }

  static const _pageSize = 50;

  final ApiClient api;
  final User me;
  late final SocketService socket;
  late final tips = Tips(me.id);

  final Map<String, User> users = {};
  final Map<String, Conversation> _conversations = {};
  final Map<String, List<Message>> _messages = {};
  final Map<String, bool> _hasMore = {};

  /// conversation id → who is typing there, and until when to show it. Latest typist wins.
  final Map<String, ({String userId, DateTime until})> _typing = {};

  /// Names of people who left a group, by user id.
  final Map<String, String> _formerNames = {};
  final Map<String, Future<void>> _loadingOlder = {};

  bool _conversationsLoaded = false;
  bool _conversationsFailed = false;
  int _conversationsRequest = 0;
  final Set<String> _messagesFailed = {};

  /// Number of the newest [loadMessages] call, and of the newest one that succeeded.
  final Map<String, int> _messagesRequest = {};
  final Map<String, int> _messagesLoaded = {};

  /// For every message request in flight: what changed since it was sent, by message id.
  /// The response may have been read before those changes.
  final Map<String, List<Map<String, Message>>> _inFlight = {};

  /// Conversations whose list has followed every event since it was loaded.
  final Set<String> _synced = {};

  int _connectionEpoch = 0;
  String? activeConversationId;
  Timer? _typingSweep;
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;
  int _revision = 0;

  /// Goes up on every change except typing and presence. Listeners always hear every change; a screen that only
  /// shows content can `select` this to skip the frequent typing and presence events.
  int get revision => _revision;

  bool get connected => socket.connected.value;

  /// Why the server last turned the socket away, if it did lately; the app keeps retrying slowly meanwhile.
  SocketRefusal? get socketRefusal => socket.refusal.value;

  /// No answer yet from the first load.
  bool get loadingConversations => !_conversationsLoaded && !_conversationsFailed;

  /// The latest load failed. What was loaded before, if anything, is still there.
  bool get conversationsFailed => _conversationsFailed;
  bool messagesFailed(String conversationId) => _messagesFailed.contains(conversationId);

  /// The latest load succeeded, so the newest messages are in the list.
  bool messagesReady(String conversationId) {
    final loaded = _messagesLoaded[conversationId];
    return loaded != null && loaded == _messagesRequest[conversationId];
  }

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
    final request = ++_conversationsRequest;
    try {
      final list = await api.conversations();
      final ids = {for (final j in list) _merge(j).id};
      // Groups we were removed from while offline. The backend lists at most 200 conversations.
      if (list.length < 200) {
        for (final id in known.difference(ids)) {
          if (_conversations[id]?.isGroup ?? false) _drop(id);
        }
      }
      // The response may have been read before our last read mark.
      final active = _conversations[activeConversationId];
      if (active != null && active.unread > 0) _markReadIfShown(active.id);
      _conversationsLoaded = true;
      _conversationsFailed = false;
    } catch (e) {
      // Anything, including a malformed response, must end up as a visible error and not as "no chats".
      debugPrint('conversations: load failed: $e');
      if (request == _conversationsRequest) _conversationsFailed = true;
    }
    _notify();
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

  /// The token the current socket's ticket was issued for.
  String? _socketToken;

  /// A password change in flight. Its success revokes the old token and closes our socket with 4001, which may arrive
  /// before the answer with the new token.
  Future<void>? _passwordChange;

  Future<String> _ticket() {
    _socketToken = api.token;
    return api.wsTicket();
  }

  Future<void> changePassword(String current, String next) async {
    final change = _passwordChange = api.changePassword(current, next);
    try {
      await change;
    } finally {
      if (identical(_passwordChange, change)) _passwordChange = null;
    }
    socket.reconnectNow(); // with a ticket for the new token
  }

  /// The server closed our socket with 4001: the token it was opened with is revoked.
  Future<void> _onRevoked() async {
    final revokedToken = _socketToken;
    final change = _passwordChange;
    if (change != null) {
      // Our own password change: changePassword reconnects once it has the new token.
      await change.then((_) {}, onError: (_) {});
      if (api.token != revokedToken) return;
    } else if (api.token != revokedToken) {
      socket.reconnectNow(); // the token was replaced since this socket opened
      return;
    }
    api.endSession(sessionRevokedText);
  }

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
    _drop(conversationId);
    _notify();
  }

  void _drop(String conversationId) {
    _conversations.remove(conversationId);
    _messages.remove(conversationId);
    _messagesFailed.remove(conversationId);
    _messagesLoaded.remove(conversationId);
    _inFlight.remove(conversationId); // responses still on their way are ignored
    _synced.remove(conversationId);
    _typing.remove(conversationId);
  }

  /// Loads the newest messages and merges them into what is already there.
  Future<void> loadMessages(String conversationId) async {
    final request = _messagesRequest[conversationId] = (_messagesRequest[conversationId] ?? 0) + 1;
    final changes = _trackChanges(conversationId);
    final epoch = _connectionEpoch;
    final wasConnected = connected;
    final List<Message> page;
    try {
      page = await api.messages(conversationId, limit: _pageSize);
    } catch (e) {
      debugPrint('messages: load failed: $e');
      if (_untrack(conversationId, changes) && request == _messagesRequest[conversationId]) {
        _messagesFailed.add(conversationId);
      }
      _notify();
      return;
    }
    // Dropped meanwhile, or a newer load was faster.
    if (!_untrack(conversationId, changes) || (_messagesLoaded[conversationId] ?? 0) > request) return;

    // Older history may only stay if no event was missed since it was loaded. Otherwise it may have gaps, or show
    // text that was edited or deleted since; scrolling up loads it again.
    _mergePage(conversationId, page, changes, keepOlder: _synced.contains(conversationId));
    if (wasConnected && connected && epoch == _connectionEpoch) _synced.add(conversationId);
    _messagesLoaded[conversationId] = request;
    if (request == _messagesRequest[conversationId]) _messagesFailed.remove(conversationId);
    _markReadIfShown(conversationId);
    _notify();
  }

  /// Puts the server's newest [page] in place of the same stretch of the list. [changes] wins over [page].
  void _mergePage(String conversationId, List<Message> page, Map<String, Message> changes, {required bool keepOlder}) {
    final current = _messages[conversationId] ?? const <Message>[];
    // Sent after all: the server stored it, only the confirmation got lost.
    final stored = {
      for (final m in page)
        if (m.senderId == me.id && m.clientId != null) m.clientId: m,
    };
    for (final m in current) {
      if (m.status == MessageStatus.sent) continue;
      if (stored[m.clientId] case final s?) _confirm(m, s);
    }
    final byId = {
      for (final m in current)
        if (m.status == MessageStatus.sent && !m.isSystem) m.id: m,
    };
    final pageIds = {for (final m in page) m.id};
    final wholeHistory = page.length < _pageSize;
    // Ids are Mongo ObjectIDs, and the backend orders messages by them.
    bool beforePage(String id) => id.compareTo(page.first.id) < 0;

    final older = [
      if (!wholeHistory && keepOlder)
        for (final m in byId.values)
          if (beforePage(m.id)) m,
    ];
    final merged = [...older, for (final m in page) _newest(m, byId[m.id], changes)];

    final notInPage = [
      for (final MapEntry(key: id, value: m) in changes.entries)
        if (!m.isSystem && !pageIds.contains(id) && (wholeHistory || !beforePage(id))) byId[id] ?? m,
    ];
    for (final m in notInPage) {
      merged.insert(merged.lastIndexWhere((x) => x.id.compareTo(m.id) < 0) + 1, m);
    }

    _messages[conversationId] = [
      ...merged,
      for (final m in current)
        if (m.status != MessageStatus.sent || (m.isSystem && changes.containsKey(m.id))) m,
    ];
    if (older.isEmpty) _hasMore[conversationId] = !wholeHistory;
    _syncQuotes(conversationId, changes);
  }

  void _confirm(Message pending, Message stored) => pending
    ..id = stored.id
    ..createdAt = stored.createdAt
    ..status = MessageStatus.sent
    ..replyTo = stored.replyTo ?? pending.replyTo;

  /// Makes loaded replies show their originals as they are now: as loaded, or else as in [changes].
  void _syncQuotes(String conversationId, Map<String, Message> changes) {
    final list = _messages[conversationId] ?? const <Message>[];
    final wanted = {for (final m in list) ?m.replyTo?.id};
    if (wanted.isEmpty) return;
    final originals = {
      ...changes,
      for (final m in list)
        if (wanted.contains(m.id)) m.id: m,
    };
    for (final m in list) {
      final quote = m.replyTo;
      if (quote == null || quote.deleted) continue;
      if (originals[quote.id] case final original?) m.replyTo = Quote.of(original);
    }
  }

  /// Keeps the [existing] object, because widgets and edits in progress refer to it.
  Message _newest(Message loaded, Message? existing, Map<String, Message> changes) {
    final changed = changes[loaded.id];
    if (existing == null) return changed ?? loaded;
    if (changed == null) existing.applyFrom(loaded);
    return existing;
  }

  Map<String, Message> _trackChanges(String conversationId) {
    final changes = <String, Message>{};
    (_inFlight[conversationId] ??= []).add(changes);
    return changes;
  }

  /// False when the conversation was dropped since [_trackChanges].
  bool _untrack(String conversationId, Map<String, Message> changes) {
    final requests = _inFlight[conversationId];
    if (requests == null) return false;
    final before = requests.length;
    requests.removeWhere((r) => identical(r, changes));
    return requests.length < before;
  }

  void _recordChange(Message m) {
    for (final changes in _inFlight[m.conversationId] ?? const <Map<String, Message>>[]) {
      if (m.deleted || !(changes[m.id]?.deleted ?? false)) changes[m.id] = m;
    }
  }

  Message? _oldestSent(String conversationId) =>
      _messages[conversationId]?.where((m) => m.status == MessageStatus.sent && !m.isSystem).firstOrNull;

  /// Loads one page of older history. While a load is running, returns that one.
  Future<void> loadOlder(String conversationId) =>
      _loadingOlder[conversationId] ??= _loadOlder(conversationId).whenComplete(() {
        _loadingOlder.remove(conversationId);
      });

  Future<void> _loadOlder(String conversationId) async {
    final oldest = _oldestSent(conversationId);
    if (oldest == null || !hasMore(conversationId)) return;
    final changes = _trackChanges(conversationId);
    List<Message>? older;
    try {
      older = await api.messages(conversationId, before: oldest.id, limit: _pageSize);
    } on ApiException catch (_) {}
    final kept = _untrack(conversationId, changes);
    // A reload may have dropped the history this page belongs to.
    if (older == null || !kept || _oldestSent(conversationId)?.id != oldest.id) return;
    _messages[conversationId] = [for (final m in older) _newest(m, null, changes), ..._messages[conversationId]!];
    _syncQuotes(conversationId, changes);
    _hasMore[conversationId] = older.length >= _pageSize;
    _notify();
  }

  void send(String conversationId, String text, {Message? replyTo}) {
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
      replyTo: replyTo == null ? null : Quote.of(replyTo),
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
      'replyTo': ?msg.replyTo?.id,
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
        .sendMessage(msg.conversationId, msg.text, msg.clientId!, replyTo: msg.replyTo?.id)
        .then(
          (saved) => _applyIncoming(saved, msg.clientId),
          onError: (Object e) {
            if (msg.status != MessageStatus.sending) return; // a reload already found it stored
            msg.status = MessageStatus.failed;
            if (e is ApiException && e.isRateLimited) {
              addSystemLine(msg.conversationId, 'error: ${e.message}');
            } else {
              _notify();
            }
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
    final line = Message(
      id: 'sys${DateTime.now().microsecondsSinceEpoch}',
      conversationId: conversationId,
      senderId: Message.systemSender,
      text: text,
      createdAt: DateTime.now(),
    );
    (_messages[conversationId] ??= []).add(line);
    _recordChange(line);
    _notify();
  }

  void _applyUpdate(Message updated) {
    final existing = _messages[updated.conversationId]?.where((x) => x.id == updated.id).firstOrNull;
    existing?.applyFrom(updated);
    _recordChange(existing ?? updated);
    _syncQuotes(updated.conversationId, {updated.id: updated});
    final c = _conversations[updated.conversationId];
    if (c?.lastMessage?.id == updated.id) c!.lastMessage!.applyFrom(updated);
    _notify();
  }

  /// The only place that decides a chat has been read: it is open and shows its newest messages.
  void _markReadIfShown(String conversationId) {
    if (activeConversationId != conversationId || !messagesReady(conversationId)) return;
    final c = _conversations[conversationId];
    if (c != null && c.unread > 0) {
      c.unread = 0;
      _notify();
    }
    if (socket.send({'type': 'read', 'conversationId': conversationId})) return;
    // If this fails too, the resync after the next connect marks it again.
    api.markRead(conversationId).catchError((Object e) => debugPrint('read mark failed: $e'));
  }

  // ---------- realtime events ----------

  void _onEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'message.new':
        _applyIncoming(Message.fromJson(e['message'] as Map<String, dynamic>), e['clientId'] as String?);
      case 'typing':
        final cid = e['conversationId'] as String;
        final userId = e['userId'] as String;
        final shown = typingUser(cid)?.id;
        _typing[cid] = (userId: userId, until: DateTime.now().add(const Duration(seconds: 4)));
        _typingSweep ??= Timer.periodic(const Duration(seconds: 1), (_) => _sweepTyping());
        // A typist sends a frame every 2 s; only a new typist changes what is shown.
        if (shown != userId) _notifyActivity();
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
        _notifyActivity();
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
        _onServerError(e);
    }
  }

  /// A frame we sent was refused. Only this socket hears it; a refused `message.send` carries its `clientId`.
  void _onServerError(Map<String, dynamic> e) {
    debugPrint('server error: ${e['error']}');
    final clientId = e['clientId'];
    if (clientId is! String) return;
    final msg = _pendingMessage(clientId);
    if (msg == null) return;
    msg.status = MessageStatus.failed;
    final retryAfter = e['retryAfter'];
    final text = e['code'] == 'rate_limited' && retryAfter is num
        ? rateLimitedText(retryAfter.ceil())
        : translateServerError(e['error']);
    addSystemLine(msg.conversationId, 'error: $text');
  }

  Message? _pendingMessage(String clientId) {
    for (final list in _messages.values) {
      for (final m in list) {
        if (m.clientId == clientId && m.status == MessageStatus.sending) return m;
      }
    }
    return null;
  }

  void _applyIncoming(Message m, String? clientId) {
    final list = _messages[m.conversationId];
    final sameId = list?.indexWhere((x) => x.id == m.id) ?? -1;
    final pending = clientId == null ? null : list?.where((x) => x.clientId == clientId).firstOrNull;
    if (list != null && pending != null) {
      _confirm(pending, m);
      // A reload got here before this confirmation: keep one copy, in the reloaded place.
      if (sameId >= 0 && !identical(list[sameId], pending)) {
        pending.applyFrom(list[sameId]);
        list.removeWhere((x) => identical(x, pending));
        list[list.indexWhere((x) => x.id == m.id)] = pending;
      }
    } else if (sameId < 0) {
      list?.add(m);
    }
    // The original may have changed after the server read it for this event.
    if (m.replyTo != null) _syncQuotes(m.conversationId, const {});
    // Also when one load already brought it: the answer to another may have been read before it was stored.
    _recordChange(pending ?? (sameId < 0 ? m : list![sameId]));
    final mine = m.senderId == me.id;
    if (_typing[m.conversationId]?.userId == m.senderId) _typing.remove(m.conversationId);

    final c = _conversations[m.conversationId];
    if (c == null) {
      // A brand new conversation started by someone else.
      refreshConversations();
      return;
    }
    // A resend can confirm a message that others have written after.
    final last = c.lastMessage;
    if (last == null || last.status != MessageStatus.sent || last.id.compareTo(m.id) <= 0) {
      _touchConversation(m.conversationId, m);
    }
    if (!mine) {
      c.unread++;
      _markReadIfShown(m.conversationId);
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
    if (_typing.length != before) _notifyActivity();
    if (_typing.isEmpty) {
      _typingSweep?.cancel();
      _typingSweep = null;
    }
  }

  void _onConnectionChanged() {
    if (!connected) {
      _connectionEpoch++;
      _synced.clear();
    }
    _notify();
  }

  void _onConnected({required bool missedEvents}) {
    if (missedEvents || _conversationsFailed || _messagesFailed.isNotEmpty) {
      _resync();
    } else if (activeConversationId case final id?) {
      // Opened before the socket was up, so messages since then were not delivered.
      if (!_synced.contains(id)) loadMessages(id);
    }
  }

  /// Refetches anything that failed or that we may have missed.
  void _resync() {
    refreshConversations();
    refreshUsers();
    final stale = {..._messagesFailed, ?activeConversationId};
    stale.forEach(loadMessages);
  }

  void _notify() {
    _revision++;
    _notifyActivity();
  }

  /// For typing and presence: tells listeners without counting it as a [revision].
  void _notifyActivity() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _typingSweep?.cancel();
    tips.dispose();
    socket.connected.removeListener(_onConnectionChanged);
    socket.refusal.removeListener(_notify);
    socket.dispose();
    super.dispose();
  }
}
