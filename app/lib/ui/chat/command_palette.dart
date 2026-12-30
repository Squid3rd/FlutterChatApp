import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/design.dart';
import 'composer.dart' show hasHardwareKeyboard;

/// The palette shortcut as printed on the key: ⌘K on a Mac, Ctrl+K elsewhere.
String get paletteShortcutLabel => defaultTargetPlatform == TargetPlatform.macOS ? '⌘ K' : 'Ctrl K';

/// Ctrl+K and Cmd+K, for a [CallbackShortcuts] that opens a palette.
const paletteActivators = [
  SingleActivator(LogicalKeyboardKey.keyK, control: true),
  SingleActivator(LogicalKeyboardKey.keyK, meta: true),
];

/// One row of a [CommandPalette].
class PaletteEntry {
  const PaletteEntry({required this.label, required this.kind, required this.onSelect, this.detail});

  /// What the row does, CLI style: `/shrug [text]`, `copy last message`.
  final String label;

  /// A short group tag shown at the end of the row: `command`, `message`, `chat`.
  final String kind;

  /// A Thai explanation or a preview, matched by the search too.
  final String? detail;

  /// Runs after the palette has closed, so it may move focus or navigate.
  final VoidCallback onSelect;

  bool matches(String query) =>
      query.isEmpty || '$label ${detail ?? ''} $kind'.toLowerCase().contains(query.toLowerCase());
}

/// Opens a [CommandPalette] as a bottom sheet and runs the entry the user picks, if any.
Future<void> showCommandPalette(
  BuildContext context, {
  required String title,
  required List<PaletteEntry> entries,
}) async {
  final pick = await showModalBottomSheet<PaletteEntry>(
    context: context,
    isScrollControlled: true,
    builder: (_) => CommandPalette(title: title, entries: entries),
  );
  pick?.onSelect();
}

/// A searchable list of actions. Arrow keys move, Enter picks, Esc closes. Pops the picked [PaletteEntry].
class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.title, required this.entries});
  final String title;
  final List<PaletteEntry> entries;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _query = TextEditingController();
  late List<PaletteEntry> _shown = widget.entries;
  int _sel = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(_filter);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _filter() {
    final q = _query.text.trim();
    setState(() {
      _shown = [
        for (final e in widget.entries)
          if (e.matches(q)) e,
      ];
      _sel = 0;
    });
  }

  void _move(int delta) {
    if (_shown.isNotEmpty) setState(() => _sel = (_sel + delta) % _shown.length);
  }

  void _pick() {
    if (_shown.isNotEmpty) Navigator.pop(context, _shown[_sel.clamp(0, _shown.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, Space.md),
              child: Row(
                children: [
                  Expanded(
                    child: CommentLabel(
                      widget.title,
                      trailing: hasHardwareKeyboard ? '↑↓ เลือก · ⏎ ทำ · esc ปิด' : null,
                    ),
                  ),
                  IconButton(
                    tooltip: 'ปิด',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, size: 18, color: c.comment),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.lg),
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
                },
                child: DevField(
                  controller: _query,
                  prompt: '>',
                  hint: 'ค้นหาคำสั่ง แชท หรือสิ่งที่ทำกับข้อความ',
                  autofocus: true,
                  textInputAction: TextInputAction.go,
                  keepFocusOnSubmit: true,
                  onSubmitted: (_) => _pick(),
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            Expanded(
              child: _shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(Space.lg),
                      child: Text(
                        'ไม่พบสิ่งที่ตรงกับ "${_query.text.trim()}" ลองคำอื่น',
                        style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.sm, Space.xl),
                      itemCount: _shown.length,
                      itemBuilder: (context, i) => _EntryRow(
                        entry: _shown[i],
                        selected: i == _sel,
                        onTap: () => Navigator.pop(context, _shown[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.selected, required this.onTap});
  final PaletteEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final detail = entry.detail;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.fast),
      decoration: BoxDecoration(
        color: selected ? c.panelHi : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: DevRow(
        onTap: onTap,
        semanticLabel: detail == null ? entry.label : '${entry.label}, $detail',
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: TypeScale.body, fontWeight: FontWeight.w700, color: c.text),
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: TypeScale.small, color: c.comment),
                    ),
                ],
              ),
            ),
            const SizedBox(width: Space.sm),
            Text(
              entry.kind,
              style: TextStyle(fontSize: TypeScale.caption, color: c.comment),
            ),
            if (selected) ...[const SizedBox(width: Space.sm), const Kbd('⏎')],
          ],
        ),
      ),
    );
  }
}
