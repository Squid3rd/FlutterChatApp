import 'dart:math';

import 'package:aurora_chat/chat/commands.dart';
import 'package:aurora_chat/chat/markup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('quotePreview closes a code block that was cut', () {
    expect(quotePreview('see\n```go\nfunc main() {'), 'see [go code]');
    expect(quotePreview('plain\ntext'), 'plain text');
  });

  group('parseBlocks', () {
    test('splits text and fenced code', () {
      final b = parseBlocks('look:\n```go\nfmt.Println("hi")\n```\nnice');
      expect(b.length, 3);
      expect((b[0] as TextBlock).text, 'look:');
      expect((b[1] as CodeBlock).lang, 'go');
      expect((b[1] as CodeBlock).code, 'fmt.Println("hi")');
      expect((b[2] as TextBlock).text, 'nice');
    });

    test('unterminated fence runs to the end', () {
      final b = parseBlocks('```\nx := 1');
      expect(b.single, isA<CodeBlock>());
      expect((b.single as CodeBlock).code, 'x := 1');
    });

    test('plain text is one block', () {
      expect(isPlain('สวัสดี ครับ'), isTrue);
      expect(isPlain('use `go test`'), isFalse);
      expect(isPlain('```\ncode\n```'), isFalse);
    });
  });

  test('parseInline finds code, bold, strike and links', () {
    final parts = parseInline('run `make` **now** ~~later~~ see https://go.dev/doc.');
    final kinds = parts.where((p) => p.kind != InlineKind.plain).map((p) => (p.kind, p.text)).toList();
    expect(kinds, [
      (InlineKind.code, 'make'),
      (InlineKind.bold, 'now'),
      (InlineKind.strike, 'later'),
      (InlineKind.link, 'https://go.dev/doc'),
    ]);
  });

  test('previewText strips markup', () {
    expect(previewText('see ```dart\nvoid main() {}\n``` ok'), 'see [dart code] ok');
    expect(previewText('**bold** and `x`'), 'bold and x');
    expect(previewText('/me waves'), '* waves');
  });

  test('highlight classifies tokens', () {
    final t = highlight('func main() { return "hi" // done\n}', 'go');
    TokenKind kindOf(String s) => t.firstWhere((x) => x.text == s).kind;
    expect(kindOf('func'), TokenKind.keyword);
    expect(kindOf('main'), TokenKind.func);
    expect(kindOf('"hi"'), TokenKind.string);
    expect(kindOf('// done'), TokenKind.comment);
    expect(highlight('# note', 'py').single.kind, TokenKind.comment);
    expect(t.map((x) => x.text).join(), 'func main() { return "hi" // done\n}');
  });

  test('diffLines marks removed and added lines', () {
    final d = diffLines('a\nb\nc', 'a\nB\nc\nd');
    expect(d.map((l) => '${l.op.name}:${l.text}'), ['same:a', 'removed:b', 'added:B', 'same:c', 'added:d']);
  });

  group('commands', () {
    CommandResult run(String s) => runCommand(s, handle: 'mild', random: Random(1));

    test('suggestions filter by prefix and stop after a space', () {
      expect(suggestCommands('/ro').map((c) => c.name), ['roll']);
      expect(suggestCommands('/').length, slashCommands.length);
      expect(suggestCommands('/roll 6'), isEmpty);
      expect(suggestCommands('hello'), isEmpty);
    });

    test('send-type commands', () {
      expect((run('/shrug ok') as SendText).text, 'ok ¯\\_(ツ)_/¯');
      expect((run('/me waves') as SendText).text, '/me waves');
      expect((run('/roll 20') as SendText).text, startsWith('🎲 roll d20 → **'));
      expect((run('/flip') as SendText).text, anyOf(contains('heads'), contains('tails')));
    });

    test('/code inserts a fence with the cursor inside', () {
      final r = run('/code dart') as InsertText;
      expect(r.text, '```dart\n\n```');
      expect(r.text.substring(0, r.cursor), '```dart\n');
    });

    test('/theme asks for the next palette and sends nothing', () {
      expect(run('/theme'), isA<CycleTheme>());
      expect(run('/THEME'), isA<CycleTheme>());
      expect(suggestCommands('/th').map((c) => c.name), ['theme']);
    });

    test('local-only results and pass-through', () {
      expect(run('/help'), isA<SystemLine>());
      expect(run('/me'), isA<SystemLine>());
      expect((run('/nope') as SystemLine).text, contains('command not found'));
      expect((run('sudo rm -rf /') as SystemLine).text, contains('sudoers'));
      expect(run('/usr/bin is a path'), isA<NotACommand>());
      expect(run('hello'), isA<NotACommand>());
    });
  });
}
