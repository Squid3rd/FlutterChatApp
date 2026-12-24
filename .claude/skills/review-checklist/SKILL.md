---
name: review-checklist
description: Systematic code review checklist — correctness, security, performance, readability, conventions, tests, and operability — with severity levels. Use when reviewing a diff, PR, or before commit.
---

# Review Checklist

Review the diff **in context** (read callers/callees). Project conventions in `CLAUDE.md` / `project-profile.md` are the baseline.

## 1. Correctness 🔴

- Does it meet the acceptance criteria? Edge cases: null/empty, boundaries, concurrency, timezones, unicode, large input.
- Error paths handled; no swallowed errors; resources closed (files, connections, subscriptions).
- Async: awaited promises, race conditions, stale closures, cancellation.
- State/data: migrations backward-compatible; no data loss; transactions where needed.
- API contract: breaking changes? Generated code regenerated, not hand-edited?

## 2. Security 🔴

- AuthZ on new routes + object-level ownership. Input validated. Output encoded.
- No secrets/PII in code or logs. Parameterized queries. No new unsafe HTML sinks.
- New dependencies justified and audited.

## 3. Performance 🟡

- N+1, unbounded queries, missing index, missing pagination.
- Unnecessary re-renders, large imports into main bundle, missing lazy-load.
- Work done inside loops that could be hoisted/batched.

## 4. Readability & design 🟡

- Names reveal intent. Functions small and single-purpose. Nesting shallow.
- Consistent with surrounding code & project patterns (no new style for the same thing).
- No dead code, commented code, debug logs, stray TODOs.
- Abstractions earned (rule of three), not speculative.

## 5. Tests 🟡

- New behavior tested; bug fixes have a regression test.
- Tests deterministic, assert behavior, follow project test rules.

## 6. Operability 🟢

- Logs/metrics for new failure modes. Config via env. Feature flag for risky rollouts. Docs/CHANGELOG updated.

## Severity

- 🔴 Must fix: bug, security hole, data loss, broken contract, failing build/tests.
- 🟡 Should fix: maintainability, perf risk, missing tests.
- 🟢 Nice to have: minor polish. Never block on 🟢.

Each finding: `file:line — problem → concrete fix`. Prioritize; ≤ 15 findings.
