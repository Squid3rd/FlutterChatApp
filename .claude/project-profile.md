# Project Profile

_Generated: 2026-12-25 · updated 2026-12-30 (phase0-hardening-polish) — regenerate with /project-onboarding when stack changes_

Aurora Chat — realtime 1:1 and group chat. See [README.md](../README.md) (run steps, API table, WS protocol) and
[app/DESIGN.md](../app/DESIGN.md) (design system rules). Team rules: [CLAUDE.md](../CLAUDE.md).

## Stack

- Frontend: Flutter 3.50 / Dart 3.14, `material_ui` (Material moved out of the SDK in 3.47 — import
  `package:material_ui/material_ui.dart`, never `package:flutter/material.dart`), `provider`, `http`,
  `web_socket_channel`, `shared_preferences`, `google_fonts`, `intl`
- Backend: Go 1.26, stdlib `net/http` ServeMux (method patterns), `mongo-driver/v2`, `golang-jwt/v5`,
  `x/crypto/bcrypt`, `coder/websocket`
- DB: MongoDB 8 (collections `users`, `conversations`, `messages`; indexes created at startup in `store.New`)
- Infra: `docker-compose.yml` (mongo + backend), `backend/Dockerfile` (distroless). No CI yet.
- Package managers: `go mod`, `flutter pub`. Not a monorepo tool setup — two independent projects.

## Commands

| Task | Command |
|---|---|
| infra up | `docker compose up -d --build` (backend → 127.0.0.1:8088, mongo → 127.0.0.1:27027; loopback only) |
| backend dev | `cd backend && go run .` (needs mongo; env: PORT, MONGO_URI, MONGO_DB, JWT_SECRET, REGISTER_LIMIT_PER_HOUR, TRUSTED_PROXIES — see `.env.example`) |
| backend build / vet | `go build ./...` · `go vet ./... && go vet -tags e2e .` · `gofmt -l .` |
| backend e2e | isolated Mongo on a free port (e.g. `docker run -d --rm --name e2e-mongo -p 27099:27017 mongo:8`), server with `MONGO_URI=mongodb://localhost:27099 MONGO_DB=chatapp_e2e REGISTER_LIMIT_PER_HOUR=1000`, then `E2E_URL=http://localhost:<port> go test -tags e2e -run TestE2E -v .` |
| app install | `cd app && flutter pub get` |
| app dev | `flutter run -d chrome` (or `--dart-define=API_URL=http://<ip>:8088` for devices) |
| app lint / format | `flutter analyze lib test` · `dart format -l 120 lib test` |
| app tests | `flutter test` (unit + widget, no backend needed) |
| app build web | `flutter build web` |
| migrate | none — no migration tool; indexes are created idempotently at startup (`store.New`) |
| codegen | none |

Flutter SDK lives at `C:\src\flutter` (on user PATH).

## Structure

- `backend/main.go` — config from env, wiring, graceful shutdown
- `backend/internal/store/` — all Mongo access (models + queries); returns `ErrNotFound/ErrForbidden/ErrConflict`
- `backend/internal/api/` — `server.go` routes + REST handlers, `ws.go` socket read/write loops, `dto.go` JSON shapes + WS events,
  `sessions.go` (tv cache, logout-all, WS ticket), `limits.go` (rate-limit budgets), `clientip.go` (`TRUSTED_PROXIES`),
  `middleware.go` (security headers, gzip)
- `backend/internal/auth/` — bcrypt + JWT (HS256, 30-day tokens, `tv` claim), `ticket.go` (one-time WS tickets)
- `backend/internal/realtime/` — `Hub`: userID → sockets, fan-out, presence
- `backend/*e2e_test.go` — build-tagged end-to-end tests against a running server
- `app/lib/main.dart` — app root; `ChatStore` is provided in `MaterialApp.builder` (above the Navigator)
- `app/lib/models.dart` — User / Message / Conversation (mutable fields updated in place)
- `app/lib/services/` — `ApiClient` (REST, `apiBaseUrl`), `SocketService` (reconnecting WS)
- `app/lib/state/` — `Session` (token persistence, `onSigningOut` hook), `ChatStore` (all chat state + WS event handling;
  `revision` counts content changes only), `ThemeController` (mode + palette, persisted, provided above the Navigator)
- `app/lib/design/` — devchat design system (tokens, theme, components, gallery, `palettes.dart` = `DevPalette`
  devchat/dracula/solarized/matrix × dark/light, `palette_swatch.dart`). Import `design/design.dart`
- `app/lib/chat/` — pure-Dart logic: `markup.dart` (markdown, highlight, diff), `commands.dart` (slash commands)
- `app/lib/ui/` — screens (`auth`, `home`, `chat`, `profile`, `theme_picker`), `ui/chat/` chat widgets (composer, rich message,
  `command_palette` = Ctrl/Cmd+K, `connection_notice`), `pushed_routes.dart` (`PushedRoutes` observer; `main.dart` sets
  `Session.onSigningOut = routes.clear` so pushed screens are removed before `ChatStore` goes away)
- `app/test/` — unit (`markup_test`) and widget tests (`widget_test`, `chat_widgets_test`, `ux_test`); `chat_sync_test`, `connection_test`, `launch_test` cover reload, reconnect and startup;
  `session_auth_test`, `forced_sign_out_test`, `theme_test`, `chat_palette_test` cover auth, sign-out, themes and the palette

## Conventions

- Backend layering: handler (`api`) → `store`; no service layer. Handlers validate input, map store errors to
  status codes, then fan out events via `hub.Send(...)` to conversation participants.
- Errors: JSON `{"error": "..."}` via `writeError`; 500s logged with `slog` and returned as "something went wrong".
- Auth: `requireAuth` middleware passes `uid bson.ObjectID` to handlers and checks the JWT `tv` claim against the user's
  `tokenVersion` (10 s per-process cache). Logout-all and password change bump `tokenVersion`, so every old token gets 401
  and open sockets close with 4001. WS auth: `POST /api/ws/ticket` → `{ticket, expiresIn}` (single use, 30 s), then
  `GET /ws?ticket=`. `?token=` is gone — never put a token in a URL.
- Password: 8 characters (runes) to 72 bytes (`auth.ValidatePassword`; mirrored in the app's `passwordProblem`).
- Rate limits (`limits.go`, in memory, per process): register 10/h per address (`REGISTER_LIMIT_PER_HOUR`), login 10 fails
  per 15 min, messages 30/10 s per user (WS + REST), typing 30/10 s per user and 10/10 s per conversation, read 20/10 s
  per user, WS tickets 20/min per user (max 5 unredeemed), frames 40/2 s per socket, 10 sockets per user. 429 + `Retry-After`
  on REST; WS `error {code: "rate_limited", retryAfter, clientId?}`.
- Client address: `clientAddr` uses the socket peer unless it is in `TRUSTED_PROXIES` (CIDR list); then it walks
  `X-Forwarded-For` right to left. A malformed value stops startup.
- WS close codes: `1008` too many sockets or frame flood (no auto-reconnect into the cap), `1013` slow consumer or temporary
  server error (reconnect + sync), `4001` session revoked (sign out, no reconnect).
- WS protocol: client frames `message.send|typing|read`; server events `message.new|message.updated|typing|read|presence|user.updated|conversation.updated|conversation.removed|error`.
- Groups live in `conversations` (`group: true`, `key: "group:<id>"`). Never cache a group's membership: a kicked member must lose access at once.
- Webhook messages carry `botName`, and their `senderId` is the webhook, not a user. Only the token hash is stored;
  the token is a credential, so keep `/api/hooks/*` paths out of logs (`logPath`).
- Never send another user's email: `toUser` for others, `toSelf` for the account owner.
- Messages: soft delete; edits keep history in `edits[]`, trimmed by `store.TrimEdits` and never in `lastMessage`; `clientId` is unique per sender + conversation, so a resend returns the stored message; reactions are an allow-list (`allowedReactions` in both `dto.go` and `models.dart` — keep in sync).
- Replies: only `replyTo` (id) is stored; `Server.messageDTOs` attaches the original's current text, so render messages with it, not `toMessage`. The app keeps loaded quotes current in `ChatStore._syncQuotes`; a delete is final in `Message.applyFrom`.
- App state: `ChangeNotifier` + `provider`; `ChatStore._upsert` keeps one `User` instance per id; optimistic send with `clientId`.
- UI: only design tokens (`context.dev`, `Space`, `Radii`, `TypeScale`, `Motion.of`); one primary `DevButton` per view;
  durations via `Motion.of(context, …)`; follow the checklist in `app/DESIGN.md`.
- UI copy: CLI-style lowercase for chrome (`login`, `save`, `// section`), Thai sentences for guidance and errors.
- Tests: pure logic in `lib/chat/` gets unit tests; new widgets get a debug-mode widget test (catches layout asserts).

## Rules & budgets

- From CLAUDE.md: ask before new dependencies, destructive migrations, auth model changes, infra apply, commit/push.
- Commits: Conventional Commits, author `Squid3rd <squid3rd88@gmail.com>` (repo-local config); **no AI/Claude attribution lines**.
- Reply to the user in the language they write in (per CLAUDE.md).

## Gotchas

- Host ports 8080 and 27017 are used by other local projects; `localhost:27019` is the user's SSH tunnel to a remote Mongo — never point tests there.
- Use a separate `MONGO_DB` (e.g. `chatapp_e2e`) for tests/demo data and drop it afterwards; `chatapp` holds the user's data.
- `core.autocrlf=true`: files get CRLF in the working tree, except `*.go` (forced LF via `.gitattributes`, so
  `gofmt -l .` is reliable). Still run `gofmt -w .` after scripted edits to Go files.
- Flutter: a one-sided `Border` with `borderRadius` asserts in debug — draw gutters as separate widgets.
- Flutter web + puppeteer: synthetic keydown for `/` crashes the engine's key-location map; use `sendCharacter`.
- Backend does **not** auto-load `backend/.env` yet; env must be exported (or use compose).
- `JWT_SECRET` (32+ chars) is required to start. All limits, the tv cache, tickets and `Hub.Revoke` are per process:
  more than one instance needs shared state first. Behind a reverse proxy, set `TRUSTED_PROXIES` or all clients share one
  rate-limit key.
- Compose binds both ports to 127.0.0.1 (Mongo has no auth). Expose beyond the machine only through a TLS proxy.
- e2e registers dozens of users from one address: run the server with `REGISTER_LIMIT_PER_HOUR=1000` against an isolated
  Mongo on a free port (not 27017/27019/27027) and remove it afterwards.
- Security TODOs (see `docs/team/phase0-hardening-polish/06-security-review.md`): 30-day tokens with no refresh rotation,
  single-device logout only clears the client, no TLS (app defaults to `http://`), token in `shared_preferences` (M6),
  CORS `*` / WS any origin, unknown webhook tokens unthrottled, no email verification/password reset, no blocking.
