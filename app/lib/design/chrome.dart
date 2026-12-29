import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'primitives.dart';
import 'tokens.dart';

/// A window with a title bar — three dots and a path-like title. Frames dialogs, auth, editors.
class DevWindow extends StatelessWidget {
  const DevWindow({super.key, required this.title, required this.child, this.padding = const EdgeInsets.all(Space.xl)});
  final String title;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    Widget dot(Color col) => Container(
      width: 10,
      height: 10,
      margin: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(color: col, shape: BoxShape.circle),
    );
    return Container(
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: c.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            decoration: BoxDecoration(
              color: c.panel,
              border: Border(bottom: BorderSide(color: c.line)),
            ),
            child: Row(
              children: [
                dot(c.danger),
                dot(c.string),
                dot(c.accent),
                Expanded(
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                  ),
                ),
                const SizedBox(width: 48), // balances the dots so the title is truly centred
              ],
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

/// One cell in [DevStatusBar].
class StatusItem {
  const StatusItem(this.text, {this.color, this.leading});
  final String text;
  final Color? color;
  final Widget? leading;
}

/// IDE-style status bar pinned to the bottom of a screen.
class DevStatusBar extends StatelessWidget {
  const DevStatusBar({super.key, required this.items});
  final List<StatusItem> items;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final style = TextStyle(fontSize: TypeScale.caption, color: c.muted, height: 1);
    return Container(
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 26,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            itemCount: items.length,
            separatorBuilder: (_, _) => Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                child: Text('│', style: style.copyWith(color: c.line)),
              ),
            ),
            itemBuilder: (context, i) {
              final it = items[i];
              return Row(
                children: [
                  if (it.leading != null) ...[it.leading!, const SizedBox(width: 6)],
                  Text(it.text, style: style.copyWith(color: it.color)),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// `──── label ────` rule, used for day separators.
class LabeledRule extends StatelessWidget {
  const LabeledRule(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final line = Expanded(child: Container(height: 1, color: c.line));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.lg),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            child: Text(
              label,
              style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
            ),
          ),
          line,
        ],
      ),
    );
  }
}

/// List row with a hover/press highlight and an accent bar that slides in from the left.
class DevRow extends StatelessWidget {
  const DevRow({super.key, required this.child, this.onTap, this.padding, this.semanticLabel});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? padding;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final dur = Motion.of(context, Motion.fast);
    return DevPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      builder: (context, s) => AnimatedContainer(
        duration: dur,
        decoration: BoxDecoration(
          color: s.pressed ? c.panelHi : (s.active ? c.panel : Colors.transparent),
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Stack(
          children: [
            Padding(padding: padding ?? const EdgeInsets.all(Space.md), child: child),
            Positioned(
              left: 0,
              top: Space.md,
              bottom: Space.md,
              child: AnimatedContainer(
                duration: dur,
                curve: Motion.enter,
                width: s.active || s.pressed ? 3 : 0,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Empty / error state written like terminal output, with an optional action.
class TerminalNote extends StatelessWidget {
  const TerminalNote({super.key, required this.command, this.lines = const [], this.error, this.action});
  final String command;
  final List<String> lines;

  /// What went wrong and what to do, shown as `error: …`.
  final String? error;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            style: const TextStyle(fontSize: TypeScale.body),
            children: [
              TextSpan(
                text: '\$ ',
                style: TextStyle(color: c.accent, fontWeight: FontWeight.w700),
              ),
              TextSpan(
                text: command,
                style: TextStyle(color: c.text),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.sm),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: _ErrorText(error!, size: TypeScale.body),
          ),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              l,
              style: TextStyle(fontSize: TypeScale.body, color: c.muted, height: 1.5),
            ),
          ),
        const SizedBox(height: Space.xs),
        const BlinkCursor(),
        if (action != null) ...[const SizedBox(height: Space.xl), action!],
      ],
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message, {required this.size});
  final String message;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      'error: $message',
      style: TextStyle(fontSize: size, color: context.dev.danger, height: 1.5),
    ),
  );
}

/// One-line error with `retry`, shown above data that is still on screen. Use [TerminalNote] when there is none.
class LoadErrorBar extends StatelessWidget {
  const LoadErrorBar({super.key, required this.message, required this.onRetry});
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.lg, Space.xs, Space.sm, Space.xs),
    child: Row(
      children: [
        Expanded(child: _ErrorText(message, size: TypeScale.small)),
        const SizedBox(width: Space.sm),
        RetryButton(onRetry: onRetry),
      ],
    ),
  );
}

/// Confirmation dialog framed as a [DevWindow]. Resolves to true only when the user confirms.
/// Use for destructive actions; the message should state the consequence.
Future<bool> showDevConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool danger = true,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) {
      final c = context.dev;
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(Space.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DevWindow(
            title: title,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  message,
                  style: TextStyle(fontSize: TypeScale.body, color: c.text, height: 1.5),
                ),
                const SizedBox(height: Space.xl),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: Space.sm,
                  children: [
                    DevButton(
                      kind: DevButtonKind.ghost,
                      label: 'cancel',
                      onPressed: () => Navigator.pop(context, false),
                    ),
                    DevButton(
                      kind: danger ? DevButtonKind.danger : DevButtonKind.primary,
                      label: confirm,
                      onPressed: () => Navigator.pop(context, true),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  return ok ?? false;
}
