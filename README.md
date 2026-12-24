# hykl

Native dual-pane file manager for macOS written in C17 and AppKit.

Built because Finder is slow to navigate from the keyboard, and terminal file managers break macOS ergonomics (Quick Look, native drag/drop, proper rendering). No Electron, no SwiftUI bloat, no external dependencies, no blur or animations.

## Quick Install

```sh
curl -fsSL https://murkatimka.github.io/install.sh | sh -s -- hykl
```

> Builds and installs Universal Binary (`arm64` + `x86_64`) to `/Applications/Hykl.app`. Requires macOS 12+ and Xcode Command Line Tools (`xcode-select --install`).

## Numbers

Measured on `/usr/bin` (924 entries) via `./build/hykl-test bench /usr/bin`:

    read:  2.16 ms
    sort:  0.18 ms
    arena: 7.72 KB used

Universal binary (`arm64` + `x86_64`), macOS 12.0+.

## What it does

- Dual-pane navigation with tabs, live filtering (`/`), and Quick Look (`Space`).
- Layout-independent keyboard navigation (works identically on EN/RU/UA layouts), customizable in Settings (`Cmd+,`), live cheatsheet via `?`.
- Read-only archive browsing (`.zip`, `.tar.*`) via `/usr/bin/bsdtar` with entry-count cap, plus direct extraction.
- Spotlight (`MDQuery`) and recursive filesystem search (`f`).
- Batch rename with live collision preview (`Cmd+Shift+B`).
- Flat 1px UI with 6 themes, live typography/density/corner controls, and theme sync via `~/.config/hykl/theme` + `NSDistributedNotificationCenter`.
- Automation via `hykl://open?path=...`, `hykl://reveal?path=...`, and `hykl://theme?id=...`.

## Build & Install

Requires Xcode Command Line Tools.

    make -j
    make test
    make install

`make install` signs the universal bundle ad-hoc and installs it to `/Applications/Hykl.app`.
