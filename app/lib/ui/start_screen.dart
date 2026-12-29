import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/design.dart';
import '../services/api_client.dart';
import '../state/session.dart';

/// Shown at launch while the saved login is checked, and kept up when the server can't be reached.
class StartScreen extends StatelessWidget {
  const StartScreen({super.key});

  Future<void> _logout(BuildContext context) async {
    final session = context.read<Session>();
    final ok = await showDevConfirm(
      context,
      title: 'logout',
      message: 'ออกจากระบบบนเครื่องนี้? จะเข้าสู่ระบบใหม่ได้เมื่อเชื่อมต่อเซิร์ฟเวอร์ได้แล้ว',
      confirm: 'logout',
    );
    if (ok) await session.logout();
  }

  @override
  Widget build(BuildContext context) {
    final phase = context.watch<Session>().launch;
    return Scaffold(
      body: DotGrid(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(Space.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: DevWindow(
                  title: 'aurora — start',
                  child: phase == LaunchPhase.restoring
                      ? const _Connecting()
                      : _Offline(retrying: phase == LaunchPhase.retrying, onLogout: () => _logout(context)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const ExcludeSemantics(child: BrailleSpinner()),
      const SizedBox(width: Space.md),
      Expanded(
        child: Text(
          'กำลังเชื่อมต่อเซิร์ฟเวอร์',
          style: TextStyle(fontSize: TypeScale.body, color: context.dev.muted),
        ),
      ),
    ],
  );
}

class _Offline extends StatelessWidget {
  const _Offline({required this.retrying, required this.onLogout});
  final bool retrying;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: TerminalNote(
      command: 'connect ${apiBaseUrl.replaceFirst(RegExp('^https?://'), '')}',
      lines: const ['error: เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ คุณยังไม่ได้ออกจากระบบ'],
      action: Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DevButton(label: 'retry', loading: retrying, onPressed: context.read<Session>().restore),
          DevButton(kind: DevButtonKind.ghost, label: 'logout', onPressed: retrying ? null : onLogout),
        ],
      ),
    ),
  );
}
