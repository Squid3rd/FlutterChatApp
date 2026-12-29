import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which one-time tips a user has already seen on this device.
/// Storage is best effort: when it fails, tips are only remembered until the app closes.
class Tips extends ChangeNotifier {
  Tips(String userId) : _key = 'tips_seen_v1_$userId';

  static const messageActions = 'message_actions';
  static const sendCode = 'send_code';
  static const all = {messageActions, sendCode};

  final String _key;
  final _seen = <String>{};
  Future<void>? _loading;
  bool _loaded = false;
  bool _disposed = false;

  /// False until [load] finishes, so a tip that was already seen never flashes up.
  bool shouldShow(String id) => _loaded && !_seen.contains(id);

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _seen.addAll(prefs.getStringList(_key) ?? const []);
    } catch (e) {
      debugPrint('tips: load failed: $e');
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  Future<void> markSeen(String id) => _update(() => _seen.add(id));

  Future<void> hideAll() => _update(() => _seen.addAll(all));

  Future<void> showAgain() async {
    await load(); // otherwise a pending load would bring the old ids back
    await _update(_seen.clear);
  }

  Future<void> _update(void Function() change) async {
    final before = _seen.length;
    change();
    if (_seen.length == before) return;
    if (!_disposed) notifyListeners();
    await load(); // merge what was stored before overwriting it
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_seen.isEmpty) {
        await prefs.remove(_key);
      } else {
        await prefs.setStringList(_key, _seen.toList());
      }
    } catch (e) {
      debugPrint('tips: save failed: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
