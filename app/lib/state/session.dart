import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import '../services/api_client.dart';

/// Where checking the saved login stands. [offline] means a token is saved but the server gave no verdict on it.
enum LaunchPhase { restoring, offline, retrying, done }

/// Holds who is logged in and persists the token between launches.
class Session extends ChangeNotifier {
  Session(this.api);

  static const _tokenKey = 'auth_token';

  final ApiClient api;
  User? me;
  LaunchPhase get launch => _launch;
  LaunchPhase _launch = LaunchPhase.done;

  /// Bumped by login and logout, so a restore still in flight knows its answer is outdated.
  int _epoch = 0;

  String? get token => api.token;
  bool get isLoggedIn => me != null && api.token != null;

  /// Restores a saved token and validates it against the backend. Call again to retry when [LaunchPhase.offline].
  Future<void> restore() async {
    if (isLoggedIn || _launch == LaunchPhase.restoring || _launch == LaunchPhase.retrying) return;
    final epoch = _epoch;
    _launch = _launch == LaunchPhase.offline ? LaunchPhase.retrying : LaunchPhase.restoring;
    notifyListeners();

    var next = LaunchPhase.done;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _epoch) return;
      final saved = prefs.getString(_tokenKey);
      if (saved != null) {
        api.token = saved;
        final user = await api.me();
        if (epoch != _epoch) return;
        me = user;
      }
    } catch (e) {
      if (epoch != _epoch) return;
      api.token = null;
      // Only drop the token when the server rejected it; anything else says nothing about the login.
      if (e is ApiException && e.statusCode == 401) {
        await _forgetToken();
        if (epoch != _epoch) return;
      } else {
        next = LaunchPhase.offline;
      }
    }
    _launch = next;
    notifyListeners();
  }

  Future<void> login(String email, String password) async {
    final (token, user) = await api.login(email, password);
    await _set(token, user);
  }

  Future<void> register(String name, String email, String password) async {
    final (token, user) = await api.register(name, email, password);
    await _set(token, user);
  }

  Future<void> _set(String token, User user) async {
    _epoch++;
    _launch = LaunchPhase.done;
    api.token = token;
    me = user;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    notifyListeners();
  }

  Future<void> logout() async {
    _epoch++;
    _launch = LaunchPhase.done;
    api.token = null;
    me = null;
    await _forgetToken();
    notifyListeners();
  }

  Future<void> _forgetToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
  }
}
