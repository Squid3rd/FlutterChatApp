# 07 — Code review: phase0-hardening-polish (re-review after fix loop 1)

Scope: all uncommitted changes, with a focus on the fix-loop code: `app/lib/ui/pushed_routes.dart`, `Session.onSigningOut`,
stateful `main.dart`, the 401 retry in `api_client.dart`, `ws.go` admit/budgets, `limits.go`, `clientip.go`, README.
Checks run by the reviewer: `gofmt -l .` and `go vet ./...` / `-tags e2e` are clean, and `go test ./...` is green
(5 packages). `flutter test` passes 151/151, and `flutter analyze` was clean as of the previous run.

VERDICT: **APPROVE** (the two 🟡 items below are pre-merge chores, not code blockers)

## Status of round-1 findings

| Round 1 | Status |
|---|---|
| 🔴 Forced sign-out leaves pushed routes without a ChatStore | **Fixed.** `PushedRoutes.clear()` removes routes without animation and waits for routes already leaving (≤1 s + `endOfFrame`). `Session.logout` awaits the hook before `me = null`/`notifyListeners`, and profile no longer pops by hand. Covered by `forced_sign_out_test.dart` (401, 4001, logout-all). |
| 🟡1 Stray 401 during your own password change | **Fixed.** `_send` awaits `_tokenChange` on a 401 and then retries with the new token, or ends the session only if the token is unchanged. The change call itself skips the wait (`changesToken`). Retrying is safe: the 401 means the server did nothing, the `call` closure reads `_headers` again, and recursion stops after one level (a second 401 with the current token ends the session). |
| 🟡2 Socket survives a revoke between ticket and `hub.Add` | **Fixed.** `admit` runs `hub.Add` first, then rechecks tv. `revoked()` does `versions.set` and then `hub.Revoke`, so every interleaving is caught: either the conn is already in the hub when `Revoke` runs, or the recheck sees the new version. A store error closes with 1013 rather than 4001, which is correct. |
| 🟡3 `clientId` missing when the lookup fails | **Fixed** (`handleFrame.fail`). |
| 🟡4 Typing limit bypass / DB reachable | **Fixed.** The per-user budgets (`typing` 30, `read` 20, `message.send` 30 per 10 s) are checked before the lookup. The per-conversation typing key is only created after membership is confirmed. A per-socket frame budget with grace, then 1008, bounds invalid frames too. |
| 🟡5 README drift | **Fixed** (endpoints, `?ticket=`, close codes, error fields, env vars), with one leftover line (see 🟢). |
| 🟡6 e2e | Run by QA (17/17), but **before** fix loop 1. See 🟡1 below. |

## 🔴 Must fix

None.

## 🟡 Should fix (before merge)

1. **Re-run the e2e suites after fix loop 1.** `ws.go` (admit, frame budget, 1008 on flood), the new ticket/read limits
   and `clientAddr` all changed after QA's 17/17 run. Use an isolated Mongo with `REGISTER_LIMIT_PER_HOUR=1000`.
   This matters most for `TestE2EWSTicket` (the ticket cap now coexists with `ticketsByUser` 20/min) and for any suite
   that sends many frames quickly.
2. **.claude/project-profile.md:59, :89 are stale, and that file is "the law" for future agents.** It still says
   "WS auth via `?token=`" and lists "tokens survive password change" as a TODO. → Change it to `POST /api/ws/ticket`
   → `/ws?ticket=` plus the `tv` claim and revocation (4001), and mention `ThemeController`, `ChatStore.revision`,
   `PushedRoutes`/`onSigningOut` and the `TRUSTED_PROXIES`/`REGISTER_LIMIT_PER_HOUR` env vars.

## 🟢 Nice to have

- **README.md:57:** "compose does not pass this value yet; add it to `environment:` yourself" (in Thai) is now false.
  `docker-compose.yml:22` passes `TRUSTED_PROXIES`. Drop that sentence.
- **app/lib/ui/pushed_routes.dart:49:** after the 1 s timeout, `_leaving` keeps the stuck entries. If one is never
  dismissed (for example, its route was disposed mid-exit), every later sign-out waits the full second again, and the
  status listener pins the route. → Clear the entries that timed out (`_leaving.clear()` in `onTimeout`, after
  removing their listeners).
- **app/lib/state/session.dart (`logout`):** if `onSigningOut` throws (for example, `removeRoute` while the navigator
  is locked), `logout` aborts and the app stays "signed in" with a dead token. → `try { await signingOut(); } catch (e) { debugPrint(...); }`.
  `_forgetToken` also still has no try/catch (round-1 🟢).
- **pushReplacement window:** for about 300 ms after `_switchTo`, the replaced ChatScreen stays mounted (it is in neither
  `_routes` nor `_leaving`). A sign-out in that window could still hit the missing provider. The window is very
  narrow, so leave it as is, but note it in the class doc.
- **app/lib/services/socket_service.dart:153:** a frame-flood close (1008 `too many frames`) is treated as "too many
  connections" and shows the multi-tab notice. A well-behaved client never triggers it. Either check `closeReason`,
  or have the server use a distinct reason or code.
- **limits.go:31:** `read` is limited to 20 per 10 s per user, and the app sends one read frame per incoming message
  in the open chat. In a very busy group, some read marks get throttled: unread is cleared locally, but the server's
  `lastRead` lags until the next one. That is acceptable. Consider debouncing `_markReadIfShown` (about 1 s) to stay
  well under the limit.

## ✅ Good

- The order inside `admit` (Add, then recheck) is the minimal correct fix. It needs no new hub API and does not
  announce presence before the check passes.
- `PushedRoutes` avoids exit animations through `removeRoute` and still waits for routes already leaving, such as a
  confirm dialog. The tests cover all three sign-out sources end to end.
- `clientAddr` reads `X-Forwarded-For` from the right and stops at the first untrusted hop, so a client-written
  prefix can't be spoofed. A malformed `TRUSTED_PROXIES` stops the server at startup instead of silently trusting
  no one.
