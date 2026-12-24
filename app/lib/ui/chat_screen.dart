import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../state/chat_store.dart';
import '../theme/app_theme.dart';
import 'format.dart';
import 'widgets.dart';

const _groupGap = Duration(minutes: 5);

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

  String get _cid => widget.conversationId;

  @override
  void initState() {
    super.initState();
    _store = context.read<ChatStore>();
    _store.activeConversationId = _cid;
    final cached = _store.messages(_cid);
    if (cached != null) _initialIds = cached.map((m) => m.id).toSet();
    _store.loadMessages(_cid).then((_) {
      _initialIds ??= _store.messages(_cid)?.map((m) => m.id).toSet();
      _store.markRead(_cid);
    });
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _store.loadOlder(_cid);
    });
  }

  @override
  void dispose() {
    if (_store.activeConversationId == _cid) _store.activeConversationId = null;
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send([String? quick]) {
    final text = quick ?? _text.text;
    if (text.trim().isEmpty) return;
    _store.send(_cid, text);
    if (quick == null) _text.clear();
    if (_scroll.hasClients) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ChatStore>();
    final conv = store.conversation(_cid);
    final peer = conv == null ? null : store.user(conv.peerId);
    if (conv == null || peer == null) {
      return const Scaffold(
        body: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator())),
      );
    }
    final msgs = store.messages(_cid);
    final typing = store.isTyping(_cid);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _ChatHeader(peer: peer, typing: typing),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: msgs == null
                      ? const Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator()))
                      : msgs.isEmpty && !typing
                      ? _EmptyChat(peer: peer, onQuick: _send)
                      : _MessageList(
                          controller: _scroll,
                          messages: msgs,
                          me: store.me,
                          peer: peer,
                          peerLastRead: conv.peerLastRead,
                          typing: typing,
                          animateExcept: _initialIds ?? const {},
                          loadingOlder: store.hasMore(_cid) && msgs.length >= 50,
                          onRetry: store.retry,
                        ),
                ),
              ),
            ),
            _Composer(controller: _text, focus: _focus, onSend: _send, onTyping: () => store.typing(_cid)),
          ],
        ),
      ),
    );
  }
}

class _ChatHeader extends StatelessWidget {
  const _ChatHeader({required this.peer, required this.typing});
  final User peer;
  final bool typing;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final status = typing ? 'กำลังพิมพ์…' : (peer.online ? 'ออนไลน์' : lastSeen(peer.lastSeen));

    return Container(
      height: 60,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.maybePop(context),
            icon: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: c.text),
          ),
          Avatar(user: peer, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  peer.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, height: 1.25),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                  child: Text(
                    status,
                    key: ValueKey(status),
                    style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.3),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}

/// One row in the reversed list: a message, a day separator or the typing bubble.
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

class _TypingItem extends _Item {}

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.controller,
    required this.messages,
    required this.me,
    required this.peer,
    required this.peerLastRead,
    required this.typing,
    required this.animateExcept,
    required this.loadingOlder,
    required this.onRetry,
  });

  final ScrollController controller;
  final List<Message> messages;
  final User me;
  final User peer;
  final DateTime? peerLastRead;
  final bool typing;
  final Set<String> animateExcept;
  final bool loadingOlder;
  final ValueChanged<Message> onRetry;

  List<_Item> _buildItems() {
    bool joined(Message a, Message b) =>
        a.senderId == b.senderId &&
        b.createdAt.difference(a.createdAt).abs() < _groupGap &&
        sameDay(a.createdAt, b.createdAt);

    // The newest message of mine the peer has read gets a "seen" label.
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
      items.add(
        _MsgItem(
          m,
          startsGroup: prev == null || !joined(prev, m),
          endsGroup: next == null || !joined(m, next),
          showSeen: m.id == seenId,
        ),
      );
    }
    if (typing) items.add(_TypingItem());
    return items.reversed.toList();
  }

  @override
  Widget build(BuildContext context) {
    final items = _buildItems();
    final maxBubble = (MediaQuery.sizeOf(context).width * 0.72).clamp(0.0, 520.0);

    return ListView.builder(
      controller: controller,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      itemCount: items.length + (loadingOlder ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == items.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: SizedBox.square(dimension: 16, child: CircularProgressIndicator())),
          );
        }
        return switch (items[i]) {
          _DayItem(:final day) => _DayLabel(day: day),
          _TypingItem() => const _Appear(
            key: ValueKey('typing'),
            child: Padding(
              padding: EdgeInsets.only(top: 10),
              child: Align(alignment: Alignment.centerLeft, child: _TypingBubble()),
            ),
          ),
          final _MsgItem it => _buildMessage(it, maxBubble),
        };
      },
    );
  }

  Widget _buildMessage(_MsgItem it, double maxBubble) {
    final m = it.m;
    final mine = m.senderId == me.id;
    final row = Padding(
      padding: EdgeInsets.only(top: it.startsGroup ? 12 : 2),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: _Bubble(
          message: m,
          mine: mine,
          startsGroup: it.startsGroup,
          endsGroup: it.endsGroup,
          showSeen: it.showSeen,
          maxWidth: maxBubble,
          onRetry: () => onRetry(m),
        ),
      ),
    );
    final key = ValueKey(m.clientId ?? m.id);
    if (animateExcept.contains(m.id)) return KeyedSubtree(key: key, child: row);
    return _Appear(key: key, child: row);
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.startsGroup,
    required this.endsGroup,
    required this.showSeen,
    required this.maxWidth,
    required this.onRetry,
  });

  final Message message;
  final bool mine, startsGroup, endsGroup, showSeen;
  final double maxWidth;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    const big = Radius.circular(18), small = Radius.circular(5);
    // Corners facing the neighbouring bubble of the same group are tightened.
    final radius = mine
        ? BorderRadius.only(
            topLeft: big,
            bottomLeft: big,
            topRight: startsGroup ? big : small,
            bottomRight: endsGroup ? big : small,
          )
        : BorderRadius.only(
            topRight: big,
            bottomRight: big,
            topLeft: startsGroup ? big : small,
            bottomLeft: endsGroup ? big : small,
          );
    final failed = message.status == MessageStatus.failed;
    final sending = message.status == MessageStatus.sending;

    String? meta;
    if (failed) {
      meta = 'ส่งไม่สำเร็จ · แตะเพื่อลองใหม่';
    } else if (showSeen) {
      meta = 'อ่านแล้ว · ${clock(message.createdAt)}';
    } else if (endsGroup) {
      meta = sending ? 'กำลังส่ง…' : clock(message.createdAt);
    }

    return Column(
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: failed ? onRetry : null,
          onLongPress: () {
            Clipboard.setData(ClipboardData(text: message.text));
            HapticFeedback.selectionClick();
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(content: Text('คัดลอกแล้ว'), duration: Duration(seconds: 1)));
          },
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: sending ? 0.6 : 1,
            child: Container(
              constraints: BoxConstraints(maxWidth: maxWidth),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: mine ? c.ink : c.surface,
                border: failed ? Border.all(color: c.danger) : null,
              ),
              child: Text(message.text, style: TextStyle(fontSize: 15, height: 1.4, color: mine ? c.onInk : c.text)),
            ),
          ),
        ),
        if (meta != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Text(meta, style: TextStyle(fontSize: 11.5, color: failed ? c.danger : c.faint)),
          ),
      ],
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    decoration: BoxDecoration(color: context.c.surface, borderRadius: BorderRadius.circular(18)),
    child: const TypingDots(size: 5.5),
  );
}

class _DayLabel extends StatelessWidget {
  const _DayLabel({required this.day});
  final DateTime day;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 6),
    child: Center(
      child: Text(
        dayLabel(day),
        style: TextStyle(fontSize: 12, color: context.c.faint, fontWeight: FontWeight.w500),
      ),
    ),
  );
}

/// New messages fade and rise in. Short and quiet.
class _Appear extends StatelessWidget {
  const _Appear({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, (1 - t) * 8), child: child),
    ),
  );
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.peer, required this.onQuick});
  final User peer;
  final ValueChanged<String> onQuick;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    const quick = ['สวัสดี', 'ว่างคุยไหม?', 'ยินดีที่ได้รู้จัก'];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(user: peer, size: 64, showOnline: false),
            const SizedBox(height: 14),
            Text(
              peer.name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              'ยังไม่มีข้อความในแชทนี้',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted, fontSize: 14),
            ),
            const SizedBox(height: 20),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in quick)
                  Pressable(
                    onTap: () => onQuick(q),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: c.border),
                      ),
                      child: Text(q, style: const TextStyle(fontSize: 14)),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.focus, required this.onSend, required this.onTyping});
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onSend;
  final VoidCallback onTyping;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      decoration: BoxDecoration(
        color: c.bg,
        border: Border(top: BorderSide(color: c.border)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Container(
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(22)),
            padding: const EdgeInsets.only(right: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Focus(
                    // Desktop/web: Enter sends, Shift+Enter adds a new line.
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent &&
                          (event.logicalKey == LogicalKeyboardKey.enter ||
                              event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
                          !HardwareKeyboard.instance.isShiftPressed) {
                        onSend();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      keyboardType: TextInputType.multiline,
                      onChanged: (_) => onTyping(),
                      style: TextStyle(fontSize: 15, color: c.text),
                      decoration: InputDecoration(
                        hintText: 'ข้อความ',
                        hintStyle: TextStyle(color: c.faint),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.fromLTRB(18, 12, 8, 12),
                      ),
                    ),
                  ),
                ),
                // Only the send button listens to keystrokes; the message list never rebuilds while typing.
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: controller,
                    builder: (context, value, _) => _SendButton(hasText: value.text.trim().isNotEmpty, onSend: onSend),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.hasText, required this.onSend});
  final bool hasText;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Pressable(
      onTap: hasText ? onSend : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 34,
        height: 34,
        decoration: BoxDecoration(shape: BoxShape.circle, color: hasText ? c.ink : c.surfaceAlt),
        child: Icon(Icons.arrow_upward_rounded, size: 19, color: hasText ? c.onInk : c.faint),
      ),
    );
  }
}
