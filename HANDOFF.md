# Hykl — Handoff

- Status: Stages 0-4A committed (`f46e4ad`); Stages 4B (archive VFS, tabs, URL handler) and 5 (Native Minimal UI, unified `ThemeManager` with 6 themes, live typography/density/corners/icons, in-window Settings overlay with hover preview) implemented, uncommitted.
- Build/test: `make -j`, `make -j build/arm64/Hykl`, `make build/hykl-test && ./build/hykl-test selftest`.
- Core invariants: C17 + POSIX/Darwin only; `/usr/bin/bsdtar` via posix_spawn (no shell/libarchive); Obj-C/ARC AppKit/Quartz/CoreServices; macOS 12.0+ universal arm64+x86_64 `-Werror`; flat UI (zero blur/gradients/shadows); no Option shortcuts; no polling/NSTimer.
- Known limits: ASCII-only case-folding/search/regex; `ERANGE` from `getattrlistbulk` not retried; Spotlight depends on indexing.
- Next: Run `make clean && make -j && make test`, commit Stages 4B & 5, do v1.0 polish (light/dark modal check, `bspm` focus, `AppIcon.icns`), then start standalone launcher `Spirk`.
