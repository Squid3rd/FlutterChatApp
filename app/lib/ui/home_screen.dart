import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../chat/markup.dart';
import '../design/design.dart';
import '../models.dart';
import '../services/api_client.dart';
import '../state/chat_store.dart';
import '../state/user_search.dart';
import 'chat/composer.dart' show hasHardwareKeyboard;
import 'chat/connection_notice.dart';
import 'chat_screen.dart';
import 'format.dart';
import 'group_screens.dart';
import 'help_screen.dart';
import 'people_search_note.dart';
import 'profile_screen.dart';

const _loadFailed = 'โหลดรายการแชทไม่สำเร็จ ข้อมูลของคุณยังอยู่ ตรวจอินเทอร์เน็ตแล้วลองใหม่';

/// `Mild Chanya` → `mild_chanya`, for prompt-style handles.
String handleOf(String name) => name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    final invite = takeLaunchInvite();
    if (invite != null) WidgetsBinding.instance.addPostFrameCallback((_) => _join(invite));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openChat(String conversationId) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conversationId)));
  }

  Future<void> _chatWith(User user) async {
    final store = context.read<ChatStore>();
    try {
      final c = await store.openWith(user.id);
      if (mounted) _openChat(c.id);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('error: ${e.message}')));
    }
  }

  Future<void> _newChat([String query = '']) async {
    final pick = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CommandPalette(initialQuery: query),
    );
    if (!mounted) return;
    switch (pick) {
      case final User user:
        await _chatWith(user);
      case _PaletteAction.createGroup:
        await _createGroup();
      case _PaletteAction.join:
        await _join();
    }
  }

  Future<void> _createGroup() async {
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const CreateGroupScreen()));
    if (id != null && mounted) _openChat(id);
  }

  Future<void> _join([String? invite]) async {
    if (!mounted) return;
    final id = await showJoinDialog(context, invite: invite);
    if (id != null && mounted) _openChat(id);
  }

  void _help() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HelpScreen()));

  void _profile() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileScreen()));

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final store = context.watch<ChatStore>();
    final noChats = store.conversations.isEmpty;
    // An empty list only means "0 chats" once a load succeeded.
    final countKnown = !noChats || !(store.conversationsFailed || store.loadingConversations);
    final q = _query.toLowerCase();
    final convs = store.conversations.where((conv) {
      if (q.isEmpty) return true;
      return store.titleOf(conv).toLowerCase().contains(q) ||
          (conv.lastMessage?.text.toLowerCase().contains(q) ?? false);
    }).toList();
    final online = store.onlineUsers;
    final host = apiBaseUrl.replaceFirst(RegExp('^https?://'), '');

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _newChat,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _newChat,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          bottomNavigationBar: DevStatusBar(
            items: [
              store.connected
                  ? StatusItem(
                      'connected',
                      color: c.accent,
                      leading: _Dot(color: c.accent),
                    )
                  : StatusItem(
                      'reconnecting…',
                      color: c.string,
                      leading: BrailleSpinner(color: c.string, size: 11),
                    ),
              StatusItem('ws://$host'),
              if (countKnown) StatusItem('${store.conversations.length} chats'),
              StatusItem('${online.length} online'),
              const StatusItem('Ctrl+K new chat'),
            ],
          ),
          body: SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: RefreshIndicator(
                  color: c.accent,
                  backgroundColor: c.panel,
                  onRefresh: () => Future.wait([store.refreshConversations(), store.refreshUsers()]),
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    slivers: [
                      SliverToBoxAdapter(
                        child: _Header(me: store.me, onNewChat: _newChat, onHelp: _help, onProfile: _profile),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.sm),
                          child: DevField(
                            controller: _search,
                            prompt: 'grep',
                            hint: 'ค้นหาแชท',
                            onChanged: (v) => setState(() => _query = v),
                          ),
                        ),
                      ),
                      if (online.isNotEmpty && q.isEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.sm),
                            child: CommentLabel('online', trailing: '(${online.length})'),
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: _OnlineStrip(users: online, onTap: _chatWith),
                        ),
                      ],
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.lg, Space.xs),
                          child: CommentLabel('conversations', trailing: countKnown ? '(${convs.length})' : null),
                        ),
                      ),
                      const SliverToBoxAdapter(child: SocketRefusalNotice()),
                      if (store.conversationsFailed && !noChats)
                        SliverToBoxAdapter(
                          child: LoadErrorBar(message: _loadFailed, onRetry: store.refreshConversations),
                        ),
                      if (noChats && store.conversationsFailed)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: const EdgeInsets.all(Space.xl),
                            child: Align(
                              alignment: const Alignment(-1, -0.4),
                              child: TerminalNote(
                                command: 'ls ~/chats',
                                error: _loadFailed,
                                action: RetryButton(
                                  kind: DevButtonKind.primary,
                                  onRetry: () => Future.wait([store.refreshConversations(), store.refreshUsers()]),
                                ),
                              ),
                            ),
                          ),
                        )
                      else if (noChats && store.loadingConversations)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: BrailleSpinner(color: c.accent, size: TypeScale.title),
                          ),
                        )
                      else if (convs.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: const EdgeInsets.all(Space.xl),
                            child: Align(
                              alignment: const Alignment(-1, -0.4),
                              child: q.isNotEmpty
                                  ? TerminalNote(
                                      command: 'grep "$_query" ~/chats',
                                      lines: const ['ไม่พบแชท'],
                                      action: DevButton(
                                        kind: DevButtonKind.ghost,
                                        label: 'search people',
                                        onPressed: () => _newChat(_query.trim()),
                                      ),
                                    )
                                  : TerminalNote(
                                      command: 'ls ~/chats',
                                      lines: const ['total 0', 'ยังไม่มีแชท เริ่มได้ 3 ทาง'],
                                      action: _FirstChatActions(
                                        onNewChat: _newChat,
                                        onJoin: _join,
                                        onNewGroup: _createGroup,
                                      ),
                                    ),
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.xxl),
                          sliver: SliverList.builder(
                            itemCount: convs.length,
                            itemBuilder: (context, i) => _ConversationRow(
                              key: ValueKey(convs[i].id),
                              store: store,
                              conversation: convs[i],
                              onTap: () => _openChat(convs[i].id),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// The three ways into a first conversation. The main one spans the screen on phones.
class _FirstChatActions extends StatelessWidget {
  const _FirstChatActions({required this.onNewChat, required this.onJoin, required this.onNewGroup});
  final VoidCallback onNewChat;
  final VoidCallback onJoin;
  final VoidCallback onNewGroup;

  @override
  Widget build(BuildContext context) {
    // Not a LayoutBuilder: SliverFillRemaining measures intrinsic sizes, which LayoutBuilder can't give.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DevButton(
              label: 'new chat',
              trailing: hasHardwareKeyboard ? 'Ctrl+K' : null,
              expand: narrow,
              onPressed: onNewChat,
            ),
            DevButton(kind: DevButtonKind.ghost, label: 'join with invite', onPressed: onJoin),
            DevButton(kind: DevButtonKind.ghost, label: 'new group', onPressed: onNewGroup),
          ],
        ),
        const SizedBox(height: Space.md),
        Text(
          'ค้นหาเพื่อนด้วยชื่อหรืออีเมล หรือวางลิงก์เชิญที่ได้รับ',
          style: TextStyle(fontSize: TypeScale.small, color: context.dev.muted, height: 1.5),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.me, required this.onNewChat, required this.onHelp, required this.onProfile});
  final User me;
  final VoidCallback onNewChat;
  final VoidCallback onHelp;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.md, Space.lg),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          style: const TextStyle(fontSize: TypeScale.small),
                          children: [
                            TextSpan(
                              text: '${handleOf(me.name)}@aurora',
                              style: TextStyle(color: c.accent),
                            ),
                            TextSpan(
                              text: ':',
                              style: TextStyle(color: c.comment),
                            ),
                            TextSpan(
                              text: '~/chats',
                              style: TextStyle(color: c.keyword),
                            ),
                            TextSpan(
                              text: ' \$ ',
                              style: TextStyle(color: c.comment),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const BlinkCursor(width: 7, height: 14),
                  ],
                ),
                const SizedBox(height: Space.xs),
                const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'chats',
                    style: TextStyle(fontSize: TypeScale.display, fontWeight: FontWeight.w800, letterSpacing: -0.5),
                  ),
                ),
              ],
            ),
          ),
          Tooltip(
            message: 'แชทใหม่ (Ctrl+K)',
            child: DevButton(kind: DevButtonKind.ghost, label: '+ new', onPressed: onNewChat),
          ),
          Tooltip(
            message: 'วิธีใช้',
            excludeFromSemantics: true,
            child: DevButton(kind: DevButtonKind.ghost, label: '?', semanticLabel: 'วิธีใช้', onPressed: onHelp),
          ),
          const SizedBox(width: Space.sm),
          Tooltip(
            message: 'โปรไฟล์',
            child: DevPressable(
              onTap: onProfile,
              semanticLabel: 'โปรไฟล์',
              builder: (context, s) => AnimatedScale(
                scale: s.pressed ? 0.92 : (s.active ? 1.06 : 1),
                duration: Motion.of(context, Motion.fast),
                child: Hero(
                  tag: 'me-avatar',
                  child: Identicon(user: me, size: 40, showOnline: false),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OnlineStrip extends StatelessWidget {
  const _OnlineStrip({required this.users, required this.onTap});
  final List<User> users;
  final ValueChanged<User> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Space.lg),
        itemCount: users.length,
        separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
        itemBuilder: (context, i) {
          final u = users[i];
          return DevPressable(
            onTap: () => onTap(u),
            semanticLabel: 'แชทกับ ${u.name}',
            builder: (context, s) => AnimatedContainer(
              duration: Motion.of(context, Motion.fast),
              padding: const EdgeInsets.fromLTRB(6, 6, Space.md, 6),
              decoration: BoxDecoration(
                color: s.active ? c.panelHi : c.panel,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: s.active ? context.handleColor(u.id) : c.line),
              ),
              child: Row(
                children: [
                  Identicon(user: u, size: 26),
                  const SizedBox(width: Space.sm),
                  Text(
                    '@${handleOf(u.name)}',
                    style: TextStyle(fontSize: TypeScale.small, color: context.handleColor(u.id)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ConversationRow extends StatelessWidget {
  const _ConversationRow({super.key, required this.store, required this.conversation, required this.onTap});
  final ChatStore store;
  final Conversation conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final conv = conversation;
    final peer = conv.isGroup ? null : store.user(conv.peerId);
    if (!conv.isGroup && peer == null) return const SizedBox.shrink();
    final title = store.titleOf(conv);
    final last = conv.lastMessage; // null for a group nobody has written in yet
    final mine = last?.senderId == store.me.id;
    final typing = store.typingUser(conv.id);
    final unread = conv.unread > 0;
    final seen = mine && conv.peerLastRead != null && !conv.peerLastRead!.isBefore(last!.createdAt);

    return DevRow(
      onTap: onTap,
      semanticLabel: conv.isGroup ? 'กลุ่ม $title' : 'แชทกับ $title',
      child: Row(
        children: [
          Hero(
            tag: 'avatar-${peer?.id ?? conv.id}',
            child: peer == null ? GroupIcon(id: conv.id, name: title, size: 42) : Identicon(user: peer, size: 42),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: TypeScale.bodyLg,
                          fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                          color: context.handleColor(peer?.id ?? conv.id),
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.sm),
                    Text(
                      listTime(last?.createdAt ?? conv.updatedAt),
                      style: TextStyle(fontSize: TypeScale.caption, color: unread ? c.text : c.comment),
                    ),
                  ],
                ),
                const SizedBox(height: Space.xs),
                Row(
                  children: [
                    Expanded(
                      child: typing != null
                          ? Row(
                              children: [
                                BrailleSpinner(color: c.accent, size: TypeScale.small),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    conv.isGroup ? '${handleOf(typing.name)} typing…' : 'typing…',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                                  ),
                                ),
                              ],
                            )
                          : last == null
                          ? Text(
                              '// new group',
                              style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                            )
                          : Text.rich(
                              TextSpan(
                                style: TextStyle(fontSize: TypeScale.small, color: unread ? c.text : c.muted),
                                children: [
                                  TextSpan(
                                    text: mine
                                        ? 'you› '
                                        : conv.isGroup
                                        ? '${handleOf(store.senderOf(last))}${last.botName == null ? '' : ' [bot]'}› '
                                        : '› ',
                                    style: TextStyle(color: mine ? c.accent : c.comment),
                                  ),
                                  TextSpan(
                                    text: last.deleted ? '// message deleted' : previewText(last.text),
                                    style: last.deleted
                                        ? TextStyle(color: c.comment, fontStyle: FontStyle.italic)
                                        : null,
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
                    const SizedBox(width: Space.sm),
                    if (unread)
                      DevTag(conv.unread > 99 ? '99+' : '${conv.unread}')
                    else if (mine && !conv.isGroup)
                      Text(
                        seen ? '✓✓' : '✓',
                        style: TextStyle(fontSize: TypeScale.small, color: seen ? c.accent : c.comment),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NextIntent extends Intent {
  const _NextIntent(this.delta);
  final int delta;
}

enum _PaletteAction { createGroup, join }

/// Ctrl+K command palette for starting a chat. Arrow keys move, Enter opens.
/// Pops a [User] to chat with, or a [_PaletteAction].
class _CommandPalette extends StatefulWidget {
  const _CommandPalette({this.initialQuery = ''});
  final String initialQuery;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  late final _search = UserSearch(context.read<ChatStore>(), initial: widget.initialQuery);
  int _sel = 0;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() => _sel = 0));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Does nothing until the results match what's typed, so a fast Enter can't open the wrong chat.
  void _pick() {
    final r = _search.results;
    if (r != null && r.isNotEmpty) Navigator.pop(context, r[_sel.clamp(0, r.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final results = _search.results;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.md),
              child: Row(
                children: [
                  Expanded(
                    child: CommentLabel(
                      'new chat',
                      trailing: hasHardwareKeyboard ? '↑↓ เลือก · ⏎ เปิด · esc ปิด' : null,
                    ),
                  ),
                  IconButton(
                    tooltip: 'ปิด',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, size: 18, color: c.comment),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.lg),
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.arrowDown): _NextIntent(1),
                  SingleActivator(LogicalKeyboardKey.arrowUp): _NextIntent(-1),
                },
                child: Actions(
                  actions: {
                    _NextIntent: CallbackAction<_NextIntent>(
                      onInvoke: (i) {
                        final n = _search.results?.length ?? 0;
                        if (n > 0) setState(() => _sel = (_sel + i.delta) % n);
                        return null;
                      },
                    ),
                  },
                  child: DevField(
                    controller: _search.input,
                    prompt: '>',
                    hint: 'ชื่อ (2 ตัวขึ้นไป) หรืออีเมลเต็ม',
                    autofocus: true,
                    textInputAction: TextInputAction.go,
                    keepFocusOnSubmit: true,
                    onSubmitted: (_) => _pick(),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, 0),
              child: Wrap(
                children: [
                  DevButton(
                    kind: DevButtonKind.ghost,
                    label: 'new group',
                    onPressed: () => Navigator.pop(context, _PaletteAction.createGroup),
                  ),
                  DevButton(
                    kind: DevButtonKind.ghost,
                    label: 'join with invite',
                    onPressed: () => Navigator.pop(context, _PaletteAction.join),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.sm),
            Expanded(
              child: results == null || results.isEmpty
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(Space.lg),
                      child: PeopleSearchNote(search: _search),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.xl),
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final u = results[i];
                        final selected = i == _sel;
                        return AnimatedContainer(
                          duration: Motion.of(context, Motion.fast),
                          decoration: BoxDecoration(
                            color: selected ? c.panelHi : Colors.transparent,
                            borderRadius: BorderRadius.circular(Radii.md),
                          ),
                          child: DevRow(
                            onTap: () => Navigator.pop(context, u),
                            semanticLabel: 'แชทกับ ${u.name}',
                            child: Row(
                              children: [
                                Identicon(user: u, size: 34),
                                const SizedBox(width: Space.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        u.name,
                                        style: TextStyle(
                                          fontSize: TypeScale.body,
                                          fontWeight: FontWeight.w700,
                                          color: context.handleColor(u.id),
                                        ),
                                      ),
                                      Text(
                                        u.bio.isNotEmpty ? '// ${u.bio}' : '@${handleOf(u.name)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                                      ),
                                    ],
                                  ),
                                ),
                                if (u.online)
                                  Text(
                                    'online',
                                    style: TextStyle(fontSize: TypeScale.caption, color: c.accent),
                                  ),
                                if (selected) ...[const SizedBox(width: Space.sm), const Kbd('⏎')],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
