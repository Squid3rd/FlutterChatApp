import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme/app_theme.dart';

/// Dims slightly while pressed. Quieter than a ripple.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (widget.onTap != null && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapDown: (_) => _set(true),
    onTapUp: (_) => _set(false),
    onTapCancel: () => _set(false),
    onTap: widget.onTap,
    onLongPress: widget.onLongPress,
    child: AnimatedOpacity(opacity: _down ? 0.55 : 1, duration: const Duration(milliseconds: 90), child: widget.child),
  );
}

/// Solid ink button.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.onPressed, this.loading = false});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Pressable(
      onTap: loading ? null : onPressed,
      child: Container(
        height: 52,
        decoration: BoxDecoration(color: c.ink, borderRadius: BorderRadius.circular(12)),
        alignment: Alignment.center,
        child: loading
            ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.onInk))
            : Text(
                label,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.onInk),
              ),
      ),
    );
  }
}

/// Filled, borderless text field.
class InputField extends StatelessWidget {
  const InputField({
    super.key,
    required this.controller,
    required this.hint,
    this.icon,
    this.obscure = false,
    this.suffix,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
    this.autofocus = false,
    this.autofillHints,
    this.height = 50,
  });

  final TextEditingController controller;
  final String hint;
  final IconData? icon;
  final bool obscure;
  final Widget? suffix;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;
  final bool autofocus;
  final Iterable<String>? autofillHints;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final radius = BorderRadius.circular(12);
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: textInputAction,
      autofocus: autofocus,
      autofillHints: autofillHints,
      style: TextStyle(fontSize: 15, color: c.text),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: c.faint),
        prefixIcon: icon == null ? null : Icon(icon, color: c.faint, size: 19),
        suffixIcon: suffix,
        filled: true,
        fillColor: c.surface,
        isDense: true,
        constraints: BoxConstraints(minHeight: height),
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: (height - 22) / 2),
        border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: c.border, width: 1),
        ),
      ),
    );
  }
}

/// Round avatar: pastel tint with same-hue initials, plus an optional presence dot.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.user, this.size = 44, this.showOnline = true});
  final User user;
  final double size;
  final bool showOnline;

  /// Golden-angle spread so ids that differ by one character still land on clearly different hues.
  static double hueFor(String id) {
    final h = id.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x3fffffff);
    return (h * 137.508) % 360;
  }

  static String initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    final first = parts.first.characters.first;
    final second = parts.length > 1 ? parts[1].characters.first : '';
    return (first + second).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final hue = hueFor(user.id);
    final dark = context.isDark;
    final bg = HSLColor.fromAHSL(1, hue, dark ? 0.18 : 0.45, dark ? 0.22 : 0.92).toColor();
    final fg = HSLColor.fromAHSL(1, hue, dark ? 0.45 : 0.35, dark ? 0.78 : 0.36).toColor();
    final dot = max(10.0, size * 0.26);

    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(shape: BoxShape.circle, color: bg),
            alignment: Alignment.center,
            child: Text(
              initials(user.name),
              style: TextStyle(fontSize: size * 0.36, fontWeight: FontWeight.w600, color: fg, height: 1),
            ),
          ),
          if (showOnline)
            Positioned(
              right: -1,
              bottom: -1,
              child: AnimatedOpacity(
                opacity: user.online ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Container(
                  width: dot,
                  height: dot,
                  decoration: BoxDecoration(
                    color: c.online,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.bg, width: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Three softly pulsing dots.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, this.color, this.size = 6});
  final Color? color;
  final double size;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.c.muted;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final phase = (_c.value - i * 0.18) % 1.0;
          final pulse = phase < 0.5 ? sin(phase / 0.5 * pi) : 0.0;
          return Container(
            margin: EdgeInsets.symmetric(horizontal: widget.size * 0.22),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.35 + 0.65 * pulse),
              shape: BoxShape.circle,
            ),
          );
        }),
      ),
    );
  }
}

/// Small round icon button with a hairline border.
class IconCircle extends StatelessWidget {
  const IconCircle({super.key, required this.icon, required this.onTap, this.size = 38, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final button = Pressable(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.border),
        ),
        child: Icon(icon, size: size * 0.47, color: c.text),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}
