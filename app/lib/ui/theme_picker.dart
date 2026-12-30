import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/design.dart';
import '../state/theme_controller.dart';

/// Profile → `// appearance`: theme mode (system / light / dark) and terminal palette, applied live.
class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key});

  static const _modes = [(ThemeMode.system, 'system'), (ThemeMode.light, 'light'), (ThemeMode.dark, 'dark')];

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final theme = context.watch<ThemeController>();
    final label = TextStyle(fontSize: TypeScale.small, color: c.keyword);
    return DevWindow(
      title: '\$ theme',
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('--mode', style: label),
          const SizedBox(height: Space.sm),
          Row(
            children: [
              for (final (i, (mode, name)) in _modes.indexed) ...[
                if (i > 0) const SizedBox(width: Space.sm),
                Expanded(
                  child: _ModeChip(label: name, selected: theme.mode == mode, onTap: () => theme.setMode(mode)),
                ),
              ],
            ],
          ),
          const SizedBox(height: Space.lg),
          Text('--palette', style: label),
          const SizedBox(height: Space.xs),
          for (final palette in DevPalette.values)
            _PaletteRow(palette: palette, selected: theme.palette == palette, onTap: () => theme.setPalette(palette)),
          const SizedBox(height: Space.sm),
          Text(
            '// เปลี่ยนแล้วมีผลทันที และจำไว้ในเครื่องนี้ · system = ตามโหมดสว่าง/มืดของเครื่อง',
            style: TextStyle(fontSize: TypeScale.caption, color: c.comment, height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: DevPressable(
        onTap: onTap,
        semanticLabel: 'theme mode $label',
        builder: (context, s) => AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: s.pressed || s.active ? c.panelHi : c.panel,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(color: selected || s.focused ? c.accent : c.line),
          ),
          child: Text(
            '${selected ? '●' : '○'} $label',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: TypeScale.small,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              color: selected ? c.accent : c.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _PaletteRow extends StatelessWidget {
  const _PaletteRow({required this.palette, required this.selected, required this.onTap});
  final DevPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: DevRow(
        onTap: onTap,
        semanticLabel: 'palette ${palette.label}: ${palette.description}',
        padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
        child: Row(
          children: [
            PaletteSwatch(colors: palette.colors(Theme.of(context).brightness)),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    palette.label,
                    style: TextStyle(
                      fontSize: TypeScale.body,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? c.accent : c.text,
                    ),
                  ),
                  Text(
                    palette.description,
                    style: TextStyle(fontSize: TypeScale.caption, color: c.comment, height: 1.4),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.sm),
            // Always laid out, so picking a palette never reflows the rows.
            ExcludeSemantics(
              child: Opacity(
                opacity: selected ? 1 : 0,
                child: Text(
                  '●',
                  style: TextStyle(fontSize: TypeScale.small, color: c.accent),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
