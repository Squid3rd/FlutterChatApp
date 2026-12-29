import 'dart:convert';

import 'package:aurora_chat/services/api_client.dart';
import 'package:aurora_chat/services/socket_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ApiClient _replying(int status, String body) =>
    ApiClient(MockClient((_) async => http.Response.bytes(utf8.encode(body), status)));

Matcher _apiError(int? status, String message) => throwsA(
  isA<ApiException>().having((e) => e.statusCode, 'status', status).having((e) => e.message, 'text', message),
);

void main() {
  const generic = 'ทำรายการไม่สำเร็จ ลองใหม่อีกครั้ง';

  test('reconnect delay doubles up to 15 s and stays there however long the outage', () {
    expect([for (var i = 0; i < 7; i++) reconnectDelay(i).inMilliseconds], [500, 1000, 2000, 4000, 8000, 15000, 15000]);
    for (final attempt in [56, 63, 64, 1024, 1000000]) {
      expect(reconnectDelay(attempt), const Duration(seconds: 15), reason: 'attempt $attempt');
    }
  });

  test('an answer that is not from our backend has no status', () {
    expect(_replying(502, '<html>502 Bad Gateway</html>').me(), _apiError(null, generic));
    expect(_replying(200, '<html>Wi-Fi login</html>').me(), _apiError(null, generic));
    for (final body in ['<html>401</html>', '{"message":"unauthorized"}', '{"error":42}', '[]', '']) {
      expect(_replying(401, body).me(), _apiError(null, generic), reason: body);
    }
  });

  test('known server errors are translated', () {
    const expected = {
      'wrong email or password': 'อีเมลหรือรหัสผ่านไม่ถูกต้อง',
      'too many attempts, try again in 15 minutes': 'ลองหลายครั้งเกินไป รอ 15 นาทีแล้วลองใหม่',
      'group name must be 1-40 characters': 'ชื่อกลุ่มต้องมี 1-40 ตัวอักษร',
      'invalid or expired token': 'การเข้าสู่ระบบหมดอายุ ออกจากระบบแล้ว login ใหม่',
    };
    expected.forEach((server, thai) {
      expect(_replying(400, jsonEncode({'error': server})).me(), _apiError(400, thai));
    });
  });

  test('unknown server errors fall back to Thai', () {
    expect(_replying(500, '{"error":"brand new error"}').me(), _apiError(500, generic));
  });

  test('no connection has no status', () {
    final api = ApiClient(MockClient((_) async => throw http.ClientException('refused')));
    expect(api.me(), _apiError(null, 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ ลองใหม่อีกครั้ง'));
  });
}
