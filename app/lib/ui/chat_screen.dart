import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../chat/commands.dart';
import '../chat/markup.dart';
import '../design/design.dart';
import '../models.dart';
import '../services/api_client.dart';
import '../state/chat_store.dart';
import '../state/tips.dart';
import 'chat/composer.dart';
import 'chat/message_extras.dart';
import 'chat/rich_message.dart';
import 'format.dart';
import 'group_screens.dart';
import 'home_screen.dart' show handleOf;

const _groupGap = Duration(minutes: 5);

/// Below this log height (small phone with the keyboard up) a tip would push the messages out.
const _minLogHeightForTip = 170.0;

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.conversationId});
  final String conversationId;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late final ChatStore _store;

  /// Messages already on screen when we opened the chat; these don't animate in.
  Set<String>? _initialIds;

  /// Unread count when the chat was opened, and the first unread message (for the divider).
  late final int _unreadAtOpen;
  String? _unreadAnchorId;

  Message? _editing;
  bool _savingEdit = false;

  /// What [_editing] says, or will say once the save in progress succeeds. Anything else typed is unsaved.
  String _editBase = '';

  /// What was in the composer before [_editing] took it over.
  TextEditingValue _draft = TextEditingValue.empty;

  /// The tip chosen for this visit; at most one per opened chat.
  String? _tip;
  bool _roomForTip = false;

  /// Scrolled up away from the newest message; drives the "↓ new" button.
  bool _away = false;
  int _seenPeerCount = 0;

  String get _cid => widget.conversationId;

  @override
  void initState() {
    super.initState();
    _store = context.read<ChatStore>();
    _store.activeConversationId = _cid;
    _unreadAtOpen = _store.conversation(_cid)?.unread ?? 0;
    final cached = _store.messages(_cid);
    if (cached != null) _initialIds = cached.map((m) => m.id).toSet();
    _store.loadMessages(_cid);
    _store.addListener(_onStoreChanged);
    _store.tips.load();
    _scroll.addListener(_onScroll);
  }

  /// Waits for the first successful load, whoever started it: this screen, `retry` or a reconnect.
  void _onStoreChanged() {
    if (!_store.messagesReady(_cid)) return;
    _store.removeListener(_onStoreChanged);
    final msgs = _store.messages(_cid) ?? const [];
    setState(() {
      _initialIds ??= msgs.map((m) => m.id).toSet();
      _unreadAnchorId = _findUnreadAnchor(msgs);
    });
  }

  /// Walks back from the newest message until [_unreadAtOpen] peer messages are counted.
  String? _findUnreadAnchor(List<Message> msgs) {
    if (_unreadAtOpen == 0) return null;
    var n = 0;
    for (var i = msgs.length - 1; i >= 0; i--) {
      final m = msgs[i];
      if (m.senderId == _store.me.id || m.isSystem) continue;
      if (++n == _unreadAtOpen) return m.id;
    }
    return null;
  }

  void _onScroll() {
    final pos = _scroll.position;
    if (pos.pixels > pos.maxScrollExtent - 400) _store.loadOlder(_cid);
    final away = pos.pixels > 240;
    if (away != _away) setState(() => _away = away);
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    if (_store.activeConversationId == _cid) _store.activeConversationId = null;
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() {
    if (_scroll.hasClients) {
      _scroll.animateTo(0, duration: Motion.of(context, Motion.slow), curve: Motion.enter);
    }
  }

  Future<void> _guard(Future<void> f) async {
    try {
      await f;
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('error: ${e.message}')));
    }
  }

  void _submit(String raw) {
    final editing = _editing;
    if (editing != null) {
      _saveEdit(editing, raw);
      return;
    }
    switch (runCommand(raw, handle: handleOf(_store.me.name))) {
      case SendText(:final text):
        _send(text);
      case NotACommand():
        _send(raw);
      case InsertText(:final text, :final cursor):
        _text.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: cursor),
        );
        _focus.requestFocus();
      case SystemLine(:final text):
        _store.addSystemLine(_cid, text);
        _text.clear();
        _toBottom();
    }
  }

  void _send(String text) {
    if (hasCodeFence(text)) _store.tips.markSeen(Tips.sendCode);
    HapticFeedback.lightImpact();
    _store.send(_cid, text);
    _text.clear();
    _focus.requestFocus();
    _toBottom();
  }

  Future<void> _startEdit(Message m) async {
    if (_editing?.id == m.id) {
      _focus.requestFocus();
      return;
    }
    if (!await _confirmDiscardEdit() || !mounted) return;
    if (_editing == null) _draft = _text.value.copyWith(composing: TextRange.empty);
    setState(() => _editing = m);
    _editBase = m.text;
    _text.value = TextEditingValue(
      text: m.text,
      selection: TextSelection.collapsed(offset: m.text.length),
    );
    _focus.requestFocus();
  }

  /// True when no typed edit would be lost, or the user agrees to lose it.
  Future<bool> _confirmDiscardEdit() async {
    if (_editing == null || _text.text.trim() == _editBase.trim()) return true;
    return showDevConfirm(
      context,
      title: 'discard edit',
      message: 'ทิ้งการแก้ไขที่ยังไม่ได้บันทึก? ข้อความในแชทจะยังเป็นแบบเดิม',
      confirm: 'discard',
    );
  }

  Future<void> _cancelEdit() async {
    final editing = _editing;
    // The edit may have been saved while the question was open.
    if (await _confirmDiscardEdit() && mounted && editing != null && identical(_editing, editing)) _endEdit();
  }

  void _endEdit() {
    setState(() => _editing = null);
    _text.value = _draft;
  }

  Future<void> _saveEdit(Message m, String raw) async {
    if (_savingEdit) return;
    final messenger = ScaffoldMessenger.of(context); // the user may leave the chat before the answer
    setState(() => _savingEdit = true);
    _editBase = raw;
    String? failure;
    try {
      await _store.edit(m, raw);
    } catch (e) {
      debugPrint('edit failed: $e');
      failure = e is ApiException ? e.message : genericError;
    }
    if (mounted) setState(() => _savingEdit = false);

    final stillEditing = mounted && identical(_editing, m);
    if (failure != null) {
      if (stillEditing) _editBase = m.text;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'error: บันทึกการแก้ไขไม่สำเร็จ${stillEditing ? ' ข้อความยังอยู่ในช่องพิมพ์' : ' ข้อความยังเป็นแบบเดิม'}\n$failure',
            ),
          ),
        );
    } else if (stillEditing && _text.text == raw) {
      // Anything typed since the save stays in edit mode, to be saved again.
      _endEdit();
    }
  }

  bool get _hasSentMessage =>
      _store.messages(_cid)?.any((m) => !m.isSystem && !m.deleted && m.status == MessageStatus.sent) ?? false;

  Hint? _currentHint() {
    final tips = _store.tips;
    if (_editing != null || suggestCommands(_text.text).isNotEmpty) return null;
    final code = looksLikeUnfencedCode(_text.text);
    if (code && tips.shouldShow(Tips.sendCode)) {
      _tip ??= Tips.sendCode;
    } else if (tips.shouldShow(Tips.messageActions) && _hasSentMessage) {
      _tip ??= Tips.messageActions;
    }

    final tip = _tip;
    if (tip == null || !tips.shouldShow(tip) || (tip == Tips.sendCode && !code)) return null;
    return Hint(
      id: tip,
      text: tip == Tips.sendCode ? 'กำลังส่งโค้ด? ครอบด้วย ``` จะได้สีและปุ่ม copy' : messageActionsTip,
      action: tip == Tips.sendCode
          ? DevButton(kind: DevButtonKind.ghost, label: 'wrap as code', onPressed: _wrapAsCode)
          : null,
      onGotIt: () => tips.markSeen(tip),
      onHideTips: tips.hideAll,
    );
  }

  void _wrapAsCode() {
    final (:text, :cursor) = wrapAsCode(_text.text, _text.selection.extentOffset);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor),
    );
    _focus.requestFocus();
  }

  bool _dismissHint() {
    if (!_roomForTip) return false;
    final hint = _currentHint();
    hint?.onGotIt();
    return hint != null;
  }

  void _usedMessageActions() => _store.tips.markSeen(Tips.messageActions);

  Future<void> _confirmDelete(Message m) async {
    final ok = await showDevConfirm(
      context,
      title: 'rm message',
      message: 'ลบข้อความนี้? ทุกคนในแชทจะเห็นเป็น "// message deleted" และกู้คืนไม่ได้',
      confirm: 'delete',
    );
    if (ok) await _guard(_store.delete(m));
  }

  MessageActions _actionsFor(Message m) {
    final mine = m.senderId == _store.me.id;
    // Webhooks can't clean up after themselves, so the group owner can.
    final ownedBot = m.botName != null && _store.conversation(_cid)?.ownerId == _store.me.id;
    return MessageActions(
      onReact: (e) {
        _usedMessageActions();
        _guard(_store.react(m, e));
      },
      onCopy: () {
        _usedMessageActions();
        Clipboard.setData(ClipboardData(text: m.text));
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('copied to clipboard'), duration: Duration(seconds: 1)));
      },
      onEdit: mine
          ? () {
              _usedMessageActions();
              _startEdit(m);
            }
          : null,
      onDelete: mine || ownedBot
          ? () {
              _usedMessageActions();
              _confirmDelete(m);
            }
          : null,
      onHistory: m.edits.isEmpty ? null : () => _showHistory(m),
    );
  }

  void _showHistory(Message m) => showDialog<void>(
    context: context,
    builder: (_) => EditHistoryDialog(message: m),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final store = context.watch<ChatStore>();
    final conv = store.conversation(_cid);
    final peer = conv == null || conv.isGroup ? null : store.user(conv.peerId);
    if (conv == null || (!conv.isGroup && peer == null)) {
      // Left or removed from the group while this screen was open.
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(Space.xl),
            child: TerminalNote(
              command: 'cd ~/chats/$_cid',
              lines: const ['permission denied', 'คุณไม่ได้อยู่ในแชทนี้แล้ว'],
              action: DevButton(label: 'back', onPressed: () => Navigator.maybePop(context)),
            ),
          ),
        ),
      );
    }
    final msgs = store.messages(_cid);
    final typing = store.typingUser(_cid);
    final title = store.titleOf(conv);

    final peerCount = msgs?.where((m) => m.senderId != store.me.id && !m.isSystem).length ?? 0;
    if (!_away) _seenPeerCount = peerCount;
    final newBelow = peerCount - _seenPeerCount;
    final failed = store.messagesFailed(_cid);

    final log = Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: failed && (msgs == null || msgs.isEmpty)
                  ? _LoadError(title: title, onRetry: () => store.loadMessages(_cid))
                  : msgs == null
                  ? Center(
                      child: BrailleSpinner(color: c.accent, size: TypeScale.title),
                    )
                  : msgs.isEmpty && typing == null
                  ? _EmptyChat(conversation: conv, title: title, peer: peer, onQuick: _send)
                  : _MessageLog(
                      controller: _scroll,
                      messages: msgs,
                      me: store.me,
                      peerLastRead: conv.peerLastRead,
                      typing: typing,
                      animateExcept: _initialIds ?? {for (final m in msgs) m.id},
                      unreadAnchorId: _unreadAnchorId,
                      unreadCount: _unreadAtOpen,
                      loadingOlder: store.hasMore(_cid) && msgs.length >= 50,
                      onRetry: store.retry,
                      actionsFor: _actionsFor,
                      onOpenActions: _usedMessageActions,
                      onReact: (m, e) => _guard(store.react(m, e)),
                      onHistory: _showHistory,
                      nameOf: store.nameOf,
                    ),
            ),
          ),
        ),
        Positioned(
          right: Space.lg,
          bottom: Space.md,
          child: _JumpButton(visible: _away, newCount: newBelow, onTap: _toBottom),
        ),
      ],
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _ChatHeader(conversation: conv, title: title, peer: peer, typing: typing),
            if (failed && msgs != null && msgs.isNotEmpty)
              Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: LoadErrorBar(message: _loadFailed, onRetry: () => store.loadMessages(_cid)),
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  _roomForTip = box.maxHeight >= _minLogHeightForTip;
                  return Column(
                    children: [
                      Expanded(child: log),
                      if (_roomForTip)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: box.maxHeight),
                          child: SingleChildScrollView(
                            child: ListenableBuilder(
                              listenable: Listenable.merge([_text, store.tips]),
                              builder: (context, _) => HintBar(hint: _currentHint()),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Composer(
              controller: _text,
              focus: _focus,
              peerHandle: handleOf(title),
              onSubmit: _submit,
              onTyping: () => store.typing(_cid),
              editing: _editing,
              savingEdit: _savingEdit,
              onCancelEdit: _cancelEdit,
              onEscape: _dismissHint,
            ),
          ],
        ),
      ),
    );
  }
}

const _loadFailed = 'โหลดข้อความไม่สำเร็จ ตรวจอินเทอร์เน็ตแล้วลองใหม่';

class _LoadError extends StatelessWidget {
  const _LoadError({required this.title, required this.onRetry});
  final String title;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(Space.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: TerminalNote(
          command: 'cat ~/chats/${handleOf(title)}.log',
          error: _loadFailed,
          action: RetryButton(kind: DevButtonKind.primary, onRetry: onRetry),
        ),
      ),
    ),
  );
}

class _JumpButton extends StatelessWidget {
  const _JumpButton({required this.visible, required this.newCount, required this.onTap});
  final bool visible;
  final int newCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final dur = Motion.of(context, Motion.base);
    final hasNew = newCount > 0;
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, 0.6),
        duration: dur,
        curve: Motion.enter,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: dur,
          child: DevPressable(
            onTap: onTap,
            semanticLabel: hasNew ? '$newCount ข้อความใหม่' : 'ไปที่ข้อความล่าสุด',
            builder: (context, s) => AnimatedContainer(
              duration: Motion.of(context, Motion.fast),
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
              decoration: BoxDecoration(
                color: hasNew ? c.accent : (s.active ? c.panelHi : c.panel),
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: hasNew ? c.accent : c.line),
              ),
              child: Text(
                hasNew ? '↓ $newCount new' : '↓ latest',
                style: TextStyle(
                  fontSize: TypeScale.small,
                  fontWeight: FontWeight.w700,
                  color: hasNew ? c.onAccent : c.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatHeader extends StatelessWidget {
  const _ChatHeader({required this.conversation, required this.title, required this.peer, required this.typing});
  final Conversation conversation;
  final String title;

  /// Null for groups.
  final User? peer;
  final User? typing;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final conv = conversation;
    final peer = this.peer;
    final typing = this.typing;
    final Widget status;
    if (typing != null) {
      status = Row(
        key: const ValueKey('typing'),
        mainAxisSize: MainAxisSize.min,
        children: [
          BrailleSpinner(color: c.accent, size: TypeScale.caption),
          const SizedBox(width: 6),
          Text(
            conv.isGroup ? '${handleOf(typing.name)} typing…' : 'typing…',
            style: TextStyle(fontSize: TypeScale.caption, color: c.accent),
          ),
        ],
      );
    } else if (peer == null) {
      status = Text(
        '${conv.memberIds.length} members',
        key: const ValueKey('members'),
        style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
      );
    } else {
      status = Text(
        peer.online ? '● online' : lastSeen(peer.lastSeen),
        key: ValueKey(peer.online),
        style: TextStyle(fontSize: TypeScale.caption, color: peer.online ? c.accent : c.comment),
      );
    }

    return Container(
      height: 60,
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(bottom: BorderSide(color: c.line)),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'กลับ',
            onPressed: () => Navigator.maybePop(context),
            icon: Icon(Icons.chevron_left_rounded, color: c.text),
          ),
          Hero(
            tag: 'avatar-${peer?.id ?? conv.id}',
            child: peer == null ? GroupIcon(id: conv.id, name: title, size: 36) : Identicon(user: peer, size: 36),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: TypeScale.bodyLg,
                    fontWeight: FontWeight.w700,
                    color: context.handleColor(peer?.id ?? conv.id),
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Flexible(
                      child: AnimatedSwitcher(duration: Motion.of(context, Motion.fast), child: status),
                    ),
                    if (peer != null && peer.bio.isNotEmpty)
                      Flexible(
                        child: Text(
                          '  // ${peer.bio}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (conv.isGroup)
            Padding(
              padding: const EdgeInsets.only(right: Space.sm),
              child: Tooltip(
                message: 'สมาชิกและลิงก์เชิญ',
                child: DevButton(
                  kind: DevButtonKind.ghost,
                  label: 'info',
                  onPressed: () =>
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => GroupInfoScreen(conversationId: conv.id))),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: Space.lg),
              child: Text(
                '#${conv.id.substring(conv.id.length - 6)}',
                style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
              ),
            ),
        ],
      ),
    );
  }
}

/// One row in the reversed list.
sealed class _Item {}

class _MsgItem extends _Item {
  _MsgItem(this.m, {required this.startsGroup, required this.endsGroup, required this.showSeen});
  final Message m;
  final bool startsGroup, endsGroup, showSeen;
}

class _DayItem extends _Item {
  _DayItem(this.day);
  final DateTime day;
}

class _UnreadItem extends _Item {}

class _TypingItem extends _Item {
  _TypingItem(this.user);
  final User user;
}

/// The conversation rendered as a log: a coloured gutter per sender, handle + time on the first line.
class _MessageLog extends StatelessWidget {
  const _MessageLog({
    required this.controller,
    required this.messages,
    required this.me,
    required this.peerLastRead,
    required this.typing,
    required this.animateExcept,
    required this.unreadAnchorId,
    required this.unreadCount,
    required this.loadingOlder,
    required this.onRetry,
    required this.actionsFor,
    required this.onOpenActions,
    required this.onReact,
    required this.onHistory,
    required this.nameOf,
  });

  final ScrollController controller;
  final List<Message> messages;
  final User me;
  final DateTime? peerLastRead;
  final User? typing;
  final Set<String> animateExcept;
  final String? unreadAnchorId;
  final int unreadCount;
  final bool loadingOlder;
  final ValueChanged<Message> onRetry;
  final MessageActions Function(Message) actionsFor;
  final VoidCallback onOpenActions;
  final void Function(Message, String) onReact;
  final ValueChanged<Message> onHistory;
  final String Function(String) nameOf;

  List<_Item> _buildItems() {
    bool joined(Message a, Message b) =>
        !a.isSystem &&
        !b.isSystem &&
        a.senderId == b.senderId &&
        b.createdAt.difference(a.createdAt).abs() < _groupGap &&
        sameDay(a.createdAt, b.createdAt);

    // The newest message of mine the peer has read gets a "seen" mark.
    String? seenId;
    if (peerLastRead != null) {
      for (final m in messages.reversed) {
        if (m.senderId == me.id && m.status == MessageStatus.sent && !peerLastRead!.isBefore(m.createdAt)) {
          seenId = m.id;
          break;
        }
      }
    }

    final items = <_Item>[];
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      final prev = i > 0 ? messages[i - 1] : null;
      final next = i < messages.length - 1 ? messages[i + 1] : null;
      if (prev == null || !sameDay(prev.createdAt, m.createdAt)) items.add(_DayItem(m.createdAt));
      final anchor = m.id == unreadAnchorId;
      if (anchor) items.add(_UnreadItem());
      items.add(
        _MsgItem(
          m,
          startsGroup: anchor || prev == null || !joined(prev, m),
          endsGroup: next == null || next.id == unreadAnchorId || !joined(m, next),
          showSeen: m.id == seenId,
        ),
      );
    }
    if (typing case final user?) items.add(_TypingItem(user));
    return items.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final items = _buildItems();

    return ListView.builder(
      controller: controller,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.lg),
      itemCount: items.length + (loadingOlder ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == items.length) {
          return Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Center(child: BrailleSpinner(color: c.comment)),
          );
        }
        return switch (items[i]) {
          _DayItem(:final day) => LabeledRule(dayLabel(day)),
          _UnreadItem() => _UnreadDivider(count: unreadCount),
          _TypingItem(:final user) => _NewLine(
            key: const ValueKey('typing'),
            color: context.handleColor(user.id),
            child: _Line(
              color: context.handleColor(user.id),
              header: _Header(handle: handleOf(user.name), color: context.handleColor(user.id)),
              child: Row(
                children: [
                  Text(
                    'is typing ',
                    style: TextStyle(fontSize: TypeScale.body, color: c.muted),
                  ),
                  BrailleSpinner(color: context.handleColor(user.id)),
                ],
              ),
            ),
          ),
          final _MsgItem it => _buildMessage(context, it),
        };
      },
    );
  }

  Widget _buildMessage(BuildContext context, _MsgItem it) {
    final c = context.dev;
    final m = it.m;
    final animate = !animateExcept.contains(m.id);
    final key = ValueKey(m.clientId ?? m.id);

    if (m.isSystem) {
      final line = _Line(
        color: c.comment,
        header: _Header(handle: 'system', color: c.comment, time: clock(m.createdAt)),
        child: Text(
          m.text,
          style: TextStyle(fontSize: TypeScale.small, color: c.muted, height: 1.5),
        ),
      );
      return _NewLine(key: key, color: c.comment, child: line);
    }

    final mine = m.senderId == me.id;
    final color = mine ? c.accent : context.handleColor(m.senderId);
    final sender = handleOf(m.botName ?? nameOf(m.senderId));
    final interactive = !m.deleted && m.status == MessageStatus.sent;
    final actions = actionsFor(m);

    Widget body = _MessageBody(
      message: m,
      mine: mine,
      handle: sender,
      color: color,
      showSeen: it.showSeen,
      animate: animate,
      onRetry: () => onRetry(m),
      onHistory: () => onHistory(m),
    );
    if (m.reactions.isNotEmpty && !m.deleted) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          body,
          ReactionBar(message: m, meId: me.id, onToggle: (e) => onReact(m, e), nameOf: nameOf),
        ],
      );
    }

    Widget line = _Line(
      color: color,
      tint: mine,
      first: it.startsGroup,
      last: it.endsGroup,
      header: it.startsGroup
          ? _Header(handle: mine ? 'you' : sender, color: color, time: clock(m.createdAt), bot: m.botName != null)
          : null,
      child: body,
    );
    // Around the whole row: the text alone is a tiny target for a short message.
    line = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: interactive
          ? () {
              onOpenActions();
              showMessageActions(context, actions);
            }
          : null,
      child: line,
    );
    if (interactive && hasHardwareKeyboard) line = HoverActions(actions: actions, child: line);
    return animate ? _NewLine(key: key, color: color, child: line) : KeyedSubtree(key: key, child: line);
  }
}

class _UnreadDivider extends StatelessWidget {
  const _UnreadDivider({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final line = Expanded(child: Container(height: 1, color: c.accent.withValues(alpha: 0.6)));
    return Padding(
      padding: const EdgeInsets.only(top: Space.lg),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            child: Text(
              '$count new message${count == 1 ? '' : 's'}',
              style: TextStyle(fontSize: TypeScale.caption, color: c.accent, fontWeight: FontWeight.w700),
            ),
          ),
          line,
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.handle, required this.color, this.time, this.bot = false});
  final String handle;
  final Color color;
  final String? time;

  /// Marks webhook messages, so a webhook named after a person can't pass for them.
  final bool bot;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Text.rich(
      TextSpan(
        style: const TextStyle(fontSize: TypeScale.small),
        children: [
          TextSpan(
            text: handle,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
          if (bot)
            TextSpan(
              text: ' [bot]',
              style: TextStyle(color: context.dev.string),
            ),
          if (time != null)
            TextSpan(
              text: '  $time',
              style: TextStyle(color: context.dev.comment),
            ),
        ],
      ),
    ),
  );
}

/// A log line with a sender-coloured gutter. Consecutive lines from one sender share the gutter.
class _Line extends StatelessWidget {
  const _Line({
    required this.color,
    required this.child,
    this.header,
    this.tint = false,
    this.first = true,
    this.last = true,
  });

  final Color color;
  final Widget child;
  final Widget? header;
  final bool tint, first, last;

  @override
  Widget build(BuildContext context) {
    // The gutter is a separate bar: Flutter can't combine a one-sided border with rounded corners.
    return Padding(
      padding: EdgeInsets.only(top: first ? Space.md : 0),
      child: Stack(
        children: [
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: tint ? color.withValues(alpha: 0.06) : null,
              borderRadius: BorderRadius.only(
                topRight: first ? const Radius.circular(Radii.sm) : Radius.zero,
                bottomRight: last ? const Radius.circular(Radii.sm) : Radius.zero,
              ),
            ),
            padding: EdgeInsets.fromLTRB(Space.md + 2, first ? 6 : 2, Space.md, last ? 6 : 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [?header, child],
            ),
          ),
          Positioned(left: 0, top: 0, bottom: 0, child: Container(width: 2, color: color.withValues(alpha: 0.7))),
        ],
      ),
    );
  }
}

class _MessageBody extends StatelessWidget {
  const _MessageBody({
    required this.message,
    required this.mine,
    required this.handle,
    required this.color,
    required this.showSeen,
    required this.animate,
    required this.onRetry,
    required this.onHistory,
  });

  final Message message;
  final bool mine, showSeen, animate;
  final String handle;
  final Color color;
  final VoidCallback onRetry;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    if (message.deleted) {
      return Text(
        '// message deleted',
        style: TextStyle(fontSize: TypeScale.small, color: c.comment, fontStyle: FontStyle.italic),
      );
    }
    final failed = message.status == MessageStatus.failed;
    final sending = message.status == MessageStatus.sending;
    final style = TextStyle(fontSize: TypeScale.body, height: 1.5, color: c.text);

    final Widget content = message.text.startsWith('/me ')
        ? Text.rich(
            TextSpan(
              style: style.copyWith(fontStyle: FontStyle.italic),
              children: [
                TextSpan(
                  text: '* $handle ',
                  style: TextStyle(color: color, fontWeight: FontWeight.w700),
                ),
                TextSpan(text: message.text.substring(4)),
              ],
            ),
          )
        : RichMessage(message.text, style: style, animate: animate);

    final trailing = <Widget>[
      if (message.editedAt != null)
        DevPressable(
          onTap: onHistory,
          semanticLabel: 'ดูประวัติการแก้ไข',
          builder: (context, s) => Text(
            '(edited)',
            style: TextStyle(
              fontSize: TypeScale.caption,
              color: s.active ? c.string : c.comment,
              decoration: s.active ? TextDecoration.underline : null,
              decorationColor: c.string,
            ),
          ),
        ),
      if (mine && failed)
        DevPressable(
          onTap: onRetry,
          semanticLabel: 'ส่งไม่สำเร็จ ลองส่งใหม่',
          builder: (context, s) => ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Align(
              alignment: Alignment.bottomLeft, // in line with the last line of the message
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                '✗ failed · แตะเพื่อลองใหม่',
                style: TextStyle(
                  fontSize: TypeScale.caption,
                  color: c.danger,
                  decoration: s.active ? TextDecoration.underline : null,
                  decorationColor: c.danger,
                ),
              ),
            ),
          ),
        )
      else if (mine && sending)
        BrailleSpinner(color: c.comment, size: TypeScale.small)
      else if (mine && showSeen)
        Text(
          '✓✓ seen',
          style: TextStyle(fontSize: TypeScale.caption, color: c.accent),
        ),
    ];

    if (trailing.isEmpty) return content;
    return Wrap(crossAxisAlignment: WrapCrossAlignment.end, spacing: Space.sm, children: [content, ...trailing]);
  }
}

/// Entry effect for new lines: slide in from the left, then a highlight that fades out —
/// like a line that was just written to a log.
class _NewLine extends StatefulWidget {
  const _NewLine({super.key, required this.color, required this.child});
  final Color color;
  final Widget child;

  @override
  State<_NewLine> createState() => _NewLineState();
}

class _NewLineState extends State<_NewLine> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.flash);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.of(context, Motion.flash) == Duration.zero) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enter = CurvedAnimation(
      parent: _c,
      curve: const Interval(0, 0.25, curve: Motion.enter),
    );
    final flash = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.1, 1, curve: Curves.easeOut),
    );
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) => Opacity(
        opacity: enter.value,
        child: Transform.translate(
          offset: Offset((1 - enter.value) * -14, 0),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: 0.16 * (1 - flash.value)),
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.conversation, required this.title, required this.peer, required this.onQuick});
  final Conversation conversation;
  final String title;

  /// Null for groups.
  final User? peer;
  final ValueChanged<String> onQuick;

  @override
  Widget build(BuildContext context) {
    final peer = this.peer;
    final invite = conversation.memberIds.length == 1 ? conversation.inviteCode : null;
    final quick = ['สวัสดี', if (peer != null) 'ว่างคุยไหม?', 'hello, world'];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (peer == null)
                GroupIcon(id: conversation.id, name: title, size: 64)
              else
                Identicon(user: peer, size: 64, showOnline: false),
              const SizedBox(height: Space.lg),
              TerminalNote(
                command: 'cat ~/chats/${handleOf(title)}.log',
                lines: [
                  '(empty)',
                  if (peer != null && peer.bio.isNotEmpty) '// ${peer.bio}',
                  if (invite != null)
                    'ห้องพร้อมแล้ว ส่ง${kIsWeb ? 'ลิงก์' : 'รหัส'}นี้ชวนเพื่อนเข้ากลุ่ม'
                  else if (peer == null)
                    'ห้องพร้อมแล้ว กด [ info ] เพื่อชวนเพื่อนเข้ากลุ่ม'
                  else
                    'ยังไม่มีข้อความ เริ่มทักก่อนได้เลย หรือพิมพ์ /help',
                ],
              ),
              const SizedBox(height: Space.xl),
              if (invite != null)
                DevButton(label: copyInviteLabel, onPressed: () => copyInvite(context, invite))
              else
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  children: [
                    for (final q in quick)
                      DevButton(kind: DevButtonKind.ghost, label: 'echo "$q"', onPressed: () => onQuick(q)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
