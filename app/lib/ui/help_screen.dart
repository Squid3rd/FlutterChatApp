import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../chat/commands.dart';
import '../design/design.dart';
import '../state/chat_store.dart';
import 'chat/composer.dart' show hasHardwareKeyboard;
import 'chat/message_extras.dart' show messageActionsTip;
import 'chat/rich_message.dart';
import 'simple_page.dart';

/// How to use the app. Can be opened any time, unlike the one-time tips.
class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  static const _formatting = ['```dart\nprint("hello");\n```', '`code`', '**หนา**', '~~ขีดฆ่า~~'];

  static const _shortcuts = [
    ('Ctrl+K', 'หน้าแรก: แชทใหม่ · ในแชท: คำสั่ง สลับแชท และจัดการข้อความล่าสุด'),
    ('Enter', 'ส่งข้อความ'),
    ('Shift+Enter', 'ขึ้นบรรทัดใหม่'),
    ('Ctrl+S', 'บันทึกโปรไฟล์'),
    ('Esc', 'ปิดรายการคำสั่ง ยกเลิกการแก้ไขหรือการตอบกลับ หรือปิดคำแนะนำ'),
  ];

  bool _tipsReset = false;

  Future<void> _showTipsAgain() async {
    await context.read<ChatStore>().tips.showAgain();
    if (mounted) setState(() => _tipsReset = true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final body = TextStyle(fontSize: TypeScale.body, color: c.text, height: 1.5);
    final source = TextStyle(fontSize: TypeScale.small, color: c.muted, height: 1.5);

    Widget line(String text) => Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: Text(text, style: body),
    );

    Widget pair(Widget left, Widget right) => Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Align(alignment: Alignment.topLeft, child: left),
          ),
          const SizedBox(width: Space.md),
          Expanded(child: right),
        ],
      ),
    );

    List<Widget> section(String title, List<Widget> children) => [
      Semantics(header: true, child: CommentLabel(title)),
      const SizedBox(height: Space.md),
      ...children,
      const SizedBox(height: Space.xl),
    ];

    return SimplePage(
      title: 'วิธีใช้',
      children: [
        ...section('messages', [
          line('$messageActionsTip แก้ไขและลบได้เฉพาะข้อความของคุณเอง'),
          line('แตะข้อความที่ถูกอ้างถึงเหนือคำตอบ = ไปที่ข้อความนั้น'),
          line('แตะลิงก์ในข้อความ = คัดลอกลิงก์'),
          line('แตะ (edited) = ดูประวัติการแก้ไข'),
        ]),
        ...section('formatting', [
          for (final f in _formatting) pair(Text(f, style: source), RichMessage(f, style: body)),
        ]),
        ...section('commands', [
          line('พิมพ์ / ในช่องข้อความเพื่อดูรายการ'),
          for (final cmd in slashCommands)
            pair(
              Text.rich(
                TextSpan(
                  style: source,
                  children: [
                    TextSpan(
                      text: '/${cmd.name}',
                      style: TextStyle(color: c.accent, fontWeight: FontWeight.w700),
                    ),
                    if (cmd.takesArgs) TextSpan(text: ' ${cmd.args}'),
                  ],
                ),
              ),
              Text(cmd.description, style: body),
            ),
        ]),
        if (hasHardwareKeyboard)
          ...section('shortcuts', [for (final (keys, does) in _shortcuts) pair(Kbd(keys), Text(does, style: body))]),
        ...section('groups', [
          line('ลิงก์เชิญ: ใครมีลิงก์ก็เข้ากลุ่มและอ่านข้อความเก่าได้ คัดลอกได้จากปุ่ม info ในแชทกลุ่ม'),
          line('เจ้าของกลุ่ม: เอาสมาชิกออก เปลี่ยนลิงก์เชิญ และจัดการ webhook ได้'),
          line('webhook: URL ที่ให้โปรแกรมอื่นส่งข้อความเข้าห้อง'),
        ]),
        Wrap(
          spacing: Space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DevButton(kind: DevButtonKind.ghost, label: 'show tips again', onPressed: _showTipsAgain),
            if (_tipsReset)
              Semantics(
                liveRegion: true,
                child: Text(
                  '✓ จะแสดงคำแนะนำอีกครั้ง',
                  style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
