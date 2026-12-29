import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../chat/invites.dart';
import '../design/design.dart';
import '../models.dart';
import '../services/api_client.dart';
import '../state/chat_store.dart';
import 'webhooks_section.dart';

const _maxMembers = 50; // store.MaxGroupMembers in the backend

bool _launchInviteTaken = false;

/// The invite code in the address the web app was opened with. Returned once per launch.
String? takeLaunchInvite() {
  if (!kIsWeb || _launchInviteTaken) return null;
  _launchInviteTaken = true;
  return parseInvite(Uri.base.toString());
}

/// Shared frame: header with a back button and a centred, scrollable column.
class _GroupPage extends StatelessWidget {
  const _GroupPage({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Container(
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
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: TypeScale.bodyLg, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: ListView(padding: const EdgeInsets.all(Space.lg), children: children),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UserLine extends StatelessWidget {
  const _UserLine({required this.user, this.trailing});
  final User user;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Identicon(user: user, size: 34),
      const SizedBox(width: Space.md),
      Expanded(
        child: Text(
          user.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: TypeScale.body, fontWeight: FontWeight.w700, color: context.handleColor(user.id)),
        ),
      ),
      ?trailing,
    ],
  );
}

/// Names a group and picks its first members. Pops the new conversation's id.
class CreateGroupScreen extends StatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  late final ChatStore _store = context.read<ChatStore>();
  final _name = TextEditingController();
  final _q = TextEditingController();
  final _picked = <String, User>{};
  Timer? _debounce;
  List<User>? _results;
  String? _searchError, _nameError, _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    try {
      final r = await _store.searchUsers(q);
      if (mounted && q == _q.text.trim()) {
        setState(() {
          _results = r;
          _searchError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _searchError = e.message);
    }
  }

  void _toggle(User u) => setState(() {
    if (_picked.remove(u.id) == null && _picked.length < _maxMembers - 1) _picked[u.id] = u;
  });

  Future<void> _create() async {
    if (_saving) return;
    final name = _name.text.trim();
    setState(() {
      _nameError = name.isEmpty ? 'ตั้งชื่อกลุ่มก่อน' : null;
      _error = null;
    });
    if (name.isEmpty) return;
    setState(() => _saving = true);
    try {
      final c = await _store.createGroup(name, _picked.keys.toList());
      if (mounted) Navigator.pop(context, c.id);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final results = _results;
    // Picked people stay listed even when the current search doesn't match them.
    final rows = [..._picked.values, ...?results?.where((u) => !_picked.containsKey(u.id))];
    return _GroupPage(
      title: 'mkdir ~/groups/new',
      children: [
        DevField(
          controller: _name,
          label: '--name',
          prompt: '#',
          hint: 'ชื่อกลุ่ม เช่น backend-team',
          autofocus: true,
          maxLength: 40,
          error: _nameError,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: Space.lg),
        DevField(
          controller: _q,
          label: '--members',
          prompt: 'grep',
          hint: 'ชื่อ (2 ตัวขึ้นไป) หรืออีเมลเต็ม',
          onChanged: (v) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 250), () => _search(v.trim()));
          },
        ),
        const SizedBox(height: Space.sm),
        Text(
          'ข้ามได้ แล้วค่อยส่งลิงก์เชิญทีหลัง',
          style: TextStyle(fontSize: TypeScale.small, color: c.muted),
        ),
        const SizedBox(height: Space.lg),
        CommentLabel('members', trailing: '(${_picked.length + 1}/$_maxMembers)'),
        if (_searchError != null)
          Padding(
            padding: const EdgeInsets.all(Space.md),
            child: Text('error: $_searchError', style: TextStyle(color: c.danger)),
          )
        else if (results == null)
          Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Center(child: BrailleSpinner(color: c.accent)),
          ),
        for (final u in rows)
          DevRow(
            key: ValueKey(u.id),
            onTap: () => _toggle(u),
            semanticLabel: _picked.containsKey(u.id) ? 'เอา ${u.name} ออก' : 'เพิ่ม ${u.name}',
            child: _UserLine(
              user: u,
              trailing: Text(
                _picked.containsKey(u.id) ? '[x]' : '[ ]',
                style: TextStyle(color: _picked.containsKey(u.id) ? c.accent : c.comment),
              ),
            ),
          ),
        const SizedBox(height: Space.xl),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.md),
            child: Text('error: $_error', style: TextStyle(color: c.danger)),
          ),
        DevButton(label: 'create group', expand: true, loading: _saving, onPressed: _create),
      ],
    );
  }
}

/// Members, invite link and leaving. Closes nothing by itself: the chat below reacts to removal.
class GroupInfoScreen extends StatefulWidget {
  const GroupInfoScreen({super.key, required this.conversationId});
  final String conversationId;

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  late final ChatStore _store = context.read<ChatStore>();
  bool _busy = false;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));

  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      await action();
      return true;
    } on ApiException catch (e) {
      if (mounted) _toast('error: ${e.message}');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _copy(String code) {
    Clipboard.setData(ClipboardData(text: inviteText(code, appUrl: kIsWeb ? Uri.base : null)));
    _toast('copied to clipboard');
  }

  Future<void> _reset() async {
    final ok = await showDevConfirm(
      context,
      title: 'reset invite',
      message: 'ลิงก์เชิญเดิมจะใช้ไม่ได้ทันที คนที่อยู่ในกลุ่มแล้วไม่ได้รับผลกระทบ',
      confirm: 'reset',
    );
    if (ok && await _run(() => _store.resetInvite(widget.conversationId)) && mounted) _toast('new invite ready');
  }

  Future<void> _kick(User u) async {
    final ok = await showDevConfirm(
      context,
      title: 'remove member',
      message: 'เอา ${u.name} ออกจากกลุ่ม? เขาจะอ่านแชทนี้ไม่ได้อีก และลิงก์เชิญเดิมจะใช้ไม่ได้',
      confirm: 'remove',
    );
    if (ok) await _run(() => _store.removeMember(widget.conversationId, u.id));
  }

  Future<void> _leave(Conversation conv) async {
    final last = conv.memberIds.length == 1;
    final ok = await showDevConfirm(
      context,
      title: 'leave group',
      message: last
          ? 'คุณเป็นสมาชิกคนสุดท้าย ถ้าออกแล้วจะไม่มีใครเปิดกลุ่มนี้ได้อีก'
          : 'ออกจากกลุ่ม ${conv.name}? จะกลับเข้ามาได้ต้องมีลิงก์เชิญ',
      confirm: 'leave',
    );
    if (!ok || !mounted) return;
    final nav = Navigator.of(context);
    if (await _run(() => _store.removeMember(widget.conversationId, _store.me.id))) {
      nav.popUntil((r) => r.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final store = context.watch<ChatStore>();
    final conv = store.conversation(widget.conversationId);
    if (conv == null) {
      return const _GroupPage(
        title: 'group',
        children: [
          TerminalNote(command: 'stat group', lines: ['คุณไม่ได้อยู่ในกลุ่มนี้แล้ว']),
        ],
      );
    }
    final owner = conv.ownerId == store.me.id;
    final code = conv.inviteCode;
    return _GroupPage(
      title: conv.name,
      children: [
        const CommentLabel('invite'),
        const SizedBox(height: Space.sm),
        Text(
          'ใครมีลิงก์นี้ก็เข้ากลุ่มและอ่านข้อความเก่าได้ทั้งหมด',
          style: TextStyle(fontSize: TypeScale.small, color: c.muted, height: 1.5),
        ),
        const SizedBox(height: Space.sm),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DevButton(
              label: kIsWeb ? 'copy invite link' : 'copy invite code',
              onPressed: code == null ? null : () => _copy(code),
            ),
            if (owner) DevButton(kind: DevButtonKind.ghost, label: 'reset invite', onPressed: _busy ? null : _reset),
          ],
        ),
        const SizedBox(height: Space.xl),
        CommentLabel('members', trailing: '(${conv.memberIds.length}/$_maxMembers)'),
        const SizedBox(height: Space.sm),
        for (final u in conv.memberIds.map(store.user).nonNulls)
          Padding(
            key: ValueKey(u.id),
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            child: _UserLine(
              user: u,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (u.id == conv.ownerId) const DevTag('owner'),
                  if (u.id == store.me.id)
                    Padding(
                      padding: const EdgeInsets.only(left: Space.sm),
                      child: Text(
                        'you',
                        style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                      ),
                    )
                  else if (owner)
                    DevButton(kind: DevButtonKind.danger, label: 'remove', onPressed: _busy ? null : () => _kick(u)),
                ],
              ),
            ),
          ),
        if (owner) ...[
          const SizedBox(height: Space.xl),
          WebhooksSection(key: const ValueKey('webhooks'), conversationId: conv.id),
        ],
        const SizedBox(height: Space.xl),
        Align(
          alignment: Alignment.centerLeft,
          child: DevButton(
            kind: DevButtonKind.danger,
            label: 'leave group',
            onPressed: _busy ? null : () => _leave(conv),
          ),
        ),
      ],
    );
  }
}

/// Asks for an invite (unless [invite] is given), shows which group it opens, and joins on confirmation.
/// Resolves to the conversation id, or null when cancelled.
Future<String?> showJoinDialog(BuildContext context, {String? invite}) => showDialog<String>(
  context: context,
  builder: (_) => _JoinDialog(invite: invite),
);

class _JoinDialog extends StatefulWidget {
  const _JoinDialog({this.invite});
  final String? invite;

  @override
  State<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends State<_JoinDialog> {
  late final ChatStore _store = context.read<ChatStore>();
  late final _input = TextEditingController(text: widget.invite);
  InvitePreview? _preview;
  String? _code, _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.invite != null) _next();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  /// First press looks the invite up, second press joins.
  Future<void> _next() async {
    if (_busy) return;
    final code = _code ?? parseInvite(_input.text);
    if (code == null) {
      setState(() => _error = 'ลิงก์หรือรหัสเชิญไม่ถูกต้อง');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = _preview ?? await _store.previewInvite(code);
      if (_preview != null || preview.joined) {
        final c = await _store.joinInvite(code);
        if (mounted) Navigator.pop(context, c.id);
        return;
      }
      if (mounted) {
        setState(() {
          _preview = preview;
          _code = code;
          _busy = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _preview = _code = null;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final preview = _preview;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(Space.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DevWindow(
          title: 'join group',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (preview == null)
                DevField(
                  controller: _input,
                  label: '--invite',
                  hint: 'วางลิงก์หรือรหัสเชิญ',
                  autofocus: true,
                  error: _error,
                  onSubmitted: (_) => _next(),
                )
              else
                Text(
                  'เข้ากลุ่ม "${preview.name}" (${preview.members} members)?',
                  style: TextStyle(fontSize: TypeScale.body, color: c.text, height: 1.5),
                ),
              const SizedBox(height: Space.xl),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: Space.sm,
                children: [
                  DevButton(kind: DevButtonKind.ghost, label: 'cancel', onPressed: () => Navigator.pop(context)),
                  DevButton(label: preview == null ? 'next' : 'join', loading: _busy, onPressed: _next),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
