# Funcler — Handoff

## Статус

- **Этап 0 завершён** и зафиксирован коммитом `Stage 0: app skeleton and universal build`:
  Universal Binary (arm64 + x86_64), пустое окно AppKit 1000×650, ad-hoc подпись.
- **Этап 1 завершён**: ядро VFS на C17 (`getattrlistbulk` + string arena + динамический
  массив записей), событийный kqueue-вотчер директории и CLI `funcler-test`
  (`selftest` + `bench`).
- **Этап 2 завершён**: двухпанельный AppKit UI на `PaneViewController`: путь, живой
  фильтр, виртуализированная таблица `Name`/`Size`/`Modified`, статус/ошибки,
  асинхронная загрузка через GCD с `loadGeneration`, вотчер через
  `dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, ...)`, навигация, активная
  панель, горячие клавиши, Quick Look (`QLPreviewPanel`), меню и Universal Binary.

## Ограничения

- Ядро (`src/core/`) — только C17 и публичные POSIX/Darwin API: `<sys/attr.h>`,
  `<sys/vnode.h>`, `<sys/event.h>`, `<fcntl.h>`, `<unistd.h>`.
- UI (`src/ui/`) — Objective-C с ARC, только AppKit, Foundation и Quartz
  (QuickLookUI для `QLPreviewPanel`).
- Минимальная версия ОС — macOS 12.0, Universal Binary `arm64` + `x86_64`, склейка `lipo`.
- Без Swift, C++, CMake, `.xcodeproj` и сторонних зависимостей.
- В ядре нет поллинга, таймеров и фоновых потоков: вотчер блокируется в `kevent()`.
- В UI нет `NSTimer`/поллинга: чтение диска только асинхронно в GCD-очереди,
  обновления по событиям файловой системы через GCD vnode source.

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
        ├── PaneViewController.h  # протокол делегата и интерфейс панели
        ├── PaneViewController.m  # панель: таблица, фильтр, сортировка, загрузка, вотчер
        └── main.m                # NSApplication, AppDelegate, окно, split view, меню, Quick Look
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

## UI (`src/ui/`) — этап 2

- `main.m`: окно `Funcler` 1200×750 (минимальный размер 700×450), горизонтальный
  `NSSplitView` (side-by-side) с двумя `PaneViewController`, старт в
  `NSHomeDirectory()`. Активная панель отслеживается по фокусу таблицы/полей:
  подсвечивается рамкой `controlAccentColor`, фоном поля пути и цветом статуса.
- Меню: `Funcler` (Quit `Cmd+Q`), `File` (Close Window `Cmd+W`), `Edit`
  (Undo/Redo/Cut/Copy/Paste/Select All), `View` (Toggle Hidden Files
  `Cmd+Shift+.`, Reload `Cmd+R`, Focus Path Field `Cmd+L`, Focus Filter Field
  `Cmd+F`, Quick Look), `Go` (Enclosing Folder `Cmd+↑`).
- Горячие клавиши: `Tab` переключает активную панель; в таблице `Enter` открывает
  выбранный элемент (каталог — вход, файл — `NSWorkspace openURL:`), `Space`
  открывает/закрывает `QLPreviewPanel` для выбранного файла, `Backspace`/`Cmd+↑`
  переходят к родителю; `Esc` в фильтре очищает его и возвращает фокус в таблицу.
  `AppDelegate` реализует `QLPreviewPanelDataSource`/`QLPreviewPanelDelegate` и
  методы контроллера панели (`accepts/begin/endPreviewPanelControl:`).
- `PaneViewController`: вертикальный Auto Layout — `NSTextField` пути (Enter —
  переход с `stringByExpandingTildeInPath`), `NSSearchField` с placeholder
  `Filter...`, `NSScrollView` + view-based `NSTableView`, нередактируемый статус.
  Колонки: `Name` (иконка каталога/файла через `NSWorkspace iconForFileType:`),
  `Size` (B/KB/MB/GB, `—` для каталогов), `Modified` (`YYYY-MM-DD HH:MM`).
  Клик по заголовку меняет `sortDescriptors` → `funcler_dir_sort` с
  `dirs_first = true`; ввод в фильтр пересчитывает индексы через
  `funcler_dir_filter` без повторного чтения с диска. Статус показывает
  `X items` или `X / Y items` при активном фильтре, либо текст `strerror(errno)`
  (`Permission denied`, `No such file or directory`, ...) при ошибке чтения.
- Загрузка: `loadGeneration` отбрасывает устаревшие ответы; фоновая GCD-очередь
  вызывает `funcler_dir_read` + `funcler_dir_sort`, main queue подменяет
  `FunclerDirList`, пересчитывает фильтр, сохраняет выделение и делает
  `reloadData`. Вотчер: при смене пути старый `dispatch_source_t` отменяется,
  создаётся новый на `open(path, O_EVTONLY)` с маской
  `DISPATCH_VNODE_WRITE | DELETE | RENAME | ATTRIB`; событие вызывает `reload`
  текущего каталога.

## Сборка

- `build/Funcler.app`: `vfs.c`, `watcher.c` (C17), `PaneViewController.m` и `main.m`
  (ObjC/ARC) компилируются раздельно под `arm64` и `x86_64` с
  `-O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=12.0`;
  бинарники линкуются с `-framework AppKit -framework Foundation -framework Quartz`,
  склеиваются `lipo -create` в `Contents/MacOS/Funcler`, `Info.plist` копируется в
  `Contents/Info.plist`, в конце `codesign --force --deep --sign - build/Funcler.app`.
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

Файловые операции (копирование, перемещение, удаление, переименование), вкладки и
закладки, расширенные метаданные и дальнейшая оптимизация UI.
