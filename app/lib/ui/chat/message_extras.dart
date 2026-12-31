import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../chat/markup.dart';
import '../../design/design.dart';
import '../../models.dart';
import '../format.dart';
import 'composer.dart' show hasHardwareKeyboard;

/// GitHub-style reaction chips under a message. Tap toggles; the count pops when it changes.
class ReactionBar extends StatelessWidget {
  const ReactionBar({
    super.key,
    required this.message,
    required this.meId,
    required this.onToggle,
    required this.nameOf,
  });
  final Message message;
  final String meId;
  final ValueChanged<String> onToggle;
  final String Function(String userId) nameOf;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final dur = Motion.of(context, Motion.fast);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final r in message.reactions)
            Tooltip(
              message: r.userIds.map(nameOf).join(', '),
              child: DevPressable(
                onTap: () => onToggle(r.emoji),
                semanticLabel: '${r.emoji} ${r.userIds.length}',
                builder: (context, s) {
                  final mine = r.userIds.contains(meId);
                  return AnimatedScale(
                    scale: s.pressed ? 0.92 : 1,
                    duration: dur,
                    child: AnimatedContainer(
                      duration: dur,
                      padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 3),
                      decoration: BoxDecoration(
                        color: mine ? c.accent.withValues(alpha: 0.14) : (s.active ? c.panelHi : c.panel),
                        borderRadius: BorderRadius.circular(Radii.lg),
                        border: Border.all(color: mine ? c.accent : c.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            r.emoji,
                            style: TextStyle(
                              fontSize: r.emoji == 'LGTM' ? TypeScale.caption : TypeScale.body,
                              fontWeight: FontWeight.w800,
                              color: c.accent,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(width: 5),
                          AnimatedSwitcher(
                            duration: Motion.of(context, Motion.base),
                            transitionBuilder: (child, a) => ScaleTransition(
                              scale: CurvedAnimation(parent: a, curve: Motion.pop),
                              child: child,
                            ),
                            child: Text(
                              '${r.userIds.length}',
                              key: ValueKey(r.userIds.length),
                              style: TextStyle(
                                fontSize: TypeScale.caption,
                                fontWeight: FontWeight.w700,
                                color: mine ? c.accent : c.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// How to reach [MessageActions] with whatever the user is touching the app with right now.
/// The hover toolbar only exists on desktop platforms; long press works everywhere.
String get messageActionsTip =>
    hasHardwareKeyboard && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
    ? 'ชี้เมาส์ที่ข้อความ เพื่อ react ตอบกลับ คัดลอก แก้ไข หรือลบ'
    : 'กดค้างที่ข้อความ เพื่อ react ตอบกลับ คัดลอก แก้ไข หรือลบ';

/// The message a reply answers, on one line.
class QuoteLine extends StatelessWidget {
  const QuoteLine({super.key, required this.quote, required this.handle, required this.color, this.active = false});
  final Quote quote;
  final String handle;
  final Color color;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: TypeScale.small, color: active ? c.text : c.muted),
        children: [
          TextSpan(
            text: '> ',
            style: TextStyle(color: c.comment),
          ),
          TextSpan(
            text: handle,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
          quote.deleted
              ? TextSpan(
                  text: ' // message deleted',
                  style: TextStyle(color: c.comment, fontStyle: FontStyle.italic),
                )
              : TextSpan(text: ' ${quotePreview(quote.text)}'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Actions a user can take on a message. Null callbacks are hidden.
class MessageActions {
  const MessageActions({
    required this.onReact,
    required this.onCopy,
    this.onReply,
    this.onEdit,
    this.onDelete,
    this.onHistory,
  });
  final ValueChanged<String> onReact;
  final VoidCallback onCopy;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onHistory;
}

/// Small toolbar that fades in over a message on hover (desktop/web).
class HoverActions extends StatefulWidget {
  const HoverActions({super.key, required this.child, required this.actions, this.enabled = true});
  final Widget child;
  final MessageActions actions;
  final bool enabled;

  @override
  State<HoverActions> createState() => _HoverActionsState();
}

class _HoverActionsState extends State<HoverActions> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final c = context.dev;
    final a = widget.actions;
    Widget tool(String label, String tooltip, VoidCallback onTap, {Color? color}) => Tooltip(
      message: tooltip,
      child: DevPressable(
        onTap: onTap,
        semanticLabel: tooltip,
        builder: (context, s) => AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: s.active ? c.panelHi : Colors.transparent,
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: AnimatedScale(
            scale: s.active ? 1.18 : 1,
            duration: Motion.of(context, Motion.fast),
            curve: Motion.pop,
            child: Text(
              label,
              style: TextStyle(fontSize: TypeScale.small, color: color ?? c.text),
            ),
          ),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          Positioned(
            top: -Space.md,
            right: Space.sm,
            child: IgnorePointer(
              ignoring: !_hover,
              child: AnimatedOpacity(
                opacity: _hover ? 1 : 0,
                duration: Motion.of(context, Motion.fast),
                child: AnimatedSlide(
                  offset: _hover ? Offset.zero : const Offset(0, 0.2),
                  duration: Motion.of(context, Motion.fast),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: c.panel,
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(color: c.line),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final e in const ['👍', '🚀', '👀', 'LGTM']) tool(e, 'react $e', () => a.onReact(e)),
                        Container(
                          width: 1,
                          height: 16,
                          color: c.line,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                        ),
                        if (a.onReply != null) tool('reply', 'ตอบกลับ', a.onReply!, color: c.muted),
                        tool('copy', 'คัดลอก', a.onCopy, color: c.muted),
                        if (a.onEdit != null) tool('edit', 'แก้ไข', a.onEdit!, color: c.muted),
                        if (a.onDelete != null) tool('del', 'ลบ', a.onDelete!, color: c.danger),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Long-press menu (touch): all reactions on top, then text actions.
Future<void> showMessageActions(BuildContext context, MessageActions a) {
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) {
      final c = context.dev;
      void run(VoidCallback f) {
        Navigator.pop(context);
        f();
      }

      Widget item(String label, VoidCallback f, {Color? color}) => DevRow(
        onTap: () => run(f),
        child: Text(
          label,
          style: TextStyle(fontSize: TypeScale.body, color: color ?? c.text),
        ),
      );

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.lg, Space.md, Space.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final e in allowedReactions)
                    DevPressable(
                      onTap: () => run(() => a.onReact(e)),
                      semanticLabel: 'react $e',
                      builder: (context, s) => AnimatedScale(
                        scale: s.pressed ? 0.85 : (s.active ? 1.15 : 1),
                        duration: Motion.of(context, Motion.fast),
                        curve: Motion.pop,
                        child: Container(
                          width: 46,
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.bg,
                            borderRadius: BorderRadius.circular(Radii.md),
                            border: Border.all(color: c.line),
                          ),
                          child: Text(
                            e,
                            style: TextStyle(
                              fontSize: e == 'LGTM' ? TypeScale.caption : TypeScale.title,
                              fontWeight: FontWeight.w800,
                              color: c.accent,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: Space.md),
              if (a.onReply != null) item('reply', a.onReply!),
              item('copy', a.onCopy),
              if (a.onHistory != null) item('view edit history', a.onHistory!),
              if (a.onEdit != null) item('edit', a.onEdit!),
              if (a.onDelete != null) item('delete', a.onDelete!, color: c.danger),
            ],
          ),
        ),
      );
    },
  );
}

/// `git log -p` for one message: every edit shown as a coloured line diff.
class EditHistoryDialog extends StatelessWidget {
  const EditHistoryDialog({super.key, required this.message});
  final Message message;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    // Version 0 is the original (sent at createdAt); version k became current when edits[k-1] was replaced.
    final e = message.edits;
    final versions = [
      for (var k = 0; k <= e.length; k++)
        (k < e.length ? e[k].text : message.text, k == 0 ? message.createdAt : e[k - 1].at),
    ];
    final style = TextStyle(fontSize: TypeScale.small, height: 1.5, color: c.text);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(Space.lg),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 560),
        child: DevWindow(
          title: 'git log -p message',
          padding: EdgeInsets.zero,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(Space.lg),
              children: [
                for (var i = versions.length - 1; i >= 1; i--) ...[
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(fontSize: TypeScale.small),
                      children: [
                        TextSpan(
                          text: 'edit $i',
                          style: TextStyle(color: c.string, fontWeight: FontWeight.w700),
                        ),
                        TextSpan(
                          text: '  ${dayLabel(versions[i].$2).split(' ').first} ${clock(versions[i].$2)}',
                          style: TextStyle(color: c.comment),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.xs),
                  for (final l in diffLines(versions[i - 1].$1, versions[i].$1))
                    Container(
                      width: double.infinity,
                      color: switch (l.op) {
                        DiffOp.removed => c.danger.withValues(alpha: 0.12),
                        DiffOp.added => c.accent.withValues(alpha: 0.12),
                        DiffOp.same => null,
                      },
                      padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 1),
                      child: Text(
                        '${switch (l.op) {
                          DiffOp.removed => '-',
                          DiffOp.added => '+',
                          DiffOp.same => ' ',
                        }} ${l.text}',
                        style: style.copyWith(
                          color: switch (l.op) {
                            DiffOp.removed => c.danger,
                            DiffOp.added => c.accent,
                            DiffOp.same => c.muted,
                          },
                        ),
                      ),
                    ),
                  const SizedBox(height: Space.lg),
                ],
                Text(
                  'original  ${clock(versions.first.$2)}',
                  style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                ),
                const SizedBox(height: Space.xs),
                Text(versions.first.$1, style: style.copyWith(color: c.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
