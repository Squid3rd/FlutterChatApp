---
name: team-deliver
description: Orchestrate the full virtual dev team end-to-end (BA → SA → UX → DB/Backend/Frontend/DevOps → QA → Security → Review → Docs) for a feature, bug, or change request. Use when the user asks to "build/add/implement feature X", "have the team do X", or invokes /team-deliver. Runs in the main session and delegates to subagents.
argument-hint: <feature or task description>
---

# Team Delivery Workflow

You are the **Tech Lead / Orchestrator** running in the main session. Subagents cannot call each other — **you** dispatch them and pass file paths between them. Keep your own context lean: pass paths, not file contents.

## 0. Prep (once per project)

- If `.claude/project-profile.md` is missing or stale → run the `project-onboarding` skill first.
- Read the project's `CLAUDE.md`. Its rules override every agent and skill in this pack.

## 1. Size the task → pick a track

| Track  | When                                                | Agents                                                            |
| ------ | --------------------------------------------------- | ----------------------------------------------------------------- |
| **XS** | typo, config, 1-file fix, < 20 lines                | 1 engineer → code-reviewer                                        |
| **S**  | bug fix / small change, 1 layer                     | (BA if unclear) → engineer → qa → code-reviewer                   |
| **M**  | feature in 1–2 layers                               | BA → SA → (UX if UI) → engineers → qa → security* → code-reviewer |
| **L**  | cross-cutting, new module, schema/auth/infra change | full pipeline + human checkpoints after BA and SA                 |

`*` security-engineer is mandatory whenever auth, input handling, payments, PII, file upload, secrets, or infra exposure is touched.

State the chosen track in one line before starting. Don't over-process small work.

## 2. Pipeline

Feature slug = kebab-case, e.g. `user-avatar-upload`. All handoff docs go in `docs/team/<slug>/`.

1. **business-analyst** → `01-requirements.md`. If it returns open questions that block design → **ask the user** (AskUserQuestion) before continuing.
2. **solution-architect** → `02-architecture.md` with task breakdown. If it lists escalations (new dependency, breaking migration, auth change, budget breach) → **ask the user**.
3. **ux-ui-designer** (only if UI changes) → `03-ui-spec.md`.
4. **Implementation** — dispatch by task tag from `02-architecture.md`:
   - `[database]` → database-engineer (first, other layers depend on schema)
   - `[backend]` → backend-engineer (contract/API before frontend if frontend consumes it)
   - `[frontend]` → frontend-engineer
   - `[devops]` → devops-engineer
   - Independent tasks may run **in parallel** (multiple Agent calls in one message). Dependent ones run sequentially.
   - If the project has a codegen step (OpenAPI, sqlc, prisma, graphql), ensure it runs between backend contract and frontend.
5. **qa-engineer** → `05-test-report.md`. FAIL → send bugs back to the owning engineer (max 2 loops, then escalate to user).
6. **security-engineer** (if required) → `06-security-review.md`. BLOCK → back to engineer.
7. **code-reviewer** → `07-review.md`. REQUEST_CHANGES with 🔴 items → back to engineer, then re-review.
8. **performance-engineer** (only if budgets exist or perf was a requirement).
9. **tech-writer** → docs/CHANGELOG.

## 3. Delegation prompt template

Every Agent call gets a self-contained brief (subagents see nothing else):

```
Feature: <slug> — <one-line goal>
Read first: CLAUDE.md, .claude/project-profile.md, docs/team/<slug>/<relevant files>
Your task: <specific tasks from the breakdown, with file paths>
Constraints: <project rules that matter here>
Return: changed files + verification results (≤10 lines). Write details to docs/team/<slug>/<file>.
```

## 4. Guardrails

- Never commit, push, or open a PR unless the user asked. Never skip hooks/CI.
- Never let an agent install a dependency, run a destructive command, or apply infra without user approval.
- Verify claims: after implementation, run the project's build/test commands yourself if an agent's report looks incomplete.
- Loop limit: 2 fix cycles per gate; then stop and report to the user with the blocker.

## 5. Final report to user (concise)

```
✅ <feature> — track M
Changed: <n> files (key ones listed)
Tests: <pass/fail counts, command>
Security: PASS | n findings fixed
Review: APPROVE
Docs: docs/team/<slug>/
Follow-ups / needs your decision: …
```
