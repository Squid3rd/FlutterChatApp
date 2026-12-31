# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Breaking

- **Everyone must log in once.** Tokens without the new `tv` (token version) claim are rejected with 401.
- `POST /api/me/password` now returns `200 {token, user}` instead of 204. Every other session is revoked, so
  clients must store the returned token.
- `GET /ws?token=` is removed. Get a one-time ticket from `POST /api/ws/ticket`, then connect with `/ws?ticket=`.
- `docker-compose.yml` binds the backend (`8088`) and Mongo (`27027`) to `127.0.0.1` only. To reach the backend
  from other machines, put a TLS reverse proxy in front and set `TRUSTED_PROXIES`.

### Added

- Reply to a message, from the hover toolbar, the long-press menu or Ctrl+K. Sends accept `replyTo` (a message id in
  the same conversation) and messages carry the original as `replyTo: {id, senderId, botName?, text, deleted?}`.
  Tapping the quote jumps to the original. Quotes follow edits and deletes.
- `POST /api/auth/logout-all` (204): signs out every device, including this one.
- `POST /api/ws/ticket` → `{ticket, expiresIn}`: single-use WebSocket ticket, valid for 30 s.
- WebSocket close codes: `1008` (too many sockets or frame flood), `1013` (slow client or temporary server error;
  reconnect and sync), `4001` (session revoked; sign out).
- WS `error` events carry `code: "rate_limited"`, `retryAfter` and, for a rejected `message.send`, `clientId`.
- Env vars `REGISTER_LIMIT_PER_HOUR` (default 10) and `TRUSTED_PROXIES` (CIDR list; read the client IP from
  `X-Forwarded-For` only behind these proxies). Compose passes both from `.env`.
- Invite codes accept an optional expiry (`expiresInHours`, 0–720).
- App: Ctrl+K / Cmd+K command palette inside a chat (slash commands, jump to chat, edit last, react, cycle theme).
- App: theme picker in Profile → `// appearance`: system / light / dark mode and the `devchat`, `dracula`,
  `solarized` and `matrix` palettes, saved on the device. `/theme` cycles the palette.
- App: a notice when the socket is rejected or revoked, and a "sign out of all devices" action.

### Changed

- Messages keep at most 20 previous versions and 16,000 characters of history. Chat list previews no longer carry it.
- Passwords must be 8 characters to 72 bytes. Longer passwords return 400 instead of 500.
- Invite codes rotate whenever a member leaves or is kicked.
- A slow WebSocket client is closed with 1013 instead of silently losing events.
- App: reconnects use jittered exponential backoff (up to 15 s), and every connect fetches a fresh ticket.
- App: typing and presence events no longer rebuild the whole message list, and parsed markdown is memoized.
- Unread counts skip read conversations and use the `_id` index.
- JSON responses of 1 KB or more are gzipped when the client accepts it.

### Fixed

- Resending a message after a lost confirmation no longer stores it twice: `clientId` is unique per sender and
  conversation (new partial index on `messages`, created at startup; existing messages are not touched). The app also
  recognises such a message on reload instead of showing a failed copy.

### Security

- Edits, deletes and reactions are limited to 30 per 10 s per user.
- The Mongo user name and password are no longer logged when the connection fails.
- Token revocation: logout-all and password change bump the user's `tokenVersion`. Old tokens get 401 and open
  sockets close with 4001.
- Tokens no longer appear in URLs or proxy logs (WS ticket replaces `?token=`).
- Rate limits: register 10/h per address, messages 30/10 s per user (WS + REST), typing, read marks, WS tickets
  20/min per user, 40 frames/2 s per socket, 10 sockets per user. REST answers 429 with `Retry-After`.
- Login runs bcrypt for unknown emails too, so response time no longer reveals whether an account exists.
- Server timeouts (read/write 30 s, idle 120 s), 16 KB header cap, 5 s DB operation timeouts.
- Security headers on every response: `X-Content-Type-Options`, `Referrer-Policy`, `X-Frame-Options`, CSP, and
  `Cache-Control: no-store` on `/api/*`.
- A member's group webhooks are disabled when that member leaves or is kicked.
- Still open: refresh-token rotation, TLS, secure token storage on the client (M6). See
  [docs/team/phase0-hardening-polish/06-security-review.md](docs/team/phase0-hardening-polish/06-security-review.md).
