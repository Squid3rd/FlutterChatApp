import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../chat/markup.dart';
import '../../design/design.dart';

/// Parsed markup by message text. A message's text changes only when it is edited, so the text is the exact key
/// (an id + editedAt key would also be stale-free, but would miss identical texts). Parsing runs in `build`, and the
/// chat log rebuilds often, so without this every visible message was re-parsed on each store change.
final _parsedByText = _Lru<String, List<(Block, List<InlinePart>?)>>(256);

/// Highlighted code by `(lang, code)`, for the same reason.
final _highlighted = _Lru<(String, String), List<Token>>(64);

List<(Block, List<InlinePart>?)> _parse(String text) => _parsedByText.putIfAbsent(
  text,
  () => [
    for (final b in parseBlocks(text))
      (
        b,
        switch (b) {
          TextBlock(:final text) => parseInline(text),
          CodeBlock() => null,
        },
      ),
  ],
);

/// Renders a message with markup: ```code blocks```, `inline code`, **bold**, ~~strike~~ and links.
/// Plain messages that just arrived get the typewriter effect.
class RichMessage extends StatefulWidget {
  const RichMessage(this.text, {super.key, required this.style, this.animate = false});
  final String text;
  final TextStyle style;
  final bool animate;

  @override
  State<RichMessage> createState() => _RichMessageState();
}

class _RichMessageState extends State<RichMessage> {
  final _recognizers = <TapGestureRecognizer>[];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  TapGestureRecognizer _tap(VoidCallback onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(r);
    return r;
  }

  void _copyLink(String url) {
    Clipboard.setData(ClipboardData(text: url));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('copied: $url'), duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    if (isPlain(widget.text)) {
      return widget.animate ? Typewriter(widget.text, style: widget.style) : Text(widget.text, style: widget.style);
    }
    _disposeRecognizers();
    final c = context.dev;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (block, inline) in _parse(widget.text))
          switch (block) {
            CodeBlock(:final lang, :final code) => CodeBlockView(lang: lang, code: code),
            TextBlock() => Text.rich(
              TextSpan(
                style: widget.style,
                children: [
                  for (final p in inline!)
                    switch (p.kind) {
                      InlineKind.plain => TextSpan(text: p.text),
                      InlineKind.code => TextSpan(
                        text: ' ${p.text} ',
                        style: TextStyle(color: c.func, backgroundColor: c.panelHi),
                      ),
                      InlineKind.bold => TextSpan(
                        text: p.text,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      InlineKind.strike => TextSpan(
                        text: p.text,
                        style: TextStyle(decoration: TextDecoration.lineThrough, color: c.comment),
                      ),
                      InlineKind.link => TextSpan(
                        text: p.text,
                        style: TextStyle(
                          color: c.keyword,
                          decoration: TextDecoration.underline,
                          decorationColor: c.keyword,
                        ),
                        mouseCursor: SystemMouseCursors.click,
                        recognizer: _tap(() => _copyLink(p.text)),
                      ),
                    },
                ],
              ),
            ),
          },
      ],
    );
  }
}

/// A fenced code block: language tag, copy button, line numbers and syntax colours.
class CodeBlockView extends StatefulWidget {
  const CodeBlockView({super.key, required this.lang, required this.code});
  final String lang;
  final String code;

  @override
  State<CodeBlockView> createState() => _CodeBlockViewState();
}

class _CodeBlockViewState extends State<CodeBlockView> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.code));
    HapticFeedback.selectionClick();
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final style = TextStyle(fontSize: TypeScale.small, height: 1.55, color: c.text);
    // Tabs render as a single space in Flutter text; expand them for display (copy keeps the original).
    final code = widget.code.replaceAll('\t', '    ');
    final lines = code.split('\n').length;
    Color colorOf(TokenKind k) => switch (k) {
      TokenKind.keyword => c.keyword,
      TokenKind.string => c.string,
      TokenKind.number || TokenKind.type => c.number,
      TokenKind.comment => c.comment,
      TokenKind.func => c.func,
      TokenKind.plain => c.text,
    };

    return Container(
      margin: const EdgeInsets.symmetric(vertical: Space.xs),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: c.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.xs, Space.xs),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.line)),
            ),
            child: Row(
              children: [
                Text(
                  widget.lang.isEmpty ? 'code' : widget.lang,
                  style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
                ),
                const Spacer(),
                DevPressable(
                  onTap: _copy,
                  semanticLabel: 'คัดลอกโค้ด',
                  builder: (context, s) => AnimatedContainer(
                    duration: Motion.of(context, Motion.fast),
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 3),
                    decoration: BoxDecoration(
                      color: s.active ? c.panelHi : Colors.transparent,
                      borderRadius: BorderRadius.circular(Radii.sm),
                    ),
                    child: AnimatedSwitcher(
                      duration: Motion.of(context, Motion.fast),
                      child: Text(
                        _copied ? '✓ copied' : 'copy',
                        key: ValueKey(_copied),
                        style: TextStyle(fontSize: TypeScale.caption, color: _copied ? c.accent : c.muted),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(Space.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [for (var i = 1; i <= lines; i++) '$i'].join('\n'),
                  textAlign: TextAlign.right,
                  style: style.copyWith(color: c.comment.withValues(alpha: 0.6)),
                ),
                const SizedBox(width: Space.md),
                Text.rich(
                  TextSpan(
                    style: style,
                    children: [
                      for (final t in _highlighted.putIfAbsent((widget.lang, code), () => highlight(code, widget.lang)))
                        TextSpan(
                          text: t.text,
                          style: TextStyle(
                            color: colorOf(t.kind),
                            fontStyle: t.kind == TokenKind.comment ? FontStyle.italic : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A small least-recently-used cache, so memory stays bounded however long the chat.
class _Lru<K, V extends Object> {
  _Lru(this.capacity);
  final int capacity;
  final _entries = <K, V>{}; // insertion order = least recently used first

  V putIfAbsent(K key, V Function() compute) {
    final hit = _entries.remove(key);
    final value = hit ?? compute();
    _entries[key] = value;
    if (_entries.length > capacity) _entries.remove(_entries.keys.first);
    return value;
  }
}
