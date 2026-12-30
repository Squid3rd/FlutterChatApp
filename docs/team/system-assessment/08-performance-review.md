# 08 — Performance & Scalability Review (system-assessment)

_Static review, 2026-12-30. Read-only: no source changed. Branch `feat/go-backend-flutter-rewrite` @ `ad49e78`._

## Method & honesty note

- **Measured:** `go vet ./...` and `go build ./...` pass (backend). Web build artifact sizes were read from the existing
  `app/build/web` (built 2026-12-25, **stale** — 4 commits behind HEAD).
- **Not measured:** no load test, no `explain()`, no Flutter DevTools profile. Docker/Mongo were not started (per
  brief). Every capacity number below is an **estimate from code shape**. Treat them as hypotheses that a k6 run plus
  Mongo `explain("executionStats")` must confirm before anyone acts on them.
- **Budgets:** `CLAUDE.md` and `.claude/project-profile.md` set **no** performance budgets (latency, LCP, bundle size).
  That is a gap for the human to decide. Proposed starting budgets are in the last section.

## What is already good

- Message history uses keyset pagination on `{conversationId:1, _id:-1}` with `limit` capped at 200
  (`store.go:139-141`, `store.go:327-343`, `server.go:471-474`).
- The conversation list is bounded (`SetLimit(200)`, `store.go:285`), and users load in one `$in` query, so there is no
  user N+1 (`server.go:387-392`).
- Hub marshals JSON once per event, outside the lock, and pushes without blocking (`hub.go:60-81`).
- Group fan-out is capped at 50 members (`groups.go:16`), and webhooks are rate limited (`webhooks.go:24`).
- WebSocket read limit is 32 KiB and REST bodies are capped at 64 KiB (`ws.go:37`, `server.go:708`).
- The 1:1 conversation lookup is cached per socket, so typing frames do not hit the DB (`ws.go:97-116`).
- Flutter: the message log is `ListView.builder(reverse: true)` (`chat_screen.dart:749`), the chat list is
  `SliverList.builder` (`home_screen.dart:241`), and avatars are procedural `CustomPaint` with a correct
  `shouldRepaint` (`identicon.dart:38,140`). No network image loading.

## Findings

Impact = expected effect at growth (more users, longer histories). Effort: S < 1 day, M 1–3 days, L > 3 days.

| # | Impact | Area | Location | Finding | Fix | Effort |
|---|---|---|---|---|---|---|
| P1 | **High** | DB / N+1 | `server.go:375` (called from the loop at `server.go:398-407`); `store.go:298-307` | **Unread-count N+1.** `GET /api/conversations` runs one `CountDocuments` per conversation, so up to 200 sequential round trips per call. The filter `{conversationId, senderId:$ne, createdAt:$gt}` can only use the `conversationId` prefix of the index. Mongo therefore FETCHes the conversation's documents to test `createdAt`. `SetLimit(100)` stops early only when 100 docs match. For a fully read chat whose last message came from the peer, **nothing matches, so it scans the whole history**. Cost grows with total messages, not with unread. | (a) Return 0 early when `lastRead[uid] >= lastMessage.createdAt`: no query for read chats, which is most of them. (b) Filter on `_id: {$gt: ObjectIDFromTimestamp(lastRead)}`. Message ids are already built from `createdAt` (`store.go:314`), so the range uses the existing index. Keep `createdAt:$gt` as an exact tiebreak inside that second. (c) Run the remaining counts concurrently with a bound (errgroup, limit 8), or keep an `unread.<uid>` counter on the conversation (`$inc` on insert, reset on read). | S (a+b) / M (c) |
| P2 | **High** | Scale-out | `hub.go:19-22`, `main.go:58`; `limiter.go:8` | **Single-instance architecture.** Sockets, presence (`Hub.Online`, `dto.go:59`) and rate-limit counters all live in process memory. A second replica would miss events for users connected elsewhere, report wrong presence, and let rate limits multiply by N. Vertical scaling is the only option today. | Add a pub/sub bus (Redis Pub/Sub or NATS) keyed by user id. `Hub.Send` publishes, and each node delivers to its local sockets. Keep presence as a per-user connection counter in Redis (INCR/DECR + TTL heartbeat) and move the limiters to Redis. Put the bus behind an interface so single-node mode stays in-process. **New dependency → needs human approval.** | L |
| P3 | **High** | Realtime correctness under load | `hub.go:76-81` | **Slow consumer frames are dropped silently.** When the 64-slot queue is full, the frame is dropped and the socket stays open. The client never learns it missed `message.new` or `message.updated`, so its state is wrong until some later reconnect. Bursts that fill the queue include a reconnect presence storm, a busy 50-member group, or a mobile client on a weak link. | Close the connection on overflow, e.g. `cancel()` or close `Send` with a policy-violation/try-again close code. The client already reconnects and resyncs with `missedEvents=true` (`socket_service.dart:51`, `chat_store.dart:558-573`), so this turns silent loss into a cheap resync. Add a counter metric for overflows. | S |
| P4 | **High** | Reconnect storm | `socket_service.dart:12`; `ws.go:43-60`; `chat_store.dart:568-573` | **Thundering herd after a deploy or restart.** Backoff is deterministic (0.5 s, 1 s, 2 s…) with **no jitter**, so all clients reconnect in the same instant. Per client, the server runs `ContactIDs` (Distinct) plus a presence fan-out to every contact. Each client then calls `_resync` → `GET /conversations` (P1: up to 200 counts) + `GET /users` + messages. With N users that is about N×(2 Distinct + 1 list + ≤200 counts) in a few hundred ms. Presence fan-out is O(N×contacts) frames, which feeds P3. | Add full jitter (`random(0, delay)`) and a random 0–3 s delay before the first reconnect after an abnormal close. On the server, cap upgrades per second with a token bucket on `/ws` that returns 503 + `Retry-After`. Fixing P1 removes most of the resync cost. | S |
| P5 | Med | Client fetch amplification | `chat_store.dart:483-484`, `:519-522`, `:473-476`; `groups.go:34-35` | Every `conversation.updated` (group join, kick, invite reset) makes **each member** reload the full conversation list, so a 50-member group triggers 50 full list calls, each paying P1. A presence event for an unknown user triggers a full `refreshUsers()`. Neither refresh is deduplicated, so concurrent calls pile up during a storm. | Single-flight `refreshConversations`/`refreshUsers` (reuse the in-flight Future and coalesce one trailing call). Add `GET /api/conversations/{id}` and refetch only the changed conversation. Longer term, send the conversation DTO inside the event. | S–M |
| P6 | Med | Flutter rebuild scope | `chat_screen.dart:330`, `home_screen.dart:97`, `chat_store.dart:575-577` | **One `ChangeNotifier` for everything, watched whole.** Every typing frame, presence change of any contact, read receipt and the 1 s typing-sweep timer (`chat_store.dart:460,543`) rebuild ChatScreen **and** HomeScreen, which stays mounted under the pushed route. Each rebuild re-runs the full message-item build (P7), re-sorts conversations (P8), and re-parses markdown for visible messages (P9). | Use `context.select` for the narrow slices each widget needs, or split the store into per-concern notifiers (messages per conversation, typing, presence, conversation list). Wrap the header/typing indicator in its own `ListenableBuilder`. | M |
| P7 | Med | Flutter list build cost | `chat_screen.dart:704-741`, `:352` | `_buildItems()` walks **all** loaded messages on every build, including the "seen" search, day dividers, grouping and `.reversed.toList()`, plus a second full pass for `peerCount`. `ListView.builder` virtualizes widgets but not this O(n) preprocessing. History only grows (`loadOlder` prepends and never trims, `chat_store.dart:334`). After scrolling back 2,000 messages, every typing tick costs about 4k object allocations. | Memoize items on (messages identity/length, last id, unreadAnchorId, peerLastRead), or keep the item list incrementally in the store. Optionally trim history beyond about 500 when the user is back at the bottom. | S–M |
| P8 | Low | Flutter | `chat_store.dart:75-79`; `home_screen.dart:98,102` | The `conversations` getter filters and sorts on every access, and HomeScreen calls it twice per build. That is O(n log n) twice per notify, and small at ≤200 rows. | Cache the sorted list with a dirty flag set in `_merge`, `_touchConversation` and `_drop`. | S |
| P9 | Med | Flutter render | `rich_message.dart:58,70`; `:214` | `parseBlocks` / `parseInline` / `highlight` run inside `build()`. Combined with P6, every visible message re-parses markdown and re-highlights code on each store notify (typing, presence). This is likely the largest per-frame cost on low-end phones and on web (INP). | Parse once in `initState` and re-parse in `didUpdateWidget` only when `text` changes. Same for `CodeBlockView` highlight. | S |
| P10 | Med | DB index | `store.go:199-214` | `SearchUsers` uses an unanchored, case-insensitive regex on `name` and sorts by `name`. There is no `name` index, so this is a **collection scan plus in-memory sort** on every keystroke-driven search. Fine at about 10k users, slow at 1M or more. | Short term: index `{name:1}` with case-insensitive collation and use a prefix-anchored regex (`^q`), which can use an index range. Longer term: a text or Atlas Search index. Keep the debounce on the client (check `user_search.dart`). | S |
| P11 | Med | Timeouts / pool | `store.go:96`; `main.go:57-62`; handlers use `r.Context()` | No per-operation DB deadline. Request contexts end only when the client goes away, and the WS read-loop context lives as long as the socket (`ws.go:108`, `:138-145`). The pool uses driver defaults (maxPoolSize 100) with no `SetTimeout`. A slow Mongo makes goroutines pile up and fills the pool, and every request then waits. `http.Server` has no `ReadTimeout`/`IdleTimeout`, so slow request bodies hold connections. | `options.Client().SetTimeout(5s)` (CSOT in driver v2), or wrap store calls in `context.WithTimeout`. Size `SetMaxPoolSize` and `SetMinPoolSize` explicitly and set `IdleTimeout` on the server. Apply `ReadTimeout` to non-WS routes through `http.TimeoutHandler` or a per-route `http.ResponseController` deadline, so WS stays unaffected. | S |
| P12 | Med | Payload / compression | `server.go:716-719`, `dto.go` members; `ws.go:31-33` | No gzip on REST and no permessage-deflate on WS. The conversation list repeats full `userDTO`s per group: 200 groups × 50 members × about 150 B ≈ 1.5 MB uncompressed. `lastMessage` is embedded with its full `edits[]` history (`store.go:318,365-367`). | gzip middleware for JSON responses over 1 KB (stdlib `compress/gzip`, no new dependency). Strip `edits` from the `lastMessage` preview (`$set` a trimmed copy). Optionally return users once as `{conversations, users}`. Consider `CompressionContextTakeover` on WS only after measuring CPU cost. | S–M |
| P13 | Low | DB | `groups.go:142-155` | `ContactIDs` (Distinct over every visible conversation, **not** capped at 200) runs on every connect, every final disconnect and every profile update. A user in many conversations reads all those docs, each carrying the embedded `lastMessage`. | A projection is irrelevant to Distinct. Keep a `contacts` cache per user in the hub, invalidated on conversation create/join/leave, or accept the cost after P4. Cover the filter with `{participants:1, group:1, updatedAt:-1}` or a partial index. | M |
| P14 | Low | Write path | `store.go:312-324` | Two non-transactional writes per message (insert + conversation update). That is fine for throughput, but the conversation document is a hot spot: every message in a busy group rewrites the same doc, embedding the full message. | Acceptable for now. If a busy group appears, store a trimmed preview only. | S |
| P15 | Low | Hub lock | `hub.go:19-58` | One global `RWMutex`. `Add`/`Remove` take the write lock, which matters only for reconnect bursts above about 10k/s. Send holds the RLock while pushing to buffered channels, so the critical section is short. | No change needed before P2. If profiling shows contention, shard by user-id hash (e.g. 64 shards). | S |
| P16 | Med | Web bundle | `app/build/web` (stale build), `theme.dart:24-25`, `profile_screen.dart:7` | Measured on the existing build: `main.dart.js` **3.03 MB (891 KB gzip)**, `canvaskit.wasm` 7.3 MB (or `skwasm.wasm` 3.6 MB), and `MaterialIcons-Regular.otf` **1.6 MB, which looks untree-shaken** (a release build normally emits a few KB). `google_fonts` fetches IBM Plex Sans Thai and JetBrains Mono at runtime from fonts.gstatic.com. That adds an extra origin, risks FOUT/CLS, and breaks offline use. `DesignGallery` is eagerly imported into the main bundle. LCP on mid-range 4G is likely over 2.5 s. **Unverified until rebuilt and measured with Lighthouse.** | Rebuild with `flutter build web --release` and confirm icon tree-shaking (fix whatever blocks it). Bundle the fonts as assets and set `GoogleFonts.config.allowRuntimeFetching = false`. Use `deferred as` for gallery/help/profile. Serve with brotli and `Cache-Control: immutable` on hashed assets. Consider `--wasm` (skwasm) for supported browsers. | S–M |

## Estimated capacity: one backend node, one Mongo node (unmeasured)

Assumptions: 2 vCPU / 4 GB backend, local-network Mongo 8 single node on SSD, average user in 20 conversations,
average group of 10, 1:1 heavy traffic.

| Dimension | Estimate | Limiting factor |
|---|---|---|
| Concurrent WebSockets | ~20–50k per node (memory ≈ 25–40 KB/conn: 2 goroutines, read/write buffers, 64-slot queue) | RAM and `ulimit -n`; ping load (25 s) is trivial |
| Message throughput | ~1–3k msg/s (≈ 3 Mongo ops/message: group lookup + insert + conv update; fan-out is cheap) | Mongo write latency and the 100-conn pool (P11) |
| `GET /conversations` | Fine for new users. Degrades **linearly with history length** for read chats (P1): a user with 200 chats × 10k messages could cost about 2M doc fetches per call | **P1 is the first wall** |
| Reconnect after deploy | Above roughly 2–5k online users, expect a multi-second Mongo saturation spike and dropped frames (P3 + P4 + P1 combined) | **Second wall**, and the most likely real incident |
| User search | Collection scan; noticeable above ~200k users (P10) | Missing index |
| Horizontal | **Not possible** today (P2) | In-memory hub, presence and limiter |

**Verdict:** the design is sound for a single-node deployment of a few thousand concurrently online users. Message
send/fan-out and pagination are not the problem. The ceilings are (1) unread counting that grows with history,
(2) the reconnect storm with silent frame loss, and (3) no horizontal-scale path. P1, P3 and P4 are small changes and
remove the first two. P2 is the only large item and is needed only past one node's capacity or for zero-downtime
deploys.

## Scaling roadmap

| Phase | Trigger | Work |
|---|---|---|
| **0. Measure** (first) | now | Add a k6 (or Go) script: N sockets plus a message mix, a `GET /conversations` loop, and a mass reconnect. Seed 200 conversations × 10k messages. Capture `explain("executionStats")` for the unread count and the user search. Add `/metrics` for hub connections, dropped frames, Mongo pool wait and handler p95. Record baselines in this doc. |
| **1. Quick wins** (S, no new deps) | before any launch | P1 a+b, P3, P4 (jitter + upgrade rate cap), P5 single-flight, P9 parse memoization, P11 timeouts/pool, P12 gzip + trimmed preview, P10 name index, P16 font bundling and icon tree-shake. Re-measure after each one. |
| **2. Client efficiency** (M) | chats > 1k messages or low-end devices | P6 selector/split notifiers, P7 memoized items + history trim, a delta resync endpoint (`GET /conversations?since=`) instead of the full list on reconnect, P13 contacts cache. |
| **3. Scale-out** (L, new deps → human approval) | > ~1 node's sockets, or zero-downtime deploys needed | P2: Redis/NATS pub-sub fan-out, Redis presence counters, Redis rate limiting. Run 2+ stateless replicas behind an LB with WS support (no sticky sessions needed with pub-sub). Graceful drain on SIGTERM (close sockets with jittered retry-after) to spread reconnects. |
| **4. Data growth** | messages > ~100M or hot groups | Mongo replica set (needed for transactions/change streams anyway), then shard `messages` on `{conversationId:1, _id:1}`. Optionally a denormalized `unread` counter per member (P1c). TTL/archival policy if required. |

## Proposed budgets (for the human to approve; not adopted)

- REST p95 < 200 ms (`GET /conversations` included) at the target load, and WS message end-to-end p95 < 300 ms.
- Reconnect of 100% of clients after a deploy completes within 30 s, with 0 dropped frames without a resync.
- Web: LCP < 2.5 s on Lighthouse mobile, initial JS < 1 MB gzip, INP < 200 ms in a 1k-message chat.
