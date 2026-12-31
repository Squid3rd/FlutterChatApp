# devchat — Aurora design system

The app should feel like two developers talking inside their editor: monospace type, syntax colours,
prompts, status bars and keyboard shortcuts. Every screen and every new template follows the rules below.

Code lives in [`lib/design/`](lib/design/). Screens import one file:

```dart
import '../design/design.dart';
```

A live catalogue of every token and component is in `DesignGallery` (Profile → `// dev` → *open design system*,
debug builds only). **When you add a component, add it to the gallery too.**

---

## 1. Principles

1. **Editor, not toy.** Sharp corners (4–10px), 1px lines, no gradients, no glow, no glassmorphism.
2. **One action colour.** `accent` (terminal green) marks the primary action, the prompt, the cursor and "you".
   Never use it for decoration.
3. **Syntax colours identify people.** `keyword / func / number / string` are handle colours, picked from the
   user id (`context.handleColor(id)`). The same person has the same colour everywhere: identicon, name, log gutter.
4. **Talk like a CLI, explain like a human.** Chrome uses CLI idioms (`--email`, `$ ls ~/chats`, `// online`,
   `[ save ]`). Explanations and errors that a person must act on are plain Thai.
5. **Keyboard first.** Every pressable works with Tab + Enter/Space and shows a focus state. Screens expose
   shortcuts (Ctrl+K new chat, Ctrl+S save, Enter send) and show them with `Kbd`.
6. **Motion is feedback.** Animations confirm something happened (sent, received, pressed). They are short and
   are switched off when the OS asks for reduced motion — always go through `Motion.of(context, …)`.

## 2. Tokens (`tokens.dart`)

### Colour roles — `context.dev.*`

| Role | Use for |
|---|---|
| `bg` | Screen background, editor area |
| `panel` | Title bars, header/composer bars, inputs, sheets |
| `panelHi` | Hover / pressed / selected |
| `line` | Every border and rule (1px) |
| `text` / `muted` / `comment` | Primary / secondary / tertiary text (timestamps, `// labels`) |
| `accent` / `onAccent` | Primary action, prompt, cursor, "you", success |
| `keyword` `func` `number` `string` | User handle colours (and syntax-like highlights) |
| `danger` | Errors and destructive actions — always paired with text (`✗`, `error:`) |

### Palettes and theme mode (`palettes.dart`, `state/theme_controller.dart`)

People pick a **mode** (`system` · `light` · `dark`) and a **palette** (`devchat` · `dracula` · `solarized` ·
`matrix`) in Profile → `// appearance`. The choice is applied live (the theme cross-fades over `Motion.base`, zero
with reduced motion) and saved in `shared_preferences` (`theme_mode_v1`, `theme_palette_v1`). `main.dart` awaits
`ThemeController.load()` before `runApp`, so the first frame already has the saved theme. The default is dark
`devchat`.

- A palette is one `DevPalette` enum value holding **two full `DevColors` sets**, `dark` and `light`. `devchat` uses
  `DevColors.dark` / `DevColors.light`; the others are private constants in `palettes.dart`.
- Values are our own, only inspired by the editor themes they are named after. Keep each palette's character in
  `accent` and the four handle colours; keep roles meaning the same thing in every palette (`danger` is always red-ish).
- **Contrast is a test, not a guideline**: every text role (`text muted comment accent keyword func number string
  danger`) must be ≥ 4.5:1 on `bg`, `panel` and `panelHi`, and `onAccent` ≥ 4.5:1 on `accent`. `test/theme_test.dart`
  checks every palette × brightness and also renders the main screens in each one.
- Adding a role: add it to `DevColors`, its `lerp`, and **every** set (devchat + each palette, dark and light).
- Adding a palette: add the enum value with a lowercase `label` and a one-line Thai `description`; the picker, the
  gallery and the tests pick it up automatically.
- Code never asks which palette is active: read `context.dev`. To switch, call `ThemeController` (`setMode`,
  `setPalette`, or `cycle()` for a "cycle theme" action); it is provided above the Navigator.

### Spacing — `Space.*`
`xs 4 · sm 8 · md 12 · lg 16 · xl 24 · xxl 32 · xxxl 48`. No other spacing values.

### Radius — `Radii.*`
`sm 4` (tags, keys) · `md 6` (buttons, inputs, rows) · `lg 10` (windows, sheets, large identicons).

### Type — `TypeScale.*`
One family: **JetBrains Mono**, with **IBM Plex Sans Thai** as fallback for Thai glyphs (set in `theme.dart`).
`caption 11.5 · small 12.5 · body 14 · bodyLg 15 · title 18 · display 26`.
Hierarchy comes from size + weight (600–800) + colour role. No all-caps.

### Motion — `Motion.*`
`fast 120ms` (hover/press) · `base 200ms` (state changes) · `slow 320ms` (typewriter cap) · `flash 900ms`
(new-line highlight). Curves: `enter` (easeOutCubic), `exit` (easeInCubic), `pop` (easeOutBack — small things only).

## 3. Components

| Component | File | Notes |
|---|---|---|
| `DevPressable` | primitives | Base for anything tappable: hover, press, focus, Enter/Space, click cursor. Build custom tappables on it. |
| `DevButton` | controls | `primary` (one per view) · `ghost` `[ label ]` brackets open on hover / squeeze on press · `danger`. Supports `loading`, `trailing` key hint, `semanticLabel` for symbol labels. As wide as its content unless `expand`; 44px high to touch. |
| `RetryButton` | controls | `retry` that shows its spinner until the returned future finishes. |
| `DevField` | controls | Label as a flag (`--email`), prompt glyph (`›`, `>`, `grep`, `"`), block cursor, focus ring, `error` shown as `✗ …` below. |
| `Identicon` | identicon | 5×5 pixel avatar from the user id, with online indicator. Use instead of photos/initials. |
| `GroupIcon` | identicon | `#` tile in the group's handle colour. Use wherever a group stands in for a person. |
| `DevWindow` | chrome | Title bar with three dots + path title. Frames auth, editors, dialogs. |
| `DevStatusBar` + `StatusItem` | chrome | Bottom bar for connection state, counts, shortcut hints. |
| `DevRow` | chrome | List row with hover/press fill and an accent bar sliding in from the left. |
| `LabeledRule` | chrome | `──── 2026-12-25 · วันนี้ ────` separators. |
| `TerminalNote` | chrome | Empty/error states as terminal output (`$ ls ~/chats` → `total 0`, or `error:`) + optional action. |
| `LoadErrorBar` | chrome | One-line error + `retry` above data that is still shown. |
| `HintBar` + `Hint` | hint_bar | One-time tip docked above an input; `null` collapses it. Never an overlay, never takes focus. |
| `CommentLabel` | primitives | `// section  (count)` headings. |
| `DevTag`, `Kbd` | primitives | Counts/flags; keyboard hints. |
| `BrailleSpinner`, `BlinkCursor`, `Typewriter` | primitives | Loading, idle prompt, reveal-on-arrival. |
| `DotGrid` | primitives | Static background for empty canvases (auth). |
| `PaletteSwatch` | palette_swatch | Tiny terminal drawn from a `DevColors` set; previews a palette without applying it (theme picker, gallery). |
| `showDevConfirm` | chrome | Confirmation dialog in a `DevWindow`; use for destructive actions and state the consequence. |

### Chat building blocks (`lib/ui/chat/`)

These are chat-specific, so they live next to the chat screen rather than in `lib/design/`, but they follow the same tokens.

| Component | Notes |
|---|---|
| `RichMessage` | Message markup: ```` ```lang ```` fenced code, `` `inline` ``, `**bold**`, `~~strike~~`, links (tap = copy). Plain messages get `Typewriter` when they arrive. |
| `CodeBlockView` | Language tag, `copy` → `✓ copied`, line numbers, heuristic syntax colours (`keyword` `string` `number` `func` `comment`). |
| `ReactionBar` | GitHub-style chips; yours are outlined in `accent`; the count pops (`Motion.pop`) when it changes. |
| `HoverActions` | Toolbar that fades in over a message on pointer devices: quick reactions, reply, copy, edit, delete. |
| `showMessageActions` | Long-press sheet for touch: all reactions + reply / copy / history / edit / delete. |
| `EditHistoryDialog` | `git log -p` view of a message: each edit is a line diff (`-` danger, `+` accent). |
| `Composer` | Prompt line, `/` command completion (↑↓, Tab, Enter, Esc), edit mode (`✎`, `string` colour, Esc cancels). |

## 4. Patterns

- **Screen header**: `panel` bar, 56–60px, back chevron, then a path-like title or the peer identity.
- **Prompt line**: `handle@aurora:~/path $` + `BlinkCursor` (home header, composer).
- **Lists**: `CommentLabel` heading → `DevRow`s. Empty state → `TerminalNote` with a primary action.
- **Failed loads**: never show an empty state. No data yet → `TerminalNote(error:)` + `RetryButton`; data on screen →
  keep it and add a `LoadErrorBar`.
- **Teaching**: empty states explain the next step. Tips (`HintBar`) show once, one per opened chat; what was seen is in
  `lib/state/tips.dart`. Everything a tip says is also on `HelpScreen` (`[ ? ]`, Profile → `// help`).
- **Messages**: a log, not bubbles. Each sender has a 2px gutter in their handle colour; the first line of a group
  shows `handle  HH:mm`. Your lines get a faint accent tint. Status is text: spinner → `✓✓ seen` / `✗ failed`.
- **New message effect**: slide in from the left (14px) + handle-coloured highlight fading over `Motion.flash` +
  `Typewriter` reveal. Only for messages that arrive while the screen is open.
- **Message markup & commands**: logic lives in `lib/chat/markup.dart` and `lib/chat/commands.dart` (pure Dart, unit-tested).
  Add a slash command there; it shows up in the completion list automatically.
- **Unread**: a `── N new messages ──` rule in `accent` above the first unread line; a `↓ N new` pill when scrolled up.
- **Edited / deleted**: `(edited)` in `comment` (opens the diff); deleted lines stay as `// message deleted` so the log keeps its shape.
- **Local system lines**: command output and easter eggs render as a `system` line in `comment` colour and are never sent.
- **Forms/editors**: frame in `DevWindow`; label every field; show unsaved state (`● modified`), `discard` (ghost)
  and `save` (primary) with its shortcut; confirm destructive actions in a `DevWindow` dialog.
- **Copy**: lowercase CLI words for chrome (`login`, `save`, `new chat`), Thai sentences for guidance and errors.
  Errors say what happened and what to do (`รหัสผ่านต้องมีอย่างน้อย 6 ตัวอักษร`), prefixed `error:` or `✗`.

## 5. Checklist for a new screen or template

- [ ] Only tokens: no raw hex, no off-scale spacing, no new fonts.
- [ ] One `primary` button; everything else `ghost`/`danger`.
- [ ] Loading (`BrailleSpinner`), empty (`TerminalNote`) and error states exist.
- [ ] Works with keyboard only; shortcut hints shown with `Kbd` where relevant.
- [ ] Looks right at 360px wide and capped (`ConstrainedBox`) on desktop.
- [ ] Durations go through `Motion.of(context, …)`.
- [ ] Checked in dark **and** light, and in at least one non-default palette (`matrix` is the harshest).
- [ ] New component added to `DesignGallery`.
