import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Interaction state handed to [DevPressable] builders.
class DevState {
  const DevState({required this.hovered, required this.pressed, required this.focused, required this.enabled});
  final bool hovered, pressed, focused, enabled;
  bool get active => hovered || focused;
}

/// The base of every tappable thing: hover, press, keyboard focus (Enter/Space) and a click cursor.
class DevPressable extends StatefulWidget {
  const DevPressable({super.key, required this.builder, this.onTap, this.onLongPress, this.semanticLabel});

  final Widget Function(BuildContext context, DevState state) builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  @override
  State<DevPressable> createState() => _DevPressableState();
}

class _DevPressableState extends State<DevPressable> {
  bool _hovered = false, _pressed = false, _focused = false;

  bool get _enabled => widget.onTap != null;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: _enabled,
        mouseCursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: _enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: _enabled ? () => setState(() => _pressed = false) : null,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: widget.builder(
            context,
            DevState(hovered: _hovered, pressed: _pressed, focused: _focused, enabled: _enabled),
          ),
        ),
      ),
    );
  }
}

/// A terminal block cursor that blinks.
class BlinkCursor extends StatefulWidget {
  const BlinkCursor({super.key, this.width = 8, this.height = 16, this.color});
  final double width, height;
  final Color? color;

  @override
  State<BlinkCursor> createState() => _BlinkCursorState();
}

class _BlinkCursorState extends State<BlinkCursor> {
  bool _on = true;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 530), (_) => setState(() => _on = !_on));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: _on ? 1 : 0,
    child: Container(width: widget.width, height: widget.height, color: widget.color ?? context.dev.accent),
  );
}

/// Braille-dot spinner, the CLI way of saying "working".
class BrailleSpinner extends StatefulWidget {
  const BrailleSpinner({super.key, this.color, this.size = TypeScale.body});
  final Color? color;
  final double size;

  @override
  State<BrailleSpinner> createState() => _BrailleSpinnerState();
}

class _BrailleSpinnerState extends State<BrailleSpinner> {
  static const _frames = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'];
  int _i = 0;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 80), (_) => setState(() => _i = (_i + 1) % _frames.length));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    _frames[_i],
    style: TextStyle(fontSize: widget.size, color: widget.color ?? context.dev.accent, height: 1),
  );
}

/// Reveals [text] character by character (grapheme-aware, so Thai vowels/tones stay attached).
class Typewriter extends StatefulWidget {
  const Typewriter(this.text, {super.key, this.style, this.enabled = true, this.maxDuration = Motion.slow});
  final String text;
  final TextStyle? style;
  final bool enabled;
  final Duration maxDuration;

  @override
  State<Typewriter> createState() => _TypewriterState();
}

class _TypewriterState extends State<Typewriter> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final List<String> _chars = widget.text.characters.toList();

  @override
  void initState() {
    super.initState();
    final perChar = Duration(milliseconds: 14 * _chars.length);
    _c = AnimationController(vsync: this, duration: perChar < widget.maxDuration ? perChar : widget.maxDuration);
    if (widget.enabled) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.of(context, Motion.base) == Duration.zero) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) {
      if (_c.isCompleted) return Text(widget.text, style: widget.style);
      final n = (_chars.length * _c.value).ceil();
      // Render the hidden remainder transparently so the line doesn't reflow while typing.
      return Text.rich(
        TextSpan(
          style: widget.style,
          children: [
            TextSpan(text: _chars.take(n).join()),
            TextSpan(
              text: _chars.skip(n).join(),
              style: const TextStyle(color: Colors.transparent),
            ),
          ],
        ),
      );
    },
  );
}

/// `// label` — the section heading of devchat.
class CommentLabel extends StatelessWidget {
  const CommentLabel(this.text, {super.key, this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: TypeScale.small, color: c.comment),
        children: [
          TextSpan(text: '// $text'),
          if (trailing != null)
            TextSpan(
              text: '  $trailing',
              style: TextStyle(color: c.muted),
            ),
        ],
      ),
    );
  }
}

/// Small solid or outlined label, e.g. unread counts `[3]` or flags.
class DevTag extends StatelessWidget {
  const DevTag(this.label, {super.key, this.color, this.filled = true});
  final String label;
  final Color? color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final col = color ?? c.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: filled ? col : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: filled ? null : Border.all(color: col),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: TypeScale.caption,
          fontWeight: FontWeight.w700,
          color: filled ? c.onAccent : col,
          height: 1.2,
        ),
      ),
    );
  }
}

/// Keyboard key hint, e.g. `⏎` or `Ctrl S`.
class Kbd extends StatelessWidget {
  const Kbd(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: c.line),
        boxShadow: [BoxShadow(color: c.line, offset: const Offset(0, 1.5))], // key depth
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: TypeScale.caption, color: c.muted),
      ),
    );
  }
}

/// Faint dot grid, like an empty canvas in a design tool. Static and cheap.
class DotGrid extends StatelessWidget {
  const DotGrid({super.key, this.child, this.gap = 22});
  final Widget? child;
  final double gap;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _DotGridPainter(context.dev.line, gap), child: child);
}

class _DotGridPainter extends CustomPainter {
  _DotGridPainter(this.color, this.gap);
  final Color color;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (double y = gap / 2; y < size.height; y += gap) {
      for (double x = gap / 2; x < size.width; x += gap) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter old) => old.color != color || old.gap != gap;
}
