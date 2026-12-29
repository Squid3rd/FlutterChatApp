import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../state/user_search.dart';

/// Everything a people search shows when it has no matches to list: how to search, loading, no match, error.
class PeopleSearchNote extends StatelessWidget {
  const PeopleSearchNote({super.key, required this.search});
  final UserSearch search;

  @override
  Widget build(BuildContext context) {
    final error = search.error;
    final results = search.results;
    if (error != null) {
      return TerminalNote(
        command: 'who',
        error: error,
        action: RetryButton(onRetry: search.retry),
      );
    }
    if (results == null) return const Center(child: BrailleSpinner());
    if (results.isNotEmpty) return const SizedBox.shrink();
    return TerminalNote(
      command: 'who',
      lines: search.query.characters.length < UserSearch.minQueryLength
          ? const ['พิมพ์ชื่อเพื่อนอย่างน้อย 2 ตัวอักษร หรืออีเมลเต็ม', 'เพื่อนต้องมีบัญชี Aurora ก่อน']
          : ['ไม่พบ "${search.query}" ลองใช้อีเมลเต็ม หรือสร้างกลุ่มแล้วส่งลิงก์เชิญ'],
    );
  }
}
