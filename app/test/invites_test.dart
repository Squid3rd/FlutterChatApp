import 'package:aurora_chat/chat/invites.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const code = 'ABCDEFGHIJKLMNOPQRSTUVWX23';

  test('parseInvite accepts codes and links', () {
    expect(parseInvite(' $code\n'), code);
    expect(parseInvite('https://chat.dev/?invite=$code'), code);
    expect(parseInvite('http://localhost:5000/app/?invite=$code#/'), code);
  });

  test('parseInvite rejects anything else', () {
    for (final s in ['', 'hello', 'https://chat.dev/', 'https://chat.dev/?invite=', '$code extra', '%%%']) {
      expect(parseInvite(s), isNull, reason: s);
    }
  });

  test('inviteText round-trips and drops the rest of the page address', () {
    expect(inviteText(code), code);
    final link = inviteText(code, appUrl: Uri.parse('https://chat.dev/app/?x=1#/home'));
    expect(link, 'https://chat.dev/app/?invite=$code');
    expect(parseInvite(link), code);
  });
}
