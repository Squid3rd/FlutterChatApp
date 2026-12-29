import 'package:material_ui/material_ui.dart';

import '../design/design.dart';

/// Shared frame: header with a back button and a centred, scrollable column.
class SimplePage extends StatelessWidget {
  const SimplePage({super.key, required this.title, required this.children});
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
