# 06 - Security Review: phase0-hardening-polish

Scope: uncommitted changes on `feat/go-backend-flutter-rewrite` (`git diff` plus untracked files in `backend/` and
`app/`), Streams A-D, and the code they call. Read-only review: no product code was changed.
Baseline: [../system-assessment/06-security-review.md](../system-assessment/06-security-review.md).

## Verdict: PASS

No Critical or High findings. Token-version revocation, the WS ticket, and close code 4001 are correct for a single
process. Two Medium findings should be fixed before an internet-facing deployment. N2 matters as soon as the
recommended TLS proxy goes in front of the backend.

| Severity | New findings |
|---|---|
| Critical | 0 |
| High | 0 |
| Medium | 2 |
| Low | 2 |
| Info | 2 |

Scanners: `govulncheck`, `gitleaks`, `semgrep` and `trivy` are not installed, and nothing was installed.
`go test ./...` passes on Go 1.26.0. No new dependencies were added (stdlib only). `go.mod` and `pubspec.yaml`
only gained what was already there.

## New findings

| ID | Sev | CWE | Location | Exploit scenario | Fix |
|---|---|---|---|---|---|
| N1 | Medium | CWE-770 | `backend/internal/api/ws.go:183` (`read`), `backend/internal/api/limits.go:47-57` (`throttleFrame`) | **The WS frame budget has gaps.** (a) `read` frames have no limit. Each one costs a conversation lookup (groups are never cached), a `MarkRead` write, and a `read` fan-out to every participant. One user can loop `{"type":"read","conversationId":<50-member group>}` and get a DB write plus 49 pushes per frame, which is the same amplification M2 described for typing. (b) The typing limiter key is `uid + " " + conversationId`, and any 24-character string passes the length check. Sending typing frames with a new random hex id each time gets a fresh budget on every frame. Each one adds a limiter map entry (kept for 10 s) and a Mongo `ConversationByID`. A few sockets can add hundreds of thousands of map entries per window, and the sweep is O(n) under the limiter's lock. | Add a per-socket (or per-user) budget for **all** frame types, checked first in `readLoop` (e.g. 20 frames/s, burst 40), and close with 1008 on sustained abuse. In `throttleFrame`, key typing by user only after the conversation is resolved, or call `bson.ObjectIDFromHex` and `lookup` first and then take the per-conversation budget, so only real memberships create keys. Throttle `read` per user and conversation (e.g. 1/s), or make it a no-op when `lastRead` is already at or after the last message. |
| N2 | Medium | CWE-770, CWE-348 | `backend/internal/api/server.go:195` (`clientAddr`), `:59`, `:62`; `docker-compose.yml:23` (comment tells operators to put a TLS proxy in front) | **Behind a reverse proxy, every client shares one rate-limit key.** `clientAddr` ignores `X-Forwarded-For`, which is right on a direct connection. But once Caddy or Traefik terminates TLS (as compose and M1 recommend), `RemoteAddr` is always the proxy. Scenario: an attacker sends 10 valid sign-ups in an hour, and registration is then closed for **everyone** for the rest of the hour. 100 bad logins in 15 min (`loginByAddr`) lock every user out of login. Today, with no proxy, it isn't exploitable. | Add `TRUSTED_PROXIES` (a CIDR list, empty by default). Only when `RemoteAddr` is inside it, walk `X-Forwarded-For` from the right and use the first address that isn't a trusted proxy. Otherwise keep using `RemoteAddr`. Never trust the left-most entry. Document it next to the TLS proxy note in the README. |
| N3 | Low | CWE-367 | `backend/internal/api/ws.go:31` → `:53`; `backend/internal/realtime/hub.go:99-105` | **A socket can slip past a revoke while it connects.** `userFromTicket` checks the token version at `:31`, but the conn only joins the hub at `:53`, after the upgrade handshake. A `logout-all` or password change that lands in between calls `Hub.Revoke` before the conn is registered. That socket then stays open and keeps receiving events until it drops, because nothing checks the version again. An attacker with a leaked token who keeps reconnecting has a small chance of keeping one session open after the victim's logout-all. | After `s.hub.Add(conn)`, look up the version again (`s.tokenVersion(ctx, uid)`, a cache hit) and close with 4001 if it no longer matches the ticket's version. That needs `userFromTicket` to return the version too. Or keep a per-user revoke epoch in `Hub` that `Add` compares against. |
| N4 | Low | CWE-770 | `backend/internal/auth/ticket.go:69-85` (redeem frees the cap slot), `backend/internal/api/ws.go:59` | **Reconnect churn floods presence.** The per-user ticket cap counts only unredeemed tickets, so a client can loop ticket → connect → close with no limit. Each first connect runs `contactHexIDs` (a DB query) and sends `presence` online/offline to every contact. One account can spam online/offline events to all its contacts and add DB load. | Rate-limit `POST /api/ws/ticket` per user (e.g. 20/min, reusing `limiter`), or debounce the offline/online presence fan-out (e.g. send offline only after 5 s with no socket). |
| I1 | Info | CWE-613 | `backend/internal/api/sessions.go:17-22`; `ticket.go` | Revocation, tickets and the 4001 close are per process. With more than one instance, a revoked token works on another instance for up to 10 s (as documented), but **sockets on other instances are never closed** (`Hub.Revoke` only reaches local conns), and a ticket only redeems on the instance that issued it. That's fine with a single instance today. | Before scaling out, add a shared store or pub/sub for bumps (Redis or a Mongo change stream) so every instance updates its cache and closes sockets. |
| I2 | Info | CWE-208 / BREACH | `backend/internal/api/middleware.go:32-133` | Gzip on JSON that holds secrets (login token, webhook path, invite code) is **not exploitable as BREACH**. A cross-site attacker can't send authenticated requests, because auth is a Bearer header with no cookies, and the token response is under the 1 KB threshold anyway. This becomes relevant if cookie auth (the M6 option) is ever added: then turn off gzip on `/api/auth/*`, `/api/ws/ticket` and webhook create. | None now. |

## Focus areas checked (no finding)

- **Token version** (`sessions.go`, `store.go`): a token without `tv` gets `ErrNoTokenVersion`, which is a 401.
  `tv` is compared exactly. A deleted user gets a 401. A store error gives a 500 (`s.internal`), not a 401, and CSOT
  caps it at 5 s. A bump updates this process's cache before returning, so revocation here is immediate.
  `versionCache.set` never lowers a live entry, so a request that read the DB before the bump can't bring the old
  version back. An entry that expired and is then overwritten by a slow pre-bump read would need a DB read longer
  than 10 s, but CSOT is 5 s. A full cache skips the insert and falls back to the DB, so revocation still holds.
  `UpdatePassword` sets the hash and increments `$inc tokenVersion` in one write.
- **WS ticket** (`ticket.go`): 32 bytes from `crypto/rand` (256 bits), base64url. Only the SHA-256 is stored. Redeem
  decodes and checks the length, then looks up, deletes and checks expiry under one mutex, so it is single use even
  with concurrent redeems (an expired ticket is consumed too). TTL is 30 s. The caps are 5 per user and 100k global,
  with an O(n) sweep at most once per TTL. Redeem checks `tv` again. `?token=` is gone: `ws.go:31` reads only
  `ticket`, and `/ws` is skipped in `withLogging`, which never logs the query. The ticket is not in any error or log
  line. The 401 body is a fixed string.
- **4001**: `Hub.Revoke` closes each conn's `revoked` channel once, and `writeLoop` closes the socket with
  4001 `session revoked`. Password change and logout-all both call `revoked()`. The client stops reconnecting on
  4001 and either signs out or reconnects with the new token after its own password change (`chat_store.dart:172-200`).
- **Dummy bcrypt** (`auth.go`): `dummyHash` is `$2a$10$` and `HashPassword` uses `DefaultCost` (10), so the cost
  matches (`auth_test.go` asserts it). It runs only on `ErrNotFound`. Passwords over 72 bytes fail fast in both
  paths, so timing stays equal. `ValidatePassword` requires 8 runes and at most 72 bytes on register and
  change-password, which turns the old 500 into a 400.
- **Server and headers**: `ReadTimeout 30s`, `WriteTimeout 30s`, `IdleTimeout 120s`, `MaxHeaderBytes 16 KB`.
  `/ws` clears its deadlines before `Accept`, and gzip skips `/ws` (the header and logging wrappers don't wrap
  `w`, so hijack still works). `nosniff`, `Referrer-Policy: no-referrer`, `X-Frame-Options: DENY`,
  `CSP default-src 'none'; frame-ancestors 'none'`, and `Cache-Control: no-store` on `/api/*`. Compose binds
  `127.0.0.1:8088`.
- **Invites and webhooks**: the code rotates on every leave and kick, and the expiry is kept across the rotation.
  `inviteUsable` enforces expiry in both `GroupByInvite` and the atomic `JoinGroup` filter. `expiresInHours` is
  limited to 0-720. Webhooks can only be created by the owner (`groupFor(..., true)`), and `removeMember` disables
  the departing member's hooks (self-leave included). `WebhookByToken` filters out `disabled`. If disabling fails,
  that is logged and the hook stays live (documented trade-off).
- **Client**: the token and ticket are never logged. The `debugPrint` calls only print error objects, and
  `wsTicket()` says "never log or store". The ticket is fetched fresh before every connect and goes over `wss` when
  `API_URL` is `https`. A 401 on an authenticated call whose token is still current ends the session
  (`api_client.dart:153`). A 401 at login does not. The token from a password change replaces the stored one.
  Theme prefs (`theme_controller.dart`) are parsed through an enum allow-list with a fallback, so they hold no
  sensitive data and accept no injected values.

## Status of original findings

| ID | Status | Notes |
|---|---|---|
| H1 | **Partial** | Fixed: the `tv` claim, logout-all, revoke on password change, a 401 for deleted users, and socket close. Still open: 30-day tokens with no refresh rotation, a single-device logout that only clears the client (that token stays valid until logout-all), and no per-device session list. Planned follow-ups. |
| M1 | **Partial** | Timeouts and `MaxHeaderBytes` are done, and compose binds loopback. There is still no TLS, and the app still defaults to `http://`. See N2 before adding the proxy. |
| M2 | **Partial** | Messages (30/10 s), typing, 10 sockets per user, and slow-consumer close are done. `read` and other frames are still unthrottled, and the typing key can be bypassed (N1). |
| M3 | **Fixed** | Register: 10 per address per hour, counted before bcrypt. The global bcrypt semaphore is still a follow-up. Proxy caveat in N2. |
| M4 | **Fixed** | One-time ticket. `?token=` is removed. |
| M5 | **Partial** | (b) timing is fixed. (a) the register 409 is still open (accepted UX trade-off). (c) `/api/users` exact-email lookup is still unthrottled. |
| M6 | Open | The token is still in `shared_preferences`, and there is no web CSP (it needs a new dependency or web config). |
| L1 | **Fixed** | Minimum is 8 characters. There is no common-password blocklist yet. |
| L2 | **Fixed** | Over 72 bytes gives a 400. |
| L3 | Open | `Access-Control-Allow-Origin: *`. This is safe while auth stays Bearer-only. |
| L4 | Open | `InsecureSkipVerify: true`. This is safe while auth stays ticket-only. |
| L5 | **Fixed** | HSTS is pending TLS. |
| L6 | **Partial** | Rotates on leave, and expiry is optional (default: never). The code is still shown to every member. |
| L7 | **Fixed** | Hooks are disabled when their creator leaves or is kicked. |
| L8 | Open | Unknown webhook tokens are still unthrottled. |
| L9 | Open | No block list. |
| L10 | Open | The port binding improved. There is still no Mongo auth or container hardening keys. |
| L11 | Open | Product decision (E2EE). |

## Recommended next steps

1. N1: add an all-frame budget, then key typing after lookup and throttle `read` (S).
2. N2: add `TRUSTED_PROXIES` before any TLS proxy goes in (S).
3. N3: check the version again after `hub.Add` (S). N4: add a ticket-issue limit (S).
4. Carry over: M5(c) user search limit, L8, then H1 refresh tokens and M6 secure storage (both need approval).
