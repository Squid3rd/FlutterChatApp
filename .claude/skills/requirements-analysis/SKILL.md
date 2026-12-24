---
name: requirements-analysis
description: Turn vague requests into clear user stories, Given/When/Then acceptance criteria, scope boundaries, NFRs, and open questions. Use when gathering or clarifying requirements, writing a BRD/PRD-lite, or before designing a feature.
---

# Requirements Analysis

## Technique

1. **Restate the goal** as business value: who benefits, what changes, how we'll know (metric).
2. **5 Whys** on the request to find the real need — the stated solution may not be the best one.
3. **Find actors & triggers**: who does what, when, from where (web/mobile/API/cron).
4. **Explore edges** with this prompt list: empty · one · many · max · duplicate · concurrent · unauthorized · offline/slow · invalid · partial failure · undo · delete · audit · i18n/timezone · migration of existing data.
5. **INVEST** each story: Independent, Negotiable, Valuable, Estimable, Small, Testable.
6. **Quantify NFRs**: "fast" → "p95 < 300ms at 50 rps"; "secure" → specific controls.

## Template (`docs/team/<slug>/01-requirements.md`)

```markdown
# <Feature name>

## Goal

<1 paragraph: problem, who, value, success metric>

## Scope

- In: …
- Out: …

## User stories

| ID   | Story                                               | Priority (MoSCoW) |
| ---- | --------------------------------------------------- | ----------------- |
| US-1 | As a <role>, I want <capability>, so that <benefit> | Must              |

## Acceptance criteria

### US-1

- AC-1.1 (happy) Given … When … Then …
- AC-1.2 (edge) Given … When … Then …
- AC-1.3 (failure) Given … When … Then …

## Business rules

- BR-1: …

## Non-functional

- Performance: … | Security: … | Accessibility: WCAG 2.2 AA | i18n: …

## Open questions

- Q1: … (ASSUMPTION used: …)
```

## Rules

- Each AC is objectively testable (QA can mark pass/fail without asking).
- No implementation detail in requirements (no table names, no frameworks).
- Flag every assumption. Ask the human when an assumption changes scope or cost.
