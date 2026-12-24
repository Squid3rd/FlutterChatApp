---
name: git-workflow
description: Git conventions — branch naming, Conventional Commits, atomic commits, PR descriptions, and safety rules. Use when creating branches, committing, writing PR descriptions, or preparing a release.
---

# Git Workflow

**Only commit/push/open PRs when the user asks.** Follow the project's existing conventions if they differ.

## Branches

`<type>/<short-kebab-desc>` e.g. `feat/avatar-upload`, `fix/login-redirect`, `chore/bump-deps`. Never work directly on `main`/`master`.

## Commits (Conventional Commits)

```
<type>(<scope>): <imperative summary ≤ 72 chars>

<why this change, not what — wrap at 72>

Refs: #123
```

Types: `feat fix refactor perf test docs build ci chore revert`. Breaking: `feat!:` + `BREAKING CHANGE:` footer.

- Atomic: one logical change per commit; refactors separate from behavior changes.
- Never commit secrets, `.env`, build output, or large binaries. Check `git diff --staged` before committing.

## PR description

```markdown
## What

<1–3 bullets>

## Why

<problem / ticket link>

## How

<key decisions; link docs/team/<slug>/02-architecture.md>

## Testing

<commands run + results; screenshots for UI>

## Risk & rollback

<migration? flag? how to revert>
```

Keep PRs small (< ~400 lines changed when possible).

## Safety

- Never `--no-verify`, never force-push shared branches, never rewrite published history without explicit approval.
- Prefer new commits over `--amend` once pushed. Resolve conflicts by understanding both sides, not by picking one blindly.
