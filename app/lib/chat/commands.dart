// Slash commands for the composer. Pure Dart: the UI decides what to do with each result.

import 'dart:math';

class SlashCommand {
  const SlashCommand(this.name, this.description, {this.args = ''});
  final String name;
  final String args;
  final String description;

  bool get takesArgs => args.isNotEmpty;
}

const slashCommands = [
  SlashCommand('help', 'แสดงคำสั่งทั้งหมด'),
  SlashCommand('me', 'ส่งข้อความแบบท่าทาง', args: '<action>'),
  SlashCommand('code', 'แทรก code block', args: '[lang]'),
  SlashCommand('shrug', 'ต่อท้ายด้วย ¯\\_(ツ)_/¯', args: '[text]'),
  SlashCommand('tableflip', 'คว่ำโต๊ะ (╯°□°)╯︵ ┻━┻', args: '[text]'),
  SlashCommand('unflip', 'ตั้งโต๊ะคืน ┬─┬ノ( º _ ºノ)'),
  SlashCommand('flip', 'โยนเหรียญ'),
  SlashCommand('roll', 'ทอยลูกเต๋า เช่น /roll 20', args: '[sides]'),
  SlashCommand('lgtm', 'Looks good to me, ship it'),
  SlashCommand('theme', 'สลับไปชุดสีถัดไป'),
];

/// Commands whose name starts with what's typed after `/`. Empty when the input isn't a command prefix.
List<SlashCommand> suggestCommands(String input) {
  if (!input.startsWith('/') || input.contains(' ') || input.contains('\n')) return const [];
  final q = input.substring(1).toLowerCase();
  return slashCommands.where((c) => c.name.startsWith(q)).toList();
}

sealed class CommandResult {}

/// Send this text as a message.
class SendText extends CommandResult {
  SendText(this.text);
  final String text;
}

/// Put this text in the composer, with the cursor at [cursor].
class InsertText extends CommandResult {
  InsertText(this.text, this.cursor);
  final String text;
  final int cursor;
}

/// Show a local-only line in the log (never sent).
class SystemLine extends CommandResult {
  SystemLine(this.text);
  final String text;
}

/// Switch the app to the next colour palette (never sent).
class CycleTheme extends CommandResult {}

/// Not a command: send the input as typed.
class NotACommand extends CommandResult {}

CommandResult runCommand(String input, {required String handle, Random? random}) {
  final text = input.trim();
  final rng = random ?? Random();

  // A few easter eggs, because this is a chat for programmers.
  if (RegExp(r'^sudo\s').hasMatch(text)) {
    return SystemLine('$handle is not in the sudoers file. This incident will be reported.');
  }
  if (RegExp(r'^rm\s+-rf\s+/\S*$').hasMatch(text)) return SystemLine('nice try. 🙂');
  if (text == ':q' || text == ':wq' || text == ':q!') {
    return SystemLine("you can't quit vim… I mean, chat. กด ‹ เพื่อกลับ");
  }

  if (!text.startsWith('/')) return NotACommand();
  final space = text.indexOf(RegExp(r'\s'));
  final name = (space < 0 ? text.substring(1) : text.substring(1, space)).toLowerCase();
  final arg = space < 0 ? '' : text.substring(space).trim();
  // "/usr/bin" or "/home/me" is a path, not a command.
  if (name.contains('/') || name.isEmpty) return NotACommand();

  switch (name) {
    case 'help':
      return SystemLine(
        [
          'กดค้างหรือชี้ที่ข้อความเพื่อแก้ไข ลบ react',
          'available commands:',
          for (final c in slashCommands) '  /${c.name} ${c.args}'.padRight(24) + c.description,
        ].join('\n'),
      );
    case 'me':
      return arg.isEmpty ? SystemLine('usage: /me <action>') : SendText('/me $arg');
    case 'code':
      final fence = '```$arg\n';
      return InsertText('$fence\n```', fence.length);
    case 'shrug':
      return SendText('$arg ¯\\_(ツ)_/¯'.trim());
    case 'tableflip':
      return SendText('$arg (╯°□°)╯︵ ┻━┻'.trim());
    case 'unflip':
      return SendText('┬─┬ノ( º _ ºノ)');
    case 'flip':
      return SendText('🪙 flip → **${rng.nextBool() ? 'heads' : 'tails'}**');
    case 'roll':
      final sides = int.tryParse(arg) ?? 6;
      if (sides < 2 || sides > 1000) return SystemLine('usage: /roll [2-1000]');
      return SendText('🎲 roll d$sides → **${rng.nextInt(sides) + 1}**');
    case 'lgtm':
      return SendText('LGTM ✅ ship it 🚀');
    case 'theme':
      return CycleTheme();
    default:
      return SystemLine('command not found: /$name — พิมพ์ /help เพื่อดูคำสั่ง');
  }
}
