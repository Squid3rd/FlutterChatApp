---
name: database-design
description: Relational schema design, zero-downtime migrations (expand-contract), indexing, query optimization, transactions, and data integrity. Use for any schema change, new query, migration, backfill, or slow query.
---

# Database Design

## Schema

- Normalize to 3NF by default; denormalize deliberately for measured read performance.
- Every table: surrogate PK (`bigint identity` or `uuid v7`), `created_at`, `updated_at` (timestamptz, UTC).
- Constraints in the DB: `NOT NULL`, `UNIQUE`, `FOREIGN KEY` (with explicit `ON DELETE`), `CHECK`. App validation is not enough.
- Naming: `snake_case`, plural tables (or project convention), FK `<entity>_id`, index `idx_<table>_<cols>`.
- Money: `numeric`/integer minor units — never float. Enums: lookup table or check constraint (DB enums are hard to change).
- Soft delete only if required (and then filter + partial indexes everywhere).
- Multi-tenant: `tenant_id` on every tenant-owned row, in every index prefix, in every query (consider row-level security).

## Zero-downtime migrations (expand → migrate → contract)

| Change        | Safe approach                                                                            |
| ------------- | ---------------------------------------------------------------------------------------- |
| Add column    | nullable or with default (constant default is instant in PG 11+)                         |
| Add NOT NULL  | add nullable → backfill in batches → add `CHECK … NOT VALID` → `VALIDATE` → set NOT NULL |
| Rename column | add new → dual-write → backfill → switch reads → drop old (next release)                 |
| Change type   | same as rename                                                                           |
| Drop column   | stop reading/writing in code first → drop in a later release                             |
| Add index     | `CREATE INDEX CONCURRENTLY` (outside transaction)                                        |
| Add FK        | `NOT VALID` then `VALIDATE CONSTRAINT`                                                   |

Set `lock_timeout` / `statement_timeout` in migrations. One concern per migration. Always provide down migration or note irreversibility.

## Indexing

- Index for queries you actually run: `WHERE`, `JOIN`, `ORDER BY`. Composite: equality cols → range/sort cols.
- Covering (`INCLUDE`) for hot read paths; partial index for filtered subsets (`WHERE deleted_at IS NULL`).
- Don't over-index write-heavy tables; drop unused indexes (check `pg_stat_user_indexes`).

## Queries

- Use the project's query layer (ORM/sqlc/builder). Parameterized always.
- `EXPLAIN (ANALYZE, BUFFERS)` new/changed queries on realistic data volume.
- No N+1. No unbounded `SELECT` — always `LIMIT`. Keyset pagination for large tables.
- Transactions: as short as possible, never wrapping network calls. Pick isolation level consciously; use `SELECT … FOR UPDATE` / optimistic locking for read-modify-write.

## Backfills

Batch (1k–10k rows), idempotent, resumable, throttled, run outside deploy, monitored.
