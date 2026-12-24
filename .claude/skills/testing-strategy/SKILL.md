---
name: testing-strategy
description: Testing strategy and test-writing rules — test pyramid, what to test at each level, deterministic tests, fixtures, mocking boundaries, e2e for critical flows, traceability to acceptance criteria. Use when writing tests, planning coverage, or reviewing test quality.
---

# Testing Strategy

**Follow the project's existing test stack and rules** (e.g. "never mock the DB" → use testcontainers). Defaults below.

## Pyramid

| Level       | What                                                         | Speed | Share |
| ----------- | ------------------------------------------------------------ | ----- | ----- |
| Unit        | pure logic, validation, mappers, utils, hooks                | ms    | most  |
| Integration | handler + service + **real DB** (containers), API contract   | s     | some  |
| Component   | UI component behavior (Testing Library: query by role/label) | ms    | some  |
| E2E         | critical user journeys only (login, checkout, core CRUD)     | slow  | few   |

## What to test

- Every acceptance criterion → ≥ 1 test (name references it: `AC-1.2 rejects expired token`).
- Branches that matter: happy, boundary (0, 1, max, max+1), invalid input, unauthorized, not found, conflict, dependency failure.
- Bugs: write the failing test first, then fix (regression test).
- Don't test framework internals, private functions, or trivial getters.

## Rules

- **Deterministic**: control time (fake clock), randomness (seed), network (MSW / test server). No `sleep` — await conditions.
- **Isolated**: each test sets up its own data; no order dependence; clean up (transactions rolled back or truncate).
- **Mock at boundaries only** (3rd-party HTTP, email, payment). Don't mock your own modules to make tests pass.
- AAA layout; one behavior per test; descriptive names: `returns 403 when user is not the owner`.
- Factories/builders for test data over giant shared fixtures.
- UI tests query by accessible role/label/text — not CSS classes or test-ids unless necessary.
- Assert on behavior/outcomes, not implementation details. Avoid snapshot tests for logic.

## Coverage

Coverage is a signal, not a goal. Aim for high coverage on domain logic; prioritize critical paths over percentage.

## Running

Run the narrowest relevant suite first (single file / package), then the full suite before declaring done. Report real counts.
