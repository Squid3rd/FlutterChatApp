---
name: cicd-deploy
description: CI/CD pipelines, containers, IaC, environments, secrets, observability and safe deployment/rollback practices. Use when creating or changing pipelines, Dockerfiles, compose/k8s/terraform files, deployment config, or monitoring.
---

# CI/CD & Deploy

## Pipeline (any CI vendor)

```
install (cached) → lint → typecheck → unit test → build → integration/e2e → security scan → package → deploy (staging) → smoke → deploy (prod, gated)
```

- Fail fast: cheapest checks first. Run jobs in parallel where independent.
- Cache by lockfile hash. Pin tool, action, and image versions (actions by commit SHA).
- Least-privilege tokens (`permissions: contents: read` by default). Secrets via CI secret store; never echo.
- Path filters in monorepos so unrelated changes don't run everything.
- Required checks on the main branch; no `--no-verify`, no skipping CI.

## Dockerfile

```dockerfile
FROM node:22-alpine AS deps        # pin exact version/digest in real use
WORKDIR /app
COPY package.json pnpm-lock.yaml ./
RUN corepack enable && pnpm install --frozen-lockfile
FROM deps AS build
COPY . .
RUN pnpm build
FROM gcr.io/distroless/nodejs22-debian12 AS run
WORKDIR /app
COPY --from=build /app/dist ./dist
USER nonroot
EXPOSE 8080
CMD ["dist/server.js"]
```

Multi-stage · minimal base · non-root · `.dockerignore` (node_modules, .git, .env) · healthcheck · no secrets in layers (use build secrets).

## Config & secrets

- 12-factor: config via env; same artifact promoted across envs.
- `.env.example` documents every variable; app validates env at startup and fails fast.

## Deploy safety

- Zero-downtime: rolling / blue-green / canary with health + readiness probes.
- Automatic rollback on failed health checks or error-rate spike.
- DB migrations run as a separate step, backward-compatible with the previous app version.
- Feature flags for risky changes; deploy ≠ release.

## IaC

- `plan` in CI on PRs, `apply` only after approval. Remote state with locking. Modules for reuse. Tag resources (owner, env, cost-center).
- Agents never `apply`/`destroy` shared environments — produce the plan for a human.

## Observability

- Structured JSON logs with `trace_id`, `request_id`, no PII/secrets.
- Metrics: RED (rate, errors, duration) per endpoint; USE (utilization, saturation, errors) per resource.
- Tracing via OpenTelemetry across service boundaries.
- Alerts on SLO burn rate, not on every blip. Every alert links to a runbook.
