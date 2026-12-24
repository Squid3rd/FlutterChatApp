---
name: project-onboarding
description: Discover a project's stack, structure, commands, and conventions once, and write them to .claude/project-profile.md so every agent can start working without re-exploring. Use when entering a new project, when project-profile.md is missing/stale, or when the user invokes /project-onboarding.
---

# Project Onboarding

Goal: one compact file (`.claude/project-profile.md`, ≤ 150 lines) that lets any agent work in this repo immediately. This saves thousands of tokens per task.

## Steps

1. **Read existing guidance first**: `CLAUDE.md`, `AGENTS.md`, `README*`, `CONTRIBUTING*`, `.cursorrules`, `docs/`. Don't duplicate what they already say — link to them.
2. **Detect stack** from manifests (read, don't guess):
   - JS/TS: `package.json` (scripts!), lockfile → package manager, `tsconfig`, `vite/next/nuxt` configs, monorepo (`pnpm-workspace.yaml`, `turbo.json`, `nx.json`)
   - Go `go.mod` · Python `pyproject.toml`/`requirements*.txt` · Java/Kotlin `pom.xml`/`build.gradle` · .NET `*.csproj` · PHP `composer.json` · Rust `Cargo.toml` · Ruby `Gemfile`
   - DB/migrations: `migrations/`, `prisma/`, `alembic/`, `sqlc.yaml`, `goose`, `flyway`
   - Infra/CI: `Dockerfile`, `docker-compose*`, `.github/workflows`, `.gitlab-ci.yml`, `terraform/`, `k8s/`, `helm/`
   - Lint/format: eslint, prettier, biome, golangci, ruff, black, editorconfig
   - Tests: vitest/jest/playwright/cypress, `go test`, pytest, junit
3. **Map structure**: top 2 levels of directories, and what each is for. Find the entry points.
4. **Learn conventions** by reading 1 representative file per layer (component, route/handler, service, repository, test). Note naming, layering, error handling, state management, styling approach.
5. **Verify commands** exist (scripts in package.json, Makefile targets). Don't run long/destructive commands; a quick `--version` or typecheck is fine.

## Output template (`.claude/project-profile.md`)

```markdown
# Project Profile

_Generated: <date> — regenerate with /project-onboarding when stack changes_

## Stack

- Frontend: … | Backend: … | DB: … | Infra: …
- Package manager: … | Monorepo: yes/no (tool)

## Commands

| Task          | Command |
| ------------- | ------- |
| install       | …       |
| dev           | …       |
| build         | …       |
| test (unit)   | …       |
| test (e2e)    | …       |
| lint / format | …       |
| typecheck     | …       |
| codegen       | …       |
| migrate       | …       |

## Structure

- `path/` — purpose

## Conventions

- Naming: …
- Layering: route → handler → service → repo …
- Errors: …
- State/data fetching: …
- Styling/design system: … (token file path)
- Tests: location, style, real DB or mocks

## Rules & budgets

- (from CLAUDE.md / CI: blocking rules, perf budgets, banned patterns)

## Gotchas

- generated (do-not-edit) paths, env vars needed, slow tests, etc.
```

Return a ≤5-line summary to the caller.
