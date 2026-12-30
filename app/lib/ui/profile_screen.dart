import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/design.dart';
import '../design/gallery.dart';
import '../services/api_client.dart';
import '../state/chat_store.dart';
import '../state/session.dart';
import '../state/theme_controller.dart';
import 'help_screen.dart';
import 'theme_picker.dart';
import 'home_screen.dart' show handleOf;

/// Edit your profile as if it were a config file.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final ChatStore _store = context.read<ChatStore>();
  late final _name = TextEditingController(text: _store.me.name);
  late final _bio = TextEditingController(text: _store.me.bio);
  final _current = TextEditingController();
  final _next = TextEditingController();

  late (String, String) _typed;

  bool _saving = false;
  String? _saveError;
  bool _justSaved = false;

  bool _changingPw = false;
  String? _pwError;
  bool _pwDone = false;

  /// main.dart always provides it; a screen pumped on its own (tests) may not.
  late final bool _hasThemeController = Provider.of<ThemeController?>(context, listen: false) != null;

  bool get _dirty => _name.text.trim() != _store.me.name || _bio.text.trim() != _store.me.bio;

  @override
  void initState() {
    super.initState();
    _typed = (_name.text, _bio.text);
    _name.addListener(_onEdit);
    _bio.addListener(_onEdit);
  }

  void _onEdit() {
    final typed = (_name.text, _bio.text);
    if (typed == _typed) return; // only the cursor moved
    _typed = typed;
    setState(() {
      _justSaved = false;
      _saveError = null;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_dirty || _saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _saveError = 'name ห้ามว่าง');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _store.updateProfile(name: name, bio: _bio.text.trim());
      if (mounted) setState(() => _justSaved = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _saveError = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _discard() {
    _name.text = _store.me.name;
    _bio.text = _store.me.bio;
    setState(() => _saveError = null);
  }

  Future<void> _confirmLeave() async {
    final ok = await showDevConfirm(
      context,
      title: 'unsaved changes',
      message: 'ยังไม่ได้บันทึกการแก้ไข ออกจากหน้านี้แล้วข้อมูลที่แก้จะหายไป',
      confirm: 'discard',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _changePassword() async {
    final problem = passwordProblem(_next.text, label: 'รหัสใหม่');
    if (problem != null) {
      setState(() => _pwError = problem);
      return;
    }
    setState(() {
      _changingPw = true;
      _pwError = null;
      _pwDone = false;
    });
    try {
      await _store.changePassword(_current.text, _next.text);
      _current.clear();
      _next.clear();
      if (mounted) setState(() => _pwDone = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pwError = e.statusCode == 403 ? 'รหัสผ่านปัจจุบันไม่ถูกต้อง' : e.message);
    } finally {
      if (mounted) setState(() => _changingPw = false);
    }
  }

  Future<void> _logout() async {
    final ok = await showDevConfirm(
      context,
      title: 'logout',
      message:
          'ออกจากระบบบนเครื่องนี้? ข้อความทั้งหมดยังอยู่ครบ เข้าสู่ระบบใหม่ได้ทุกเมื่อ'
          '${_dirty ? ' แต่ข้อมูลโปรไฟล์ที่แก้และยังไม่ได้บันทึกจะหายไป' : ''}',
      confirm: 'logout',
    );
    if (!ok || !mounted) return;
    context.read<Session>().logout(); // closes this screen too: see Session.onSigningOut
  }

  Future<void> _logoutAll() async {
    final ok = await showDevConfirm(
      context,
      title: 'logout all devices',
      message: 'ออกจากระบบทุกเครื่อง รวมถึงเครื่องนี้? ทุกแท็บและทุกอุปกรณ์ต้องเข้าสู่ระบบใหม่ ใช้เมื่อสงสัยว่ามีคนอื่นเข้าบัญชีคุณ',
      confirm: 'logout all',
    );
    if (!ok || !mounted) return;
    final session = context.read<Session>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await session.logoutAll(); // closes this screen too: see Session.onSigningOut
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('error: ออกจากระบบทุกเครื่องไม่สำเร็จ ${e.message}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final me = context.watch<ChatStore>().me;

    final page = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Container(
                height: 56,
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
                        '~/.config/aurora/profile.json',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: TypeScale.small, color: c.muted),
                      ),
                    ),
                    if (_dirty)
                      Padding(
                        padding: const EdgeInsets.only(right: Space.lg),
                        child: Text(
                          '● modified',
                          style: TextStyle(fontSize: TypeScale.caption, color: c.string),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(Space.lg),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Hero(
                                tag: 'me-avatar',
                                child: Identicon(user: me, size: 64, showOnline: false),
                              ),
                              const SizedBox(width: Space.lg),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      me.name,
                                      style: const TextStyle(fontSize: TypeScale.title, fontWeight: FontWeight.w800),
                                    ),
                                    Text(
                                      '@${handleOf(me.name)}',
                                      style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                                    ),
                                    if (me.bio.isNotEmpty)
                                      Text(
                                        '// ${me.bio}',
                                        style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: Space.xl),
                          const CommentLabel('profile'),
                          const SizedBox(height: Space.sm),
                          DevWindow(
                            title: 'profile.json',
                            padding: const EdgeInsets.fromLTRB(0, Space.md, Space.lg, Space.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _JsonLine(no: 1, child: _punct(context, '{')),
                                _JsonLine(
                                  no: 2,
                                  indent: true,
                                  keyName: 'name',
                                  field: true,
                                  child: DevField(controller: _name, prompt: '"', maxLength: 40, hint: 'ชื่อที่แสดง'),
                                ),
                                _JsonLine(
                                  no: 3,
                                  indent: true,
                                  keyName: 'bio',
                                  field: true,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      DevField(
                                        controller: _bio,
                                        prompt: '"',
                                        maxLength: 140,
                                        maxLines: 3,
                                        hint: 'เช่น shipping code since 2019',
                                      ),
                                      const SizedBox(height: Space.xs),
                                      Text(
                                        '${_bio.text.characters.length}/140',
                                        style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
                                      ),
                                    ],
                                  ),
                                ),
                                _JsonLine(
                                  no: 4,
                                  indent: true,
                                  keyName: 'email',
                                  child: Text.rich(
                                    TextSpan(
                                      style: const TextStyle(fontSize: TypeScale.body),
                                      children: [
                                        TextSpan(
                                          text: '"${me.email}"',
                                          style: TextStyle(color: c.string),
                                        ),
                                        TextSpan(
                                          text: '  // read-only',
                                          style: TextStyle(color: c.comment),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                _JsonLine(no: 5, child: _punct(context, '}')),
                              ],
                            ),
                          ),
                          const SizedBox(height: Space.lg),
                          if (_saveError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: Space.sm),
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  'error: $_saveError',
                                  style: TextStyle(fontSize: TypeScale.small, color: c.danger, height: 1.5),
                                ),
                              ),
                            ),
                          Row(
                            children: [
                              AnimatedSwitcher(
                                duration: Motion.of(context, Motion.base),
                                child: _justSaved
                                    ? Text(
                                        '✓ saved',
                                        key: const ValueKey('ok'),
                                        style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                              const Spacer(),
                              if (_dirty) ...[
                                DevButton(kind: DevButtonKind.ghost, label: 'discard', onPressed: _discard),
                                const SizedBox(width: Space.sm),
                              ],
                              DevButton(
                                label: 'save',
                                trailing: 'Ctrl S',
                                loading: _saving,
                                onPressed: _dirty ? _save : null,
                              ),
                            ],
                          ),
                          const SizedBox(height: Space.xxl),
                          const CommentLabel('security'),
                          const SizedBox(height: Space.sm),
                          DevWindow(
                            title: '\$ passwd',
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                DevField(
                                  controller: _current,
                                  label: '--current',
                                  obscure: true,
                                  autofillHints: const [AutofillHints.password],
                                ),
                                const SizedBox(height: Space.md),
                                DevField(
                                  controller: _next,
                                  label: '--new',
                                  obscure: true,
                                  autofillHints: const [AutofillHints.newPassword],
                                  onSubmitted: (_) => _changePassword(),
                                ),
                                const SizedBox(height: Space.md),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _pwError != null
                                          ? Text(
                                              'error: $_pwError',
                                              style: TextStyle(fontSize: TypeScale.small, color: c.danger),
                                            )
                                          : _pwDone
                                          ? Text(
                                              '✓ password updated',
                                              style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                    DevButton(
                                      kind: DevButtonKind.ghost,
                                      label: 'update password',
                                      loading: _changingPw,
                                      onPressed: _changePassword,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (_hasThemeController) ...[
                            const SizedBox(height: Space.xxl),
                            const CommentLabel('appearance'),
                            const SizedBox(height: Space.sm),
                            const ThemePicker(),
                          ],
                          const SizedBox(height: Space.xxl),
                          const CommentLabel('help'),
                          const SizedBox(height: Space.sm),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: DevButton(
                              kind: DevButtonKind.ghost,
                              label: 'open help',
                              onPressed: () =>
                                  Navigator.of(context)
                                      .push(MaterialPageRoute<void>(builder: (_) => const HelpScreen())),
                            ),
                          ),
                          const SizedBox(height: Space.xl),
                          const CommentLabel('session'),
                          const SizedBox(height: Space.sm),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Wrap(
                              spacing: Space.sm,
                              runSpacing: Space.sm,
                              children: [
                                DevButton(kind: DevButtonKind.danger, label: 'logout', onPressed: _logout),
                                DevButton(
                                  kind: DevButtonKind.ghost,
                                  label: 'logout all devices',
                                  onPressed: _logoutAll,
                                ),
                              ],
                            ),
                          ),
                          if (kDebugMode) ...[
                            const SizedBox(height: Space.xl),
                            const CommentLabel('dev'),
                            const SizedBox(height: Space.sm),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: DevButton(
                                kind: DevButtonKind.ghost,
                                label: 'open design system',
                                onPressed: () =>
                                    Navigator.of(context)
                                        .push(MaterialPageRoute(builder: (_) => const DesignGallery())),
                              ),
                            ),
                          ],
                          const SizedBox(height: Space.xxl),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: page,
    );
  }

  Widget _punct(BuildContext context, String s) => Text(
    s,
    style: TextStyle(fontSize: TypeScale.body, color: context.dev.muted),
  );
}

/// One line of the JSON editor: line number gutter, optional `"key":`, then content.
class _JsonLine extends StatelessWidget {
  const _JsonLine({required this.no, required this.child, this.keyName, this.indent = false, this.field = false});
  final int no;
  final String? keyName;
  final bool indent;

  /// True when [child] is an input box, so the gutter and key line up with its text baseline.
  final bool field;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 36,
            child: Padding(
              padding: EdgeInsets.only(top: field ? 13 : 0),
              child: Text(
                '$no',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: TypeScale.small, color: c.comment),
              ),
            ),
          ),
          SizedBox(width: indent ? Space.xl : Space.md),
          if (keyName != null)
            Padding(
              padding: EdgeInsets.only(top: field ? 12 : 0, right: Space.sm),
              child: Text.rich(
                TextSpan(
                  style: const TextStyle(fontSize: TypeScale.body),
                  children: [
                    TextSpan(
                      text: '"$keyName"',
                      style: TextStyle(color: c.keyword),
                    ),
                    TextSpan(
                      text: ':',
                      style: TextStyle(color: c.muted),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(child: child),
        ],
      ),
    );
  }
}
