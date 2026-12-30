import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import '../services/api_client.dart';

/// Where checking the saved login stands. [offline] means a token is saved but the server gave no verdict on it.
enum LaunchPhase { restoring, offline, retrying, done }

/// Holds who is logged in and persists the token between launches.
class Session extends ChangeNotifier {
  Session(this.api) {
    api
      ..onSessionEnded = _sessionEnded
      ..onTokenChanged = _storeToken;
  }

  static const _tokenKey = 'auth_token';

  final ApiClient api;
  User? me;

  /// Awaited at the start of every sign-out, before anything changes. The app drops its pushed routes here: they need
  /// the ChatStore, which goes away with the login.
  Future<void> Function()? onSigningOut;
  LaunchPhase get launch => _launch;
  LaunchPhase _launch = LaunchPhase.done;

  /// Bumped by login and logout, so a restore still in flight knows its answer is outdated.
  int _epoch = 0;

  /// Why the last session ended without the user logging out, in Thai, for the login screen.
  String? _notice;

  /// Returns the sign-out reason once, so it shows on the next login screen only.
  String? takeNotice() {
    final notice = _notice;
    _notice = null;
    return notice;
  }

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
    _notice = null;
    api.token = token;
    me = user;
    await _storeToken(token);
    notifyListeners();
  }

  Future<void> _storeToken(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, token);
    } catch (e) {
      // The login still works until the app closes.
      debugPrint('session: token not saved: $e');
    }
  }

  /// The server ended the session (401, revoked socket). [restore] handles its own 401, so only a live login counts.
  void _sessionEnded(String reason) {
    if (!isLoggedIn) return;
    // During logout-all the socket's 4001 may beat the answer; the user asked for this, so no notice.
    if (!_loggingOutAll) _notice = reason;
    logout();
  }

  bool _loggingOutAll = false;

  /// Revokes every session of this account, this device included, then signs out here.
  Future<void> logoutAll() async {
    _loggingOutAll = true;
    try {
      await api.logoutAll();
    } finally {
      _loggingOutAll = false;
    }
    await logout();
  }

  Future<void> logout() async {
    final signingOut = onSigningOut;
    if (signingOut != null) {
      // Without a hook the sign-out stays synchronous. A failing hook must not leave the app signed in with a token
      // the server no longer accepts. The hook never sees the token, so its error can't leak it.
      try {
        await signingOut();
      } catch (e) {
        debugPrint('session: sign-out hook failed: $e');
      }
    }
    _epoch++;
    _launch = LaunchPhase.done;
    api.token = null;
    me = null;
    await _forgetToken();
    notifyListeners();
  }

  Future<void> _forgetToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
    } catch (e) {
      debugPrint('session: token not removed: $e');
    }
  }
}
