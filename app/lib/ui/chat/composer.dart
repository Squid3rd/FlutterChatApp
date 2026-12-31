import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../chat/commands.dart';
import '../../design/design.dart';
import 'command_palette.dart' show paletteShortcutLabel;
import '../../models.dart';
import '../../chat/markup.dart';

/// On the web this is the platform the browser runs on, so phones don't count.
bool get hasHardwareKeyboard =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.linux;

/// The prompt at the bottom of a chat: slash-command completion, edit mode, Enter to send.
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.focus,
    required this.peerHandle,
    required this.onSubmit,
    required this.onTyping,
    this.editing,
    this.savingEdit = false,
    this.onCancelEdit,
    this.replyingTo,
    this.onCancelReply,
    this.onEscape,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final String peerHandle;
  final ValueChanged<String> onSubmit;
  final VoidCallback onTyping;

  /// The message being edited, if any.
  final Message? editing;
  final bool savingEdit;
  final VoidCallback? onCancelEdit;

  /// Shows what the next message answers, if anything. Hidden while editing.
  final Widget? replyingTo;
  final VoidCallback? onCancelReply;

  /// Called for an Esc the composer has no use for. Returns whether it was used.
  final bool Function()? onEscape;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  int _sel = 0;
  String? _dismissedFor; // hide suggestions for this exact input after Esc

  List<SlashCommand> get _suggestions {
    final t = widget.controller.text;
    if (widget.editing != null || t == _dismissedFor) return const [];
    return suggestCommands(t);
  }

  void _complete(SlashCommand cmd) {
    final text = cmd.takesArgs ? '/${cmd.name} ' : '/${cmd.name}';
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _sel = 0);
    if (!cmd.takesArgs) _submit();
  }

  void _submit() {
    final text = widget.controller.text;
    if (text.trim().isEmpty) return;
    widget.onSubmit(text);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final suggestions = _suggestions;
    if (suggestions.isNotEmpty) {
      if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
        setState(() => _sel = (_sel + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) % suggestions.length);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab ||
          ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) &&
              !HardwareKeyboard.instance.isShiftPressed)) {
        final pick = suggestions[_sel.clamp(0, suggestions.length - 1)];
        // Enter on an already-complete command runs it; otherwise complete first.
        if (key != LogicalKeyboardKey.tab && widget.controller.text == '/${pick.name}') {
          _submit();
        } else {
          _complete(pick);
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        setState(() => _dismissedFor = widget.controller.text);
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape && widget.editing != null) {
      widget.onCancelEdit?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && widget.replyingTo != null) {
      widget.onCancelReply?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && (widget.onEscape?.call() ?? false)) return KeyEventResult.handled;
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _submit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final dur = Motion.of(context, Motion.fast);

    return Container(
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(top: BorderSide(color: c.line)),
      ),
      padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.sm),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.controller,
            builder: (context, value, _) {
              final suggestions = _suggestions;
              final hasText = value.text.trim().isNotEmpty;
              if (_sel >= suggestions.length) _sel = 0;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedSize(
                    duration: dur,
                    curve: Motion.enter,
                    alignment: Alignment.bottomCenter,
                    child: suggestions.isEmpty
                        ? const SizedBox(width: double.infinity)
                        : _Suggestions(items: suggestions, selected: _sel, onPick: _complete),
                  ),
                  AnimatedSize(
                    duration: dur,
                    alignment: Alignment.bottomCenter,
                    child: switch ((widget.editing, widget.replyingTo)) {
                      (final editing?, _) => _Banner(
                        label: '✎ editing ',
                        color: c.string,
                        cancelTooltip: 'ยกเลิกการแก้ไข',
                        onCancel: widget.onCancelEdit,
                        child: Text(
                          previewText(editing.text),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
                        ),
                      ),
                      (null, final quote?) => _Banner(
                        label: 'reply ',
                        color: c.accent,
                        cancelTooltip: 'ยกเลิกการตอบกลับ',
                        onCancel: widget.onCancelReply,
                        child: quote,
                      ),
                      _ => const SizedBox(width: double.infinity),
                    },
                  ),
                  if (widget.editing == null)
                    Text.rich(
                      TextSpan(
                        style: const TextStyle(fontSize: TypeScale.caption),
                        children: [
                          TextSpan(
                            text: 'you@aurora',
                            style: TextStyle(color: c.accent),
                          ),
                          TextSpan(
                            text: ':',
                            style: TextStyle(color: c.comment),
                          ),
                          TextSpan(
                            text: '~/${widget.peerHandle}',
                            style: TextStyle(color: c.keyword),
                          ),
                          TextSpan(
                            text: ' \$',
                            style: TextStyle(color: c.comment),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  const SizedBox(height: Space.xs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Focus(
                          onKeyEvent: _onKey,
                          child: TextField(
                            controller: widget.controller,
                            focusNode: widget.focus,
                            minLines: 1,
                            maxLines: 8,
                            keyboardType: TextInputType.multiline,
                            onChanged: (_) {
                              if (_dismissedFor != null && widget.controller.text != _dismissedFor) {
                                _dismissedFor = null;
                              }
                              if (widget.editing == null) widget.onTyping();
                            },
                            cursorWidth: 8,
                            cursorColor: c.accent,
                            style: TextStyle(fontSize: TypeScale.body, color: c.text, height: 1.4),
                            decoration: InputDecoration(
                              prefixIcon: Padding(
                                padding: const EdgeInsets.only(left: Space.md, right: Space.sm),
                                child: Text(
                                  widget.editing != null ? '✎' : '›',
                                  style: TextStyle(
                                    color: widget.editing != null ? c.string : c.accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                              hintText: 'พิมพ์ข้อความ… หรือ / เพื่อดูคำสั่ง',
                              hintStyle: TextStyle(color: c.comment),
                              filled: true,
                              fillColor: c.bg,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 12),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(Radii.md),
                                borderSide: BorderSide(color: widget.editing != null ? c.string : c.line),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(Radii.md),
                                borderSide: BorderSide(color: widget.editing != null ? c.string : c.accent, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: Space.sm),
                      _SendKey(
                        enabled: hasText && !widget.savingEdit,
                        editing: widget.editing != null,
                        saving: widget.savingEdit,
                        onSend: _submit,
                      ),
                    ],
                  ),
                  if (hasHardwareKeyboard)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Kbd('⏎'),
                          _hint(context, widget.editing != null ? 'save  ' : 'send  '),
                          const Kbd('⇧ ⏎'),
                          _hint(context, 'new line  '),
                          if (widget.editing != null) ...[
                            const Kbd('esc'),
                            _hint(context, 'cancel'),
                          ] else ...[
                            const Kbd('/'),
                            _hint(context, 'commands  '),
                            const Kbd('```'),
                            _hint(context, 'code  '),
                            Kbd(paletteShortcutLabel),
                            _hint(context, 'palette'),
                          ],
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _hint(BuildContext context, String s) => Text(
    s,
    style: TextStyle(fontSize: TypeScale.caption, color: context.dev.comment),
  );
}

class _Suggestions extends StatelessWidget {
  const _Suggestions({required this.items, required this.selected, required this.onPick});
  final List<SlashCommand> items;
  final int selected;
  final ValueChanged<SlashCommand> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Container(
      margin: const EdgeInsets.only(bottom: Space.sm),
      padding: const EdgeInsets.all(Space.xs),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: c.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, cmd) in items.indexed)
            DevPressable(
              onTap: () => onPick(cmd),
              semanticLabel: '/${cmd.name}',
              builder: (context, s) {
                final active = i == selected || s.active;
                return AnimatedContainer(
                  duration: Motion.of(context, Motion.fast),
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 6),
                  decoration: BoxDecoration(
                    color: active ? c.panelHi : Colors.transparent,
                    borderRadius: BorderRadius.circular(Radii.sm),
                  ),
                  child: Row(
                    children: [
                      Text.rich(
                        TextSpan(
                          style: const TextStyle(fontSize: TypeScale.small),
                          children: [
                            TextSpan(
                              text: '/${cmd.name}',
                              style: TextStyle(color: c.accent, fontWeight: FontWeight.w700),
                            ),
                            if (cmd.takesArgs)
                              TextSpan(
                                text: ' ${cmd.args}',
                                style: TextStyle(color: c.comment),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: Space.md),
                      Expanded(
                        child: Text(
                          cmd.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: TypeScale.small, color: c.muted),
                        ),
                      ),
                      if (i == selected && hasHardwareKeyboard) const Kbd('tab'),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Above the input: what is being edited or answered, with a way out.
class _Banner extends StatelessWidget {
  const _Banner({
    required this.label,
    required this.color,
    required this.cancelTooltip,
    required this.onCancel,
    required this.child,
  });
  final String label, cancelTooltip;
  final Color color;
  final Widget child;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: TypeScale.caption, color: color),
          ),
          Expanded(child: child),
          IconButton(
            tooltip: cancelTooltip,
            visualDensity: VisualDensity.compact,
            onPressed: onCancel,
            icon: Icon(Icons.close, size: 16, color: c.comment),
          ),
        ],
      ),
    );
  }
}

/// A key cap that depresses when pressed and lights up when there's something to send.
class _SendKey extends StatelessWidget {
  const _SendKey({required this.enabled, required this.editing, required this.saving, required this.onSend});
  final bool enabled;
  final bool editing;
  final bool saving;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final dur = Motion.of(context, Motion.fast);
    final color = editing ? c.string : c.accent;
    return DevPressable(
      onTap: enabled ? onSend : null,
      semanticLabel: editing ? 'บันทึกการแก้ไข' : 'ส่งข้อความ',
      builder: (context, s) => AnimatedContainer(
        duration: dur,
        width: 46,
        height: 44,
        transform: Matrix4.translationValues(0, s.pressed ? 2 : 0, 0),
        decoration: BoxDecoration(
          color: enabled ? color : c.panelHi,
          borderRadius: BorderRadius.circular(Radii.md),
          // Key depth as a hard shadow; it shrinks when the key is pressed down.
          boxShadow: [
            BoxShadow(
              color: enabled ? Color.lerp(color, Colors.black, 0.4)! : c.line,
              offset: Offset(0, s.pressed ? 1 : 3),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: AnimatedSwitcher(
          duration: dur,
          transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
          child: saving
              ? BrailleSpinner(color: c.string)
              : Text(
                  editing ? '✓' : '⏎',
                  key: ValueKey((enabled, editing)),
                  style: TextStyle(
                    fontSize: TypeScale.title,
                    fontWeight: FontWeight.w700,
                    color: enabled ? c.onAccent : c.comment,
                  ),
                ),
        ),
      ),
    );
  }
}
