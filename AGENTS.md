# Project Rules

Native macOS file manager. C17 core (`src/core/`), Obj-C/ARC AppKit UI (`src/ui/`), macOS 12.0+, `-Wall -Wextra -Werror`.
Frameworks: AppKit, Foundation, Quartz, CoreServices. Watcher: `kqueue`.

## Commands
- Fast compile/link (`arm64` only, skips `lipo`/sign): `make -j build/arm64/Hykl`
- Fast core tests (skips benchmark): `make selftest`
- Full universal signed app (`arm64` + `x86_64`): `make -j`
- Benchmark (only when asked): `make test`
- Never run `make clean` unless requested.

## Boundaries
- Never read, search, or edit inside `build/`.
- Do not edit `resources/Info.plist` or `HANDOFF.md` unless requested.
- No AppKit/Foundation in `src/core/`.
- `Makefile` auto-discovers `src/core/*.c` and `src/ui/*.m` and tracks headers via `-MMD -MP`; never leave scratch `.c`/`.m` files in those folders.
- `src/core/`: safe on `arm64` + `x86_64`; check `errno`/syscall returns, leaks, races, `-Werror`.
- `src/ui/`: ARC, UI ... (эту строку оставь без изменений)

## Executor Mode
- Follow the task spec strictly. Minimal diffs only; no full-file rewrites, no unrelated refactors, no unrequested API changes.
- Do not read `HANDOFF.md` or scan the repo; open only files listed in the spec and their headers.
- Execute immediately without asking for plan approval; stop only on a blocker or contradiction.
- Read `docs/skills/ui-design/SKILL.md` ONLY if the spec explicitly requests it.
- On build/test failure, output compiler/linker/test error lines only (no full log).

## Report Format
- Modified files (list).
- Build/test status: `pass` or `fail` (+ error lines only).
- Blockers/risks (max 3 short bullets; omit if none).
