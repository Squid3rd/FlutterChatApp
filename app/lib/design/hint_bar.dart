import 'package:material_ui/material_ui.dart';

import 'controls.dart';
import 'tokens.dart';

/// A tip shown in a [HintBar].
class Hint {
  const Hint({required this.id, required this.text, required this.onGotIt, required this.onHideTips, this.action});

  /// Changing the id animates to the new tip.
  final String id;
  final String text;
  final VoidCallback onGotIt;
  final VoidCallback onHideTips;

  /// Optional button that does what the tip describes.
  final Widget? action;
}

/// A one-time tip docked above an input. It grows out of the input and collapses when [hint] is null.
class HintBar extends StatelessWidget {
  const HintBar({super.key, required this.hint});
  final Hint? hint;

  static const _inlineWidth = 700.0;

  @override
  Widget build(BuildContext context) {
    final hint = this.hint;
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.base),
      switchInCurve: Motion.enter,
      switchOutCurve: Motion.exit,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SizeTransition(sizeFactor: a, alignment: Alignment.bottomCenter, child: child),
      ),
      child: hint == null
          ? const SizedBox(width: double.infinity)
          // Clicks here must not take focus from the input the tip belongs to.
          : TextFieldTapRegion(key: ValueKey(hint.id), child: _bar(context, hint)),
    );
  }

  Widget _bar(BuildContext context, Hint hint) {
    final c = context.dev;
    final text = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text(
            'i',
            style: TextStyle(fontSize: TypeScale.small, color: c.accent, fontWeight: FontWeight.w700, height: 1.5),
          ),
        ),
        const SizedBox(width: Space.sm),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              hint.text,
              style: TextStyle(fontSize: TypeScale.small, color: c.text, height: 1.5),
            ),
          ),
        ),
      ],
    );
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      children: [
        ?hint.action,
        DevButton(kind: DevButtonKind.ghost, label: 'hide tips', onPressed: hint.onHideTips),
        DevButton(kind: DevButtonKind.ghost, label: 'got it', onPressed: hint.onGotIt),
      ],
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(top: BorderSide(color: c.line)),
      ),
      padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.xs),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: LayoutBuilder(
            builder: (context, box) => box.maxWidth >= _inlineWidth
                ? Row(
                    children: [
                      Expanded(child: text),
                      const SizedBox(width: Space.sm),
                      buttons,
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [text, buttons],
                  ),
          ),
        ),
      ),
    );
  }
}
