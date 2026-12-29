import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'primitives.dart';
import 'tokens.dart';

enum DevButtonKind { primary, ghost, danger }

/// devchat button.
/// - primary: solid accent block — one per view.
/// - ghost: `[ label ]` whose brackets open on hover and squeeze on press.
/// - danger: ghost in the danger colour, for destructive actions.
class DevButton extends StatelessWidget {
  const DevButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = DevButtonKind.primary,
    this.loading = false,
    this.trailing,
    this.expand = false,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final DevButtonKind kind;
  final bool loading;

  /// Small hint after the label, e.g. `⏎`.
  final String? trailing;

  /// Fill the available width. Otherwise the button is only as wide as its content.
  final bool expand;

  /// Read by screen readers instead of [label], for labels that are only a symbol.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final dur = Motion.of(context, Motion.fast);
    return DevPressable(
      onTap: loading || onPressed == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onPressed!();
            },
      semanticLabel: semanticLabel ?? label,
      builder: (context, s) {
        final disabled = onPressed == null && !loading;
        final Widget content;
        if (kind == DevButtonKind.primary) {
          content = AnimatedContainer(
            duration: dur,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            decoration: BoxDecoration(
              color: Color.lerp(c.accent, Colors.white, s.hovered ? 0.12 : 0),
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: s.focused ? c.text : Colors.transparent, width: 1.5),
            ),
            child: _LoadingSwap(
              loading: loading,
              spinner: BrailleSpinner(color: c.onAccent, size: TypeScale.bodyLg),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: TypeScale.body, fontWeight: FontWeight.w700, color: c.onAccent),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: Space.sm),
                    Text(
                      trailing!,
                      style: TextStyle(fontSize: TypeScale.body, color: c.onAccent.withValues(alpha: 0.6)),
                    ),
                  ],
                ],
              ),
            ),
          );
        } else {
          final col = kind == DevButtonKind.danger ? c.danger : c.text;
          final gap = s.pressed ? 2.0 : (s.active ? 10.0 : 6.0);
          final box = AnimatedContainer(
            duration: dur,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            decoration: BoxDecoration(
              color: s.active ? c.panelHi : Colors.transparent,
              borderRadius: BorderRadius.circular(Radii.md),
              border: Border.all(color: s.focused ? c.accent : Colors.transparent, width: 1.5),
            ),
            child: Center(
              widthFactor: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '[',
                    style: TextStyle(color: c.comment, fontSize: TypeScale.body),
                  ),
                  AnimatedContainer(duration: dur, curve: Motion.enter, width: gap),
                  Flexible(
                    child: _LoadingSwap(
                      loading: loading,
                      spinner: BrailleSpinner(color: col),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: col, fontSize: TypeScale.body, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (trailing != null) ...[
                            const SizedBox(width: Space.sm),
                            Text(
                              trailing!,
                              style: TextStyle(color: c.comment, fontSize: TypeScale.body),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  AnimatedContainer(duration: dur, curve: Motion.enter, width: gap),
                  Text(
                    ']',
                    style: TextStyle(color: c.comment, fontSize: TypeScale.body),
                  ),
                ],
              ),
            ),
          );
          // Looks 40 high but is tappable over 44.
          content = Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: box);
        }
        final scaled = AnimatedScale(
          scale: s.pressed ? 0.97 : 1,
          duration: dur,
          child: Opacity(opacity: disabled ? 0.45 : 1, child: content),
        );
        return expand ? SizedBox(width: double.infinity, child: scaled) : scaled;
      },
    );
  }
}

/// Shows [spinner] over an invisible [child], so a button keeps its width while loading.
class _LoadingSwap extends StatelessWidget {
  const _LoadingSwap({required this.loading, required this.spinner, required this.child});
  final bool loading;
  final Widget spinner;
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Opacity(opacity: loading ? 0 : 1, child: child),
        if (loading) spinner,
      ],
    ),
  );
}

/// `retry` that shows a spinner until [onRetry] finishes.
class RetryButton extends StatefulWidget {
  const RetryButton({super.key, required this.onRetry, this.kind = DevButtonKind.ghost});
  final Future<void> Function() onRetry;
  final DevButtonKind kind;

  @override
  State<RetryButton> createState() => _RetryButtonState();
}

class _RetryButtonState extends State<RetryButton> {
  bool _loading = false;

  Future<void> _run() async {
    setState(() => _loading = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      DevButton(kind: widget.kind, label: 'retry', loading: _loading, onPressed: _run);
}

/// Labelled input. The label reads like a CLI flag (`--email`) and lights up on focus.
class DevField extends StatefulWidget {
  const DevField({
    super.key,
    required this.controller,
    this.label,
    this.hint,
    this.prompt = '›',
    this.error,
    this.obscure = false,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.autofillHints,
    this.maxLength,
    this.maxLines = 1,
    this.suffix,
    this.enabled = true,
    this.keepFocusOnSubmit = false,
  });

  final TextEditingController controller;
  final String? label;
  final String? hint;
  final String prompt;
  final String? error;
  final bool obscure;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final Iterable<String>? autofillHints;
  final int? maxLength;
  final int maxLines;
  final Widget? suffix;
  final bool enabled;

  /// Enter normally drops focus. Set this when submitting may do nothing and the user keeps typing.
  final bool keepFocusOnSubmit;

  @override
  State<DevField> createState() => _DevFieldState();
}

class _DevFieldState extends State<DevField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final focused = _focus.hasFocus;
    final hasError = widget.error != null;
    final borderColor = hasError ? c.danger : (focused ? c.accent : c.line);
    final dur = Motion.of(context, Motion.fast);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null) ...[
          AnimatedDefaultTextStyle(
            duration: dur,
            style: DefaultTextStyle.of(context).style
                .copyWith(fontSize: TypeScale.small, color: focused ? c.accent : c.muted),
            child: Text(widget.label!),
          ),
          const SizedBox(height: 6),
        ],
        AnimatedContainer(
          duration: dur,
          decoration: BoxDecoration(
            color: widget.enabled ? c.panel : c.bg,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(color: borderColor, width: focused ? 1.5 : 1),
          ),
          child: Row(
            crossAxisAlignment: widget.maxLines > 1 ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.only(left: Space.md, top: widget.maxLines > 1 ? 12 : 0),
                child: AnimatedDefaultTextStyle(
                  duration: dur,
                  style: DefaultTextStyle.of(context).style.copyWith(
                    fontSize: TypeScale.body,
                    color: focused ? c.accent : c.comment,
                    fontWeight: FontWeight.w700,
                  ),
                  child: Text(widget.prompt),
                ),
              ),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  obscureText: widget.obscure,
                  obscuringCharacter: '*',
                  keyboardType: widget.keyboardType,
                  textInputAction: widget.textInputAction,
                  onChanged: widget.onChanged,
                  onSubmitted: widget.onSubmitted,
                  onEditingComplete: widget.keepFocusOnSubmit ? widget.controller.clearComposing : null,
                  autofocus: widget.autofocus,
                  autofillHints: widget.autofillHints,
                  maxLength: widget.maxLength,
                  maxLines: widget.maxLines,
                  minLines: 1,
                  cursorWidth: 8,
                  cursorColor: c.accent,
                  style: TextStyle(fontSize: TypeScale.body, color: widget.enabled ? c.text : c.muted),
                  decoration: InputDecoration(
                    hintText: widget.hint,
                    hintStyle: TextStyle(color: c.comment),
                    border: InputBorder.none,
                    isDense: true,
                    counterText: '',
                    contentPadding: const EdgeInsets.fromLTRB(Space.sm, 13, Space.md, 13),
                  ),
                ),
              ),
              ?widget.suffix,
            ],
          ),
        ),
        AnimatedSize(
          duration: dur,
          alignment: Alignment.topLeft,
          child: hasError
              ? Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '✗ ${widget.error}',
                    style: TextStyle(fontSize: TypeScale.small, color: c.danger),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
