# Project Profile

_Generated: 2026-12-25 — regenerate with /project-onboarding when stack changes_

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
| infra up | `docker compose up -d --build` (backend → :8088, mongo → :27027) |
| backend dev | `cd backend && go run .` (needs mongo; env: PORT, MONGO_URI, MONGO_DB, JWT_SECRET — see `.env.example`) |
| backend build / vet | `go build ./...` · `go vet ./... && go vet -tags e2e .` · `gofmt -l .` |
| backend e2e | start server, then `E2E_URL=http://localhost:8088 go test -tags e2e -run TestE2E -v .` |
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
- `backend/internal/api/` — `server.go` routes + REST handlers, `ws.go` socket read/write loops, `dto.go` JSON shapes + WS events
- `backend/internal/auth/` — bcrypt + JWT (HS256, 30-day tokens)
- `backend/internal/realtime/` — `Hub`: userID → sockets, fan-out, presence
- `backend/*e2e_test.go` — build-tagged end-to-end tests against a running server
- `app/lib/main.dart` — app root; `ChatStore` is provided in `MaterialApp.builder` (above the Navigator)
- `app/lib/models.dart` — User / Message / Conversation (mutable fields updated in place)
- `app/lib/services/` — `ApiClient` (REST, `apiBaseUrl`), `SocketService` (reconnecting WS)
- `app/lib/state/` — `Session` (token persistence), `ChatStore` (all chat state + WS event handling)
- `app/lib/design/` — devchat design system (tokens, theme, components, gallery). Import `design/design.dart`
- `app/lib/chat/` — pure-Dart logic: `markup.dart` (markdown, highlight, diff), `commands.dart` (slash commands)
- `app/lib/ui/` — screens (`auth`, `home`, `chat`, `profile`) and `ui/chat/` chat widgets (composer, rich message, extras)
- `app/test/` — unit (`markup_test`) and widget tests (`widget_test`, `chat_widgets_test`, `ux_test`); `chat_sync_test`, `connection_test`, `launch_test` cover reload, reconnect and startup

## Conventions

- Backend layering: handler (`api`) → `store`; no service layer. Handlers validate input, map store errors to
  status codes, then fan out events via `hub.Send(...)` to conversation participants.
- Errors: JSON `{"error": "..."}` via `writeError`; 500s logged with `slog` and returned as "something went wrong".
- Auth: `requireAuth` middleware passes `uid bson.ObjectID` to handlers; WS auth via `?token=`.
- WS protocol: client frames `message.send|typing|read`; server events `message.new|message.updated|typing|read|presence|user.updated|conversation.updated|conversation.removed|error`.
- Groups live in `conversations` (`group: true`, `key: "group:<id>"`). Never cache a group's membership: a kicked member must lose access at once.
- Webhook messages carry `botName`, and their `senderId` is the webhook, not a user. Only the token hash is stored;
  the token is a credential, so keep `/api/hooks/*` paths out of logs (`logPath`).
- Never send another user's email: `toUser` for others, `toSelf` for the account owner.
- Messages: soft delete; edits keep history in `edits[]`; reactions are an allow-list (`allowedReactions` in both `dto.go` and `models.dart` — keep in sync).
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
- `JWT_SECRET` (32+ chars) is required to start. Login limits are in memory, per process and per peer address
  (behind a reverse proxy all clients share one address).
- Security TODOs: tokens survive password change, CORS `*` / WS any origin, no email verification/password reset, no blocking.
