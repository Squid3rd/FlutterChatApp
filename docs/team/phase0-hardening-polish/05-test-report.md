# 05 — Test report: phase0-hardening-polish

QA run 2026-12-30, branch `feat/go-backend-flutter-rewrite`, uncommitted tree.

## Verdict: **PASS** (0 blockers, 0 major, 3 minor)

All items A1–A8, B1–B3, C1–C2 and D (0.7, 0.8) do what they set out to do. Unit, widget and e2e suites are green
against an isolated Mongo. The contracts agree between client and server, except for one minor gap (Bug 1).

> **Caveat: another writer was editing the tree during this run.** Between 14:11 and 14:16 these changed:
> `backend/internal/api/clientip.go` (+test), `limits.go`, `server.go`, `sessions.go`, `main.go`, `limiter_test.go`,
> `app/lib/ui/pushed_routes.dart` and `app/test/forced_sign_out_test.dart`. They are not in any 04 notes file. Everything
> below up to "Final re-run" was measured before those edits. Re-run QA once that work lands (see "Final re-run").

## Traceability matrix

| Item | Intent | Tests | Result |
|---|---|---|---|
| A1 unread count | skip count when read; `_id` range filter, exact | `store_test` TestFirstIDAtBoundsMessageIDsOfThatSecond; e2e TestE2E (unread 1→0), **new** TestE2EHardeningUnreadCount (3 → read → 2 sent in the same second → 2; own msgs 0) | ✅ |
| A2 slow consumer → 1013 | close the socket on a full queue | `hub_test` TestFullQueueMarksConnForClosing, TestSlowConnDoesNotAffectOthers; client `chat_sync_test` "slow-client close (1013) reconnects" | ✅ (no e2e: needs a stalled reader) |
| A3 msg/typing/socket limits | 30/10 s shared REST+WS, typing 10/10 s per conv, 10 sockets → 1008 | `limiter_test` TestThrottleFrame, TestLimiterRetryAfter; `hub_test` TestAddCapsConnectionsPerUser; **new** e2e TestE2EHardeningMessageRateLimit (31st REST → 429 + Retry-After 1–10; WS send → `error{code:rate_limited,retryAfter,clientId}`; empty text → `clientId` with no code; 11th typing → rate_limited, no clientId), **new** TestE2EHardeningSocketCap (11th socket closed 1008 "too many connections") | ✅ |
| A4 register limit per IP | 429 + Retry-After | manual: second instance on :8098 with `REGISTER_LIMIT_PER_HOUR=2` → 201, 201, **429 `Retry-After: 3600`** `too many sign-ups from this address…`. Invalid input after the limit → 400 (validation first, as specified) | ✅ (manual; no automated register-limit test, see gaps) |
| A5 timeouts, CSOT, gzip, headers, 127.0.0.1 | | `middleware_test` (gzip on/off/204, headers, socket outlives WriteTimeout); **new** e2e TestE2EHardeningHeadersAndGzip (all 4 security headers + `Cache-Control: no-store` live; ≥1 KB JSON gzipped with `Vary`, body decodes; no gzip without Accept-Encoding); `docker-compose.yml` reviewed: `127.0.0.1:8088:8080` | ✅ |
| A6 constant-time login, 8 chars–72 bytes | | `auth_test` TestValidatePassword, TestDummyHashCostsTheSameAsARealOne; **new** e2e TestE2EHardeningPasswordRules (7/8 chars, 72/73 bytes, 7/8/25 Thai chars, 100-byte login → 401 not 500, change-password 400 texts, token survives rejected changes); e2e TestE2E unknown email → 401 | ✅ |
| A7 invite expiry, rotate on leave, disable creator's hooks | | **new** e2e TestE2EHardeningInviteExpiryAndRotation (-1/721/"2" → 400; 2 h → `inviteExpiresAt` ≈ now+2 h; leave rotates the code and keeps the expiry; old code 404; reset without a body clears the expiry); **new** TestE2EHardeningWebhookDisabledWhenCreatorLeaves (204 → creator leaves → 404; new owner sees `disabled:true`); manual: `inviteExpiresAt` set in the past in Mongo → preview/join 404 `invite is invalid or was reset` | ✅ |
| A8 user search index | `users {name:1}` | code review of `store.New` index list; e2e TestE2EPrivacy exercises search | ✅ (no explain-plan check) |
| B1 jittered backoff | full jitter 3/6/12/15 s | `connection_test` (ceiling, bounds, spread); `chat_sync_test` "waits the whole jittered delay" | ✅ |
| B2 rebuild scope + parse memo | | `chat_palette_test` "typing and presence update the chat without counting as content changes", "repeated typing frames notify once" | ✅ (LRU is private and has no direct test; low risk, reviewed) |
| B3 Ctrl/Cmd+K palette | | `chat_palette_test` (Ctrl+K, Cmd+K, empty state, arrows, react, edit last, jump, cycle theme, /theme) | ✅ |
| C1 themes, persisted, AA | | `theme_test` (4.5:1 per palette × brightness × role × surface, defaults, restore + unknown values, picker persists, all palettes render) | ✅ |
| C2 ThemeController above Navigator | | `theme_test` cycle; `chat_palette_test` cycle theme via provider; `launch_test` | ✅ |
| D 0.7 tokenVersion / logout-all / revoke on pw change | | `auth_test` tv claim / missing tv; `sessions_test` (tv check, immediate revoke, cache TTL/monotonic/bound); `hub_test` TestRevokeClosesOnlyThatUsersConns; e2e TestE2ELogoutAll, TestE2EPasswordChangeRevokesOtherSessions; client `session_auth_test` (4001 → sign out with no reconnect, 401 vs 500, logout-all, new token stored even when 4001 comes first) | ✅ |
| D 0.8 WS ticket | | `ticket_test` (single use, TTL, cap, malformed, hash only); `sessions_test` TestTicketRedeemRechecksVersion; e2e TestE2EWSTicket (no token / `?token=` / garbage / reuse → 401, cap → 429), **TestE2EWSTicketExpires (full 31 s run)**; client "every connect fetches a fresh ticket", "429 waits Retry-After" | ✅ |

## Cross-layer contract check

| Contract | Server | Client | Match |
|---|---|---|---|
| WS `error` fields `code`, `retryAfter`, `clientId` | `dto.go` errorEvent, `ws.go:160-178` | `chat_store.dart` `_onServerError` (uses all three; ignores events without clientId) | ✅ except Bug 1 |
| Close 1008 / 1013 / 4001 | `ws.go` (`StatusPolicyViolation`, `StatusTryAgainLater`, `sessionRevokedStatus=4001`) | `socket_service.dart` `closeTooManyConnections=1008`, `closeSessionRevoked=4001`, other codes reconnect | ✅ (verified live: 1008, 4001) |
| `POST /api/ws/ticket` → 200 `{ticket, expiresIn}`, 429 + Retry-After | `sessions.go` | `ApiClient.wsTicket()` reads `ticket`; 429 → `retryAfter` → `_scheduleReconnect(atLeast:)` | ✅ |
| `POST /api/auth/logout-all` → 204 | `sessions.go` | `ApiClient.logoutAll()` + Session sign-out | ✅ |
| `POST /api/me/password` → 200 `{token,user}` | `server.go:276-316` | `changePassword` reads `token`, replaces it, `onTokenChanged` | ✅ (verified live) |
| Password rules | `auth.ValidatePassword`: runes ≥ 8, bytes ≤ 72 | `passwordProblem`: `runes.length` ≥ 8, `utf8.encode().length` ≤ 72; login only non-empty | ✅ (added emoji/non-BMP parity asserts) |
| Error strings → Thai | `auth.go`, `ticket.go`, `limits.go` | `api_client.dart` map + `sending too fast…` regex | ✅ all new strings mapped |

## Commands and results (real output)

Isolated stack: `docker run -d --rm --name qa-mongo -p 27099:27017 mongo:8`; backend built from the tree and run with
`MONGO_URI=mongodb://localhost:27099 MONGO_DB=qa PORT=8099 JWT_SECRET=<40 random chars> REGISTER_LIMIT_PER_HOUR=1000`.
The binary ran instead of `go run .`, which is the same code and easier to stop. Both were stopped afterwards; the container was removed (`--rm`).
Ports 27017, 27019 and 8080 were not touched.

| Command | Result |
|---|---|
| `go vet ./... && go vet -tags e2e . && gofmt -l .` | clean |
| `cd backend && go test -count=1 ./...` | 5/5 packages ok (38 top-level tests) |
| `E2E_URL=http://localhost:8099 go test -tags e2e -run TestE2E -v .` (before new tests) | **10/10 PASS** incl. TestE2EWSTicketExpires 31.1 s, 42.5 s total |
| same, with the new `hardening_e2e_test.go` | **17/17 PASS**, 42.7 s |
| `flutter analyze lib test` | No issues found |
| `flutter test` | **145 passed, 0 failed** (+4 asserts added to an existing test, still 145) |
| server log scan after e2e | 0 errors/panics; no `ticket=` or `/api/hooks/<token>` in logs |

### Final re-run (after the concurrent edits landed, 14:16)

| Command | Result |
|---|---|
| `go vet ./...`, `go vet -tags e2e .`, `gofmt -l .` | clean (a run at 14:14 caught the tree mid-edit: `limiter_test.go` didn't compile and 4 files weren't gofmt'd; this had cleared by 14:16) |
| `go test -count=1 ./...` | 5/5 ok, 41 tests, 0 fail |
| `flutter test` | Flipped between runs as `forced_sign_out_test.dart` was being rewritten: 149 + 1 fail, then 150 pass, then `forced_sign_out_test.dart` alone 4 + 1 fail (`a 401 during our own password change … lets the 401 sign out as usual`). **That file is someone else's work in progress, not part of this report's scope; re-run when its author is done.** |
| e2e | not re-run after `clientip.go` (trusted-proxy client address) landed. A4 was verified before it landed. |

## Tests added

- `backend/hardening_e2e_test.go` (new, `//go:build e2e`): 7 tests covering A1, A3, A5, A6, A7 (see matrix). Fixture fix
  during writing: the server trims message text, so the long gzip body no longer ends in a space.
- `app/test/connection_test.dart`: rune-vs-UTF-16 parity asserts for `passwordProblem` (emoji ×7/8/18/19).

## Bugs

### Bug 1 (minor): rejected `message.send` frames don't echo `clientId` when the conversation lookup fails
- **Steps:** open a socket. Send `{"type":"message.send","conversationId":"000000000000000000000000","text":"hi","clientId":"c-unknown"}`.
  Also try `conversationId:"nope"`.
- **Expected:** (per 04-backend-notes: "`clientId` echoed for a rejected `message.send`") `{"type":"error","error":"conversation not found","clientId":"c-unknown"}`.
- **Actual:** `{"type":"error","error":"conversation not found"}` / `{"type":"error","error":"invalid conversation id"}`. No `clientId`.
- **Impact:** a member who was just kicked from a group, or a chat that was deleted, keeps the optimistic message as
  "sending" until the client's 10 s timer marks it failed, instead of failing at once with a reason.
- **Where:** `backend/internal/api/ws.go`, the `lookup` failure branch (`reply(err.Error())` right after `throttleFrame`)
  doesn't pass `f.ClientID`. Reproduced with a Node WebSocket probe against the isolated server.

### Bug 2 (minor): a database error on `/api/me`, `PATCH /api/me` or `/api/me/password` now signs the user out
- `server.go` answers **401 `user no longer exists`** for *any* `UserByID` error (lines ~194, 215, 288). That predates
  this feature, but since Stream D the client treats every 401 on an authenticated call as a forced sign-out. The design
  says "a store error gives a 500, not a 401" (04-backend-d-notes). It is only reachable on a transient DB failure right
  after `requireAuth` succeeded, so it is unlikely. Fix: 401 only for `store.ErrNotFound`, otherwise `s.internal`.

### Bug 3 (minor, by design / note): each 1008 retry triggers a full resync
- After a 1008 the client's `ch.ready` succeeds, so `onConnected(missedEvents: …)` runs a REST resync before the close
  arrives. It's bounded by the ≥ 20 s crowded delay, so it's harmless at that rate. Noted only for P5 single-flight work.

## Coverage gaps not closed

- **A2 1013 end-to-end**: needs a reader that stalls the TCP window while the server queues 64+ frames. That's
  non-deterministic over loopback, so it stays covered by the hub unit tests.
- **A4 automated test**: e2e runs need the limit raised, so a 429 assertion would need a second server instance.
  Verified manually (above). A handler-level unit test (`httptest` + a `Server` with `RegistersPerHour: 2`) would
  close this if store wiring allows a fake. The project avoids mocking Mongo, so this was not done.
- **A5 timeouts / CSOT**: only the "socket outlives WriteTimeout" case is tested. ReadTimeout on a slow body and the 5 s
  CSOT aren't exercised.
- **A8**: no `explain()` check that the `{name:1}` index is used.
- **Invite expiry passing naturally**: hours are the smallest unit, so expiry was checked by back-dating
  `inviteExpiresAt` in Mongo (manual), not by an automated test.
- **B2 LRU**: private, no direct test. Measured perf (DevTools on a ~2k-message chat) is still outstanding, per 04-frontend-b.
- **Multi-instance behaviour** (ticket/version cache per process): out of scope, documented as a follow-up.
- **New concurrent work** (`clientip.go`, `pushed_routes.dart`, `forced_sign_out_test.dart`): not reviewed. It needs its own QA pass.

## Re-run after fix loop 1

QA re-run 2026-12-30 14:25, same isolated setup as above: `docker run -d --rm --name qa-mongo -p 27099:27017 mongo:8`, a binary
built from the tree, `PORT=8099 MONGO_DB=qa REGISTER_LIMIT_PER_HOUR=1000 JWT_SECRET=<40 random chars>`, `TRUSTED_PROXIES` unset.
Afterwards the server was stopped and the container removed. Ports 27017, 27019 and 8080 were not touched, and no other containers were.
No test files were changed.

### Verdict: **PASS** (0 blockers, 0 major). Bugs 1 and 2 are fixed. Bug 3 is unchanged (by design).

| Command | Result |
|---|---|
| `go vet ./...`, `go vet -tags e2e .`, `gofmt -l .` | clean |
| `go test -count=1 ./...` | 5/5 packages ok |
| `E2E_URL=http://localhost:8099 go test -count=1 -tags e2e -run TestE2E -v .` | **17/17 PASS**, 46.0 s, incl. `TestE2EWSTicketExpires` 31.11 s and `TestE2EHardeningSocketCap` (11 tickets still fit under 20/min) |
| server log scan (415 lines) | 0 errors/panics; no `ticket=` or hook tokens |

Manual probes (Node 22 `WebSocket`/`fetch`, script kept in the session scratchpad, not in the repo):

| Check | Result |
|---|---|
| N1: 200 frames sent in about 25 ms on one socket | 40 handled normally, then 40 `rate_limited` errors, then **close 1008 "too many frames"** ✅ |
| N1: exactly 40 frames | socket stays open, no `rate_limited` errors ✅ |
| N4: 22 ticket requests in a row for one user, each redeemed so the 5-open-ticket cap doesn't answer | 1–20 → 200; 21 and 22 → **429, `Retry-After: 60`**, `reconnecting too often, try again shortly` ✅ |
| N2: 12 bad logins for one email, each with a different `X-Forwarded-For: 203.0.113.N` | 1–10 → 401; 11 and 12 → **429**, so XFF was ignored and every request counted against the loopback peer ✅ |
| Bug 1 (review 3): `message.send` to `000…0` and to `nope` | both echo `clientId` (`conversation not found` / `invalid conversation id`) ✅ fixed |
| Bug 2 | `me`, `updateMe` and `changePassword` now answer 401 only on `store.ErrNotFound` (code read, `server.go:220/241/286`) ✅ fixed |

Still open from the gaps above: A2 1013 end-to-end, A4/N4/N1 as automated e2e (manual only), the N3 recheck race (unit test
only), a trusted-proxy positive case end-to-end (unit-tested by `TestClientAddrBehindTrustedProxies`), and `-race` (no cgo on this machine).
