import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../design/design.dart';
import '../../services/socket_service.dart';
import '../../state/chat_store.dart';

const tooManyConnectionsText =
    'เปิดแอปไว้หลายแท็บหรือหลายเครื่องเกินไป (สูงสุด 10) ปิดที่ไม่ได้ใช้ แล้วแอปจะเชื่อมต่อใหม่เอง';

const tooManyFramesText =
    'แอปส่งข้อมูลถี่เกินไป เซิร์ฟเวอร์จึงตัดการเชื่อมต่อชั่วคราว แอปจะเชื่อมต่อใหม่เองในไม่กี่วินาที';

/// Explains why realtime is down when the server refuses the socket. Nothing otherwise.
class SocketRefusalNotice extends StatelessWidget {
  const SocketRefusalNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final refusal = context.select<ChatStore, SocketRefusal?>((s) => s.socketRefusal);
    if (refusal == null) return const SizedBox.shrink();
    final text = switch (refusal) {
      SocketRefusal.tooManyConnections => tooManyConnectionsText,
      SocketRefusal.tooManyFrames => tooManyFramesText,
    };
    final c = context.dev;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xs),
        child: Text(
          '! $text',
          style: TextStyle(fontSize: TypeScale.small, color: c.string, height: 1.5),
        ),
      ),
    );
  }
}
