// Group invites as people share them: a link when the app runs on the web, otherwise a bare code.

const _param = 'invite';

/// Extracts the code from a pasted link or code. Null when it can't be an invite.
String? parseInvite(String input) {
  final text = input.trim();
  final code = Uri.tryParse(text)?.queryParameters[_param] ?? text;
  return RegExp(r'^[A-Za-z0-9]{16,64}$').hasMatch(code) ? code : null;
}

/// What to share for [code]. [appUrl] is the page the web app runs on, or null on other platforms.
String inviteText(String code, {Uri? appUrl}) =>
    appUrl == null ? code : appUrl.replace(queryParameters: {_param: code}).removeFragment().toString();
