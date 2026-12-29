## Track B: first-run guidance and UX fixes (frontend)

Done: P1-P4, P7-P9, P11, P16, P19, P24, P26, E1-E3, H1, H2, HelpScreen.

- New: `design/hint_bar.dart`, `state/tips.dart`, `state/user_search.dart`, `ui/help_screen.dart`,
  `ui/people_search_note.dart`, `ui/simple_page.dart` (was `_GroupPage`), `test/ux_test.dart`.
- `ChatStore` keeps load failures per list and per conversation; an older failure can't override a newer success.
  `_resync` runs after any connect that may have missed events, and after a first connect if a load had failed.
- Reloads merge into the list by id. Changes made while a request is open win over its answer; older history stays
  only while no event was missed since it was loaded.
- `_markReadIfShown` is the only place that marks a chat read: it is open and its latest load succeeded.
  Without a socket the mark goes over REST.
- `ApiException.statusCode` is null unless the answer is an error from our backend.
- Tips live on `ChatStore.tips`, because the store already exists once per user.
- H1 copy follows the last input used (`FocusManager.highlightMode`), and only offers hover where the toolbar exists.
- The tip is hidden when the message area is under 170px high.

Follow-ups: the "รอบถัดไป" items in the spec.
