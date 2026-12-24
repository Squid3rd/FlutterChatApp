---
name: perf-optimization
description: Performance playbook for backend, database, and frontend — measure-first workflow, N+1 detection, indexing, caching decisions, bundle size, Core Web Vitals, rendering. Use when writing performance-sensitive code, when something is slow, or when checking performance budgets.
---

# Performance Optimization

**Rule zero: measure → find the bottleneck → fix one thing → re-measure.** No numbers, no claim.

## Backend

- **N+1**: any query inside a loop is a bug. Use `IN (...)`, JOIN, batch loaders (DataLoader), or bulk APIs.
- Paginate every list (cursor/keyset for large tables; `OFFSET` degrades). Cap `limit`.
- Select only needed columns. No `SELECT *` on wide tables in hot paths.
- Set timeouts on every outbound call and DB query. Use connection pools sized to the DB, not to request count.
- Do slow work async (queue/job) when the user doesn't need the result immediately.
- Stream large responses; compress (gzip/br). Avoid serializing huge objects.
- Avoid premature concurrency; when used, bound it (worker pool / semaphore).

## Database

- Index columns used in `WHERE`, `JOIN`, `ORDER BY` — composite index order = equality columns first, then range/sort.
- Check plans: `EXPLAIN (ANALYZE, BUFFERS)`. Red flags: Seq Scan on large table, nested loop with high rows, sort spilling to disk.
- Avoid functions on indexed columns in `WHERE` (`lower(email)` → use expression index or citext).
- Keep transactions short. Never hold a transaction open across network calls.

## Caching (decide deliberately)

Cache when: read-heavy, expensive to compute, tolerates staleness. Don't cache when: data changes per request or correctness needs strong consistency.

- Pattern: cache-aside with TTL + explicit invalidation on write. Key includes every input that changes the result (incl. tenant/user/locale).
- Prevent stampede: jittered TTL, single-flight / lock.
- HTTP: `Cache-Control`, `ETag`, CDN for static assets with content-hashed filenames (`immutable`).

## Frontend

- **Bundle**: route-level code splitting, lazy-load heavy components (charts, editors, maps). Check with the bundler analyzer. Prefer tree-shakable imports (`import { x } from 'lib'`, not the whole lib). Remove unused deps.
- **Core Web Vitals** targets: LCP < 2.5s, INP < 200ms, CLS < 0.1.
  - LCP: preload hero image/font, SSR/SSG where possible, avoid render-blocking scripts.
  - CLS: set width/height/aspect-ratio on media; reserve space for async content; `font-display: swap` with metric-matched fallback.
  - INP: keep main-thread tasks < 50ms; debounce input handlers; move heavy work to web workers.
- **Images**: modern formats (AVIF/WebP), responsive `srcset`, `loading="lazy"` below the fold.
- **Rendering**: avoid unnecessary re-renders — stable keys, colocate state, split context, memoize only after profiling. Virtualize long lists (> 100 rows).
- **Data fetching**: dedupe and cache (TanStack Query/SWR/Apollo), prefetch on intent (hover/route match), avoid waterfalls (parallelize independent requests).

## Memory & leaks

- Clean up subscriptions, timers, listeners, observers on unmount / shutdown.
- Bound in-memory caches (LRU with max size).

## Reporting

`metric · baseline · after · delta · how measured · trade-offs`. If a budget would be breached, stop and flag it — don't raise the budget.
