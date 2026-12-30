# 04 — Backend notes: phase0-hardening-polish (Stream A)

Scope: `backend/**` and `docker-compose.yml`. No new dependencies. Held items 0.7 and 0.8 (token revocation,
WS ticket) were **not** touched.

## Per item

| Item | Change | Files |
|---|---|---|
| A1 (P1) unread count | `UnreadCount` returns 0 with no query when `lastRead >= lastMessage.createdAt` (most chats). Otherwise it adds `_id >= firstIDAt(lastRead)` (an ObjectID holding only the second), so the `{conversationId, _id}` index skips read history. `createdAt > lastRead` keeps it exact inside that second. Safe for older messages whose `_id` the driver generated, because their id second is never before their `createdAt` second. | `internal/store/store.go`, `store_test.go` |
| A2 (P3) slow consumer | When a socket's 64-frame queue is full, `Conn.Overflowed()` closes (once, with one `slog.Warn` per conn instead of one per frame). `writeLoop` then closes the socket with **1013 Try Again Later** (`"client too slow, reconnect"`). The app already reconnects on any close and resyncs. | `internal/realtime/hub.go`, `hub_test.go`, `internal/api/ws.go` |
| A3 (M2) message/typing/socket limits | Per user, shared by WS `message.send` and `POST /conversations/{id}/messages`: **30 messages per 10 s**. Typing: **10 frames per 10 s per user per conversation** (the app sends at most 1 every 2 s). The WS check runs before the conversation lookup, so a flood never reaches Mongo. Sockets: **max 10 per user** (`realtime.MaxConnsPerUser`). Extra sockets are accepted, then closed with **1008 Policy Violation** (`"too many connections"`). REST gets `429` + `Retry-After`. | `internal/api/limits.go`, `limiter.go`, `ws.go`, `server.go` |
| A4 (M3) register | Per client address: **10 per hour** by default (`REGISTER_LIMIT_PER_HOUR`). It is counted after input validation and before bcrypt. Over the limit: `429` + `Retry-After` (seconds left in the window), body `too many sign-ups from this address, try again later`. | `server.go`, `limits.go`, `main.go` |
| A5 (M1/P11/P12/L5) | `http.Server`: `ReadTimeout 30s`, `WriteTimeout 30s`, `IdleTimeout 120s`, `MaxHeaderBytes 16 KB` (`ReadHeaderTimeout 10s` kept). `/ws` clears both deadlines before the upgrade (`clearDeadlines`). A test proves a socket outlives a 100 ms WriteTimeout. Mongo: client-wide CSOT `SetTimeout(5s)` applies to every op whose context has no deadline (e.g. the WS read loop). Startup index creation gets its own 2 min deadline. Gzip: stdlib `compress/gzip` for `application/json` responses ≥ 1 KB when the client accepts gzip. Never applied to `/ws`. Writers are pooled, and every non-WS response gets `Vary: Accept-Encoding`. Security headers on every response: `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `X-Frame-Options: DENY`, `Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`, plus `Cache-Control: no-store` on `/api/*`. Compose publishes the backend on `127.0.0.1:8088` only. | `main.go`, `internal/store/store.go`, `internal/api/middleware.go`, `middleware_test.go`, `ws.go`, `docker-compose.yml` |
| A6 (M5b/L1/L2) | Login for an unknown email runs bcrypt against a fixed DefaultCost dummy hash, so timing matches a real account. `auth.ValidatePassword`: min **8 characters** (runes), max **72 bytes**. Longer passwords now get a 400 instead of a 500 from bcrypt. Used by register and change-password. | `internal/auth/auth.go`, `auth_test.go`, `server.go` |
| A7 (L6/L7) | The invite code now rotates on **every** leave as well as on a kick (one line in `RemoveMember`). Optional expiry: `POST /api/conversations/{id}/invite` accepts an optional `{"expiresInHours": n}` (0–720). Omitting it, or sending 0, means the code never expires, same as before. An empty body is still accepted. The expiry is stored as `inviteExpiresAt`, enforced in `GroupByInvite`/`JoinGroup`, kept through leave/kick rotations and cleared by a reset without expiry. Expired codes give the existing 404 `invite is invalid or was reset`, so the app's Thai mapping still applies. Webhooks: when a member leaves or is kicked, the webhooks they created in that group get `disabled: true` (`DisableWebhooksBy`). `WebhookByToken` ignores disabled hooks, so the URL answers 404 `unknown webhook`. A failure to disable is logged at Error and does not fail the leave. | `internal/store/groups.go`, `webhooks.go`, `internal/api/groups.go`, `webhooks.go`, `dto.go`, `server.go` |
| A8 (P10) user search | Added a `users {name: 1}` index (created at startup). The query sorts by name with limit 20, so Mongo walks name index keys in order and applies the regex to the keys. It stops after 20 matches instead of a collection scan plus an in-memory sort. Matching is unchanged (substring, case-insensitive, or exact email). The 5 s CSOT bounds the worst case (no matches). | `internal/store/store.go` |

## API / protocol changes (all additive)

- **WS `error` event**: new optional fields. It is now sent only to the socket that sent the bad frame (it used
  to go to all the user's sockets).
  ```json
  {"type":"error","error":"sending too fast, try again in 4 s","code":"rate_limited","retryAfter":4,"clientId":"c-123"}
  ```
  - `code`: `rate_limited` (the only code so far). It is absent for other errors.
  - `retryAfter`: seconds. Only sent with `rate_limited`.
  - `clientId`: echoed for a rejected `message.send`, both on rate limits and on validation errors such as
    `message is empty`. The client can mark that optimistic message failed.
- **WS close codes**: `1008` + `"too many connections"` (more than 10 sockets for one user). `1013` + `"client too slow,
  reconnect"` (send queue overflow). A normal reconnect is the right reaction to both.
- **REST 429** with `Retry-After` on: `POST /api/conversations/{id}/messages` (`sending too fast, try again in N s`)
  and `POST /api/auth/register`.
- **New error strings** (the app's Thai map in `app/lib/services/api_client.dart` needs entries):
  `password must be at least 8 characters`, `password must be at most 72 bytes (a Thai character counts as 3)`,
  `new password must be at least 8 characters`, `new password must be at most 72 bytes (...)`,
  `too many sign-ups from this address, try again later`, `sending too fast, try again in N s` (dynamic).
  The old `... at least 6 characters` strings are gone.
- **DTO fields**: `conversation.inviteExpiresAt` (group, optional). `webhook.disabled` (optional, true once its creator
  left).

## Env vars

| Var | Default | Notes |
|---|---|---|
| `REGISTER_LIMIT_PER_HOUR` | `10` | Sign-ups per client address per hour. **e2e runs need it raised** (e.g. `1000`): the suites register about 60 users from one address. Added to `backend/.env.example`. |

## README sections to update (tech-writer)

- **Quick start / Docker**: the backend is now published on `127.0.0.1:8088` only. A phone on the LAN can't reach the
  compose backend any more. Run `go run .` on the host instead, or change the port mapping on purpose (and put TLS in
  front) when testing from a real device.
- **Backend environment** table: add `REGISTER_LIMIT_PER_HOUR`.
- **API** table: `POST /api/conversations/{id}/invite` takes optional `{expiresInHours}`. Add 429s on register
  and message send. Passwords are 8 characters to 72 bytes.
- **WebSocket protocol**: the `error` event fields (`code`, `retryAfter`, `clientId`), the limits (30 msg / 10 s, typing 10 / 10 s
  per conversation, 10 sockets per user) and close codes 1008/1013.
- **Webhooks**: a webhook stops working (404) when the member who created it leaves the group.
- **Tests**: run the server with `REGISTER_LIMIT_PER_HOUR=1000` before `go test -tags e2e`.

## Frontend follow-ups (Stream B / later, not done here: app/** out of scope)

- Client-side password check `< 6` → `< 8` in `ui/auth_screen.dart:41` and `ui/profile_screen.dart:106`. Add the new Thai
  error strings.
- Handle `error` events with `code: rate_limited` + `clientId`: mark the optimistic message failed and show a "sending too fast" hint.
- Optional: show `webhook.disabled` in the webhook list, and an invite-expiry picker.

## Verification

- `go build ./...`, `go vet ./...`, `go vet -tags e2e .`, `gofmt -l .`: clean.
- `go test ./...`: all packages pass. New unit tests cover the limiter's `retryAfter`/`wait`, `retrySeconds` and
  `throttleFrame`; password validation and the dummy hash cost; hub queue-full close, the slow socket isolated from others,
  and the socket cap; `firstIDAt` bounds; gzip on/off cases, the 204 status kept, security headers; a socket outliving
  the server WriteTimeout.
- **e2e not run**: there is no local `mongod` binary, and starting docker was out of bounds. Before merging, run the e2e
  suites against an isolated Mongo with `REGISTER_LIMIT_PER_HOUR=1000`.

## Follow-ups / not done

- A global bcrypt semaphore (M3 second half) and per-address throttling of unknown webhook tokens (L8).
- A `/api/users` search rate limit (M5c) and a WS frame budget for frame types other than `message.send`/`typing` (`read`,
  invalid frames). Each still costs at most one Mongo lookup.
- Limits are per process (in-memory), like the existing login limits. They need a shared store when the backend scales out.
- No metrics yet for overflow closes or rate-limit hits; the logs only show the once-per-conn overflow warning.

## Fix loop 1

Addresses 06-security-review N1–N4 and 07-review 🟡 2–5 (backend only).

| Item | Change | Files |
|---|---|---|
| N1 / review 4 | Per-socket `frameBudget` for every frame (valid or not): 40 per 2 s; a socket that keeps sending through a second, grace budget of `rate_limited` errors is closed with 1008. `typing` now has a per-user budget (30 / 10 s, key = uid) checked before the lookup, and the per-conversation budget (10 / 10 s) is taken only after membership is confirmed, so random ids add no limiter keys. `read` is limited to 20 / 10 s per user, shared with REST `POST /conversations/{id}/read` (the app already ignores markRead errors). Every limiter key is now a uid, a real membership, or (frame budget) a single key per socket. | `internal/api/limits.go`, `ws.go`, `server.go` |
| N2 | `TRUSTED_PROXIES` (CIDRs or single IPs, default empty). `clientAddr(r, trusted)` reads `X-Forwarded-For` only when the peer is trusted, walking all XFF headers right to left past trusted hops; a garbage entry stops at the last good hop. Malformed config → refuse to start. | `internal/api/clientip.go` (new), `main.go`, `.env.example` |
| N3 / review 2 | `userFromTicket` returns the ticket's token version. New `admit` does `hub.Add`, then rechecks the version: mismatch or deleted user → unregister and close 4001; store error → close 1013 (not 4001, which would sign the app out). | `internal/api/sessions.go`, `ws.go` |
| N4 | `POST /api/ws/ticket`: 20 per minute per user → 429 + `Retry-After`. 20 rather than 10 because the e2e socket-cap test opens 11 sockets for one user in well under a minute; 20 still caps presence churn to one on/off pair per 3 s. | `sessions.go`, `limits.go` |
| Review 3 | Every refused frame, including a failed conversation lookup, echoes `clientId` (`handleFrame.fail`). | `ws.go` |
| Review 5 | README: `/api/ws/ticket`, `/api/auth/logout-all`, password change 200 `{token,user}`, `?ticket=`, close codes 1008/1013/4001, `error` fields, limits, 429 + Retry-After, password rule, `REGISTER_LIMIT_PER_HOUR`, `TRUSTED_PROXIES`, compose bound to 127.0.0.1. | `README.md` |

`readLoop` was split into `readLoop` (budget + parse), `handleFrame` (lookup + dispatch) and `newConversationLookup`.

### Verification

- `go build ./...`, `go vet ./...`, `go vet -tags e2e .`, `gofmt -l .`: clean.
- `go test -count=1 ./...`: all 5 packages pass. **Not run with `-race`**: it needs cgo, and there is no gcc on this machine.
- New unit tests: `TestParseTrustedProxies`, `TestClientAddrBehindTrustedProxies` (11 cases), `TestFrameBudgetThrottlesThenCloses`,
  `TestThrottleFrame` (rewritten: typing per user, read throttled), `TestAdmitRechecksVersionAfterRegistering`,
  `TestAdmitRegistersCurrentSession`, `TestWSTicketIssueIsRateLimited`.
- e2e not run here (QA owns the isolated Mongo run). The existing e2e expectations still hold by design: the 11th typing frame
  hits the per-conversation limit, 11 tickets fit in 20/min, and the open-ticket cap (5) still answers 429 first.

### Follow-ups

- compose does not pass `TRUSTED_PROXIES` / `REGISTER_LIMIT_PER_HOUR` to the container yet (root file, out of this scope).
- App: on a 429 from `/api/ws/ticket`, back off using `Retry-After` (app/** out of scope).
