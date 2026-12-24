import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/api_client.dart';
import '../state/session.dart';
import '../theme/app_theme.dart';
import 'widgets.dart';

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
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final session = context.read<Session>();
    final email = _email.text.trim();
    final password = _password.text;
    final name = _name.text.trim();
    String? err;
    if (_register && name.isEmpty) err = 'กรุณาใส่ชื่อที่ต้องการแสดง';
    if (!email.contains('@')) err ??= 'อีเมลไม่ถูกต้อง';
    if (password.length < 6) err ??= 'รหัสผ่านต้องมีอย่างน้อย 6 ตัวอักษร';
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
    final c = context.c;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Wordmark(),
                    const SizedBox(height: 56),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topLeft, children: [...prev, ?cur]),
                      child: Column(
                        key: ValueKey(_register),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _register ? 'สร้างบัญชี' : 'ยินดีต้อนรับกลับ',
                            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -0.4),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _register ? 'ใช้เวลาไม่ถึงนาที แล้วเริ่มคุยได้เลย' : 'เข้าสู่ระบบเพื่อคุยต่อ',
                            style: TextStyle(fontSize: 15, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: _register
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: InputField(
                                controller: _name,
                                hint: 'ชื่อที่แสดง',
                                textInputAction: TextInputAction.next,
                                autofillHints: const [AutofillHints.name],
                              ),
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                    InputField(
                      controller: _email,
                      hint: 'อีเมล',
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                    ),
                    const SizedBox(height: 10),
                    InputField(
                      controller: _password,
                      hint: 'รหัสผ่าน',
                      obscure: _obscure,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      autofillHints: [_register ? AutofillHints.newPassword : AutofillHints.password],
                      suffix: IconButton(
                        onPressed: () => setState(() => _obscure = !_obscure),
                        icon: Icon(
                          _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                          color: c.faint,
                          size: 19,
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      alignment: Alignment.topCenter,
                      child: _error == null
                          ? const SizedBox(width: double.infinity, height: 24)
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(2, 12, 2, 16),
                              child: Text(_error!, style: TextStyle(color: c.danger, fontSize: 13.5)),
                            ),
                    ),
                    PrimaryButton(
                      label: _register ? 'สร้างบัญชี' : 'เข้าสู่ระบบ',
                      loading: _loading,
                      onPressed: _submit,
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: Pressable(
                        onTap: _toggle,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text.rich(
                            TextSpan(
                              style: TextStyle(fontSize: 14, color: c.muted),
                              children: [
                                TextSpan(text: _register ? 'มีบัญชีอยู่แล้ว? ' : 'ยังไม่มีบัญชี? '),
                                TextSpan(
                                  text: _register ? 'เข้าสู่ระบบ' : 'สมัครสมาชิก',
                                  style: TextStyle(color: c.text, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 40),
                    Text(
                      apiBaseUrl,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.faint, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(8)),
          child: Icon(Icons.chat_bubble_rounded, size: 14, color: c.onInk),
        ),
        const SizedBox(width: 10),
        const Text('aurora', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: -0.3)),
      ],
    );
  }
}
