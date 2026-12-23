# Hykl

Hykl is a native macOS file manager built around a small C17 core and an
AppKit UI, with zero external dependencies. It ships as a Universal Binary for
`arm64` and `x86_64` (macOS 12.0+) and uses a flat, zero-blur **Native Minimal**
interface.

## Philosophy

- **Native only** — C17 for filesystem, archive, watcher and file-operation
  logic; Objective-C/ARC + AppKit for the UI. No third-party libraries.
- **Universal** — one `arm64` + `x86_64` app bundle.
- **Flat & fast** — no blur, gradients, shadows or timers; theme tokens are
  shared by every surface and overlay.
- **Keyboard-first** — layout-independent physical-key shortcuts on EN/RU/UA
  layouts, customizable in Settings and previewed with `?`.

## Core Features

- **Dual-pane file manager** — independent tabs, live directory watcher,
  multi-selection, clipboard operations, pinned folders, inline filter and
  incremental search.
- **Archive VFS** — browse `.zip`, `.tar`, `.tar.gz`, `.tgz`, `.tar.bz2`,
  `.tbz2`, `.tar.xz` and `.txz` archives read-only, preview members and extract
  selected files safely (with traversal and size guards).
- **Search** — Spotlight (`MDQuery`) and cancellable recursive filename walk.
- **Batch rename** — find/replace, POSIX regex and template modes with live
  validation and collision checks.
- **Themes** — six built-in flat themes with live switching, `~/.config/hykl/theme`
  synchronization and cross-instance `com.hykl.themeDidChange` distributed
  notifications.
- **Customizable shortcuts** — `KeybindingsManager` stores physical key codes,
  modifiers and chord prefixes; `?` shows a grouped shortcuts overlay. Rebinding
  persists in `NSUserDefaults`.
- **URL scheme** — `hykl://open?path=...&pane=left|right`,
  `hykl://reveal?path=...` and `hykl://theme?id=...`.

## Build, Test & Install

Requirements: macOS 12+, Xcode Command Line Tools (`clang`, `iconutil`, `lipo`,
`codesign`, `ditto`).

```sh
make -j          # build and ad-hoc sign universal build/Hykl.app
make test        # core selftest + benchmark
make install     # build, sign and copy to /Applications/Hykl.app
make release     # build build/Hykl-1.0.0-universal.zip
```

For a fast single-architecture development build:

```sh
make -j build/arm64/Hykl
make selftest
```
