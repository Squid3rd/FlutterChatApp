import 'package:material_ui/material_ui.dart';

import '../models.dart';
import 'design.dart';

/// Living catalogue of the devchat design system. Open it from Profile → `// dev` in debug builds.
/// When you add a component, add it here too.
class DesignGallery extends StatefulWidget {
  const DesignGallery({super.key});

  @override
  State<DesignGallery> createState() => _DesignGalleryState();
}

class _DesignGalleryState extends State<DesignGallery> {
  final _field = TextEditingController(text: 'hello');
  final _errField = TextEditingController(text: 'not-an-email');
  bool _loading = false;

  static final _users = [
    for (final (i, n) in ['ada', 'linus', 'grace', 'ken', 'margaret', 'dennis'].indexed)
      User(id: '65f0c0ffee00000000000$i$i$i', name: n, email: '$n@dev', online: i.isEven, lastSeen: DateTime.now()),
  ];

  @override
  void dispose() {
    _field.dispose();
    _errField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final swatches = <(String, Color)>[
      ('bg', c.bg),
      ('panel', c.panel),
      ('panelHi', c.panelHi),
      ('line', c.line),
      ('text', c.text),
      ('muted', c.muted),
      ('comment', c.comment),
      ('accent', c.accent),
      ('keyword', c.keyword),
      ('func', c.func),
      ('number', c.number),
      ('string', c.string),
      ('danger', c.danger),
    ];

    Widget section(String title, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: Space.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CommentLabel(title),
          const SizedBox(height: Space.md),
          child,
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: c.panel,
        surfaceTintColor: Colors.transparent,
        title: const Text('devchat / design system', style: TextStyle(fontSize: TypeScale.body)),
      ),
      bottomNavigationBar: DevStatusBar(
        items: [
          StatusItem('connected', color: c.accent),
          const StatusItem('DevStatusBar'),
          const StatusItem('utf-8'),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(Space.xl),
        children: [
          section(
            'colors',
            Wrap(
              spacing: Space.md,
              runSpacing: Space.md,
              children: [
                for (final (name, col) in swatches)
                  SizedBox(
                    width: 104,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 40,
                          decoration: BoxDecoration(
                            color: col,
                            borderRadius: BorderRadius.circular(Radii.md),
                            border: Border.all(color: c.line),
                          ),
                        ),
                        const SizedBox(height: Space.xs),
                        Text(name, style: const TextStyle(fontSize: TypeScale.small)),
                        Text(
                          '#${col.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
                          style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          section(
            'palettes  (PaletteSwatch · dark / light)',
            Wrap(
              spacing: Space.lg,
              runSpacing: Space.md,
              children: [
                for (final palette in DevPalette.values)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PaletteSwatch(colors: palette.dark),
                          const SizedBox(width: Space.xs),
                          PaletteSwatch(colors: palette.light),
                        ],
                      ),
                      const SizedBox(height: Space.xs),
                      Text(palette.label, style: const TextStyle(fontSize: TypeScale.small)),
                    ],
                  ),
              ],
            ),
          ),
          section(
            'type scale',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (name, size) in [
                  ('display', TypeScale.display),
                  ('title', TypeScale.title),
                  ('bodyLg', TypeScale.bodyLg),
                  ('body', TypeScale.body),
                  ('small', TypeScale.small),
                  ('caption', TypeScale.caption),
                ])
                  Text('$name ${size}px — สวัสดี hello()', style: TextStyle(fontSize: size)),
              ],
            ),
          ),
          section(
            'spacing',
            Wrap(
              spacing: Space.lg,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                for (final s in [Space.xs, Space.sm, Space.md, Space.lg, Space.xl, Space.xxl, Space.xxxl])
                  Column(
                    children: [
                      Container(width: s, height: s, color: c.accent),
                      Text(
                        '${s.toInt()}',
                        style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          section(
            'buttons',
            Wrap(
              spacing: Space.md,
              runSpacing: Space.md,
              children: [
                DevButton(label: 'primary', trailing: '⏎', onPressed: () {}),
                DevButton(label: 'loading', loading: _loading, onPressed: () => setState(() => _loading = !_loading)),
                const DevButton(label: 'disabled', onPressed: null),
                DevButton(kind: DevButtonKind.ghost, label: 'ghost', onPressed: () {}),
                DevButton(kind: DevButtonKind.danger, label: 'danger', onPressed: () {}),
                RetryButton(onRetry: () => Future.delayed(const Duration(seconds: 1))),
              ],
            ),
          ),
          section(
            'fields',
            Column(
              children: [
                DevField(controller: _field, label: '--name', hint: 'type here'),
                const SizedBox(height: Space.md),
                DevField(controller: _errField, label: '--email', error: 'อีเมลไม่ถูกต้อง'),
              ],
            ),
          ),
          section(
            'identicons',
            Wrap(
              spacing: Space.md,
              runSpacing: Space.md,
              children: [
                for (final u in _users) Identicon(user: u, size: 48),
                GroupIcon(id: _users.first.id, name: 'backend', size: 48),
              ],
            ),
          ),
          section(
            'bits',
            Wrap(
              spacing: Space.lg,
              runSpacing: Space.md,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const DevTag('3'),
                DevTag('beta', color: c.func, filled: false),
                const Kbd('Ctrl K'),
                const BrailleSpinner(),
                const BlinkCursor(),
                const CommentLabel('label', trailing: '(2)'),
                const Typewriter('typewriter effect'),
              ],
            ),
          ),
          section(
            'rows & rules',
            Column(
              children: [
                DevRow(onTap: () {}, child: const Text('DevRow — hover me')),
                const LabeledRule('2026-12-25 · วันนี้'),
              ],
            ),
          ),
          section(
            'hint bar',
            HintBar(
              hint: Hint(
                id: 'demo',
                text: 'กดค้างที่ข้อความ เพื่อ react ตอบกลับ คัดลอก แก้ไข หรือลบ',
                onGotIt: () {},
                onHideTips: () {},
              ),
            ),
          ),
          section(
            'load errors',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LoadErrorBar(message: 'โหลดไม่สำเร็จ แต่ข้อมูลเดิมยังอยู่', onRetry: () async {}),
                const SizedBox(height: Space.md),
                TerminalNote(
                  command: 'ls ~/chats',
                  error: 'โหลดไม่สำเร็จ และยังไม่มีข้อมูล',
                  action: RetryButton(kind: DevButtonKind.primary, onRetry: () async {}),
                ),
              ],
            ),
          ),
          section(
            'window & terminal note',
            DevWindow(
              title: '~/demo',
              child: TerminalNote(
                command: 'ls ~/chats',
                lines: const ['total 0'],
                action: DevButton(label: 'new chat', onPressed: () {}),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
