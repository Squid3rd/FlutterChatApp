import 'dart:convert';
import 'dart:math';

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

  group('reconnect backoff', () {
    test('the ceiling starts at 3 s, doubles up to 15 s and stays there however long the outage', () {
      expect([for (var i = 0; i < 5; i++) reconnectCeiling(i).inMilliseconds], [3000, 6000, 12000, 15000, 15000]);
      for (final attempt in [56, 63, 64, 1024, 1000000]) {
        expect(reconnectCeiling(attempt), const Duration(seconds: 15), reason: 'attempt $attempt');
      }
    });

    test('the delay spans 0 to the ceiling, both ends included', () {
      for (final attempt in [0, 1, 2, 3, 10, 1000000]) {
        expect(reconnectDelay(attempt, _ExtremeRandom(high: false)), Duration.zero, reason: 'attempt $attempt');
        expect(
          reconnectDelay(attempt, _ExtremeRandom(high: true)),
          reconnectCeiling(attempt),
          reason: 'attempt $attempt',
        );
      }
    });

    test('clients that dropped together come back spread out', () {
      final random = Random(7);
      final first = [for (var i = 0; i < 500; i++) reconnectDelay(0, random).inMilliseconds];
      expect(first.every((ms) => ms >= 0 && ms <= 3000), isTrue);
      expect(first.toSet().length, greaterThan(400), reason: 'not all at the same instant');
      expect(first.where((ms) => ms < 1500).length, inInclusiveRange(200, 300), reason: 'roughly uniform');
    });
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
      'password must be at least 8 characters': 'รหัสผ่านต้องมีอย่างน้อย 8 ตัวอักษร',
      'too many sign-ups from this address, try again later': 'สมัครจากเครือข่ายนี้บ่อยเกินไป รอสักพักแล้วลองใหม่',
    };
    expected.forEach((server, thai) {
      expect(_replying(400, jsonEncode({'error': server})).me(), _apiError(400, thai));
    });
  });

  test('a 429 carries Retry-After and the wait in Thai', () async {
    final api = ApiClient(
      MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(jsonEncode({'error': 'sending too fast, try again in 4 s'})),
          429,
          headers: {'retry-after': '4'},
        ),
      ),
    );
    await expectLater(
      api.sendMessage('c1', 'hi', 'c-1'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.isRateLimited, 'rate limited', isTrue)
            .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 4))
            .having((e) => e.message, 'text', 'ส่งเร็วเกินไป ลองใหม่ใน 4 วินาที'),
      ),
    );
  });

  test('passwords: at least 8 characters, at most 72 bytes', () {
    expect(passwordProblem('1234567'), 'รหัสผ่านต้องมีอย่างน้อย 8 ตัวอักษร');
    expect(passwordProblem('12345678'), isNull);
    expect(passwordProblem('1234567', label: 'รหัสใหม่'), 'รหัสใหม่ต้องมีอย่างน้อย 8 ตัวอักษร');
    expect(passwordProblem('a' * 72), isNull);
    expect(passwordProblem('a' * 73), contains('72'));
    expect(passwordProblem('ก' * 24), isNull, reason: '24 Thai characters are 72 bytes');
    expect(passwordProblem('ก' * 25), contains('72'));
    expect(passwordProblem('กขคงจฉชซ'), isNull, reason: 'the minimum counts characters, not bytes');
    // The backend counts runes (utf8.RuneCountInString); an emoji is 2 UTF-16 units but 1 rune and 4 bytes.
    expect(passwordProblem('😀' * 7), isNotNull, reason: '7 runes is too short even though it is 14 UTF-16 units');
    expect(passwordProblem('😀' * 8), isNull, reason: '8 runes, 32 bytes');
    expect(passwordProblem('😀' * 18), isNull, reason: '72 bytes');
    expect(passwordProblem('😀' * 19), contains('72'), reason: '76 bytes');
  });

  test('unknown server errors fall back to Thai', () {
    expect(_replying(500, '{"error":"brand new error"}').me(), _apiError(500, generic));
  });

  test('no connection has no status', () {
    final api = ApiClient(MockClient((_) async => throw http.ClientException('refused')));
    expect(api.me(), _apiError(null, 'เชื่อมต่อเซิร์ฟเวอร์ไม่ได้ ลองใหม่อีกครั้ง'));
  });
}

/// Always picks the lowest or the highest value [Random.nextInt] may return.
class _ExtremeRandom implements Random {
  _ExtremeRandom({required this.high});
  final bool high;

  @override
  int nextInt(int max) => high ? max - 1 : 0;

  @override
  bool nextBool() => high;

  @override
  double nextDouble() => high ? 1 - 1e-9 : 0;
}
