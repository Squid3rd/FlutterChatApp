import 'package:intl/intl.dart';

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

String clock(DateTime t) => DateFormat.Hm().format(t);

/// Compact time for the conversation list.
String listTime(DateTime t) {
  final now = DateTime.now();
  if (_sameDay(t, now)) return clock(t);
  if (_sameDay(t, now.subtract(const Duration(days: 1)))) return 'เมื่อวาน';
  if (now.difference(t).inDays < 7) return DateFormat.E('th').format(t);
  return DateFormat('d MMM', 'th').format(t);
}

/// Label for the date separators inside a chat.
String dayLabel(DateTime t) {
  final now = DateTime.now();
  final iso = DateFormat('yyyy-MM-dd').format(t);
  if (_sameDay(t, now)) return '$iso · วันนี้';
  if (_sameDay(t, now.subtract(const Duration(days: 1)))) return '$iso · เมื่อวาน';
  return '$iso · ${DateFormat.EEEE('th').format(t)}';
}

String lastSeen(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'ใช้งานเมื่อสักครู่';
  if (d.inMinutes < 60) return 'ใช้งานเมื่อ ${d.inMinutes} นาทีที่แล้ว';
  if (d.inHours < 24) return 'ใช้งานเมื่อ ${d.inHours} ชั่วโมงที่แล้ว';
  if (d.inDays == 1) return 'ใช้งานเมื่อวาน';
  return 'ใช้งานเมื่อ ${DateFormat('d MMM', 'th').format(t)}';
}

bool sameDay(DateTime a, DateTime b) => _sameDay(a, b);
