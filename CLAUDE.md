
<!-- devteam:start -->
## Virtual Dev Team (devteam pack)

This project uses the **devteam** agent pack. Project rules in this file override pack defaults.

- First time in this repo → run `/project-onboarding` (writes `.claude/project-profile.md`).
- Features / multi-step changes → run `/team-deliver <request>`; the main session orchestrates, subagents do the work.
- Handoff docs live in `docs/team/<feature-slug>/` (01-requirements → 07-review).
- Agents: business-analyst, solution-architect, ux-ui-designer, frontend-engineer, backend-engineer, database-engineer, devops-engineer, qa-engineer, security-engineer, performance-engineer, code-reviewer, tech-writer.
- Always ask the human before: new dependency, destructive/irreversible migration, auth model change, infra apply, commit/push.
- Reply to the user in the language they write in.
<!-- devteam:end -->
