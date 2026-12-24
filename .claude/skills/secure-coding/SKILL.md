---
name: secure-coding
description: Secure coding and security review checklist (OWASP Top 10, API Security Top 10, secrets, supply chain, infra). Use when writing or reviewing code that handles auth, user input, data access, files, external calls, secrets, or deployment config.
---

# Secure Coding

Default stance: **all input is hostile, all output is encoded, all access is checked.**

## 1. Access control (the #1 real-world bug)

- AuthN on every non-public route; deny by default.
- AuthZ at the **object level**: `WHERE id = $1 AND owner_id = $currentUser` — never trust an ID from the client alone (IDOR).
- Role/permission checks on the server, never only by hiding UI.
- Mass assignment: map request → explicit allowlisted fields; never bind the whole body to a model (`role`, `is_admin`, `owner_id`).

## 2. Injection

- SQL/NoSQL: parameterized queries / query builder only. Never string-concatenate. Validate dynamic `ORDER BY`/column names against an allowlist.
- Command: avoid shell; pass args as arrays; never interpolate user input into a shell string.
- XSS: rely on framework auto-escaping. Untrusted HTML → sanitize with DOMPurify (or equivalent) before `innerHTML`/`dangerouslySetInnerHTML`/`v-html`. Validate URLs (`javascript:` scheme).
- Template/LDAP/XPath/log injection: encode for the target context; strip CR/LF in log fields.
- Path traversal: resolve and confirm the path stays inside the allowed root.

## 3. Input validation

- Validate at the boundary with a schema (zod, valibot, pydantic, go-playground/validator, etc.): type, length, range, format, enum.
- Limit body size, array length, pagination `limit` (max 100), upload size and MIME (check magic bytes, not extension).

## 4. Authentication & sessions

- Passwords: argon2id / bcrypt (cost ≥ 12). Never roll your own crypto.
- Tokens: short-lived access + rotating refresh; validate `alg`, `iss`, `aud`, `exp`. Reject `alg: none`.
- Cookies: `HttpOnly; Secure; SameSite=Lax|Strict`. CSRF protection for cookie-auth mutations.
- Rate-limit login, signup, password reset, OTP. Constant-time compare for secrets. Generic error messages ("invalid credentials").

## 5. Sensitive data

- No secrets in code, git history, logs, error responses, client bundles, or URLs.
- Secrets from env/secret manager. `.env` in `.gitignore`; ship `.env.example`.
- Encrypt PII at rest when required; TLS everywhere. Minimize data returned (no full user object when name suffices).
- Errors to clients: generic message + correlation ID. Stack traces only in server logs.

## 6. Server-side requests (SSRF)

- User-supplied URLs: allowlist hosts/schemes; block private/link-local/metadata IPs (`169.254.169.254`, `10/8`, `127/8`…) after DNS resolution; disable redirects or re-validate.

## 7. HTTP hardening

- Headers: `Content-Security-Policy`, `Strict-Transport-Security`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`, `frame-ancestors`.
- CORS: explicit origin allowlist; never `*` with credentials.

## 8. Supply chain

- Lockfile committed. Pin versions. Run the ecosystem's audit (`npm/pnpm audit`, `govulncheck`, `pip-audit`, `cargo audit`).
- New dependency → check maintenance, downloads, license, size; get human approval.
- CI: pin actions by SHA; least-privilege `permissions:`; no secrets to PRs from forks.

## 9. Infra & containers

- Non-root containers, minimal images, read-only FS where possible, no secrets in layers.
- Least-privilege IAM. No public buckets/DBs by default.

## 10. Logging & monitoring

- Log security events (login fail, permission denied, admin actions) with user/request ID — without secrets/PII.

## Review output

For each issue: `Severity · CWE · file:line · exploit scenario · minimal fix`. Report only issues with a concrete scenario; mark doubts `NEEDS-VERIFY`.
