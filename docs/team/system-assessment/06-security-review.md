# 06 - Security Review: system-assessment

Scope: full audit of the existing system, not a diff. Covers `backend/` (`main.go`, `internal/auth`, `internal/api`
incl. `ws.go`, `groups.go`, `webhooks.go`, `internal/store`, `internal/realtime`), `docker-compose.yml`, `backend/Dockerfile`,
`app/lib/services`, `app/lib/state`, and the app's markup and link rendering. Read-only. No product code was changed.
This review does not repeat anything from `docs/team/ux-improvement/`. That audit has no security findings. Its N5,
about expired tokens, covers UX only.

## Verdict: PASS (conditional): no Critical findings, so nothing blocks the current dev/LAN use

Nothing found gives remote account takeover, injection or cross-tenant data access. Object-level authz is consistent.
Several issues **block an internet-facing deployment**. They need fixing first: H1 (no token revocation), M1 (no TLS or
server timeouts), M2 (no message or socket rate limits) and M3 (unthrottled register).

| Severity | Count |
|---|---|
| Critical | 0 |
| High | 1 |
| Medium | 6 |
| Low | 11 |
| Info / verified-OK | 9 |

Scanners: `govulncheck`, `gitleaks`, `semgrep` and `trivy` are not installed. Local Go is 1.25.5, but `go.mod` needs
1.26. Nothing was installed (that needs approval). Go and pub deps were checked by hand against `go.mod` and
`pubspec.yaml`. All are recent releases. Both lockfiles (`go.sum` and `pubspec.lock`) are committed.

## Findings

| ID | Sev | CWE | Location | Issue / exploit scenario | Fix | Effort |
|---|---|---|---|---|---|---|
| H1 | High | CWE-613 | `backend/internal/auth/auth.go:10`, `:26-36`; `internal/api/server.go:246-282`; `app/lib/state/session.dart:80-92` | **30-day bearer JWT that can't be revoked.** There is no `jti`, no session store and no token version. Logout only deletes the token on the client. Changing the password does not invalidate existing tokens. Scenario: a token leaks (device theft, `localStorage` read by XSS on the web build, proxy log, see M4). The victim changes their password, but the attacker keeps full REST and WS access for up to 30 days. The victim has no "log out everywhere" option. | Add `tokenVersion int` to `User`, put it in the claims as `ver`, and check it in `userFromToken` (one indexed read, or a small TTL cache). Bump it on password change and on a new `POST /api/me/logout-all`. Then move to short access tokens (15 min) plus rotating refresh tokens. **Auth model change: needs human approval.** | M (version) / L (refresh) |
| M1 | Medium | CWE-319, CWE-400 | `backend/main.go:56-61`; `docker-compose.yml:21-22`; `app/lib/services/api_client.dart:9-16` | **No TLS and no read/idle timeouts.** The server listens on plain HTTP. Compose publishes it on all interfaces (`8088:8080`), and the app defaults to `http://`. Only `ReadHeaderTimeout` is set. Scenario 1: on shared Wi-Fi, an attacker sniffs the login password and the 30-day token. Scenario 2 (slowloris): one host opens thousands of connections, sends headers and then trickles the body (the 64 KB limit allows this), or leaves keep-alives idle. Goroutines and file descriptors pile up until the server stops accepting. | Put TLS in front (Caddy or Traefik in compose) and bind backend to `127.0.0.1:8088` or the internal network only. In the app, refuse `http://` for non-loopback `API_URL` in release builds. Set `ReadTimeout: 30s`, `IdleTimeout: 120s` and `MaxHeaderBytes: 16<<10`. `WriteTimeout` can stay 0 because of WS, or use `http.ResponseController` per handler. | S (timeouts) / M (TLS) |
| M2 | Medium | CWE-770 | `backend/internal/api/ws.go:313-342`, `server.go:530-545`; `internal/realtime/hub.go:16-38`, `:75-80` | **No rate limit on messages, typing frames or sockets per user.** Scenario: one logged-in user runs a loop of `message.send` frames (4000 runes each) into a 50-member group. Each one is a Mongo insert plus a fan-out to 49 users times their sockets. It fills the DB and floods every member. Unlimited `typing` frames add fan-out with no DB cost. One token can also open thousands of `/ws` sockets, each with 2 goroutines and a 64-slot buffer. Slow sockets trigger a `slog.Warn` per dropped frame (`hub.go:79`), so the flood also floods the logs. | Add a per-user token bucket in `readLoop` and `postMessage`, using the existing `limiter` or `x/time/rate`. Example limits: 5 msg/s burst 20, typing 1 per 2 s per conversation. Cap sockets per user (e.g. 10) in `Hub.Add` and reject extras with close code 1008. Log dropped frames once per conn, not once per frame. | S/M |
| M3 | Medium | CWE-307, CWE-400 | `backend/internal/api/server.go:55`, `:92-124` | **Register has no rate limit.** It runs bcrypt with no authentication. Scenario: a script POSTs to `/api/auth/register` in parallel. Each request costs a bcrypt hash (~50-100 ms of CPU), so one client saturates the CPU and stalls logins. It also creates unlimited throwaway accounts for DM spam (L9). | Apply a per-address limiter (e.g. 10 per hour per `clientAddr`) before hashing. Also add a global bcrypt semaphore (e.g. NumCPU) shared by login, register and change-password. | S |
| M4 | Medium | CWE-598 | `backend/internal/api/ws.go:24`; `app/lib/services/socket_service.dart:42` | **The 30-day JWT goes in the WS query string (`/ws?token=`).** This app's own log skips `/ws` (`server.go:758`), so the gap is downstream. Any reverse proxy, load balancer, CDN or APM records full request URLs by default (nginx `$request`, Traefik access logs). Scenario: whoever can read the proxy logs (ops staff, a log aggregation SaaS, a leaked log bucket) gets tokens that work for up to 30 days and can't be revoked (H1). | Issue a short-lived one-time ticket via `POST /api/ws-ticket` (Bearer auth, TTL 30 s, single use, kept in memory) and connect with `/ws?ticket=`. Alternatively, accept the upgrade and require `{type:"auth",token}` as the first frame within 5 s. Until then, document "strip query strings from proxy logs". | M |
| M5 | Medium | CWE-204, CWE-203 | `backend/internal/api/server.go:116-118`, `:148-152`; `internal/store/store.go:199-215` | **User enumeration through 3 channels.** (a) Register returns `409 "this email is already registered"`. (b) Login skips bcrypt when the email doesn't exist, so a timing difference of about 50-100 ms reveals whether an account exists. (c) `GET /api/users?q=<exact email>` returns the user's id and name, with no rate limit. Scenario: an attacker checks a leaked email list against (c) at full speed, then targets the matches with password spraying or phishing. It also links email to real name. | (a) Accept this as a UX trade-off, or move to email verification. (b) On `ErrNotFound`, run `bcrypt.CompareHashAndPassword` against a fixed dummy hash. (c) Rate-limit `/api/users` per user (e.g. 30/min), or drop exact-email search and use invite codes or contact links instead. | S |
| M6 | Medium | CWE-922 | `app/lib/state/session.dart:14`, `:70-77` | **The token is stored in `shared_preferences`.** That is plaintext: `localStorage` on web, an XML prefs file on Android, `NSUserDefaults` on iOS. Scenario: on the web build, any XSS (in a future dependency, or a `google_fonts` CDN compromise) can read `localStorage['flutter.auth_token']`. On a rooted or backed-up Android device, the prefs file can be copied out. Either way the attacker gets a 30-day token that can't be revoked (H1). | Mobile and desktop: use `flutter_secure_storage` (Keychain / Keystore). **New dependency: needs approval.** Web: add a strict CSP to `app/web/index.html` (`default-src 'self'; connect-src <api>; font-src fonts.gstatic.com`), and consider an HttpOnly cookie plus CSRF token instead. That would also need a CORS change (L3). | M |
| L1 | Low | CWE-521 | `backend/internal/api/server.go:106`, `:254` | Minimum password length is 6 with no other check. A 6-character password falls quickly to spraying at 100 tries per 15 min per IP across many IPs. | Raise the minimum to 8 (NIST), block the top-10k common passwords, and keep allowing long passphrases. | S |
| L2 | Low | CWE-20 | `backend/internal/auth/auth.go:18-21`; `server.go:110-113`, `:272-276` | Passwords longer than 72 bytes make `bcrypt.GenerateFromPassword` return `ErrPasswordTooLong`. The user gets `500 "something went wrong"` on register or change-password, and the server logs an error. A long passphrase, or 19+ Thai characters (3 bytes each), triggers this. | Reject `len(pw) > 72` with a 400 and a clear message, or pre-hash with HMAC-SHA256 before bcrypt. | S |
| L3 | Low | CWE-942 | `backend/internal/api/server.go:731-743` | `Access-Control-Allow-Origin: *`. This is **not exploitable today**: auth is a Bearer header and no cookies are used, so a foreign origin can't send the token. It becomes Critical the day cookie auth is added (M6 option). | Use an `ALLOWED_ORIGINS` env allowlist and echo back only a matching `Origin` with `Vary: Origin`. | S |
| L4 | Low | CWE-1385 | `backend/internal/api/ws.go:28-30` | `InsecureSkipVerify: true` turns off the WS Origin check. This is **not exploitable as CSWSH today**: auth comes only from `?token=`, not from cookies, so a malicious page can't ride the victim's session. It is the same "safe only while there are no cookies" trap as L3. | Set `OriginPatterns` from the same allowlist as L3. | S |
| L5 | Low | CWE-693 | `backend/internal/api/server.go:716-729` (no header middleware) | No `X-Content-Type-Options: nosniff`, `Cache-Control: no-store` on authed JSON, `Referrer-Policy`, `Strict-Transport-Security` (once TLS exists) or `frame-ancestors`. Scenario: a shared proxy or browser cache keeps `/api/me` or `/api/conversations/*/messages` responses. | Add a `withSecurityHeaders` middleware that sets `nosniff`, `Cache-Control: no-store` for `/api/*`, `Referrer-Policy: no-referrer`, `Content-Security-Policy: frame-ancestors 'none'`, and HSTS behind TLS. | S |
| L6 | Low | CWE-613 | `backend/internal/store/groups.go:109-113`; `internal/api/server.go:352`; `app/lib/chat/invites.dart:13-14` | **Invite codes never expire.** Any member can see and share the code (`dto.InviteCode` goes to every member). It rotates only when someone is kicked, not on a voluntary leave. Scenario: a member leaves, keeps the code, and rejoins months later. Join grants the full history (`JoinGroup` keeps old messages readable). On the web, the code also sits in the URL (`?invite=`), so it ends up in browser history and static-host access logs. Entropy is fine: `rand.Text()` gives 128 bits. | Rotate the code when a member leaves too (cheap, one line in `RemoveMember`). Show `inviteCode` only to the owner, or add an "members can invite" flag. Optional: add `inviteExpiresAt`, and strip `?invite=` from the URL with `history.replaceState` once it has been read. | S |
| L7 | Low | CWE-284 | `backend/internal/store/webhooks.go:31-46`; `internal/store/groups.go:117-121` | **Webhooks outlive the people who created them.** The owner who created a webhook knows its URL. When they leave (ownership moves to the next member), the webhook keeps posting into the group as a bot. Nothing tells the new owner. The new owner can list and delete it, but has no reason to look. | When the owner leaves or ownership moves, delete or disable webhooks where `createdBy == target`, or notify the new owner. Consider a webhook "rotate token" action. | S |
| L8 | Low | CWE-770 | `backend/internal/api/webhooks.go:107-128` | The rate limit on `/api/hooks/{token}` applies only after a valid token is found. Unknown tokens are unlimited, and each one costs a read of up to 64 KB plus a Mongo lookup. Brute force is not possible (128-bit token, SHA-256 lookup). This is only a cheap DoS amplifier. | Add a per-address limiter for 404s (e.g. 60/min) before reading the body. | S |
| L9 | Low | CWE-799 | `backend/internal/api/server.go:412-445`; `internal/api/groups.go:38-82` | Anyone can open a DM with any user id, and anyone can add up to 49 users to a group without their consent. There is no block or report feature. Scenario: harassment or spam from throwaway accounts (made easy by M3). | Add a per-user block list, enforced in `sendMessage` and `openConversation`. For groups, use "invite instead of add" or pending membership. | M |
| L10 | Low | CWE-250, CWE-1104 | `docker-compose.yml:2-22`; `backend/Dockerfile:1`, `:8` | Container hardening is partial. The distroless `nonroot` runtime is good. Missing: `read_only: true`, `cap_drop: [ALL]`, `security_opt: [no-new-privileges:true]`, and memory/pids limits. Images are pinned by tag, not digest (`mongo:8`, `golang:1.26-alpine`, `distroless/static-debian12`). Mongo runs **without auth**. Its host port is loopback-only, but any container on the compose network, or a compromised backend, gets full DB access. | Add the hardening keys and pin image digests. Enable Mongo auth (`MONGO_INITDB_ROOT_*` plus an app user with `readWrite` on `chatapp` only), with credentials in `.env`. **Infra change: needs approval.** | S/M |
| L11 | Low | CWE-311 | `backend/internal/store/store.go:33-46` | No end-to-end encryption, and messages are stored in plaintext. Anyone with DB access (see L10, or a backup leak) reads every chat. This is a known product gap, not a bug. | Short term: Mongo auth plus encrypted volumes and backups. Long term, E2EE (Signal/MLS) is an L-sized product decision. It conflicts with server-side webhooks and search. | L |

## Verified OK (no finding)

- **IDOR / object authz:** every `{id}` route checks membership. `conversationFor` (`server.go:448-464`) covers
  conversation, message and group routes. `messageFor` (`:562-592`) loads the message's conversation and checks
  participation. `groupFor` (`groups.go:133-147`) checks ownership. Store updates repeat the check atomically
  (`ownerId` in the filter in `groups.go:110`, `:133`; `conversationId` in `DeleteWebhook`, `webhooks.go:74`). WS
  frames re-check membership through `lookup` (`ws.go:100-116`). Groups are never cached, so a kicked member loses
  access at once. Edit is own-messages only, and delete is own messages or the owner deleting bot messages. Removed
  members can't read history (`HasParticipant`).
- **Mass assignment:** every handler decodes into a small local struct (`updateMe` only touches name and bio). No raw
  body goes into the store.
- **NoSQL injection:** none found. Inputs are decoded as typed Go strings or ObjectIDs, so `{"$ne":…}` can't reach a
  filter (`inviteCode` is a `string`, `groups.go:85-87`). The search regex uses `regexp.QuoteMeta` (`store.go:203`).
  The email match is an exact string.
- **JWT validation:** HS256 is pinned with `WithValidMethods` (blocks `alg:none` and RS/HS confusion), `exp` is
  required, and `sub` is required and parsed as an ObjectID (`auth.go:39-50`). The secret must be at least 32
  characters, or the server won't start (`main.go:29-44`). Compose requires `JWT_SECRET` with no default. Gap (not
  scored): there is no `iss`/`aud`, which is fine while there is a single service.
- **Login brute force:** there is a per-address+email limit (10 per 15 min) and a per-address limit (100 per 15 min),
  IPv6 is grouped by /64, `X-Forwarded-For` is ignored, and the counter is taken before bcrypt (`server.go:126-175`).
  Change-password has a per-user limit. Caveat: the limits live in memory, so they reset on restart and aren't shared
  across replicas. Behind a reverse proxy, every client becomes one address. That needs a trusted-proxy setting
  before deployment (it ties to M1).
- **Input size:** REST bodies are capped at 64 KB (`server.go:708`), WS frames at 32 KB (`ws.go:229`), messages at
  4000 runes, names at 40 and bios at 140. Page size is at most 200 and the conversation list at most 200. Groups
  have at most 50 members and at most 10 webhooks. The webhook body is 64 KB and is truncated to 4000.
  `clientId` has no length limit, but the frame cap bounds it.
- **Webhook token:** 128-bit `crypto/rand`. Only the SHA-256 is stored (`webhooks.go:32-35`). The token is returned
  only once, kept out of logs by `logPath`, including the `//api/hooks/` variant (`server.go:747-752`), and limited
  to 30 per minute per hook.
- **Sensitive data exposure:** email goes only to the owner (`toSelf` vs `toUser`). Errors are generic, the 500 body
  is `"something went wrong"` and the detail is only logged. Invite codes travel in the body, not the URL. Former
  members are shown by name only.
- **Secrets:** `.env` and `.env.*` are git-ignored and docker-ignored. Only `.env.example` (empty value) is tracked.
  Git history has earlier weak placeholder secrets and a dev fallback in `main.go` and `docker-compose.yml` (values
  not reproduced here). They no longer work, because the 32-character check rejects them. **Any instance that ever
  ran with an old placeholder must rotate `JWT_SECRET`.** That invalidates all tokens, which is the only revocation
  available until H1 is fixed.
- **App rendering and links:** `markup.dart` renders `Text` / `TextSpan` only. There is no HTML, WebView or
  `Image.network`. Links (`https?://` only, `markup.dart:61`) are **copied** to the clipboard, not opened
  (`rich_message.dart:44`, `:93`). That rules out `javascript:` links and tap-to-phish. The invite parser accepts
  only `[A-Za-z0-9]{16,64}` (`invites.dart:9`). `apiBaseUrl` comes from a build-time define, not from user input.

## Missing security features (product backlog)

| Feature | Related | Effort |
|---|---|---|
| Refresh tokens + short access tokens | H1 | L |
| Logout-all / session list per device | H1 | M |
| Account deletion (and a `requireAuth` check that the user still exists) | H1 | M |
| Block / report user | L9 | M |
| Email verification, password reset | M5 | M |
| Security event log (login fail, rate-limit hit, kick, webhook create/delete) with user id | - | S |
| E2EE | L11 | L |
| CI with `govulncheck` + `flutter pub outdated` + `gitleaks` | supply chain | S |

## Suggested order

1. S-effort quick wins (one PR): M1 timeouts, M3 register limit, M5(b) dummy bcrypt, L2, L5, L6 rotate on leave,
   L8.
2. M2 per-user message and socket limits.
3. H1 token version + logout-all (needs auth-model approval), then M4 WS ticket.
4. Before any public deployment: TLS + compose hardening + Mongo auth (M1, L10), CORS and Origin allowlist
   (L3, L4), secure storage and CSP (M6).
