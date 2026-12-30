import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/design.dart';
import '../services/api_client.dart';
import '../state/session.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _obscure = true;
  bool _loading = false;

  /// Starts with why the last session ended, if the server ended it.
  late String? _error = context.read<Session?>()?.takeNotice();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return; // Enter in the password field still submits while the button is loading
    final session = context.read<Session>();
    final email = _email.text.trim();
    final password = _password.text;
    final name = _name.text.trim();
    String? err;
    if (_register && name.isEmpty) err = 'ต้องใส่ --name';
    if (!email.contains('@')) err ??= 'อีเมลไม่ถูกต้อง';
    // Login checks only that something was typed: accounts made under the old 6-character rule must still get in.
    if (_register) {
      err ??= passwordProblem(password);
    } else if (password.isEmpty) {
      err ??= 'ต้องใส่รหัสผ่าน';
    }
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_register) {
        await session.register(name, email, password);
      } else {
        await session.login(email, password);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toggle() => setState(() {
    _register = !_register;
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Scaffold(
      body: DotGrid(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(Space.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: DevWindow(
                  title: _register ? 'aurora — register' : 'aurora — login',
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _BootLog(),
                        const SizedBox(height: Space.xl),
                        Text.rich(
                          TextSpan(
                            style: const TextStyle(fontSize: TypeScale.display, fontWeight: FontWeight.w700),
                            children: [
                              TextSpan(
                                text: '> ',
                                style: TextStyle(color: c.accent),
                              ),
                              TextSpan(text: _register ? 'create account' : 'sign in'),
                            ],
                          ),
                        ),
                        const SizedBox(height: Space.xs),
                        Text(
                          _register ? 'สร้างบัญชีใหม่ แล้วเริ่มคุยได้ทันที' : 'เข้าสู่ระบบเพื่อคุยต่อ',
                          style: TextStyle(fontSize: TypeScale.body, color: c.muted),
                        ),
                        const SizedBox(height: Space.xl),
                        AnimatedSize(
                          duration: Motion.of(context, Motion.base),
                          curve: Motion.enter,
                          alignment: Alignment.topCenter,
                          child: _register
                              ? Padding(
                                  padding: const EdgeInsets.only(bottom: Space.lg),
                                  child: DevField(
                                    controller: _name,
                                    label: '--name',
                                    hint: 'ชื่อที่แสดง',
                                    textInputAction: TextInputAction.next,
                                    autofillHints: const [AutofillHints.name],
                                    maxLength: 40,
                                  ),
                                )
                              : const SizedBox(width: double.infinity),
                        ),
                        DevField(
                          controller: _email,
                          label: '--email',
                          hint: 'you@example.com',
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email],
                        ),
                        const SizedBox(height: Space.lg),
                        DevField(
                          controller: _password,
                          label: '--password',
                          hint: '******',
                          obscure: _obscure,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submit(),
                          autofillHints: [_register ? AutofillHints.newPassword : AutofillHints.password],
                          suffix: IconButton(
                            tooltip: _obscure ? 'แสดงรหัสผ่าน' : 'ซ่อนรหัสผ่าน',
                            onPressed: () => setState(() => _obscure = !_obscure),
                            icon: Icon(
                              _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                              color: c.comment,
                              size: 18,
                            ),
                          ),
                        ),
                        AnimatedSize(
                          duration: Motion.of(context, Motion.fast),
                          alignment: Alignment.topLeft,
                          child: _error == null
                              ? const SizedBox(width: double.infinity, height: Space.xl)
                              : Padding(
                                  padding: const EdgeInsets.symmetric(vertical: Space.lg),
                                  child: Text(
                                    'error: $_error',
                                    style: TextStyle(color: c.danger, fontSize: TypeScale.small),
                                  ),
                                ),
                        ),
                        DevButton(
                          label: _register ? 'create account' : 'login',
                          trailing: '⏎',
                          loading: _loading,
                          onPressed: _submit,
                          expand: true,
                        ),
                        const SizedBox(height: Space.lg),
                        Center(
                          child: DevButton(
                            kind: DevButtonKind.ghost,
                            label: _register ? 'มีบัญชีแล้ว? login' : 'ยังไม่มีบัญชี? register',
                            onPressed: _toggle,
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
      ),
    );
  }
}

/// A short boot sequence that types itself out — sets the tone before the form.
class _BootLog extends StatelessWidget {
  const _BootLog();

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final style = TextStyle(fontSize: TypeScale.small, color: c.comment, height: 1.6);
    Widget line(String text, String status, int delayMs) => _Delayed(
      delay: Duration(milliseconds: delayMs),
      child: Row(
        children: [
          Expanded(child: Typewriter(text, style: style)),
          Text(
            status,
            style: style.copyWith(color: c.accent, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [line('booting aurora v1.0', 'ok', 0), line('loading session', 'ready', 260)],
    );
  }
}

/// Shows [child] after [delay] (immediately when reduced motion is on).
class _Delayed extends StatefulWidget {
  const _Delayed({required this.delay, required this.child});
  final Duration delay;
  final Widget child;

  @override
  State<_Delayed> createState() => _DelayedState();
}

class _DelayedState extends State<_Delayed> {
  bool _shown = false;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled) return;
    _scheduled = true;
    final d = Motion.of(context, widget.delay);
    if (d == Duration.zero) {
      _shown = true;
    } else {
      Future.delayed(d, () {
        if (mounted) setState(() => _shown = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) =>
      // The key swap restarts the child's animations at reveal time; the invisible copy holds the layout.
      KeyedSubtree(
        key: ValueKey(_shown),
        child: _shown ? widget.child : Opacity(opacity: 0, child: widget.child),
      );
}
