import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models.dart';

/// Backend address. Override with `--dart-define=API_URL=http://192.168.1.10:8088`.
String get apiBaseUrl {
  const fromEnv = String.fromEnvironment('API_URL');
  if (fromEnv.isNotEmpty) return fromEnv;
  // The Android emulator reaches the host machine through 10.0.2.2.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:8088';
  }
  return 'http://localhost:8088';
}

const genericError = 'ทำรายการไม่สำเร็จ ลองใหม่อีกครั้ง';

/// Backend error texts (`writeError` in backend/internal/api) in the user's language.
/// Anything missing here, or reworded in the backend, falls back to [genericError].
const _serverErrors = {
  // auth & profile
  'wrong email or password': 'อีเมลหรือรหัสผ่านไม่ถูกต้อง',
  'this email is already registered': 'อีเมลนี้มีบัญชีแล้ว ลอง login แทน',
  'too many attempts, try again in 15 minutes': 'ลองหลายครั้งเกินไป รอ 15 นาทีแล้วลองใหม่',
  'invalid email': 'รูปแบบอีเมลไม่ถูกต้อง ตรวจแล้วลองใหม่',
  'name must be 1-40 characters': 'ชื่อต้องมี 1-40 ตัวอักษร',
  'bio must be at most 140 characters': 'bio ยาวได้ไม่เกิน 140 ตัวอักษร',
  'password must be at least 8 characters': 'รหัสผ่านต้องมีอย่างน้อย 8 ตัวอักษร',
  'new password must be at least 8 characters': 'รหัสใหม่ต้องมีอย่างน้อย 8 ตัวอักษร',
  'password must be at most 72 bytes (a Thai character counts as 3)': _passwordTooLong,
  'new password must be at most 72 bytes (a Thai character counts as 3)': _passwordTooLong,
  'too many open socket tickets, try again shortly': 'เชื่อมต่อถี่เกินไป รอสักครู่แล้วแอปจะลองใหม่เอง',
  'too many sign-ups from this address, try again later': 'สมัครจากเครือข่ายนี้บ่อยเกินไป รอสักพักแล้วลองใหม่',
  'current password is incorrect': 'รหัสผ่านปัจจุบันไม่ถูกต้อง',
  'missing token': _sessionExpired,
  'invalid or expired token': _sessionExpired,
  'user no longer exists': 'ไม่พบบัญชีนี้แล้ว ออกจากระบบแล้ว login ใหม่',
  // chats & messages
  'user not found': 'ไม่พบผู้ใช้นี้แล้ว',
  'conversation not found': 'ไม่พบแชทนี้ หรือคุณไม่ได้อยู่ในแชทนี้แล้ว',
  'message not found': 'ไม่พบข้อความนี้แล้ว',
  'message was deleted': 'ข้อความนี้ถูกลบไปแล้ว',
  'message must be 1-4000 characters': 'ข้อความต้องมี 1-4000 ตัวอักษร',
  'message is empty': 'ข้อความว่างอยู่ พิมพ์ข้อความก่อนส่ง',
  'message is too long': 'ข้อความยาวเกิน 4000 ตัวอักษร แบ่งส่งเป็นหลายข้อความ',
  'the message you replied to was not found': 'ไม่พบข้อความที่จะตอบกลับ',
  'could not save message': 'ส่งข้อความไม่สำเร็จ ลองใหม่อีกครั้ง',
  'message changed meanwhile, try again': 'ข้อความนี้เพิ่งถูกเปลี่ยน ลองใหม่อีกครั้ง',
  'you can only change your own messages': 'แก้หรือลบได้เฉพาะข้อความของคุณเอง',
  // groups & webhooks
  'invite is invalid or was reset': 'ลิงก์เชิญนี้ใช้ไม่ได้แล้ว ขอลิงก์ใหม่จากคนในกลุ่ม',
  'this group is full': 'กลุ่มนี้เต็มแล้ว (50 คน)',
  'group name must be 1-40 characters': 'ชื่อกลุ่มต้องมี 1-40 ตัวอักษร',
  'a group can have at most 50 members': 'กลุ่มมีสมาชิกได้ไม่เกิน 50 คน',
  'some users were not found': 'ไม่พบผู้ใช้บางคน เลือกสมาชิกใหม่อีกครั้ง',
  'only the group owner can do this': 'เฉพาะเจ้าของกลุ่มเท่านั้นที่ทำได้',
  'group changed meanwhile, try again': 'กลุ่มเพิ่งมีการเปลี่ยนแปลง ลองใหม่อีกครั้ง',
  'member not found': 'คนนี้ไม่ได้อยู่ในกลุ่มแล้ว',
  'webhook name must be 1-40 characters': 'ชื่อ webhook ต้องมี 1-40 ตัวอักษร',
  'a group can have at most 10 webhooks': 'กลุ่มมี webhook ได้ไม่เกิน 10 อัน ลบอันเก่าก่อน',
  'webhook not found': 'ไม่พบ webhook นี้แล้ว',
};
const _sessionExpired = 'การเข้าสู่ระบบหมดอายุ ออกจากระบบแล้ว login ใหม่';

/// Shown on the login screen after the server revoked this session (WS close 4001).
const sessionRevokedText = 'เซสชันถูกยกเลิก กรุณาเข้าสู่ระบบใหม่';
const _passwordTooLong = 'รหัสผ่านยาวเกินไป (ไม่เกิน 72 ไบต์ ตัวอักษรไทยนับเป็น 3)';

/// Password rule shared with the backend (`auth.ValidatePassword`): at least 8 characters, at most 72 bytes,
/// because bcrypt ignores anything past 72 bytes.
const minPasswordChars = 8;
const maxPasswordBytes = 72;

/// What is wrong with [password], in Thai, or null when the backend will accept it. [label] names the field.
String? passwordProblem(String password, {String label = 'รหัสผ่าน'}) {
  if (password.runes.length < minPasswordChars) return '$labelต้องมีอย่างน้อย $minPasswordChars ตัวอักษร';
  if (utf8.encode(password).length > maxPasswordBytes) return _passwordTooLong;
  return null;
}

/// The backend's "sending too fast" answer, in Thai.
String rateLimitedText(int retryAfterSeconds) => 'ส่งเร็วเกินไป ลองใหม่ใน $retryAfterSeconds วินาที';

final _sendingTooFast = RegExp(r'^sending too fast, try again in (\d+) s$');

/// A backend error text in the user's language; [genericError] for anything unknown.
String translateServerError(Object? error) {
  if (error is! String) return genericError;
  if (_sendingTooFast.firstMatch(error) case final m?) return rateLimitedText(int.parse(m.group(1)!));
  return _serverErrors[error] ?? genericError;
}

class ApiException implements Exception {
  ApiException(this.message, [this.statusCode, this.retryAfter]);
  final String message;

  /// Null when the answer did not come from our backend: no connection, or a proxy's or captive portal's page.
  final int? statusCode;

  /// From a 429's `Retry-After` header, when the backend sent one.
  final Duration? retryAfter;

  bool get isRateLimited => statusCode == 429;
  @override
  String toString() => message;
}

class ApiClient {
  ApiClient([http.Client? client]) : _http = client ?? http.Client();

  final http.Client _http;

  /// The bearer token. Replaced by [changePassword], which revokes every older token.
  String? token;

  /// Called when the session is over: an authenticated call got a 401, or [endSession] was called. The argument is
  /// the Thai reason for the login screen. [Session] signs out here.
  void Function(String reason)? onSessionEnded;

  /// Called with the new token after [changePassword], so it can be stored.
  void Function(String token)? onTokenChanged;

  void endSession(String reason) => onSessionEnded?.call(reason);

  Uri _uri(String path, [Map<String, String>? query]) => Uri.parse('$apiBaseUrl$path').replace(queryParameters: query);

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (token != null) 'Authorization': 'Bearer $token',
  };

  /// The password change in flight. It revokes the old token before it answers, so a 401 to another call sent with
  /// the old token in the meantime says nothing about the session.
  Future<void>? _tokenChange;

  /// Sends [call]. A 401 waits for a pending [_tokenChange] first, except on the change itself ([changesToken]),
  /// which would otherwise wait for its own answer.
  Future<dynamic> _send(Future<http.Response> Function() call, {bool changesToken = false}) async {
    final sentToken = token;
    final http.Response res;
    try {
      res = await call().timeout(const Duration(seconds: 15));
    } catch (_) {
      throw ApiException('เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ ลองใหม่อีกครั้ง');
    }
    final dynamic body;
    try {
      body = res.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      // Not our backend talking: a proxy's error page or a captive portal, possibly even with status 200.
      throw ApiException(genericError);
    }
    if (res.statusCode >= 400) {
      final error = body is Map ? body['error'] : null;
      // Only a 401 to an authenticated call ends the session: a wrong password at login is a 401 too, and a 500
      // says nothing about the login.
      if (res.statusCode == 401 && sentToken != null && error is String) {
        final change = changesToken ? null : _tokenChange;
        if (change != null) await change.then((_) {}, onError: (_) {});
        if (sentToken == token) {
          endSession(translateServerError(error));
        } else if (token != null) {
          // The token was replaced while this call was out: the 401 was for the old one, so try again with the new.
          return _send(call);
        }
      }
      final retrySeconds = int.tryParse(res.headers['retry-after'] ?? '');
      throw ApiException(
        translateServerError(error),
        error is String ? res.statusCode : null,
        retrySeconds == null ? null : Duration(seconds: retrySeconds),
      );
    }
    return body;
  }

  Future<dynamic> _delete(String path) => _send(() => _http.delete(_uri(path), headers: _headers));

  Future<dynamic> _patch(String path, Object body) =>
      _send(() => _http.patch(_uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> _get(String path, [Map<String, String>? query]) =>
      _send(() => _http.get(_uri(path, query), headers: _headers));

  Future<dynamic> _post(String path, [Object? body]) =>
      _send(() => _http.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  // ---- auth ----

  Future<(String, User)> login(String email, String password) async {
    final j = await _post('/api/auth/login', {'email': email, 'password': password});
    return (j['token'] as String, User.fromJson(j['user'] as Map<String, dynamic>));
  }

  Future<(String, User)> register(String name, String email, String password) async {
    final j = await _post('/api/auth/register', {'name': name, 'email': email, 'password': password});
    return (j['token'] as String, User.fromJson(j['user'] as Map<String, dynamic>));
  }

  Future<User> updateProfile({required String name, required String bio}) async =>
      User.fromJson(await _patch('/api/me', {'name': name, 'bio': bio}) as Map<String, dynamic>);

  /// Changes the password. The server revokes every token, this one too, and answers with a fresh one, which
  /// replaces [token] here and goes to [onTokenChanged].
  Future<void> changePassword(String current, String next) async {
    final body = jsonEncode({'current': current, 'next': next});
    final answer = _send(() => _http.post(_uri('/api/me/password'), headers: _headers, body: body), changesToken: true);
    final change = _tokenChange = answer.then((j) {
      final fresh = j['token'] as String;
      token = fresh;
      onTokenChanged?.call(fresh);
    });
    try {
      await change;
    } finally {
      if (identical(_tokenChange, change)) _tokenChange = null;
    }
  }

  /// Revokes every token of this account, on every device, this one included.
  Future<void> logoutAll() => _post('/api/auth/logout-all');

  /// A single-use ticket for the next `/ws` connect, valid for 30 s. Never log or store it.
  Future<String> wsTicket() async => (await _post('/api/ws/ticket'))['ticket'] as String;

  Future<User> me() async => User.fromJson(await _get('/api/me') as Map<String, dynamic>);

  // ---- users & chats ----

  Future<List<User>> users({String query = ''}) async {
    final list = await _get('/api/users', {if (query.isNotEmpty) 'q': query}) as List;
    return list.map((e) => User.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Conversations are returned as raw JSON; [ChatStore] merges the embedded people into its cache.
  Future<List<Map<String, dynamic>>> conversations() async =>
      (await _get('/api/conversations') as List).cast<Map<String, dynamic>>();

  Future<Map<String, dynamic>> openConversation(String userId) async =>
      await _post('/api/conversations', {'userId': userId}) as Map<String, dynamic>;

  // ---- groups ----

  Future<Map<String, dynamic>> createGroup(String name, List<String> userIds) async =>
      await _post('/api/groups', {'name': name, 'userIds': userIds}) as Map<String, dynamic>;

  Future<InvitePreview> previewInvite(String code) async {
    final j = await _post('/api/invites/preview', {'code': code});
    return InvitePreview(name: j['name'] as String, members: j['members'] as int, joined: j['joined'] as bool);
  }

  Future<Map<String, dynamic>> joinInvite(String code) async =>
      await _post('/api/invites/join', {'code': code}) as Map<String, dynamic>;

  Future<Map<String, dynamic>> resetInvite(String conversationId) async =>
      await _post('/api/conversations/$conversationId/invite') as Map<String, dynamic>;

  Future<List<Webhook>> webhooks(String conversationId) async => [
    for (final j in await _get('/api/conversations/$conversationId/webhooks') as List)
      Webhook.fromJson(j as Map<String, dynamic>),
  ];

  Future<Webhook> createWebhook(String conversationId, String name) async => Webhook.fromJson(
    await _post('/api/conversations/$conversationId/webhooks', {'name': name}) as Map<String, dynamic>,
  );

  Future<void> deleteWebhook(String conversationId, String webhookId) =>
      _delete('/api/conversations/$conversationId/webhooks/$webhookId');

  /// Leaves the group when [userId] is the caller, otherwise removes that member (owner only).
  Future<void> removeMember(String conversationId, String userId) =>
      _delete('/api/conversations/$conversationId/members/$userId');

  Future<List<Message>> messages(String conversationId, {String? before, int limit = 50}) async {
    final list =
        await _get('/api/conversations/$conversationId/messages', {'limit': '$limit', 'before': ?before}) as List;
    return list.map((e) => Message.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> markRead(String conversationId) => _post('/api/conversations/$conversationId/read');

  Future<Message> toggleReaction(String messageId, String emoji) async =>
      Message.fromJson(await _post('/api/messages/$messageId/reactions', {'emoji': emoji}) as Map<String, dynamic>);

  Future<Message> editMessage(String messageId, String text) async =>
      Message.fromJson(await _patch('/api/messages/$messageId', {'text': text}) as Map<String, dynamic>);

  Future<Message> deleteMessage(String messageId) async =>
      Message.fromJson(await _delete('/api/messages/$messageId') as Map<String, dynamic>);

  Future<Message> sendMessage(String conversationId, String text, String clientId, {String? replyTo}) async {
    final j = await _post('/api/conversations/$conversationId/messages', {
      'text': text,
      'clientId': clientId,
      'replyTo': ?replyTo,
    });
    return Message.fromJson(j as Map<String, dynamic>);
  }
}
