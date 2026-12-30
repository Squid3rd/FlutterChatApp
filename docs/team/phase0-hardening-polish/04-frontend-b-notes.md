# 04 — Frontend notes: phase0-hardening-polish (Stream B + follow-ups)

Scope: Flutter app only. No new dependencies. The WS protocol is unchanged apart from the Stream A/D contract
(`?ticket=`, `error` fields, close codes 1008/1013/4001).

## B1 — Jittered reconnect (P4)

- `socket_service.dart`: `reconnectCeiling(attempt)` = 3 s, 6 s, 12 s, then 15 s (exponent capped). `reconnectDelay(attempt, random)`
  is uniform in `[0, ceiling]` ("full jitter"). The first window is 3 s wide, so clients that dropped together after a
  deploy come back spread out. `Random` is injected (`SocketService(random:)`) for tests.
- Trade-off: a lone client that drops now waits 1.5 s on average before its first retry (was 0.5 s).

## B2 — Rebuild scope + parse memoization (P6, P7, P9)

- `ChatStore.revision` goes up on every change **except** typing and presence (`_notifyActivity`). Listeners still hear
  every change, so HomeScreen behaves the same.
- Typing frames notify only when the typist shown changes (a typist sends one frame every 2 s).
- `ChatScreen` selects `revision` instead of watching the whole store. The header status (`_HeaderStatus`) and the
  typing line (`_TypingLine`, row 0 of the reversed list) select their own slices. So typing and presence rebuild only
  those two widgets, not the log.
- The log rows and the peer count are built in one pass (`_LogRows.build`) and cached on `(revision, unreadAnchorId)`.
  Local `setState` (scroll, edit mode) reuses them.
- `rich_message.dart`: parsed markup is kept in an LRU keyed by text (256 entries), and highlighted code in an LRU keyed
  by `(lang, code)` (64). The text is the exact key. An edit changes it, and identical texts share one entry.
- Not measured with DevTools (no profiling run in this environment). The numbers in 08-performance-review stay
  estimates until someone profiles a chat of about 2k messages.

## B3 — In-chat palette (W5)

- New `ui/chat/command_palette.dart`: a generic `CommandPalette` + `PaletteEntry` + `showCommandPalette`. It has the same look
  and keys as the home palette (↑↓, ⏎, esc, tap) and an empty state in Thai.
- `ChatScreen`: Ctrl+K / Cmd+K (`paletteActivators`), with a `Focus(autofocus)` so the shortcut works before the
  composer is tapped. Entries: every slash command (puts `/name ` in the composer), `edit last message` (my newest),
  `copy last message`, `react <emoji>` ×6 on the newest message, `cycle theme` (when a `ThemeController` is provided),
  and jumping to every other chat (`pushReplacement`, asks first if an edit is unsaved).
- Composer hint row shows `Ctrl K palette` (⌘ K on macOS). The help screen's Ctrl+K line now covers both screens.
- Follow-up: the home `_CommandPalette` (user search) still has its own shell. Moving it onto `CommandPalette` was left
  out because `home_screen.dart` was outside this stream's ownership when B3 was built.

## Follow-ups from Streams A / C

- `/theme` slash command (`CycleTheme` result) cycles the palette and prints `theme → <name>` as a local line.
- WS `error` with `clientId` marks that optimistic message failed at once and adds a local line. `rate_limited` shows
  `ส่งเร็วเกินไป ลองใหม่ใน N วินาที`, and other errors show the translated text. Retry works as before. A REST 429 on send does the same:
  `ApiException` now has `retryAfter` (from `Retry-After`) and `isRateLimited`. The dynamic `sending too fast, try again in N s` is translated.
- Close 1013 reconnects as usual (missedEvents → resync). Close 1008 sets `socket.tooManyConnections` and retries from
  the 15 s window plus 5 s (`crowdedExtraDelay`), so it can't hot-loop. The flag clears once a socket stays open for
  10 s. `TooManyConnectionsNotice` (Thai) shows on the home screen and in the chat.
- Passwords: `passwordProblem()` in `api_client.dart` requires at least 8 characters and at most 72 bytes, and is used by
  register and change-password. Login only requires a non-empty password, so accounts made under the old 6-character
  rule can still sign in. Thai strings were added for the new server errors.

## Follow-up from Stream D (auth: tickets + revocation)

- `ApiClient.wsTicket()` runs right before every connect and reconnect (`SocketService(ticket:)`). The URL carries only `?ticket=`.
  The ticket is never stored or logged. A 429 from the ticket call waits at least `Retry-After`.
- `ApiClient.onSessionEnded`: a 401 to an authenticated call (and only when the token hasn't been replaced meanwhile)
  ends the session. A login 401 (no token) or a 500 does not. `Session` signs out and keeps a Thai notice that
  `AuthScreen` shows once (`takeNotice`). During `restore` the existing 401 handling applies.
- Close 4001: no reconnect. `ChatStore._onRevoked` signs out with `เซสชันถูกยกเลิก กรุณาเข้าสู่ระบบใหม่`. There are two exceptions:
  during our own password change it waits for the answer (the 4001 can arrive first), and if the token was already
  replaced it reconnects.
- `changePassword` reads `{token, user}`, replaces `api.token`, saves it (`onTokenChanged` → `Session`) and calls
  `socket.reconnectNow()` with a fresh ticket.
- Profile: `logout all devices` (ghost button next to logout), with a destructive confirm in Thai → `POST /api/auth/logout-all` →
  sign out with no notice.

## Files

- lib: `services/socket_service.dart`, `services/api_client.dart`, `state/chat_store.dart`, `state/session.dart`,
  `chat/commands.dart`, `ui/chat_screen.dart`, `ui/chat/{command_palette,connection_notice}.dart` (new),
  `ui/chat/{rich_message,composer}.dart`, `ui/{auth_screen,profile_screen,home_screen,help_screen}.dart`
- test: `chat_palette_test.dart` (new: palette, /theme, cycle theme, rebuild scope), `session_auth_test.dart` (new: ticket
  before connect, 429 back-off, 4001 → signed out with no reconnect, 401 vs 500, logout-all, password change with an early
  4001), `chat_sync_test.dart` (jittered wait, 1008/1013, refused sends, 429), `connection_test.dart` (jitter bounds,
  Retry-After, password rule), `markup_test.dart` (/theme)

## Verification

- `flutter analyze lib test`: No issues found.
- `dart format -l 120 lib test`: 0 changed.
- `flutter test`: 145 passed, 0 failed.

## Open follow-ups

- Migrate the home user-search palette onto `CommandPalette`.
- Cache the sorted `conversations` getter (P8) and single-flight the refreshes (P5). Not in this stream.
- Profile a long chat in DevTools to put numbers on B2.

## Fix loop 1

- 🔴 Forced sign-out with routes pushed: new `ui/pushed_routes.dart` (`PushedRoutes`, a `NavigatorObserver` on
  `MaterialApp.navigatorObservers`). `Session.onSigningOut` (async hook, awaited at the start of `logout()` before any
  state changes) is wired by `AuroraApp` (now stateful) to `PushedRoutes.clear()`. It removes every route above the
  first with `removeRoute` (no exit animation), then waits for routes already playing their exit animation (e.g. the
  confirm dialog that just closed) plus one frame, capped at 1 s. Without that wait the logout-all test still crashed:
  a removed route under a closing dialog stays mounted until the dialog finishes. Every sign-out path goes through it
  (REST 401, 4001, logout, logout-all), so `profile_screen.dart` no longer pops by hand. Without a hook (unit tests)
  `logout()` stays synchronous up to the prefs write.
- 🟡 1: `ApiClient` tracks the password change (`_tokenChange`). A 401 to another call waits for it; if the token was
  replaced meanwhile, the call is retried with the new token, otherwise the session ends as before. The change call
  itself skips the wait (`changesToken`), so it can't wait on its own answer.
- Backend follow-up (lookup error now echoes `clientId`): verified, `conversation not found` with a `clientId` marks
  the optimistic message failed and shows the Thai reason.
- Tests: `test/forced_sign_out_test.dart` (new): 401 and 4001 while ChatScreen is pushed, logout-all from Profile (all
  end on AuthScreen with no exception), password change with a stray 401 (retried, still signed in) and a failed change
  (the 401 signs out). `chat_sync_test.dart`: one test inserted in `refused sends` for the lookup error.
- Known edge: a route the user popped a moment before a sign-out is waited for (it's in its exit animation), not removed.
- Verification: `flutter analyze lib test` no issues; `dart format -l 120` 0 changed; `flutter test` 151 passed.

## Fix loop 2

- `ui/pushed_routes.dart`: when the 1 s wait times out, `_forgetStuckExits` removes each stuck route's status listener
  and clears `_leaving`, so later sign-outs don't wait again and the listener no longer pins the route. `_leaving` now
  holds `_Exit(done, cancel)`. `leavingCount` is `@visibleForTesting`.
- `state/session.dart`: `logout()` catches an `onSigningOut` failure, logs `session: sign-out hook failed: $e` (the
  hook never sees the token), and still clears the token, `me` and prefs. `_forgetToken` now catches prefs errors too
  (round-1 🟢).
- 1008 has two meanings. The backend sends `too many connections` (ws.go, socket cap) and `too many frames` (limits.go
  `errFrameFlood`). `socket_service.dart` now has `closePolicyViolation`, both reason constants, `enum SocketRefusal`
  and a pure `refusalFor(code, reason)`. A 1008 with an unknown reason counts as `tooManyConnections`. The bool
  `tooManyConnections` became `ValueNotifier<SocketRefusal?> refusal`, and `crowdedExtraDelay` became
  `refusedExtraDelay`. Both refusals back off the same way (longest window + 5 s). `ChatStore.socketRefusal` replaces
  `tooManyConnections`. The notice is now `SocketRefusalNotice` (renamed in home/chat screens) and shows
  `tooManyConnectionsText` or the new `tooManyFramesText`.
- Tests: `test/pushed_routes_test.dart` (new: stuck exit forgotten after the timeout, next clear doesn't wait);
  `session_auth_test.dart` (throwing hook still signs out, log has no token); `chat_sync_test.dart` (`refusalFor`
  table, frame-flood back-off + refusal, notice text per refusal).
- Verification: `flutter analyze lib test` no issues; `dart format -l 120 lib test` 0 changed; `flutter test` 156 passed.
