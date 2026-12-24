import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import '../services/api_client.dart';

/// Holds who is logged in and persists the token between launches.
class Session extends ChangeNotifier {
  Session(this.api);

  static const _tokenKey = 'auth_token';

  final ApiClient api;
  User? me;
  String? get token => api.token;
  bool get isLoggedIn => me != null && api.token != null;

  /// Restores a saved token and validates it against the backend.
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_tokenKey);
    if (saved == null) return;
    api.token = saved;
    try {
      me = await api.me();
    } on ApiException catch (e) {
      // Only drop the token when the server rejected it; keep it if we're just offline.
      if (e.statusCode == 401) {
        api.token = null;
        await prefs.remove(_tokenKey);
      } else {
        api.token = null;
      }
    }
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
    api.token = token;
    me = user;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    notifyListeners();
  }

  Future<void> logout() async {
    api.token = null;
    me = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    notifyListeners();
  }
}
