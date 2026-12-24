---
name: clean-code
description: Clean, readable, maintainable code rules — naming, function design, structure, error handling, comments, formatting, SOLID applied pragmatically. Use whenever writing, refactoring, or reviewing code in any language.
---

# Clean Code

Code is read 10× more than written. Optimize for the next reader. **Match the project's existing style first** — consistency beats personal preference.

## Naming

- Reveal intent: `daysUntilExpiry`, not `d` / `data` / `temp` / `info`.
- Booleans read as questions: `isActive`, `hasPermission`, `canEdit`, `shouldRetry`.
- Functions are verbs (`calculateTotal`, `fetchUser`); classes/types are nouns.
- One word per concept across the codebase (don't mix `get`/`fetch`/`retrieve` for the same thing).
- Avoid abbreviations except universal ones (`id`, `url`, `http`). No Hungarian notation.
- Units in names when ambiguous: `timeoutMs`, `sizeBytes`, `priceCents`.

## Functions

- Do one thing; one level of abstraction per function.
- Short: aim < 30 lines; if you need a comment to separate sections, extract functions.
- ≤ 3 parameters; more → pass an options object/struct.
- No boolean flag params that switch behavior (`render(true)`) → split into two functions.
- Prefer pure functions; isolate side effects at the edges.
- **Guard clauses / early return** instead of nested `if`. Max nesting depth ~3.

## Structure

- Feature/domain-based folders over type-based when the project allows.
- High cohesion, low coupling. Depend on abstractions at boundaries (I/O, external services), not everywhere.
- DRY the _knowledge_, not coincidental similarity. Rule of three before abstracting.
- YAGNI: no speculative generality, no unused params, no "future-proof" layers.
- Keep files focused (< ~300 lines is a good smell test).
- Delete dead code; git remembers.

## Errors

- Fail fast at boundaries; validate inputs early.
- Never swallow errors silently. Handle, wrap with context (`fmt.Errorf("load user %s: %w", id, err)`), or propagate.
- Use typed/domain errors; map to HTTP/UI messages at the edge.
- Don't use exceptions for normal control flow.

## Types & data

- Make illegal states unrepresentable (discriminated unions, enums, value objects).
- Avoid `any`/`interface{}`/`Object` without reason. Avoid null where an empty collection works.
- Immutability by default; mutate only locally and obviously.
- No magic numbers/strings — named constants.

## Comments

- Explain **why** (business rule, workaround, non-obvious constraint), never **what**.
- Link tickets/issues for workarounds. Remove commented-out code. Keep TODOs actionable: `TODO(name): reason, ticket`.
- Public APIs get doc comments (params, returns, errors).

## Formatting (easy on the eyes)

- Use the project's formatter/linter — never hand-format against it.
- Vertical spacing: blank line between logical blocks; related lines together.
- Order within a file: public API first, helpers below (newspaper order).
- Line length ≤ 100–120. Consistent import ordering.

## Tests are code too

- Arrange-Act-Assert; one behavior per test; name = behavior (`returns 404 when user not found`).

## Refactoring

- Refactor in small, behavior-preserving steps with tests green. Separate refactor commits from behavior changes.
