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
- **Этап 3 завершён**: C17-ядро файловых операций (`ops.h`/`ops.c`), последовательная
  GCD-очередь `FileOpsController` с плавающей панелью прогресса, диалогами
  конфликтов/ошибок и внутренним cut-clipboard, а также Vim-навигация и операции в
  `PaneViewController` без конфликтов с `bspm`/`skhd` (никаких Option-шорткатов).

## Ограничения

- Ядро (`src/core/`) — только C17 и публичные POSIX/Darwin API: `<sys/attr.h>`,
  `<sys/vnode.h>`, `<sys/event.h>`, `<fcntl.h>`, `<unistd.h>`.
- UI (`src/ui/`) — Objective-C с ARC, только AppKit, Foundation и Quartz
  (QuickLookUI для `QLPreviewPanel`).
- Минимальная версия ОС — macOS 12.0, Universal Binary `arm64` + `x86_64`, склейка `lipo`.
- Без Swift, C++, CMake, `.xcodeproj` и сторонних зависимостей.
- В ядре нет поллинга и таймеров: вотчер блокируется в `kevent()`; пауза файловых
  операций — `pthread_cond_wait`, прогресс копирования троттлится до ~50 мс через
  `clock_gettime(CLOCK_MONOTONIC)`.
- В UI нет `NSTimer`/поллинга: чтение диска и файловые операции асинхронны в
  GCD-очередях, обновления по событиям файловой системы через GCD vnode source.
- Ни один шорткат не использует `NSEventModifierFlagOption` (он зарезервирован для
  `bspm`/`skhd`).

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
    │   ├── ops.h           # FunclerConflictAction, FunclerOpProgress/Control, API операций
    │   ├── ops.c           # C17: mkdir/rename/copy/move/delete, pause/cancel, прогресс
    │   └── bench_main.c    # CLI: selftest (VFS + watcher + ops) и bench <path>
    └── ui/
        ├── PaneViewController.h  # протокол делегата и интерфейс панели
        ├── PaneViewController.m  # панель: таблица, фильтр, сортировка, загрузка, вотчер, Vim/операции
        ├── FileOpsController.h   # очередь операций, прогресс, конфликты, clipboard
        ├── FileOpsController.m   # GCD serial queue, NSPanel прогресса, NSAlert, cutPaths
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
  запрос, `max_indices`), затем `ops`: `mkdir`; `rename` с `EEXIST`; копирование
  файлов/каталогов с подкаталогами и симлинками, `SKIP`/`REPLACE`/`KEEP_BOTH`/`MERGE`,
  `copy`/`copy 2`, same-inode и запрет копирования папки внутрь себя (`-EINVAL`);
  move (no-op, конфликты, запрет цикла); отмену через `FunclerOpControl` (`-ECANCELED`);
  pause/resume через `pthread_cond_wait`; `delete_recursive` без перехода по симлинкам
  (цель симлинка вне дерева сохраняется); удаляет за собой `/tmp` и возвращает 0.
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

## Ядро файловых операций (`src/core/ops.h`, `src/core/ops.c`) — этап 3

- `FunclerConflictAction`: `ASK`, `REPLACE`, `SKIP`, `KEEP_BOTH`, `MERGE`,
  `CANCEL_ALL`. `FunclerOpProgress` содержит `current_path`, `items_done/total`,
  `bytes_done/total`, `err_code`. `FunclerOpControl` — `pthread_mutex_t` +
  `pthread_cond_t`, `paused`, `cancelled`, `apply_all_action`; функции
  `init/destroy/set_paused/cancel/set_apply_all`.
- Все операции возвращают `0`, `-ECANCELED` или `-errno`.
- `funcler_op_mkdir` — `mkdir(..., 0755)`; `funcler_op_rename` —
  `renamex_np(src, dst, RENAME_EXCL)` (существующий dst даёт `-EEXIST`).
- `funcler_op_copy_path`:
  - копирование каталога внутрь себя/потомка запрещено (`-EINVAL`), проверка через
    `realpath`/best-effort резолв;
  - конфликт определяется через `lstat`; same-inode сразу даёт `KEEP_BOTH` без
    вызова conflict-callback;
  - для каталогов допустимы `MERGE`/`SKIP`/`KEEP_BOTH`/`CANCEL_ALL`, для файлов —
    `REPLACE`/`SKIP`/`KEEP_BOTH`/`CANCEL_ALL` (несовместимые пары нормализуются);
  - `KEEP_BOTH` строит `name copy.ext`, `name copy 2.ext` (для каталогов
    `name copy`, `name copy 2`);
  - при отсутствии dst сначала пробуется `clonefile(src, dst, 0)`; при
    `EXDEV`/`ENOTSUP` (а также для `MERGE`/`REPLACE` и симлинков) — рекурсивный
    обход `opendir/readdir/lstat` с `copyfile(COPYFILE_ALL | COPYFILE_NOFOLLOW)` и
    `COPYFILE_STATE_STATUS_CB`; callback проверяет pause/cancel (`COPYFILE_QUIT`),
    при отмене/ошибке незавершённый dst удаляется;
  - рекурсивный fallback предварительно считает `items_total`/`bytes_total`;
  - `progress_emit` использует `clock_gettime(CLOCK_MONOTONIC)` и не чаще ~50 мс.
- `funcler_op_move_path`: запрет циклов (`-EINVAL`), no-op при `src == dst` или
  same-inode, попытка `renamex_np(..., RENAME_EXCL)`, разрешение конфликтов на
  `EEXIST`, при `EXDEV` — копирование с последующим удалением источника только после
  полного успеха и без отмены.
- `funcler_op_delete_recursive`: рекурсивное удаление через `lstat`/`unlink`/`rmdir`
  без перехода по симлинкам; прогресс и отмена через `FunclerOpControl`.
- Пауза реализована блокировкой в `pthread_cond_wait`, без поллинга и таймеров.

## UI файловых операций (`src/ui/FileOpsController.h/.m`) — этап 3

- `+sharedController`; последовательная очередь
  `dispatch_queue_create("com.funcler.ops", DISPATCH_QUEUE_SERIAL)` для Copy, Move,
  Trash (`NSFileManager trashItemAtURL:resultingItemURL:error:`), Permanent Delete,
  а также создания каталога и переименования.
- Плавающая панель прогресса: `NSPanel` со style mask
  `Titled | Closable | UtilityWindow`, фиксированный размер (`minSize == maxSize`),
  `floatingPanel = YES`; показывает имя операции, текущий путь,
  `NSProgressIndicator`, счётчики items/bytes, кнопки `Pause`/`Resume` и `Cancel`,
  длину очереди (`Queue: N`). Прогресс обновляется на main queue.
- Конфликты запрашиваются с фоновой очереди через
  `dispatch_sync(dispatch_get_main_queue(), ...)` и `NSAlert` с кнопками
  `Replace`/`Merge`, `Skip`, `Keep Both`, `Cancel` и чекбоксом `Apply to all`
  (`funcler_op_control_set_apply_all`).
- Ошибки (включая TCC `EACCES`/`EPERM` с подсказкой про Full Disk Access)
  показываются в `NSAlert`; источник при ошибке копирования/перемещения сохраняется.
  `-ECANCELED` не считается ошибкой и не показывает alert.
- Внутренний clipboard: `cutPaths` + `NSPasteboard.generalPasteboard.changeCount`.
  Запись — Finder-совместимые `NSURL`; `pasteIntoDirectory:` при неизменённом
  `changeCount` и наличии `cutPaths` делает Move, иначе Copy (в том числе если
  pasteboard изменил другой процесс). `isPathCut:` подсвечивает cut-строки в панелях.
- Нотификации: `FunclerFileOperationsDidFinishNotification` с
  `FunclerAffectedDirectoriesKey` (панели перезагружают затронутые каталоги) и
  `FunclerClipboardStateDidChangeNotification` (обновление cut-подсветки).

## UI (`src/ui/PaneViewController.m`, `src/ui/main.m`) — этап 3

- Таблица поддерживает multi-selection; отмеченные/текущие строки задают набор
  действий. Cut-строки визуально приглушены (`alphaValue = 0.4`).
- Vim-машина состояний активна только когда `FunclerTableView` — first responder;
  текстовые поля и диалоги получают обычный ввод. Ожидаемый префикс (`g`, `y`, `d`,
  `c`) показывается в статус-баре панели (`[g] 12 items`).
- `Esc` сбрасывает префикс, очищает выделение и cut-состояние. `copy:`/`cut:`/`paste:`
  работают через responder chain, поэтому `Cmd+C/X/V` в path/filter полях
  редактируют текст, а не файлы.
- `main.m`: `otherPane` связаны между панелями; делегат обрабатывает
  `paneDidRequestFocusLeftPane:`/`RightPane:`; глобальный перехват `Tab` удалён
  (Tab обрабатывает сама таблица), Space-монитор только закрывает видимый
  `QLPreviewPanel`.

### Таблица Vim-клавиш (активна при фокусе таблицы)

| Клавиша | Действие |
| --- | --- |
| `j` / `↓`, `k` / `↑` | курсор вниз / вверх |
| `h` / `←` / `Backspace`, `Cmd+↑` | на уровень вверх |
| `l` / `→` / `Enter` | войти в каталог / открыть файл |
| `gg` | в начало списка |
| `G` | в конец списка |
| `Ctrl+d` / `Ctrl+u` | полстраницы вниз / вверх |
| `Tab` | переключить фокус на другую панель |
| `Ctrl+h` / `Ctrl+l` | фокус в левую / правую панель |
| `v` | отметить/снять отметку текущей строки и сдвинуться вниз на 1 |
| `V` | снять multi-select; если выбрано ≤ 1 — выделить все |
| `Space` | Quick Look для выбранного файла |
| `/` / `Cmd+F` | фокус в фильтр (`Enter` — назад в таблицу, `Esc` — очистить и назад) |
| `:` / `Cmd+L` | фокус в поле пути (`Enter` — переход, `Esc` — отмена и назад) |
| `.` / `Cmd+Shift+.` | показать/скрыть скрытые файлы |
| `r` / `Cmd+R` | перезагрузить панель |
| `yy` / `Cmd+C` | скопировать выбранные пути в clipboard |
| `dd` / `Cmd+X` | вырезать выбранные пути в clipboard |
| `p` / `Cmd+V` | вставить в текущий каталог (Move после cut, иначе Copy) |
| `Y` / `F5` | копировать выбранное в противоположную панель |
| `M` / `F6` | переместить выбранное в противоположную панель |
| `a` / `F7` / `Cmd+Shift+N` | диалог создания новой папки |
| `cw` / `R` / `F2` | диалог переименования (имя без расширения выделено) |
| `D` / `F8` / `Cmd+Backspace` | переместить выбранное в Trash |
| `X` / `Cmd+Shift+Backspace` | безвозвратно удалить после обязательного `NSAlert`-подтверждения |

## Сборка

- `build/Funcler.app`: `vfs.c`, `watcher.c`, `ops.c` (C17), `PaneViewController.m`,
  `FileOpsController.m`, `main.m` (ObjC/ARC) компилируются раздельно под `arm64` и
  `x86_64` с
  `-O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=12.0`;
  бинарники линкуются с `-framework AppKit -framework Foundation -framework Quartz`,
  склеиваются `lipo -create` в `Contents/MacOS/Funcler`, `Info.plist` копируется в
  `Contents/Info.plist`, в конце `codesign --force --deep --sign - build/Funcler.app`.
- `build/funcler-test`: `bench_main.c`, `vfs.c`, `watcher.c`, `ops.c` собираются в
  один нативный бинарник без `-arch`.

## Ограничения текущей реализации

- Регистронезависимость сортировки и фильтра — только ASCII (байты UTF-8 с
  не-ASCII символами сравниваются как есть).
- `name_len` — `uint16_t` (реальный лимит macOS `NAME_MAX` = 255 байт;
  превышение вернёт `-ENAMETOOLONG`), `name_offset` — `uint32_t` (arena до 4 ГиБ).
- `ERANGE` от `getattrlistbulk()` пробрасывается как `-ERANGE` без повторной попытки
  с буфером больше 64 КБ.

## Следующие этапы

Вкладки и закладки, расширенные метаданные, история/отмена операций и дальнейшая
оптимизация UI.
