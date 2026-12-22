---
name: ui-design
description: Native macOS AppKit UI rules (minimal|crafted). Load only when explicitly requested.
---

# AppKit UI Skill

Pick mode from spec: `minimal` (dialogs/settings/forms) or `crafted` (main window, panes, bars, theme, custom drawing).

Shared:
- Reuse `ThemeManager` and `PaneAppearance`; never hardcode RGB/hex colors in controllers/views.
- Use `FileIconProvider` for file icons; keep file I/O and sizing off main thread.

Mode `minimal`:
- Native AppKit controls, 4/8 pt spacing, key view loop (Tab), `defaultButton` (Enter), Esc cancel.
- Handle empty, loading/progress, error, and disabled states. No design commentary—minimal patch only.

Mode `crafted`:
- Max 5-line plan first: density, `ThemeManager` roles, Light/Dark + inactive-window states, font hierarchy (`monospacedDigitSystemFontOfSize:` for sizes/dates).
- No nested heavy borders (use 1px hairlines via `backingScaleFactor` and subtle surface contrast). No heavy blur/shadows hurting resize FPS.
- Clear active vs inactive pane contrast, clean focus ring, pixel-aligned `drawRect:`, redraw on `viewDidChangeEffectiveAppearance`.
- Animations 0.12-0.20s; respect `accessibilityDisplayShouldReduceMotion`.
- Narrow window resize without clipped controls.
