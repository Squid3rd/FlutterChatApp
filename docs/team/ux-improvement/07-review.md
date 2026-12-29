# 07 Code review: uncommitted changes in app/

VERDICT: REQUEST_CHANGES

Evidence: the full suite passes (71 tests). **[probe]** = reproduced with a throwaway widget test in the scratch copy;
**[read]** = traced through the code only. "Old" = the defect was there before this diff.

## Must fix

1. `app/lib/ui/profile_screen.dart:280-309` — **[probe, old, spec P12]** At 360px a failed save puts the error text,
   unwrapped, in the same `Row` as the buttons. `save` ends up at x=520 on a 360px screen (test font; by estimate it is
   also off-screen with the real one). `_onEdit` never clears `_saveError`, so a phone user cannot save again and can
   only leave and lose the edits.
   Fix: put the error on its own line above the buttons, and clear `_saveError` in `_onEdit`. Test a failed save at 360px.
2. `app/lib/state/chat_store.dart:194-197` — **[probe, old, N2 in 08-performance]** `loadMessages` replaces the list.
   A message that arrives (or is sent and confirmed) after the server read its page but before the response lands
   disappears from the open chat. A peer's message has already been marked read, so the user may never notice it.
   Retry and reconnect reloads take the same path.
   Fix: keep messages by id that were added to the list while the request was in flight. Add a regression test.

## Should fix

3. `app/lib/ui/chat_screen.dart:69-75` — **[probe]** `!messagesFailed` is taken to mean "loaded". Open an unread chat,
   let a reconnect start a second load, and have the first one fail while the second is pending: the chat is marked read
   with no messages on screen, and the unread divider never appears.
   Fix: have `loadMessages` return whether it succeeded, or require `messages(_cid) != null` and keep listening.
4. `app/lib/ui/chat_screen.dart:80-85` — **[probe, old]** Leaving a chat before its messages load still marks it read.
   Fix: return from `_onLoaded` when not `mounted`.
5. `app/lib/state/chat_store.dart:321-328` — **[read, old, N3]** After `retry` succeeds over REST while the socket is
   still waiting to reconnect, `markRead` clears the badge locally but the frame is dropped. `_resync` then brings the
   badge back in the open chat, and the peer never sees "seen".
   Fix: fall back to the existing `POST /api/conversations/{id}/read` when `socket.send` returns false.
6. `app/lib/ui/chat_screen.dart:171-183` — **[probe]** Choosing `edit` on message B while editing A silently discards the
   text typed for A; cancel restores only the original draft.
   Fix: confirm first when the composer differs from `_editing.text`, or keep the text per message id.
7. `app/lib/ui/chat_screen.dart:198-213` — **[read]** Regression: a failed edit no longer says why. Over 4000 characters
   or "message was deleted" both read as a generic failure, so the user retries something that cannot succeed.
   Fix: add `e.message` for an `ApiException`.
8. `app/lib/state/chat_store.dart:426-435` — **[read, old]** If REST works but the first socket connect succeeds only after
   some retries, messages sent in between are not fetched: the first connect redoes only failed loads.
   Fix: run the full `_resync` when the first connect needed more than one attempt.

## Nice to have

9. `app/lib/ui/chat_screen.dart:255-259` — **[probe]** In a window too short to show the tip, Esc still marks it as seen.
   Fix: only dismiss when the bar is displayed.
10. `app/lib/state/session.dart:49` with `app/lib/services/api_client.dart:94-97` — **[read]** A non-JSON 401 from a proxy
    deletes the saved token, though the comment there says such a page is not our backend.
    Fix: mark non-JSON errors and treat them as offline.
11. `app/test/ux_test.dart:421` — the name says "hidden while editing", but the test never edits.
    Fix: add a multi-line edit and expect no code tip, or rename it.
12. `app/lib/state/user_search.dart:66` — repeats the text of `_genericError` in `api_client.dart:19`. Fix: share one constant.

## Checked, no defect found

- Session restore against login, logout and a second restore; ChatStore, Tips and UserSearch disposal.
- Search results and Enter always belong to the current query.
- Saving an edit while cancelling, typing or leaving the chat.
- Esc order: commands, then edit, then tip. Profile `PopScope` does not block logout or `discard`.
- `DevButton` call sites (by reading; no visual check on a device).

## Good

- The `_epoch` guard in `Session` is small, and its races are tested.
- `UserSearch` ties results and errors to their query, which removes the wrong-person Enter bug.
- Failed loads no longer look like an empty account.

---

# Round 2: re-review of the fixes

VERDICT: APPROVE. No must-fix left; fix R1 before release, because it is a regression.

Evidence: analyze is clean and all 94 tests pass. Undoing seven of the fixes one at a time (2, 3, 4, 5, 6, 8, 9) in the
scratch copy made the suite fail each time. The merge logic also ran against a simulated server: 4000 random sequences
of messages, edits, drops and overlapping loads, compared with the server's list at the end.

All 12 findings are fixed. For finding 8, R3 is a small remaining gap.

## Should fix

- **R1** `app/lib/state/chat_store.dart:266-273` — **[simulated, regression]** History older than the newest 50 is now kept
  across a reconnect but never refreshed. If someone deletes or edits such a message while this client is offline, the
  old text stays readable here until the app restarts or that history is dropped. Before, a reload replaced the list and
  scrolling fetched fresh copies. It happened only in runs with missed events, never without.
  Fix: when the list was not `_synced` before the load, drop `older` so scrolling fetches it again, or refetch the
  loaded range to keep the scroll position. Test: scroll back, disconnect, delete an old message, reconnect.

## Nice to have

- **R2** `app/lib/state/chat_store.dart:522-525` — **[simulated, rare]** With two loads in flight, a message can come in
  through one load and then its event is not recorded for the other. If that other answer was read earlier on the
  server, the message disappears from the chat until the next reload.
  Fix: call `_recordChange` also when `sameId >= 0`. In the scratch copy this one change removed every such case.
- **R3** `app/lib/state/chat_store.dart:569-571` — **[probe, narrow]** If the first connect attempt is slow but succeeds,
  `missedEvents` is false, so a message sent between the chat's load and the connect is not shown until a reload.
  Fix: also reload the active chat when it is loaded but not in `_synced`.

## Checked, no defect found

- `statusCode`: its three callers (401 in session, 403 in profile, 404 in webhooks) all rely on backend JSON errors, which
  keep their status.
- Read marks: only for the open, loaded chat; the REST fallback cannot loop with `refreshConversations`.
- `onConnected(missedEvents:)`: true after any failed attempt or drop.
- Edit questions, Esc, and a save finishing while the question is open.
- Whole-row long press: links, code copy, `(edited)`, reactions and scrolling are covered by a test.
- Palette key hint: only shown on desktop platforms.

Simulation leftovers not counted as findings (one case of each traced): your own message stays where you sent it even if
the server stored it after someone else's (as before this change), and a duplicate that needs an event to arrive more
than a full page (50 messages) late.

## After round 2

R1, R2 and R3 are fixed, each with a regression test in `app/test/chat_sync_test.dart` that fails without its fix.
This last change was not reviewed again.
