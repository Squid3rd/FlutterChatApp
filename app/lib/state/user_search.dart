import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../services/api_client.dart';
import 'chat_store.dart';

/// Debounced people search behind a text field. Results and errors only ever belong to the current query.
class UserSearch extends ChangeNotifier {
  UserSearch(this._store, {String initial = ''})
    : _query = initial.trim(),
      input = TextEditingController.fromValue(
        TextEditingValue(
          text: initial,
          selection: TextSelection.collapsed(offset: initial.length),
        ),
      ) {
    input.addListener(_onInput);
    _run();
  }

  /// The backend finds nobody for shorter queries.
  static const minQueryLength = 2;
  static const _debounceTime = Duration(milliseconds: 250);

  final ChatStore _store;
  final TextEditingController input;
  String _query;
  Timer? _debounce;
  ({String query, List<User> users})? _found;
  ({String query, String message})? _failed;
  bool _disposed = false;

  String get query => _query;

  /// Matches for [query], or null while they are still loading.
  List<User>? get results => _found?.query == _query ? _found!.users : null;
  String? get error => _failed?.query == _query ? _failed!.message : null;

  void _onInput() {
    final q = input.text.trim();
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    _debounce = Timer(_debounceTime, _run);
    notifyListeners();
  }

  /// Searches the current query again.
  Future<void> retry() {
    _failed = null;
    notifyListeners();
    return _run();
  }

  Future<void> _run() async {
    final q = _query;
    try {
      final users = await _store.searchUsers(q);
      if (_disposed || q != _query) return;
      _found = (query: q, users: users);
      _failed = null;
    } catch (e) {
      if (_disposed || q != _query) return;
      _failed = (query: q, message: e is ApiException ? e.message : genericError);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    input.dispose();
    super.dispose();
  }
}
