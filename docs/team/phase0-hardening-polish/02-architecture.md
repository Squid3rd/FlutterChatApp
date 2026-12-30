# phase0-hardening-polish — task breakdown

Source: [../system-assessment/00-plan.md](../system-assessment/00-plan.md), findings in
[06-security-review.md](../system-assessment/06-security-review.md) and
[08-performance-review.md](../system-assessment/08-performance-review.md).
No new dependencies (stdlib only). Auth-model items 0.7/0.8 are **on hold** pending owner approval.

## Stream A — [backend] (owner: backend-engineer, files: `backend/**`, `docker-compose.yml`)

- A1 (P1) Unread count: skip count when conversation is read by the user; range-filter on `_id` (ObjectID from lastReadAt) so the index is used.
- A2 (P3) Hub: when a client's send queue is full, close that socket (policy violation / try again) instead of dropping the frame.
- A3 (M2) Rate-limit WS `message.send` and `typing` frames and REST message send per user; cap sockets per user (e.g. 10).
- A4 (M3) Rate-limit `POST /api/auth/register` per IP (reuse `limiter.go`).
- A5 (M1) `http.Server` ReadTimeout/WriteTimeout(non-WS)/IdleTimeout; DB op timeouts via context; gzip for JSON responses (not WS, not small bodies); security headers (`X-Content-Type-Options`, `Referrer-Policy`, `X-Frame-Options`, minimal CSP for API). Bind compose port to `127.0.0.1`.
- A6 (M5/Low) Login: run bcrypt against a dummy hash for unknown emails (constant time); password min 8, reject >72 bytes with 400 (not 500).
- A7 (Low) Invites: optional expiry + rotate code when a member leaves/is kicked; disable a group webhook when its creator leaves the group.
- A8 (Perf) User search: ensure an index supports the query or bound it.

## Stream B — [frontend] reliability + chat palette (owner: frontend-engineer #1)

Files: `app/lib/services/socket_service.dart`, `app/lib/ui/chat/**`, `app/lib/ui/chat_screen*`, `app/lib/state/chat_store.dart`, related tests.
- B1 (P4) Jittered exponential reconnect backoff.
- B2 (Perf) Memoize markdown parse per message (keyed by id + text/editedAt); narrow rebuilds so typing/presence events don't rebuild the whole message list (Selector / separate notifier).
- B3 (W5) Ctrl+K / Cmd+K command palette inside a chat: reuse the home palette component; actions = slash commands, jump to conversation, message actions on the selected/last message (reply-copy, edit last own, react), toggle theme (hook provided by Stream C via a callback/intent if available, otherwise omit).

## Stream C — [frontend] terminal themes (owner: frontend-engineer #2)

Files: `app/lib/design/**`, `app/lib/main.dart`, `app/lib/state/session.dart` or a new `app/lib/state/settings.dart`, `app/lib/ui/profile*` (settings entry), `app/DESIGN.md`, related tests.
- C1 (W8) Theme modes: system / light / dark plus terminal palettes (e.g. `devchat` default, `dracula`, `solarized`, `matrix`) built purely from tokens; persisted via `shared_preferences`; picker in profile/settings; respect contrast (WCAG AA) and `Motion.of`.
- C2 Expose a `ThemeController` (ChangeNotifier) above the Navigator so Stream B can call "cycle theme".

## Stream D — auth model (APPROVED by owner 2026-12-30, runs after A + B land to avoid file conflicts)

- 0.7 `tokenVersion` claim, logout-all, revoke on password change.
- 0.8 WS short-lived ticket instead of `?token=`.
