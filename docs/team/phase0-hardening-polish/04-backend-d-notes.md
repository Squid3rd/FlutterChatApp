# 04 — Backend notes: phase0-hardening-polish (Stream D: token revocation + WS ticket)

Owner approved this auth model change on 2026-12-30. Fixes H1 (version-based revocation part) and M4 from
`docs/team/system-assessment/06-security-review.md`. Scope: `backend/**` only. No new dependencies.

## Files

| File | Change |
|---|---|
| `internal/auth/auth.go` | JWT gets a `tv` claim. `Issue(userID, tokenVersion)`. `Verify` returns `Identity{UserID, TokenVersion}`. A token without `tv` gives `ErrNoTokenVersion` (rejected). |
| `internal/auth/ticket.go` (new) | `Tickets`: in-memory WS tickets. 32 random bytes, base64url (43 chars). Only the SHA-256 is kept. TTL 30 s, single use, at most 5 outstanding per user, 100k in total. Expired tickets are swept at most once per TTL on `Issue`, or right away when a user hits the cap. |
| `internal/store/store.go` | `User.TokenVersion` (`tokenVersion`, missing = 0). `UpdatePassword` now sets the hash **and** `$inc tokenVersion` in one write and returns the new version. New `BumpTokenVersion` and `TokenVersion` (projection read on `_id`). |
| `internal/api/sessions.go` (new) | `requireAuth` (moved here), `authenticate`/`checkIdentity` (tv check), `versionCache` (10 s TTL, 10k entries, never moves back to a lower version), `logoutAll`, `issueWSTicket`, `userFromTicket`, `revoked` (updates the cache and closes live sockets). |
| `internal/api/server.go` | Routes. `changePassword` returns 200 + a fresh token. `respondWithToken` issues at `u.TokenVersion`. |
| `internal/api/ws.go` | `/ws` takes only `?ticket=`. `?token=` was removed. Revoked sockets are closed with **4001 `session revoked`**. |
| `internal/api/dto.go` | `wsTicketResponse`. |
| `internal/realtime/hub.go` | `Conn.Revoked()` and `Hub.Revoke(userID)`. |
| Tests | `internal/auth/ticket_test.go`, `auth_test.go` (+tv), `internal/api/sessions_test.go`, `internal/realtime/hub_test.go` (+Revoke), `sessions_e2e_test.go` (new), `e2e_test.go` (dial goes through a ticket; the password checks moved to the sessions suite). |

## Decisions

- **The tv check costs one cheap read, cached.** Every authenticated request needs the user's current version. A
  per-process cache (10 s TTL) answers most of them. Otherwise it is a single `_id` lookup that projects only
  `tokenVersion`. This process updates its cache on every bump, so revocation takes effect at once here. A second
  backend instance could accept a revoked token for up to 10 s. Group membership is still never cached.
- **A deleted user gets a 401.** `TokenVersion` returns not found → 401, which closes the "user still exists" gap
  noted under H1.
- **A store error gives a 500, not a 401**, so a database hiccup doesn't sign clients out.
- **Bumps close live sockets.** Revoking tokens alone would leave an attacker's open socket receiving events. After
  logout-all or a password change, every socket of that user (the caller's included) is closed with 4001. A
  reconnect needs a valid token to get a ticket.
- **Tickets carry the tv.** Redeeming checks it again, so a ticket issued before a logout-all doesn't work.
- **Ticket values stay out of logs.** `withLogging` logs only `r.URL.Path` (never the query) and skips `/ws`
  completely. No error path logs the ticket. Only hashes are held in memory.
- **No migration.** Existing users have no `tokenVersion` field, which decodes as 0. Tokens issued before this
  change have no `tv` claim and get a 401, so everyone signs in once (accepted by the owner). Rolling back is safe:
  the old code ignores the extra field and claim.
- **Per-process state.** Tickets and the version cache are in memory, like the existing limiters. Scaling out needs
  sticky sessions for `ticket → /ws` (or a shared store). The version cache's staleness is bounded by its TTL.

## API contract for the Flutter client

All error bodies keep the existing shape `{"error": "<message>"}`.

### `POST /api/auth/register`, `POST /api/auth/login` (unchanged shape)

The token now carries `tv`. Response: `201` / `200` `{"token": "<jwt>", "user": {...self}}`.

### Any authenticated REST call

`Authorization: Bearer <jwt>`. A token without `tv` or at an old version gets **401**
`{"error":"invalid or expired token"}`. The client should treat any 401 on an authenticated call as "signed out":
clear the stored token and go to login. (Old app installs get this exactly once after the upgrade.)

### `POST /api/me/password` (CHANGED: was 204)

Request: `{"current": "<old>", "next": "<new>"}` (new: 8 characters to 72 bytes).

| Status | Body |
|---|---|
| **200** | `{"token": "<new jwt>", "user": {...self}}`. **Replace the stored token with this one.** Every other token, the old one on this device included, is now invalid. |
| 400 | `{"error":"new password must be at least 8 characters"}` / `...at most 72 bytes...` / `invalid JSON body` |
| 401 | `invalid or expired token` / `user no longer exists` |
| 403 | `{"error":"current password is incorrect"}` |
| 429 | `too many attempts, try again in 15 minutes` + `Retry-After` |

This device's open socket is also closed with 4001. Reconnect using the **new** token, which gets a new ticket.

### `POST /api/auth/logout-all` (NEW)

Auth: Bearer. No body.

| Status | Body |
|---|---|
| **204** | empty. Every token of this user is revoked, the caller's too. All their sockets close with 4001. The client should clear its token and show login. |
| 401 | `invalid or expired token` |

### `POST /api/ws/ticket` (NEW)

Auth: Bearer. No body.

| Status | Body |
|---|---|
| **200** | `{"ticket": "<43-char base64url>", "expiresIn": 30}` (`expiresIn` in seconds) |
| 401 | `invalid or expired token` → signed out |
| 429 | `{"error":"too many open socket tickets, try again shortly"}` + `Retry-After: 30`. More than 5 unused, unexpired tickets for this user. |

Fetch a new ticket **right before every connect and reconnect**. A ticket works once and only within 30 s. Never
store it or reuse it.

### `GET /ws?ticket=<ticket>` (CHANGED: `?token=` removed)

- Valid ticket → upgrade (101). The protocol is unchanged.
- Missing, malformed, reused, expired, or revoked ticket → **401** `{"error":"invalid or expired ticket"}` before the
  upgrade. Reconnect flow: get a new ticket. If *that* call returns 401, the session is gone, so sign out.
- `?token=` is ignored, so it gets a 401 as well.
- New close code **4001 `session revoked`**: the user's tokens were revoked. Reconnect the normal way (request a
  ticket). With a stale token that call returns 401, so sign out. After the client's own password change it
  succeeds with the new token.
- Existing close codes still apply: 1008 `too many connections`, 1013 `client too slow, reconnect`.

## Verification

- `go build ./...`, `go vet ./...`, `go vet -tags e2e .`, `gofmt -l .`: clean.
- `go test ./...`: all packages pass. New unit tests cover ticket redeem, single use, TTL boundary, per-user cap
  (redeem and expiry free slots), malformed values, and that only hashes are stored; the token carrying `tv` and a
  token without `tv` being rejected; requireAuth accepting the current tv and giving 401 for an older one; immediate
  rejection after `revoked`; ticket redeem rechecking tv; version cache TTL, monotonicity and bound; `Hub.Revoke`
  hitting only that user and being idempotent.
- **e2e not run.** There is no local `mongod`, and docker / `localhost:27019` were off limits. The suites compile
  (`go vet -tags e2e .`). New: `TestE2EWSTicket` (no token → 401, `?token=` → 401, garbage → 401, reuse → 401,
  cap → 429), `TestE2EWSTicketExpires` (sleeps 31 s; skipped with `-short`), `TestE2ELogoutAll`,
  `TestE2EPasswordChangeRevokesOtherSessions`. Run them against an isolated Mongo with `REGISTER_LIMIT_PER_HOUR=1000`.

## Follow-ups

- **Flutter (app/**, Stream D frontend):** `SocketService` must call `POST /api/ws/ticket` before each connect and use
  `?ticket=`. Handle close 4001. Store the token from the password-change 200. Add a "log out everywhere" action. On
  401, sign out.
- README: API table (3 endpoints), WS auth section, close code 4001, password change now returns 200 + token.
- Not done (H1 remainder): short access tokens + rotating refresh tokens, and a per-device session list.
- Tickets and the version cache are per process. Plan a shared store before running more than one instance.
