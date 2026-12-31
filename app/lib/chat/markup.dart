// Pure-Dart helpers for message markup: fenced code, inline styles, syntax tokens, previews and diffs.
// No Flutter imports, so all of it is unit-testable.

// ---------- blocks ----------

sealed class Block {}

class TextBlock extends Block {
  TextBlock(this.text);
  final String text;
}

class CodeBlock extends Block {
  CodeBlock(this.lang, this.code);
  final String lang;
  final String code;
}

final _fence = RegExp(r'```([\w+#.-]*)[ \t]*\n?([\s\S]*?)(?:```|$)');

/// Splits a message into text and ```fenced``` code blocks. An unterminated fence runs to the end.
List<Block> parseBlocks(String text) {
  final out = <Block>[];
  var pos = 0;
  for (final m in _fence.allMatches(text)) {
    if (m.start > pos) _addText(out, text.substring(pos, m.start));
    out.add(CodeBlock(m.group(1)!.toLowerCase(), m.group(2)!.replaceAll(RegExp(r'\n$'), '')));
    pos = m.end;
  }
  if (pos < text.length) _addText(out, text.substring(pos));
  return out;
}

void _addText(List<Block> out, String s) {
  final trimmed = s.replaceAll(RegExp(r'^\n+|\n+$'), '');
  if (trimmed.isNotEmpty) out.add(TextBlock(trimmed));
}

/// True when [text] has a fence, closed or not.
bool hasCodeFence(String text) => text.contains('```');

/// True for text that spans lines but has no fence: likely pasted code.
bool looksLikeUnfencedCode(String text) => text.trim().contains('\n') && !hasCodeFence(text);

/// Puts [text] in a code block, unchanged. [cursor] moves along with it (negative means the end).
({String text, int cursor}) wrapAsCode(String text, int cursor) {
  const open = '```\n';
  return (text: '$open$text\n```', cursor: open.length + (cursor < 0 ? text.length : cursor));
}

// ---------- inline ----------

enum InlineKind { plain, code, bold, strike, link }

class InlinePart {
  InlinePart(this.kind, this.text);
  final InlineKind kind;
  final String text;
}

final _inline = RegExp(r'`([^`\n]+)`|\*\*([^*\n]+)\*\*|~~([^~\n]+)~~|(https?://[^\s<>()]+[^\s<>().,!?;:])');

/// Splits text into `code`, **bold**, ~~strike~~, links and plain runs.
List<InlinePart> parseInline(String text) {
  final out = <InlinePart>[];
  var pos = 0;
  for (final m in _inline.allMatches(text)) {
    if (m.start > pos) out.add(InlinePart(InlineKind.plain, text.substring(pos, m.start)));
    if (m.group(1) != null) {
      out.add(InlinePart(InlineKind.code, m.group(1)!));
    } else if (m.group(2) != null) {
      out.add(InlinePart(InlineKind.bold, m.group(2)!));
    } else if (m.group(3) != null) {
      out.add(InlinePart(InlineKind.strike, m.group(3)!));
    } else {
      out.add(InlinePart(InlineKind.link, m.group(4)!));
    }
    pos = m.end;
  }
  if (pos < text.length) out.add(InlinePart(InlineKind.plain, text.substring(pos)));
  return out;
}

/// True when the message is a single block of text with no markup (eligible for the typewriter effect).
bool isPlain(String text) {
  final blocks = parseBlocks(text);
  return blocks.length == 1 &&
      blocks.first is TextBlock &&
      parseInline((blocks.first as TextBlock).text).every((p) => p.kind == InlineKind.plain);
}

// ---------- previews ----------

/// One-line, markup-free version of a message for the conversation list.
String previewText(String text) {
  if (text.startsWith('/me ')) return '* ${text.substring(4)}';
  final s = text
      .replaceAllMapped(_fence, (m) => m.group(1)!.isEmpty ? '[code]' : '[${m.group(1)} code]')
      .replaceAllMapped(_inline, (m) => m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4)!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return s;
}

/// [previewText] for a quote, whose text may be cut in the middle of a code block.
String quotePreview(String text) => previewText('```'.allMatches(text).length.isOdd ? '$text\n```' : text);

// ---------- syntax highlighting ----------

enum TokenKind { plain, keyword, string, number, comment, func, type }

class Token {
  Token(this.kind, this.text);
  final TokenKind kind;
  final String text;
}

const _keywords = {
  // A union across common languages; good enough for chat snippets.
  'if', 'else', 'for', 'while', 'do', 'switch', 'case', 'default', 'break', 'continue', 'return', 'goto',
  'func', 'function', 'fn', 'def', 'class', 'struct', 'interface', 'type', 'enum', 'trait', 'impl', 'mixin',
  'const', 'let', 'var', 'val', 'final', 'static', 'late', 'required', 'public', 'private', 'protected', 'pub',
  'mut', 'import', 'from', 'export', 'package', 'use', 'mod', 'go', 'defer', 'select', 'chan', 'map', 'range',
  'async', 'await', 'yield', 'try', 'catch', 'except', 'finally', 'throw', 'throws', 'raise', 'new', 'this',
  'self', 'super', 'null', 'nil', 'None', 'true', 'false', 'True', 'False', 'void', 'in', 'is', 'not', 'and',
  'or', 'as', 'with', 'lambda', 'pass', 'match', 'where', 'extends', 'implements', 'override', 'elif', 'then',
  'fi', 'echo', 'sudo', 'SELECT', 'FROM', 'WHERE', 'INSERT', 'UPDATE', 'DELETE', 'JOIN', 'ORDER', 'BY',
};

const _hashCommentLangs = {'py', 'python', 'sh', 'bash', 'shell', 'zsh', 'yaml', 'yml', 'rb', 'ruby', 'toml'};

final _tokenBase =
    r'(?<comment>//[^\n]*|/\*[\s\S]*?\*/)'
    r'|(?<string>"(?:\\.|[^"\\\n])*"|'
    r"'(?:\\.|[^'\\\n])*'"
    r'|`[^`]*`)'
    r'|(?<number>\b0x[0-9a-fA-F]+\b|\b\d+(?:\.\d+)?\b)'
    r'|(?<word>[A-Za-z_]\w*)';
final _tokensC = RegExp(_tokenBase);
final _tokensHash = RegExp(r'(?<hash>#[^\n]*)|' + _tokenBase);

/// Tokenises [code] for highlighting. Heuristic and language-agnostic on purpose.
List<Token> highlight(String code, String lang) {
  final re = _hashCommentLangs.contains(lang) ? _tokensHash : _tokensC;
  final out = <Token>[];
  var pos = 0;
  for (final m in re.allMatches(code)) {
    if (m.start > pos) out.add(Token(TokenKind.plain, code.substring(pos, m.start)));
    final text = m.group(0)!;
    final kind = switch (m) {
      _ when _group(m, 'hash') != null || m.namedGroup('comment') != null => TokenKind.comment,
      _ when m.namedGroup('string') != null => TokenKind.string,
      _ when m.namedGroup('number') != null => TokenKind.number,
      _ when _keywords.contains(text) => TokenKind.keyword,
      _ when RegExp(r'^\s*\(').hasMatch(code.substring(m.end)) => TokenKind.func,
      _ when text[0].toUpperCase() == text[0] && text[0] != '_' => TokenKind.type,
      _ => TokenKind.plain,
    };
    out.add(Token(kind, text));
    pos = m.end;
  }
  if (pos < code.length) out.add(Token(TokenKind.plain, code.substring(pos)));
  return out;
}

String? _group(RegExpMatch m, String name) => m.groupNames.contains(name) ? m.namedGroup(name) : null;

// ---------- diff ----------

enum DiffOp { same, removed, added }

class DiffLine {
  DiffLine(this.op, this.text);
  final DiffOp op;
  final String text;
}

/// Line diff via longest common subsequence. Messages are short, so O(n·m) is fine.
List<DiffLine> diffLines(String before, String after) {
  final a = before.split('\n'), b = after.split('\n');
  final lcs = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] > lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final out = <DiffLine>[];
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      out.add(DiffLine(DiffOp.same, a[i]));
      i++;
      j++;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      out.add(DiffLine(DiffOp.removed, a[i++]));
    } else {
      out.add(DiffLine(DiffOp.added, b[j++]));
    }
  }
  while (i < a.length) {
    out.add(DiffLine(DiffOp.removed, a[i++]));
  }
  while (j < b.length) {
    out.add(DiffLine(DiffOp.added, b[j++]));
  }
  return out;
}
