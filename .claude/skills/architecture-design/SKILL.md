---
name: architecture-design
description: Pragmatic software architecture — fitting designs into existing codebases, layering, boundaries, design patterns, trade-off analysis, ADRs, scalability and reliability. Use when designing a feature/module, choosing between approaches, or evaluating structural changes.
---

# Architecture Design

## Principles

- **Fit the existing system.** Follow current layering, patterns, and libraries unless they're the problem being solved.
- **Simplest thing that works**, designed so it can change: clear boundaries > clever abstractions.
- Modular monolith before microservices. A new service needs a reason (independent scaling, team ownership, different runtime).
- Separate domain logic from I/O (ports & adapters / clean architecture _lite_). Business rules shouldn't import HTTP or SQL.
- Design for failure: timeouts, retries + backoff + jitter, idempotency keys, circuit breakers on flaky dependencies, graceful degradation.
- Data ownership: one module owns each table/entity; others go through its interface.

## Pattern cheat-sheet (use only when the force exists)

| Force                                             | Pattern                                |
| ------------------------------------------------- | -------------------------------------- |
| Swap implementations (payment providers, storage) | Strategy / Adapter behind an interface |
| Complex object setup                              | Builder / factory function             |
| React to events without coupling                  | Observer / domain events / outbox      |
| Reliable side-effects after DB commit             | Transactional outbox                   |
| Long multi-step workflows across services         | Saga (orchestrated)                    |
| Read model differs hugely from write model        | CQRS (only then)                       |
| Cross-cutting concerns (auth, logging)            | Middleware / decorator                 |
| Expensive repeated reads                          | Cache-aside                            |

## Trade-off analysis

For each significant decision compare ≥ 2 options on: complexity, performance, cost, operability, team familiarity, reversibility. Prefer reversible decisions; spend more analysis on irreversible ones (data model, public API, vendor lock-in).

## ADR template

```markdown
## ADR-<n>: <decision title>

- Status: proposed | accepted
- Context: <forces, constraints>
- Decision: <what we do>
- Alternatives: <option — why not>
- Consequences: <+ / – , follow-ups>
```

## Task breakdown rules

- Tasks are small (≤ ½ day of human work), ordered by dependency, tagged by owner `[database] [backend] [frontend] [devops] [qa]`, each with target file paths.
- Contract-first: schema/API spec tasks come before consumers.
- Each task states its own done check (test/command).

## Diagrams

Use Mermaid (`flowchart`, `sequenceDiagram`, `erDiagram`) — text, diffable, renders on GitHub.
