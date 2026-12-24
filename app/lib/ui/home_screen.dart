import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/api_client.dart';
import '../state/chat_store.dart';
import '../state/session.dart';
import '../theme/app_theme.dart';
import 'chat_screen.dart';
import 'format.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();
  String _query = '';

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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _newChat() async {
    final user = await showModalBottomSheet<User>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _NewChatSheet(),
    );
    if (user != null) await _chatWith(user);
  }

  void _profile() => showModalBottomSheet<void>(context: context, builder: (_) => const _ProfileSheet());

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.watch<ChatStore>();
    final q = _query.toLowerCase();
    final convs = store.conversations.where((conv) {
      if (q.isEmpty) return true;
      final peer = store.user(conv.peerId);
      return (peer?.name.toLowerCase().contains(q) ?? false) ||
          (conv.lastMessage?.text.toLowerCase().contains(q) ?? false);
    }).toList();
    final online = store.onlineUsers;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: RefreshIndicator(
              color: c.text,
              backgroundColor: c.bg,
              onRefresh: () => Future.wait([store.refreshConversations(), store.refreshUsers()]),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                slivers: [
                  SliverToBoxAdapter(
                    child: _Header(me: store.me, connected: store.connected, onNewChat: _newChat, onProfile: _profile),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                      child: InputField(
                        controller: _search,
                        hint: 'ค้นหา',
                        icon: Icons.search_rounded,
                        height: 44,
                        onChanged: (v) => setState(() => _query = v),
                        suffix: _query.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(Icons.close_rounded, color: c.faint, size: 18),
                                onPressed: () => setState(() {
                                  _search.clear();
                                  _query = '';
                                }),
                              ),
                      ),
                    ),
                  ),
                  if (online.isNotEmpty && q.isEmpty) ...[
                    const SliverToBoxAdapter(child: _Label('ออนไลน์')),
                    SliverToBoxAdapter(
                      child: _OnlineStrip(users: online, onTap: _chatWith),
                    ),
                  ],
                  const SliverToBoxAdapter(child: _Label('ข้อความ')),
                  if (store.loadingConversations)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator())),
                    )
                  else if (convs.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _EmptyState(searching: q.isNotEmpty, onNewChat: _newChat),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 40),
                      sliver: SliverList.builder(
                        itemCount: convs.length,
                        itemBuilder: (context, i) => _ConversationTile(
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
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.me, required this.connected, required this.onNewChat, required this.onProfile});
  final User me;
  final bool connected;
  final VoidCallback onNewChat;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'แชท',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -0.4, height: 1.2),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  alignment: Alignment.topLeft,
                  child: connected
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text('กำลังเชื่อมต่อ…', style: TextStyle(fontSize: 13, color: c.muted)),
                        ),
                ),
              ],
            ),
          ),
          IconCircle(icon: Icons.edit_outlined, onTap: onNewChat, tooltip: 'แชทใหม่'),
          const SizedBox(width: 10),
          Pressable(
            onTap: onProfile,
            child: Avatar(user: me, size: 38, showOnline: false),
          ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
    child: Text(
      text,
      style: TextStyle(color: context.c.muted, fontSize: 13, fontWeight: FontWeight.w500),
    ),
  );
}

class _OnlineStrip extends StatelessWidget {
  const _OnlineStrip({required this.users, required this.onTap});
  final List<User> users;
  final ValueChanged<User> onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 82,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        itemCount: users.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final u = users[i];
          return Pressable(
            onTap: () => onTap(u),
            child: SizedBox(
              width: 62,
              child: Column(
                children: [
                  Avatar(user: u, size: 50),
                  const SizedBox(height: 6),
                  Text(
                    u.name.split(' ').first,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: context.c.muted),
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

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({super.key, required this.store, required this.conversation, required this.onTap});
  final ChatStore store;
  final Conversation conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final conv = conversation;
    final peer = store.user(conv.peerId);
    if (peer == null) return const SizedBox.shrink();
    final last = conv.lastMessage!;
    final mine = last.senderId == store.me.id;
    final typing = store.isTyping(conv.id);
    final unread = conv.unread > 0;
    final seen = mine && conv.peerLastRead != null && !conv.peerLastRead!.isBefore(last.createdAt);

    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Avatar(user: peer, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          peer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 15.5, fontWeight: unread ? FontWeight.w700 : FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        listTime(last.createdAt),
                        style: TextStyle(fontSize: 12.5, color: unread ? c.text : c.faint),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (mine && !typing) ...[
                        Icon(seen ? Icons.done_all_rounded : Icons.done_rounded, size: 15, color: c.faint),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: typing
                            ? Text('กำลังพิมพ์…', style: TextStyle(color: c.muted, fontSize: 14))
                            : Text(
                                last.text,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: unread ? c.text : c.muted,
                                  fontWeight: unread ? FontWeight.w500 : FontWeight.w400,
                                ),
                              ),
                      ),
                      if (unread) ...[
                        const SizedBox(width: 8),
                        Container(
                          constraints: const BoxConstraints(minWidth: 20),
                          height: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(10)),
                          child: Text(
                            conv.unread > 99 ? '99+' : '${conv.unread}',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.onInk, height: 1),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.searching, required this.onNewChat});
  final bool searching;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 0, 40, 120),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            searching ? 'ไม่พบผลลัพธ์' : 'ยังไม่มีข้อความ',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            searching ? 'ลองค้นหาด้วยคำอื่น' : 'เริ่มบทสนทนาแรกกับเพื่อนของคุณ',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.muted, fontSize: 14),
          ),
          if (!searching) ...[
            const SizedBox(height: 20),
            SizedBox(
              width: 180,
              child: PrimaryButton(label: 'แชทใหม่', onPressed: onNewChat),
            ),
          ],
        ],
      ),
    );
  }
}

class _NewChatSheet extends StatefulWidget {
  const _NewChatSheet();

  @override
  State<_NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends State<_NewChatSheet> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<User>? _results;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _run(String q) async {
    try {
      final r = await context.read<ChatStore>().searchUsers(q);
      if (mounted && q == _q.text.trim()) {
        setState(() {
          _results = r;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final results = _results;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Text('แชทใหม่', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: InputField(
                controller: _q,
                hint: 'ค้นหาชื่อหรืออีเมล',
                icon: Icons.search_rounded,
                height: 44,
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 300), () => _run(v.trim()));
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _error != null
                  ? Center(
                      child: Text(_error!, style: TextStyle(color: c.danger)),
                    )
                  : results == null
                  ? const Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator()))
                  : results.isEmpty
                  ? Center(
                      child: Text('ยังไม่มีผู้ใช้อื่นในระบบ', style: TextStyle(color: c.muted)),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 20),
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final u = results[i];
                        return Pressable(
                          onTap: () => Navigator.pop(context, u),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            child: Row(
                              children: [
                                Avatar(user: u, size: 40),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(u.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                                      Text(
                                        u.online ? 'ออนไลน์' : u.email,
                                        style: TextStyle(fontSize: 13, color: c.muted),
                                      ),
                                    ],
                                  ),
                                ),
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

class _ProfileSheet extends StatelessWidget {
  const _ProfileSheet();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final me = context.read<ChatStore>().me;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Avatar(user: me, size: 52, showOnline: false),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(me.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      Text(me.email, style: TextStyle(color: c.muted, fontSize: 14)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Divider(height: 1, color: c.border),
            Pressable(
              onTap: () {
                final session = context.read<Session>();
                Navigator.of(context).popUntil((r) => r.isFirst);
                session.logout();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    Icon(Icons.logout_rounded, size: 20, color: c.danger),
                    const SizedBox(width: 12),
                    Text(
                      'ออกจากระบบ',
                      style: TextStyle(color: c.danger, fontSize: 15, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
