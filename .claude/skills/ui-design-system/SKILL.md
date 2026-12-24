---
name: ui-design-system
description: Visual design and UX rules for beautiful, consistent, accessible interfaces — design tokens, spacing scale, typography, color, layout, component states, motion, responsive, WCAG 2.2 AA. Use when designing or implementing any UI, polishing visuals, or reviewing UX.
---

# UI Design System

Beautiful = **consistent + clear hierarchy + generous whitespace + restrained color**. Not decoration.

## 0. Reuse first

Find the project's design tokens (CSS variables, Tailwind config, theme file) and component library before writing styles. Never hard-code a hex/px that a token already covers. New token → justify it.

## 1. Spacing & layout

- 4/8-pt scale only: 4, 8, 12, 16, 24, 32, 48, 64, 96.
- Related items closer than unrelated ones (proximity = grouping).
- Content width for reading: 60–75 characters (`max-w-prose` / ~65ch).
- Use grid/flex with `gap`, not margins on children. Align to a consistent grid.
- Mobile-first breakpoints: 360 → 768 → 1024 → 1280. Touch targets ≥ 44×44px.

## 2. Typography

- Max 2 font families. A modular scale (e.g. 12/14/16/18/20/24/30/36/48).
- Body 16px, line-height 1.5–1.7; headings line-height 1.1–1.3, slightly tighter letter-spacing.
- Hierarchy through size + weight + color, not all-caps or underline.
- Numbers in tables: `font-variant-numeric: tabular-nums`.

## 3. Color

- Neutral base (grays) + 1 primary brand color + semantic colors (success, warning, danger, info).
- 60-30-10: neutral surfaces / secondary / accent.
- Contrast: text ≥ 4.5:1, large text & UI components ≥ 3:1. Never convey meaning by color alone — add icon/text.
- Dark mode: don't invert — use dedicated tokens; lower saturation; elevation via lighter surfaces, not shadows.

## 4. Components — every interactive element has all states

`default · hover · focus-visible (clear ring) · active · disabled · loading`
Every data view has: `loading (skeleton matching layout) · empty (explain + next action) · error (what happened + how to fix + retry) · success`.

## 5. Forms

- Label above input, always visible (placeholder is not a label).
- Inline validation on blur; error text below field, specific & actionable ("Password needs 8+ characters", not "Invalid").
- Group related fields; one column for most forms. Primary button right/bottom, clear verb ("Create project", not "Submit").
- Preserve user input on error. Disable submit only while submitting; prevent double-submit.

## 6. Hierarchy & clarity

- One primary action per view. Secondary actions visually quieter (outline/ghost).
- Destructive actions: danger color + confirmation stating the consequence.
- Use icons with labels; icon-only buttons need `aria-label` + tooltip.
- Shadows/radius: pick a small consistent set (e.g. radius 6/8/12; 2–3 elevation levels).

## 7. Motion

- Purposeful only (feedback, orientation, continuity). 150–250ms, ease-out for enter, ease-in for exit.
- Animate `transform`/`opacity` only. Respect `prefers-reduced-motion`.

## 8. Accessibility (WCAG 2.2 AA)

- Semantic HTML first (`button`, `a`, `nav`, `main`, `label`, headings in order). ARIA only to fill gaps.
- Full keyboard path; visible focus; logical focus order; trap & restore focus in modals; `Esc` closes.
- Images: meaningful `alt` or `alt=""` if decorative. Form errors linked via `aria-describedby`; live regions for async status.
- Zoom to 200% without breaking layout.

## 9. Copy (UX writing)

Short, plain, human. Sentence case. Tell users what happened and what to do next. No blame, no jargon, no "Oops!".

## Review checklist

☐ tokens only ☐ spacing on scale ☐ all states ☐ contrast ☐ keyboard ☐ responsive 360px ☐ one primary CTA ☐ copy is actionable
