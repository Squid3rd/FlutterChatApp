import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// A tiny terminal window drawn from [colors]: title bar, a prompt line and the four handle colours.
/// Previews a palette without switching to it.
class PaletteSwatch extends StatelessWidget {
  const PaletteSwatch({super.key, required this.colors, this.width = 76});
  final DevColors colors;
  final double width;

  static const _bar = 6.0;

  @override
  Widget build(BuildContext context) {
    final p = colors;
    Widget bar(Color color, double w) => Container(
      width: w,
      height: _bar,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Radii.sm / 2)),
    );
    return ExcludeSemantics(
      child: Container(
        width: width,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.bg,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border.all(color: p.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(height: Space.sm, color: p.panel),
            Padding(
              padding: const EdgeInsets.all(Space.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      bar(p.accent, Space.sm),
                      const SizedBox(width: Space.xs),
                      bar(p.text, width / 3),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  bar(p.comment, width / 2),
                  const SizedBox(height: Space.xs),
                  Row(
                    children: [
                      for (final h in p.handles) ...[bar(h, Space.sm), const SizedBox(width: Space.xs / 2)],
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
