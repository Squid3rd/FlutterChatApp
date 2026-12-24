---
name: api-design
description: REST/HTTP API design conventions — resource naming, methods, status codes, error format, pagination, filtering, versioning, idempotency, contract-first with OpenAPI. Use when designing, implementing, or reviewing an API endpoint.
---

# API Design

**Match the project's existing API style first.** These are defaults when no convention exists.

## Resources & methods

- Plural nouns, kebab-case: `/api/v1/user-profiles/{id}`. Nest max one level: `/orders/{id}/items`.
- `GET` read (safe, cacheable) · `POST` create / action · `PUT` full replace · `PATCH` partial · `DELETE` remove.
- Actions that aren't CRUD: `POST /orders/{id}:cancel` or `POST /orders/{id}/cancel` — pick one style project-wide.

## Status codes

`200` ok · `201` created (+`Location`) · `204` no content · `400` malformed · `401` unauthenticated · `403` forbidden · `404` not found (also for resources the caller may not see) · `409` conflict · `422` validation failed · `429` rate limited (+`Retry-After`) · `5xx` server fault only.

## Error format (RFC 9457 problem+json style)

```json
{
  "type": "https://errors.example.com/validation",
  "title": "Validation failed",
  "status": 422,
  "detail": "email is invalid",
  "instance": "/users",
  "errors": [
    {
      "field": "email",
      "code": "invalid_format",
      "message": "Must be a valid email"
    }
  ],
  "traceId": "…"
}
```

Never leak stack traces, SQL, or internal hostnames.

## Collections

- Pagination: cursor-based (`?cursor=…&limit=20`, response `{ data, nextCursor }`) for large/changing sets; offset only for small admin tables. Default and max `limit`.
- Filtering `?status=active`, sorting `?sort=-createdAt` (allowlisted fields), sparse fields `?fields=id,name` if needed.

## Payloads

- camelCase JSON (or project convention), ISO-8601 UTC timestamps, money as integer minor units + currency, IDs as strings.
- Don't return more than the client needs. No internal fields (`passwordHash`, `deletedAt` unless meaningful).

## Safety & evolution

- Idempotency: `Idempotency-Key` header on POSTs that create payments/orders; PUT/DELETE idempotent by design.
- Optimistic concurrency: `ETag` + `If-Match` → `412` on conflict (or a `version` field).
- Versioning: additive changes are non-breaking; removing/renaming fields or changing types = new version or deprecation period (`Deprecation`/`Sunset` headers).
- Rate limit public & auth endpoints.

## Contract-first

If the project has OpenAPI/GraphQL/proto: edit the spec first → regenerate server/client code → implement. Never hand-edit generated files. Every endpoint documents auth, request, responses (incl. errors), and an example.
