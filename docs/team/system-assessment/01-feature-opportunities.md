# System assessment: feature opportunities for Aurora Chat

## Goal

Aurora Chat already gets the realtime basics right and has a strong identity for developers (markdown, highlighted
code, edit diffs, slash commands, `LGTM` reactions, CI webhooks, Ctrl+K). What it lacks are the features people now
expect from any chat (attachments, replies, mentions, search, notifications), and it has no "signature" feature yet
that makes a developer pick it over Slack or Discord. This document lists the gaps, pitches developer-themed "wow"
features, and proposes a 3-phase roadmap.
Success metric (proposed): every Must gap closed by the end of Phase 2; at least 2 signature features shipped in
Phase 3; median messages per active user per day up 30% against today's baseline (ASSUMPTION: no analytics exist
yet, so a baseline has to be captured first, see Q1).

## Scope

- In: a product-level gap list, a wow-feature pitch, and a phased priority order. Effort is relative: S ≤ 2 days,
  M ≤ 1 week, L > 1 week for one engineer per layer.
- Out: technical design, data models, and cost estimates for paid APIs. Each roadmap item gets its own
  `docs/team/<slug>/` cycle.

## What already exists (do not re-specify)

1:1 and groups (≤ 50 members, owner, invite codes, kick, history visible on join) · optimistic send with `clientId`
and a REST fallback · edit with history and a line diff · soft delete · reactions from an allow-list
(`👍 🚀 👀 ❤️ 😂 LGTM`) · presence, typing, read receipts (`peerLastRead`) · unread count per chat and an unread
divider · fenced code with heuristic highlighting, inline `code`/**bold**/~~strike~~/links · paste-as-code tip ·
slash commands (`/help /me /code /shrug /tableflip /unflip /flip /roll /lgtm`) plus easter eggs (`sudo`, `rm -rf /`,
`:q`) · Ctrl/Cmd+K palette (on home only: start a chat, create a group, join) · group webhooks with `botName` (text
only, 30/min) · user search · profile with bio · dark theme (light tokens exist, but `ThemeMode.dark` is hard-coded) ·
reconnect and resync that has been hardened (see `docs/team/ux-improvement/07-review.md`).

## 1. Gap analysis (what a modern chat is missing here)

| # | Gap | Today in this codebase | User impact | Priority | Effort | Layers |
|---|---|---|---|---|---|---|
| G1 | Reply / quote a message | Messages have no reference to a parent message | In groups, answers lose their context | Must | M | db, api, ws, app |
| G2 | @mentions + mention highlighting | No parsing in `markup.dart`, no event | People cannot get someone's attention in a 50-person group | Must | M | app (parse), api (resolve, notify) |
| G3 | Notifications (in-app now, OS/push later) | Only the unread badge on home; nothing when the app is in the background or another chat is open | Messages get missed; the main reason a chat app gets dropped | Must | M (web/desktop local) · L (mobile push) | app, api, infra (push service) |
| G4 | File / image upload + inline preview | Text only, 4000 characters; no storage | Cannot share a screenshot, log file or design | Must | L | api, storage, app; **new dependency** (file picker; object storage or GridFS) |
| G5 | Message search (per chat and global) | Only user search exists (`/api/users?q=`) | Cannot find "that snippet from last week" | Must | M | db (text index), api, app |
| G6 | Mute / per-chat notification settings | None | Noisy webhook groups train users to ignore badges | Should | S | api, app |
| G7 | Pinned messages per chat | None | Runbooks, URLs and decisions get buried | Should | S–M | db, api, ws, app |
| G8 | Forward / share a message to another chat | None | People copy and paste by hand and lose who wrote it | Could | S | api, app |
| G9 | Offline outbox (queue that survives a restart) | Optimistic send exists, but pending messages live only in memory | Messages written on a train are lost if the app is closed | Should | M | app (`shared_preferences`) |
| G10 | Multi-device consistency | Several sockets per user work (Hub maps user → sockets); read state and drafts do not sync | Read on the laptop, still unread on the phone until a refresh | Should | S–M | api, ws, app |
| G11 | Account safety: logout everywhere, revoke tokens on password change, block a user, password reset | Listed as security TODOs in the project profile | Trust; required before a public launch | Must (before public launch) | M | auth, api, app (auth model change: needs human approval) |
| G12 | Threads (side panel) | None | Long technical discussions flood the main channel | Could (after G1) | L | db, api, ws, app |
| G13 | Voice notes | None | Nice on mobile; little value for the developer persona | Won't (now) | L | needs G4, plus recording dependency |
| G14 | Voice / video calls, screen share | None | High value but a separate product (WebRTC, TURN servers) | Won't (now) | L+ | infra, new dependencies |
| G15 | End-to-end encryption | Server reads all text (needed for webhooks, search, AI) | Privacy for 1:1; conflicts with G5 and W1 | Won't (now) | L+ | everything |
| G16 | Light theme toggle / follow the OS | Tokens exist; `themeMode` is fixed | Accessibility in bright rooms | Should | S | app |
| G17 | Delivery state per message (sent / delivered / seen) in groups | Read receipts exist for 1:1 (`peerLastRead`); groups show no per-member "seen" | Unclear who saw an announcement | Could | M | api, app |

## 2. Signature "wow" features (developer identity)

Wow = how likely users are to show it to a colleague (1–5). Effort is relative, as defined in Scope.

| # | Feature | User value | Wow | Effort | Layers | New dependency? | Risks |
|---|---|---|---|---|---|---|---|
| W1 | **AI pair bot `@aurora`**: `/ask <q>`, `/explain` on a code block, `/tldr` to summarize unread messages, `/tr` to translate between TH and EN. Replies come back as bot messages (the `botName` path already exists) | Catch up on 200 unread messages in seconds; ask a question without leaving the chat; Thai/English teams talk easily | 5 | M | api (LLM call, rate limit), app (commands, streaming display) | Yes: an LLM provider API key (HTTP only, no SDK needed) | Cost per call; privacy (chat text sent to a third party, so it must be opt-in per group); prompt injection from message text; streaming over WS needs a new event |
| W2 | **Runnable snippets**: a `▶ run` button on code blocks in `js`, `py`, `go`, `dart`; output posted as a reply card with the exit code and duration | "Does this work?" answered inside the chat | 5 | L | backend sandbox, api, app | Yes: a sandbox (an external execution API, or containers with gVisor/firecracker) | **Security**: running untrusted code (escape, crypto mining, outbound network); must have time/memory limits and no network. An external API is safer but costs money |
| W3 | **Rich dev cards for webhooks**: GitHub/GitLab/CI payloads (PR opened, CI ✅/❌, deploy) shown as structured cards with status color, repo@sha, and a link; plus a `/hooks/{token}/github` endpoint that reads GitHub's native JSON | Turns the existing webhook feature into a real dev-ops dashboard | 4 | M | api (payload parsers, HMAC signature check), app (card widget) | No | Payload formats change over time; spoofing if the signature is not checked; card noise (needs G6 mute) |
| W4 | **Rich link previews**, including special previews for GitHub PRs/issues, gists, and Stack Overflow | Context without leaving the app | 4 | M | api (server-side fetch, cache), app (card) | Maybe: an HTML parser (stdlib is enough for `<meta og:*>`) | SSRF (the server fetches user URLs, so internal addresses must be blocked); privacy; slow external sites (needs a timeout) |
| W5 | **In-chat command palette (Ctrl+K everywhere)**, extending today's home-only palette: jump to a chat, run a slash command, search messages (G5), and act on the focused message (`r` reply, `e` edit, `p` pin) | Keyboard-first flow that developers love; low cost because the palette and shortcuts exist | 4 | S–M | app only (plus G5 for search) | No | Shortcut conflicts on web (browser Ctrl+K); discoverability on mobile |
| W6 | **Polls / `/vote`** with live results (`/poll "deploy friday?" yes no`) | Quick team decisions (standups, deploy go/no-go) | 3 | M | db, api, ws, app | No | Vote changes and races; anonymous vs public votes (business rule) |
| W7 | **Scheduled and self-destructing messages**: `/later 9am <msg>`, `/burn 60s <secret>` (for sharing a token or password) | Respect time zones; share credentials without leaving them in history | 4 | M | api (scheduler, hard delete), app | No | Needs a background job in the backend (none exists today); a burned message must be really deleted, not soft-deleted; screenshots still possible (set expectations) |
| W8 | **Terminal mode theme + theme switcher**: `/theme dracula|solarized|gruvbox|green-screen`, monospace prompt-style log (`squid3rd@aurora:~$ hello`) | Pure identity and fun; cheap given the token system in `design/` | 3 | S | app only | No (can use `google_fonts`, already present) | Must keep WCAG AA contrast for each theme; DESIGN.md token rules |
| W9 | **Live collaborative code block**: a shared snippet everyone in the chat can edit in real time, with cursors | "Google Docs for snippets" during debugging | 5 | L | ws (operation sync), api, app (editor) | Probably (a CRDT library; a code editor widget) | Conflict resolution is hard; mobile editing UX; overlaps with existing editors (VS Code Live Share) |
| W10 | **Git-style message tools**: `/blame` (who first wrote a line inside a code block, using the edit history that is already stored), `git diff` view between two code messages, `/revert` for your own last edit | Builds directly on stored `edits[]` and the LCS diff in `markup.dart` | 3 | S | app (+ small api for revert) | No | Niche; must not confuse non-developers |
| W11 | **Status as code**: `/status 🎧 focus 2h` and a "do not disturb until" setting that holds notifications back and shows on presence | Respect focus time | 3 | S–M | api (user field, expiry), app | No | Depends on G3 to be meaningful |
| W12 | **Snippet library / `/gist`**: save any code block to a personal, searchable library; insert it with `/snip <name>` | Reusable commands and configs | 3 | M | db, api, app | No | Overlaps with G7 pins and G5 search |

## 3. Recommended roadmap

### Phase 1: Quick wins (about 2–3 weeks; mostly app only, no new dependencies)

1. **W5** Ctrl+K palette inside chats, with message actions (S–M)
2. **W8** Terminal themes + **G16** light/system theme toggle (S)
3. **G6** Mute per chat (S)
4. **G7** Pins (S–M)
5. **W10** Git-style tools built on `edits[]` (S)
6. **G9** Offline outbox (M, app only)
7. **G8** Forward (S)

### Phase 2: Core gaps (about 5–7 weeks)

1. **G1** Replies (M), the base for W2 output, W1 answers and G12 threads
2. **G2** Mentions (M), then **G3** notifications: in-app and browser/desktop first (M); mobile push later (L, needs infra)
3. **G5** Message search (M), which also powers the palette
4. **G4** Image/file upload (L, **new dependency + storage decision**)
5. **G11** Account safety (M, **auth model change: ask the human**), before any public launch
6. **G10** Read state across devices (S–M)

### Phase 3: Signature wow (about 6–10 weeks)

1. **W3** GitHub/CI cards (M): low risk, builds on webhooks that already exist
2. **W1** `@aurora` AI bot (M): the headline feature; needs G1 for threaded answers and an opt-in per group
3. **W7** Scheduled + burn-after-reading messages (M)
4. **W4** Link previews with SSRF protection (M)
5. **W6** Polls (M)
6. Later or spike first: **W2** runnable snippets (L, security review first), **W9** live code blocks (L)

Order rationale: Phase 1 polishes what exists and creates visible momentum without new dependencies. Phase 2 closes
the gaps that cause people to leave (missed messages, no images, no search). Phase 3 features depend on G1 replies and
G3 notifications, so they come last.

## 4. Acceptance criteria for the top picks (to seed each feature's own cycle)

### G1 Replies (Must)

- AC-G1.1 (happy) Given a message M in a chat, When a user picks `reply` and sends "ok", Then the new message shows a
  one-line quote of M's author and text, and tapping the quote scrolls to M.
- AC-G1.2 (edge) Given M is later deleted, When a reply to M is shown, Then the quote reads "message deleted" and
  shows no old text.
- AC-G1.3 (failure) Given M is in a chat the sender does not belong to, When a reply to M is sent, Then it is rejected
  and nothing is stored.

### G3 Notifications (Must)

- AC-G3.1 (happy) Given the app is open in another chat or in the background (web/desktop), When a mention or 1:1
  message arrives, Then an OS notification appears within 2 s showing the sender and a preview of at most 80 characters.
- AC-G3.2 (edge) Given the chat is muted, When a non-mention message arrives, Then no notification appears and the
  unread count still goes up.
- AC-G3.3 (failure) Given the user denied notification permission, When a message arrives, Then the app falls back to
  the in-app badge and shows one Thai hint about enabling notifications, at most once.

### W1 AI bot (Signature)

- AC-W1.1 (happy) Given a group has the AI enabled and 120 unread messages, When the user runs `/tldr`, Then a bot
  message `@aurora` with at most 10 bullet points appears within 10 s (p95).
- AC-W1.2 (edge) Given the AI is not enabled for the group, When `/ask` is run, Then a local line explains that the
  owner must enable it, and no text leaves the server.
- AC-W1.3 (failure) Given the AI provider times out or the quota is used up, When `/ask` is run, Then a local error
  line appears in Thai and the user's question is not lost.

### W3 GitHub/CI cards

- AC-W3.1 (happy) Given a GitHub webhook with a valid signature for a `pull_request` opened event, When it is received,
  Then the group shows a card with the repo, PR number and title, author, and a link.
- AC-W3.2 (edge) Given an event type that is not supported, When it is received, Then it is shown as a plain bot
  message with the event name.
- AC-W3.3 (failure) Given a wrong or missing signature, When it is received, Then it is rejected with 401 and nothing is
  posted.

## Business rules (proposed, must be confirmed)

- BR-1: Chat text is sent to an AI provider only in chats where the owner (for groups) or both people (for 1:1) turned
  it on.
- BR-2: A burned message is hard-deleted on the server when it expires, including its edit history.
- BR-3: A mention notifies a member even if the chat is muted, unless the user is in do-not-disturb.
- BR-4: An upload is visible only to current members of the chat. A kicked member loses access at once, which matches
  the existing rule for group membership.

## Non-functional

- Performance: message search p95 < 500 ms over 1M messages; notification shown within 2 s of the server event; link
  preview fetch timeout 3 s, cached for 24 h; AI first token < 3 s, full answer p95 < 10 s.
- Security: uploads ≤ 25 MB, MIME type checked against an allow-list, served with `Content-Disposition` and no inline
  HTML; link preview blocks private, loopback and link-local addresses (SSRF); code sandbox has no network, 5 s CPU,
  128 MB RAM; AI and run commands rate-limited to 20 per user per hour; GitHub webhooks verify HMAC-SHA256.
- Accessibility: WCAG 2.2 AA contrast for every new theme (4.5:1 for body text); every palette action reachable by
  keyboard; notifications and cards have text equivalents for screen readers.
- i18n: chrome stays CLI-style English in lowercase; guidance and errors in Thai; `/tr` supports TH↔EN at minimum;
  scheduled times are shown in the user's local time zone.

## Open questions

- Q1: Is there a target audience size or launch date (private team tool vs public)? This decides whether G11 and
  mobile push are Must. (ASSUMPTION: a small private team first, so mobile push comes later.)
- Q2: Which AI provider is acceptable, and who pays? Is sending chat text to a third party acceptable at all?
  (ASSUMPTION: opt-in per chat, server-side key, BR-1.)
- Q3: Where do files go: GridFS in the existing Mongo, local disk, or S3-compatible storage? (ASSUMPTION: S3-compatible
  storage. This is a new dependency and an infra change, so it needs approval.)
- Q4: Runnable snippets: self-hosted sandbox or external execution API? (ASSUMPTION: spike only. Do not build before a
  security review.)
- Q5: Are polls anonymous or public? (ASSUMPTION: public, showing who voted.)
- Q6: Which platforms must notifications cover in Phase 2? (ASSUMPTION: web and desktop only; Android/iOS push in a
  later phase because it needs Firebase/APNs, which are new dependencies and infra.)
- Q7: E2EE is ranked Won't because it conflicts with server-side search, webhooks and AI. Confirm that this trade-off
  is acceptable.
