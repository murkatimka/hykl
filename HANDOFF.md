# Funcler — Handoff

## Статус

**Этап 0 завершён.** Собирается Universal Binary (arm64 + x86_64), приложение
запускается как обычное AppKit-приложение (`NSApplicationActivationPolicyRegular`)
и показывает одно окно 1000×650 с заголовком «Funcler» и версией ядра
`Funcler Core 0.1.0` по центру.

## Ограничения этапа

- Ядро — строго C17 (`src/core/`).
- UI — Objective-C с ARC, только публичные фреймворки AppKit и Foundation (`src/ui/`).
- Минимальная версия ОС — macOS 12.0.
- Universal Binary: `arm64` + `x86_64`, склейка через `lipo`.
- Без Swift, C++, CMake, `.xcodeproj` и сторонних зависимостей.
- На этапе 0 нет таймеров, поллинга и фоновых потоков: только события AppKit.

## Структура проекта

```text
.
├── .gitignore              # build/, *.o, .DS_Store
├── Makefile                # all (по умолчанию), run, clean
├── HANDOFF.md              # этот файл
├── resources/
│   └── Info.plist          # метаданные бандла com.funcler.app
└── src/
    ├── core/
    │   ├── vfs.h           # объявление funcler_core_version()
    │   └── vfs.c           # C17-заглушка ядра, возвращает "0.1.0"
    └── ui/
        └── main.m          # NSApplication, AppDelegate, окно, меню
```

## Команды

```sh
make        # собрать build/Funcler.app (Universal Binary + ad-hoc подпись)
make run    # собрать (если нужно) и открыть build/Funcler.app
make clean  # удалить build/
```

## Как устроена сборка

1. `src/core/vfs.c` компилируется как C17, `src/ui/main.m` — как Objective-C с ARC,
   раздельно под `arm64` и `x86_64` в `build/arm64/` и `build/x86_64/`.
   Флаги: `-O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=12.0`.
2. Для каждой архитектуры бинарник линкуется с `-framework AppKit -framework Foundation`.
3. `lipo -create` склеивает оба бинарника в `build/Funcler.app/Contents/MacOS/Funcler`.
4. `resources/Info.plist` копируется в `build/Funcler.app/Contents/Info.plist`.
5. В конце выполняется ad-hoc подпись: `codesign --force --deep --sign - build/Funcler.app`.
   Штамп `build/.codesign.stamp` переподписывает бандл при изменении бинарника или plist.

## Проверка

```sh
lipo -info build/Funcler.app/Contents/MacOS/Funcler   # arm64 + x86_64
codesign --verify --deep --strict --verbose=2 build/Funcler.app
plutil -lint resources/Info.plist
otool -l build/Funcler.app/Contents/MacOS/Funcler | grep -A3 LC_BUILD_VERSION
open build/Funcler.app                                 # окно с "Funcler Core 0.1.0"
```

## Поведение приложения

- `main` создаёт `NSApplication`, назначает `AppDelegate`, включает политику
  активации Regular и запускает цикл событий.
- `applicationDidFinishLaunching:` строит главное меню (Quit Funcler, Cmd+Q),
  создаёт окно 1000×650 (titled, closable, miniaturizable, resizable),
  центрирует его, выводит на передний план и кладёт по центру `NSTextField`
  с версией из `funcler_core_version()`.
- `applicationShouldTerminateAfterLastWindowClosed:` возвращает `YES`.

## Следующие этапы

Реализация ядра VFS в `src/core/` и подключение его к UI без изменения схемы сборки.
