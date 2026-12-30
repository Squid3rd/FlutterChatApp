# System assessment — consolidated plan (2026-12-30)

Sources: [01-feature-opportunities.md](01-feature-opportunities.md) · [06-security-review.md](06-security-review.md) ·
[08-performance-review.md](08-performance-review.md). Assessment only — no source changed.

## Verdict

| Area | Verdict |
|---|---|
| Security | PASS (conditional) — 0 Critical · 1 High · 6 Medium · 11 Low. OK for dev/LAN; not internet-ready until H1, M1–M3 fixed. |
| Performance | One node ≈ a few thousand concurrent users (estimate, no load test). First limits: P1 unread N+1, reconnect storm (P3+P4), no horizontal scale (P2). |
| Product | Solid dev-chat core; missing replies, mentions/notifications, uploads, message search, account safety. |

## Phase 0 — Hardening — done (2026-12-30)

Delivered in [phase0-hardening-polish](../phase0-hardening-polish/) (security review PASS, code review APPROVE).
Auth model change (0.7, 0.8) approved by the owner on 2026-12-30.

| # | Item | Source | Effort | Status |
|---|---|---|---|---|
| 0.1 | Unread count: skip when read + range on `_id` | P1 | S | Done |
| 0.2 | Close slow sockets instead of silently dropping frames | P3 | S | Done |
| 0.3 | Jittered reconnect backoff | P4 | S | Done |
| 0.4 | Rate limit register, WS/REST messages, typing; cap sockets/user | M2, M3 | S–M | Done |
| 0.5 | Server timeouts, DB timeouts, gzip, security headers | M1, perf | S | Done |
| 0.6 | Constant-time login for unknown email, password min 8 / max 72 bytes | M5, Low | S | Done |
| 0.7 | Token revocation: `tokenVersion` claim, logout-all, revoke on password change | H1 | M | Done |
| 0.8 | WS auth via short-lived ticket instead of `?token=` | M4 | M | Done |
| 0.9 | Invite expiry/rotation, disable webhooks on creator leave | Low | S | Done |

Still open after Phase 0 (from [06-security-review.md](../phase0-hardening-polish/06-security-review.md)):

- H1 rest: refresh-token rotation (tokens last 30 days), server-side single-device logout, per-device session list.
- M1 rest: TLS via reverse proxy; the app still defaults to `http://`.
- M5 rest: register 409 reveals an account (accepted), exact-email user search is unthrottled.
- M6: token in `shared_preferences`, no web CSP (needs a new dependency or web config).
- L3 CORS `*`, L4 `InsecureSkipVerify`, L6 invite code visible to all members, L8 unknown webhook tokens
  unthrottled, L9 no block list, L10 no Mongo auth / container hardening, L11 E2EE decision.
- I1: revocation, tickets and limits are per process; shared state needed before scale-out.
- No global bcrypt semaphore; no common-password blocklist.

## Phase 1 — Quick wins / feel (≈ 1 week)

Done in Phase 0: ~~Ctrl+K palette in chats (W5)~~ · ~~terminal themes + light/system toggle (W8)~~ ·
~~memoize markdown parse / narrow rebuilds~~ (perf Medium).

Remaining: mute · pins · forward · offline outbox.

## Phase 2 — Core gaps (≈ 2–3 weeks)

Reply/quote (G1) → @mentions + notifications (G2/G3) · message search (G5) · image/file upload (G4, **new dep + storage
decision**) · block user · read state across devices.

## Phase 3 — Signature wow (≈ 2–4 weeks)

`@aurora` AI bot — `/ask`, `/tldr`, `/tr` (W1, **LLM provider + key**) · GitHub/CI cards with signed payloads (W3) ·
`/later` + `/burn` with a job runner (W7) · link previews · polls. Spike first: runnable snippets (W2), live
collaborative code blocks (W9).

## Scale-out (only when needed)

Redis/NATS pub/sub for hub, presence and limiter (P2, **new dep + infra**). TLS via reverse proxy, Mongo auth,
container hardening, CI with `govulncheck`/`gitleaks`.

## Open decisions for the owner

1. Audience: private team vs public internet (drives Phase 0 urgency and E2EE).
2. ~~Approve auth model change (0.7, 0.8)?~~ Approved 2026-12-30. Next: refresh tokens and M6 storage need approval.
3. AI provider and who pays (W1).
4. Upload storage: local disk / S3-compatible / Mongo GridFS (G4).
5. E2EE: Won't — conflicts with server search, webhooks and the AI bot?
