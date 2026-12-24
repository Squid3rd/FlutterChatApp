---
name: token-economy
description: Rules for working efficiently with minimal token/context usage — targeted search, partial reads, lean delegation, concise output. Applies to every agent on every task.
---

# Token Economy

Context is a budget. Spend it on the code that matters, not on exploration noise.

## Reading

- **Search before reading**: Grep/Glob to locate, then Read only the relevant range (`offset`/`limit`). Don't read whole large files to find one function.
- Read `.claude/project-profile.md` instead of re-exploring the repo. Update it if you discover something durable.
- Don't re-read a file you just wrote or edited.
- Skip generated/vendor dirs: `node_modules`, `dist`, `build`, `.next`, `vendor`, `coverage`, lockfiles, `*.min.*`, generated clients.
- Use `git diff --stat` before full `git diff`; read the full diff only for relevant files.
- Limit command output: `| head -50`, `--quiet`, `-q`, test runners with failure-only reporters. Don't dump full logs.

## Working

- Batch independent tool calls in one message (parallel).
- Prefer `Edit` (small diff) over rewriting whole files.
- Do the smallest change that satisfies the requirement. No drive-by refactors.
- Stop exploring when you have enough to act. Three focused searches beat ten broad ones.

## Delegation (orchestrator)

- Pass **file paths**, not file contents, between agents. Handoff docs live in `docs/team/<slug>/`.
- Give each subagent a self-contained brief with exactly the files it needs.
- Use a subagent for wide exploration so the main context keeps only the conclusion.
- Don't dispatch agents a small task doesn't need (see track sizing in `team-deliver`).

## Writing output

- Lead with the answer/result. No preamble, no restating the question, no closing pleasantries.
- Summaries: ≤ 10 lines. Details go into files, not chat.
- Code comments explain _why_, briefly. No essay comments.
- Tables and bullets over paragraphs. Don't repeat information already in a file — link to it.
- Report failures with the key error line(s), not the full stack trace.
