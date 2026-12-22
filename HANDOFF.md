# Funcler — Handoff

## Статус

- **Этап 0 завершён** и зафиксирован коммитом `Stage 0: app skeleton and universal build`:
  Universal Binary (arm64 + x86_64), пустое окно AppKit 1000×650, ad-hoc подпись.
- **Этап 1 завершён**: ядро VFS на C17 (`getattrlistbulk` + string arena + динамический
  массив записей), событийный kqueue-вотчер директории и CLI `funcler-test`
  (`selftest` + `bench`). UI не изменялся и ядро пока не использует.

## Ограничения

- Ядро (`src/core/`) — только C17 и публичные POSIX/Darwin API: `<sys/attr.h>`,
  `<sys/vnode.h>`, `<sys/event.h>`, `<fcntl.h>`, `<unistd.h>`.
- UI (`src/ui/`) — Objective-C с ARC, только AppKit и Foundation.
- Минимальная версия ОС — macOS 12.0, Universal Binary `arm64` + `x86_64`, склейка `lipo`.
- Без Swift, C++, CMake, `.xcodeproj` и сторонних зависимостей.
- В ядре нет поллинга, таймеров и фоновых потоков: вотчер блокируется в `kevent()`.

## Структура проекта

```text
.
├── .gitignore              # build/, *.o, .DS_Store
├── Makefile                # all (по умолчанию), run, test, clean
├── HANDOFF.md
├── resources/
│   └── Info.plist          # метаданные бандла com.funcler.app
└── src/
    ├── core/               # чистый C17, без UI и ObjC
    │   ├── vfs.h           # FunclerEntryType, FunclerEntry, FunclerDirList, API VFS
    │   ├── vfs.c           # чтение, сортировка и фильтрация директорий
    │   ├── watcher.h       # непрозрачный FunclerWatcher и API вотчера
    │   ├── watcher.c       # kqueue EVFILT_VNODE для одной директории
    │   └── bench_main.c    # CLI: selftest и bench <path>
    └── ui/
        └── main.m          # NSApplication, AppDelegate, окно, меню
```

## Команды

```sh
make        # собрать build/Funcler.app (Universal Binary + ad-hoc подпись)
make run    # собрать (если нужно) и открыть build/Funcler.app
make test   # собрать build/funcler-test (нативная архитектура) и запустить
            #   ./build/funcler-test selftest
            #   ./build/funcler-test bench /usr/bin
make clean  # удалить build/
```

Ручной запуск CLI:

```sh
./build/funcler-test selftest
./build/funcler-test bench /usr/bin
./build/funcler-test bench /path/to/dir
```

## Ядро VFS (`src/core/vfs.h`, `src/core/vfs.c`)

- `funcler_core_version()` — возвращает `"0.1.0"`.
- `funcler_dir_read(path, out_list)` — `open(path, O_RDONLY | O_DIRECTORY)` и цикл
  `getattrlistbulk()` с буфером 64 КБ. Запрашиваются
  `ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME |
  ATTR_CMN_FLAGS` и `ATTR_FILE_DATALENGTH`. Каждое поле читается только при
  соответствующем бите в `returned.commonattr` / `returned.fileattr` (длина данных —
  только для `VREG`), все загрузки из буфера идут через `memcpy()` (атрибуты
  выровнены по 4 байта). Возврат: `0` или `-errno`; `out_list` при ошибке пуст.
- Память: имена складываются в единый растущий string arena (с NUL после каждого
  имени), записи — в единый динамический массив; рост геометрический (×2), всего две
  живые аллокации, без аллокации на каждое имя.
- `funcler_entry_name()` — указатель на имя внутри arena.
- `funcler_dir_sort(list, key, ascending, dirs_first)` — in-place `qsort_r()`:
  `FUNCLER_SORT_NAME` (ASCII case-insensitive, затем case-sensitive для
  детерминированности), `FUNCLER_SORT_SIZE`, `FUNCLER_SORT_MTIME`. При `dirs_first`
  каталоги всегда идут первыми, `ascending` действует на ключ и tie-breaker.
- `funcler_dir_filter(list, query, show_hidden, out_indices, max_indices)` — линейный
  проход без аллокаций: ASCII case-insensitive подстрока, фильтр скрытых (`.` в начале
  имени или `UF_HIDDEN`), сохраняет текущий порядок списка, возвращает число
  записанных индексов (не более `max_indices`). `query == NULL` даёт 0 совпадений,
  пустая строка совпадает со всеми видимыми записями.
- `size == 0` для каталогов, симлинков и прочих типов; размер берётся из
  `ATTR_FILE_DATALENGTH` только для регулярных файлов.

## Вотчер (`src/core/watcher.h`, `src/core/watcher.c`)

- `funcler_watcher_create(path)` — `open(path, O_EVTONLY)` + `kqueue()` +
  `EVFILT_VNODE` с `NOTE_WRITE | NOTE_DELETE | NOTE_RENAME | NOTE_ATTRIB` и
  `EV_ADD | EV_CLEAR`. При ошибке возвращает `NULL` и выставляет `errno`.
- `funcler_watcher_wait(w, timeout_ms)` — один блокирующий `kevent()`:
  `1` — событие, `0` — таймаут, `-1` — ошибка (`errno`). `timeout_ms < 0` — ждать
  бесконечно, `0` — неблокирующая проверка, `> 0` — таймаут в миллисекундах.
- `funcler_watcher_destroy(w)` — закрывает дескрипторы и освобождает память.

## CLI `build/funcler-test`

- `selftest` — создаёт `/tmp/funcler_test_XXXXXX`, проверяет вотчер (таймаут,
  создание и удаление файла, сброс события `EV_CLEAR`), `funcler_dir_read` (типы,
  размеры, mtime, скрытые `.dot` и `UF_HIDDEN`), ошибки (`-ENOENT`, `-ENOTDIR`),
  сортировку по всем ключам и направлениям, фильтрацию (регистр, скрытые, пустой
  запрос, `max_indices`), удаляет за собой `/tmp` и возвращает 0 при успехе.
- `bench <path>` — печатает количество записей, время чтения и сортировки по имени
  (`dirs_first`) в мс, объём arena в КБ и первые 5 записей.

## Сборка

- `build/Funcler.app`: `vfs.c`, `watcher.c` (C17) и `main.m` (ObjC/ARC) компилируются
  раздельно под `arm64` и `x86_64` с `-O2 -Wall -Wextra -Werror
  -Wno-deprecated-declarations -mmacosx-version-min=12.0`; бинарники линкуются с
  `-framework AppKit -framework Foundation`, склеиваются `lipo -create` в
  `Contents/MacOS/Funcler`, `Info.plist` копируется в `Contents/Info.plist`, в конце
  `codesign --force --deep --sign - build/Funcler.app`.
- `build/funcler-test`: `bench_main.c`, `vfs.c`, `watcher.c` собираются в один
  нативный бинарник без `-arch`.

## Ограничения текущей реализации

- Регистронезависимость сортировки и фильтра — только ASCII (байты UTF-8 с
  не-ASCII символами сравниваются как есть).
- `name_len` — `uint16_t` (реальный лимит macOS `NAME_MAX` = 255 байт;
  превышение вернёт `-ENAMETOOLONG`), `name_offset` — `uint32_t` (arena до 4 ГиБ).
- `ERANGE` от `getattrlistbulk()` пробрасывается как `-ERANGE` без повторной попытки
  с буфером больше 64 КБ.

## Следующие этапы

Подключение VFS и вотчера к UI (обновление списка по событиям kqueue без поллинга),
навигация по каталогам, отображение метаданных и фильтрация в окне.
