import 'dart:async';
import 'dart:math';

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
import '../state/theme_controller.dart';
import '../state/tips.dart';
import 'chat/command_palette.dart';
import 'chat/composer.dart';
import 'chat/connection_notice.dart';
import 'chat/message_extras.dart';
import 'chat/rich_message.dart';
import 'format.dart';
import 'group_screens.dart';
import 'home_screen.dart' show handleOf;

const _groupGap = Duration(minutes: 5);

/// How much history a tap on a quote may load to reach the original.
const _maxPagesToJump = 10;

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

  /// What the next message answers, as it was when picked; see [_replyTarget].
  Message? _replyingTo;

  /// A reload may have replaced the object, so this takes the one that still gets updates.
  Message? get _replyTarget {
    final picked = _replyingTo;
    if (picked == null) return null;
    return _store.messages(_cid)?.where((m) => m.id == picked.id).firstOrNull ?? picked;
  }

  /// Finds the row of a message, to scroll to it.
  final _rowKeys = Expando<GlobalKey>();
  bool _jumping = false;

  /// The message just jumped to, lit up for a moment.
  Message? _lit;
  Timer? _litTimer;

  /// The tip chosen for this visit; at most one per opened chat.
  String? _tip;
  bool _roomForTip = false;

  /// Scrolled up away from the newest message; drives the "↓ new" button.
  bool _away = false;
  int _seenPeerCount = 0;

  /// The log rows, with the store [ChatStore.revision] and unread anchor they were built from.
  ({int revision, String? anchor, _LogRows rows})? _rowsCache;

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
    _litTimer?.cancel();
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
        _text.clear();
        _showSystemLine(text);
      case CycleTheme():
        _text.clear();
        _cycleTheme();
    }
  }

  void _showSystemLine(String text) {
    _store.addSystemLine(_cid, text);
    _toBottom();
  }

  Future<void> _cycleTheme() async {
    final theme = context.read<ThemeController?>();
    if (theme == null) {
      _showSystemLine('theme: เปลี่ยนชุดสีไม่ได้ในหน้านี้');
      return;
    }
    await theme.cycle();
    if (mounted) _showSystemLine('theme → ${theme.palette.label}');
  }

  void _send(String text) {
    if (hasCodeFence(text)) _store.tips.markSeen(Tips.sendCode);
    HapticFeedback.lightImpact();
    _store.send(_cid, text, replyTo: _replyTarget);
    setState(() => _replyingTo = null);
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

  Future<void> _startReply(Message m) async {
    if (!await _confirmDiscardEdit() || !mounted) return;
    if (_editing != null) _endEdit();
    setState(() => _replyingTo = m);
    _focus.requestFocus();
  }

  String _handleOfQuote(Quote q) =>
      q.senderId == _store.me.id ? 'you' : handleOf(q.botName ?? _store.nameOf(q.senderId));

  /// Scrolls up to the message with [id], loading older history on the way if needed.
  Future<void> _jumpTo(String id) async {
    if (_jumping) return;
    _jumping = true;
    try {
      final target = await _findLoaded(id);
      if (!mounted) return;
      final row = target == null ? null : await _scrollUpTo(target);
      if (!mounted) return;
      if (row == null || !row.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('ไปที่ข้อความนั้นไม่ได้ อาจเก่าเกินไปหรือโหลดไม่สำเร็จ')));
        return;
      }
      setState(() => _lit = target);
      _litTimer?.cancel();
      _litTimer = Timer(const Duration(milliseconds: 1400), () => setState(() => _lit = null));
      await Scrollable.ensureVisible(
        row,
        alignment: 0.4,
        duration: Motion.of(context, Motion.slow),
        curve: Motion.enter,
      );
    } finally {
      _jumping = false;
    }
  }

  Future<Message?> _findLoaded(String id) async {
    for (var page = 0; mounted; page++) {
      final msgs = _store.messages(_cid) ?? const <Message>[];
      final found = msgs.where((m) => m.id == id).firstOrNull;
      if (found != null || page == _maxPagesToJump || !_store.hasMore(_cid)) return found;
      await _store.loadOlder(_cid);
      if (_store.messages(_cid)?.length == msgs.length) return null; // the load failed
    }
    return null;
  }

  /// Rows are only built near the viewport, so this moves up a screen per frame until the row exists.
  Future<BuildContext?> _scrollUpTo(Message target) async {
    await WidgetsBinding.instance.endOfFrame; // history just loaded has no extent before this
    while (mounted && _scroll.hasClients) {
      final row = _rowKeys[target]?.currentContext;
      if (row != null) return row;
      final pos = _scroll.position;
      if (pos.pixels >= pos.maxScrollExtent) return null;
      _scroll.jumpTo(min(pos.pixels + pos.viewportDimension * 0.8, pos.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
    }
    return null;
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
      onReply: () {
        _usedMessageActions();
        _startReply(m);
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

  _LogRows _rowsFor(List<Message> msgs, int revision, DateTime? peerLastRead) {
    final cached = _rowsCache;
    if (cached != null && cached.revision == revision && cached.anchor == _unreadAnchorId) return cached.rows;
    final rows = _LogRows.build(msgs, meId: _store.me.id, peerLastRead: peerLastRead, unreadAnchorId: _unreadAnchorId);
    _rowsCache = (revision: revision, anchor: _unreadAnchorId, rows: rows);
    return rows;
  }

  void _insertInComposer(String text) {
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  Future<void> _switchTo(String conversationId) async {
    if (!await _confirmDiscardEdit() || !mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute<void>(builder: (_) => ChatScreen(conversationId: conversationId)));
  }

  Future<void> _openPalette() => showCommandPalette(context, title: 'command palette', entries: _paletteEntries());

  List<PaletteEntry> _paletteEntries() {
    final msgs = _store.messages(_cid) ?? const <Message>[];
    bool actionable(Message m) => !m.isSystem && !m.deleted && m.status == MessageStatus.sent;
    final last = msgs.where(actionable).lastOrNull;
    final lastOwn = msgs.where((m) => actionable(m) && m.senderId == _store.me.id).lastOrNull;
    // Null where no ThemeController is provided, e.g. in widget tests of this screen alone.
    final theme = context.read<ThemeController?>();

    return [
      for (final cmd in slashCommands)
        PaletteEntry(
          label: '/${cmd.name}${cmd.takesArgs ? ' ${cmd.args}' : ''}',
          detail: cmd.description,
          kind: 'command',
          onSelect: () => _insertInComposer('/${cmd.name} '),
        ),
      if (lastOwn != null)
        PaletteEntry(
          label: 'edit last message',
          detail: previewText(lastOwn.text),
          kind: 'message',
          onSelect: () => _actionsFor(lastOwn).onEdit?.call(),
        ),
      if (last != null) ...[
        PaletteEntry(
          label: 'reply to last message',
          detail: previewText(last.text),
          kind: 'message',
          onSelect: () => _actionsFor(last).onReply?.call(),
        ),
        PaletteEntry(
          label: 'copy last message',
          detail: previewText(last.text),
          kind: 'message',
          onSelect: () => _actionsFor(last).onCopy(),
        ),
        for (final emoji in allowedReactions)
          PaletteEntry(
            label: 'react $emoji',
            detail: 'ใส่ $emoji ที่ข้อความล่าสุด',
            kind: 'message',
            onSelect: () => _actionsFor(last).onReact(emoji),
          ),
      ],
      if (theme != null)
        PaletteEntry(
          label: 'cycle theme',
          detail: 'เปลี่ยนเป็นชุดสีถัดไป ตอนนี้คือ ${theme.palette.label}',
          kind: 'theme',
          onSelect: _cycleTheme,
        ),
      for (final conv in _store.conversations)
        if (conv.id != _cid)
          PaletteEntry(
            label: conv.isGroup ? '#${handleOf(conv.name)}' : '@${handleOf(_store.titleOf(conv))}',
            detail: conv.isGroup ? 'เปิดกลุ่ม ${conv.name}' : 'เปิดแชทกับ ${_store.titleOf(conv)}',
            kind: 'chat',
            onSelect: () => _switchTo(conv.id),
          ),
    ];
  }

  Widget _quoteLine(Quote q) => QuoteLine(
    quote: q,
    handle: _handleOfQuote(q),
    color: q.senderId == _store.me.id ? context.dev.accent : context.handleColor(q.senderId),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    // Typing and presence don't change the log: the header status and the typing line follow those themselves.
    final revision = context.select<ChatStore, int>((s) => s.revision);
    final typingInEmptyChat = context.select<ChatStore, bool>(
      (s) => (s.messages(_cid)?.isEmpty ?? false) && s.isTyping(_cid),
    );
    final store = _store;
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
    final title = store.titleOf(conv);
    final rows = msgs == null ? null : _rowsFor(msgs, revision, conv.peerLastRead);

    final peerCount = rows?.peerCount ?? 0;
    if (!_away) _seenPeerCount = peerCount;
    final newBelow = peerCount - _seenPeerCount;
    final failed = store.messagesFailed(_cid);
    final replying = _replyTarget;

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
                  : msgs.isEmpty && !typingInEmptyChat
                  ? _EmptyChat(conversation: conv, title: title, peer: peer, onQuick: _send)
                  : _MessageLog(
                      controller: _scroll,
                      conversationId: _cid,
                      rows: rows!.items,
                      me: store.me,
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
                      handleOfQuote: _handleOfQuote,
                      onOpenQuote: (q) => _jumpTo(q.id),
                      rowKeyOf: (m) => _rowKeys[m] ??= GlobalKey(),
                      lit: _lit,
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

    return CallbackShortcuts(
      bindings: {for (final key in paletteActivators) key: _openPalette},
      // Something in the chat must hold focus for the shortcut to arrive; the composer takes it once tapped.
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                _ChatHeader(conversation: conv, title: title, peer: peer),
                const SocketRefusalNotice(),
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
                  replyingTo: replying == null ? null : _quoteLine(Quote.of(replying)),
                  onCancelReply: () => setState(() => _replyingTo = null),
                  onEscape: _dismissHint,
                ),
              ],
            ),
          ),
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
  const _ChatHeader({required this.conversation, required this.title, required this.peer});
  final Conversation conversation;
  final String title;

  /// Null for groups.
  final User? peer;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final conv = conversation;
    final peer = this.peer;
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
                      child: _HeaderStatus(conversation: conv, peer: peer),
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

/// "typing…", online / last seen, or the member count. Rebuilds on typing and presence without the rest of the chat.
class _HeaderStatus extends StatelessWidget {
  const _HeaderStatus({required this.conversation, required this.peer});
  final Conversation conversation;

  /// Null for groups.
  final User? peer;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final conv = conversation;
    final peer = this.peer;
    final typing = context.select<ChatStore, User?>((s) => s.typingUser(conv.id));
    // The User object is updated in place, so select its fields rather than the object.
    context.select<ChatStore, (bool, DateTime)?>((_) => peer == null ? null : (peer.online, peer.lastSeen));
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

    return AnimatedSwitcher(duration: Motion.of(context, Motion.fast), child: status);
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

/// The log rows (newest first) and the number of peer messages, worked out in one pass over the history.
/// Both are O(history), so the screen keeps them until the store content changes.
class _LogRows {
  _LogRows(this.items, this.peerCount);

  factory _LogRows.build(
    List<Message> messages, {
    required String meId,
    required DateTime? peerLastRead,
    required String? unreadAnchorId,
  }) {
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
        if (m.senderId == meId && m.status == MessageStatus.sent && !peerLastRead.isBefore(m.createdAt)) {
          seenId = m.id;
          break;
        }
      }
    }

    final items = <_Item>[];
    var peerCount = 0;
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m.senderId != meId && !m.isSystem) peerCount++;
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
    return _LogRows(items.reversed.toList(), peerCount);
  }

  final List<_Item> items;
  final int peerCount;
}

/// The conversation rendered as a log: a coloured gutter per sender, handle + time on the first line.
class _MessageLog extends StatelessWidget {
  const _MessageLog({
    required this.controller,
    required this.conversationId,
    required this.rows,
    required this.me,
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
    required this.handleOfQuote,
    required this.onOpenQuote,
    required this.rowKeyOf,
    required this.lit,
  });

  final ScrollController controller;
  final String conversationId;

  /// Newest first. The typing line goes below them.
  final List<_Item> rows;
  final User me;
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
  final String Function(Quote) handleOfQuote;
  final ValueChanged<Quote> onOpenQuote;
  final GlobalKey Function(Message) rowKeyOf;

  /// The message to highlight, if any.
  final Message? lit;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    // Row 0 is the typing line, which follows typing events on its own.
    return ListView.builder(
      controller: controller,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.lg),
      itemCount: rows.length + 1 + (loadingOlder ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == 0) return _TypingLine(conversationId: conversationId);
        if (i > rows.length) {
          return Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Center(child: BrailleSpinner(color: c.comment)),
          );
        }
        return switch (rows[i - 1]) {
          _DayItem(:final day) => LabeledRule(dayLabel(day)),
          _UnreadItem() => _UnreadDivider(count: unreadCount),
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
    if (m.replyTo case final quote? when !m.deleted) {
      final handle = handleOfQuote(quote);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DevPressable(
            onTap: () => onOpenQuote(quote),
            semanticLabel: 'ตอบกลับ $handle: ${quote.deleted ? 'ข้อความที่ถูกลบ' : quotePreview(quote.text)}',
            builder: (context, s) => Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: QuoteLine(
                quote: quote,
                handle: handle,
                color: quote.senderId == me.id ? c.accent : context.handleColor(quote.senderId),
                active: s.active,
              ),
            ),
          ),
          body,
        ],
      );
    }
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
    line = AnimatedContainer(
      key: rowKeyOf(m),
      duration: Motion.of(context, Motion.slow),
      color: identical(m, lit) ? c.accent.withValues(alpha: 0.18) : c.accent.withValues(alpha: 0),
      child: line,
    );
    if (interactive && hasHardwareKeyboard) line = HoverActions(actions: actions, child: line);
    return animate ? _NewLine(key: key, color: color, child: line) : KeyedSubtree(key: key, child: line);
  }
}

/// `<handle> is typing` at the bottom of the log, or nothing.
class _TypingLine extends StatelessWidget {
  const _TypingLine({required this.conversationId});
  final String conversationId;

  @override
  Widget build(BuildContext context) {
    final user = context.select<ChatStore, User?>((s) => s.typingUser(conversationId));
    if (user == null) return const SizedBox.shrink();
    final c = context.dev;
    final color = context.handleColor(user.id);
    return _NewLine(
      key: const ValueKey('typing'),
      color: color,
      child: _Line(
        color: color,
        header: _Header(handle: handleOf(user.name), color: color),
        child: Row(
          children: [
            Text(
              'is typing ',
              style: TextStyle(fontSize: TypeScale.body, color: c.muted),
            ),
            BrailleSpinner(color: color),
          ],
        ),
      ),
    );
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
