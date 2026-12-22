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
- **Этап 4A завершён**, коммит `f46e4ad Stage 4A: search, dir size, panel compare,
  batch rename, terminal`.
- **Этап 4B реализован (изменения в рабочем дереве, не закоммичены)**: read-only VFS
  архивов на `/usr/bin/bsdtar`, просмотр/извлечение ZIP и tar-форматов, вкладки
  отдельно в каждой панели, URL-обработчик папок и Quick Look извлечённых элементов.

## Ограничения

- Ядро (`src/core/`) — только C17 и публичные POSIX/Darwin API: `<sys/attr.h>`,
  `<sys/vnode.h>`, `<sys/event.h>`, `<dirent.h>`, `<sys/stat.h>`, `<regex.h>`,
  `<fcntl.h>`, `<unistd.h>`, `<spawn.h>`, `<sys/wait.h>`, `<sys/clonefile.h>` и
  стандартные заголовки.
- Запуск `bsdtar` в `archive.c` — исключительно `/usr/bin/bsdtar` через
  `posix_spawn` + pipe, argv передаются напрямую; `system()`, `popen()` и shell не
  используются. В сборку не добавляется `libarchive.tbd`.
- UI (`src/ui/`) — Objective-C с ARC, только AppKit, Foundation, Quartz
  (QuickLookUI для `QLPreviewPanel`) и CoreServices (`MDQuery`/`MDItem` для поиска).
- Минимальная версия ОС — macOS 12.0, Universal Binary `arm64` + `x86_64`, склейка `lipo`.
- Без Swift, C++, CMake, `.xcodeproj`, сторонних зависимостей и приватных API.
- В ядре нет поллинга и таймеров: вотчер блокируется в `kevent()`; пауза файловых
  операций и отмена в power-модулях — `pthread_cond_wait`/`FunclerOpControl`,
  прогресс и батчи троттлятся до ~50 мс через `clock_gettime(CLOCK_MONOTONIC)`.
- В UI нет `NSTimer`/поллинга: чтение диска, поиск и файловые операции асинхронны в
  GCD-очередях, обновления по событиям файловой системы через GCD vnode source и
  уведомлениям `MDQuery`.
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
    │   ├── power.h         # API Stage 4A: dir_size, compare, batch rename, search walk
    │   ├── power.c         # C17: рекурсивные обходы, diff, план/применение rename, поиск
    │   ├── archive.h       # API Stage 4B: индекс, VFS-list, безопасное извлечение
    │   ├── archive.c       # C17: парсер bsdtar -tvf + posix_spawn/pipe
    │   └── bench_main.c    # CLI selftest (VFS + watcher + ops + power + archive) и bench
    └── ui/
        ├── PaneViewController.h  # протокол делегата и интерфейс панели
        ├── PaneViewController.m  # таблица, фильтр, Vim/операции, архивный VFS, вкладки, размеры/сравнение/терминал
        ├── FileOpsController.h   # очередь операций, прогресс, конфликты, clipboard, extract
        ├── FileOpsController.m   # GCD serial queue, NSPanel прогресса, NSAlert, cutPaths, archive extraction
        ├── SearchController.h    # делегат и API панели поиска
        ├── SearchController.m    # NSPanel: MDQuery + GCD recursive walk, результаты, reveal/Quick Look
        ├── BatchRenameController.h # делегат и API панели batch rename
        ├── BatchRenameController.m # NSPanel: live-план, preview, apply в GCD, NSAlert
        └── main.m                # NSApplication, AppDelegate, окно, split view, меню, Quick Look, поиск/batch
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
  (цель симлинка вне дерева сохраняется); power-модули: `dir_size` без перехода по
  симлинкам и с отменой, все статусы `dir_compare`, режимы batch rename (find/replace,
  regex с `\1`, шаблоны, регистр, invalid/collision, swap и case-only rename), а также
  recursive search (скрытые, регистр, отмена, symlink loop); архивный selftest создаёт `.tar.gz` и `.zip` через `posix_spawn`, проверяет индекс,
   нормализацию имён с пробелами, синтез отсутствующих каталогов, сортировку/фильтр,
   отмену, безопасность извлечения и содержимое файла; очищает временное дерево
  и возвращает 0.
- `bench <path>` — печатает количество записей, время чтения и сортировки по имени
  (`dirs_first`) в мс, объём arena в КБ и первые 5 записей.

## UI (`src/ui/`) — этап 2

- `main.m`: окно `Funcler` 1200×750 (минимальный размер 700×450), горизонтальный
  `NSSplitView` (side-by-side) с двумя `PaneViewController`, старт в
  `NSHomeDirectory()`. Активная панель отслеживается по фокусу таблицы/полей:
  подсвечивается рамкой `controlAccentColor`, фоном поля пути и цветом статуса.
- Меню: `Funcler` (Quit `Cmd+Q`), `File` (New Tab `Cmd+T`, Close Tab/Window
  `Cmd+W`, New Folder `Cmd+Shift+N`, Rename, Trash, Delete Permanently,
  Copy/Move to Other Pane), `Edit`
  (Undo/Redo/Cut/Copy/Paste/Select All), `View` (Toggle Hidden Files
  `Cmd+Shift+.`, Reload `Cmd+R`, Focus Path Field `Cmd+L`, Focus Filter Field
  `Cmd+F`, Quick Look, Compare Panes `Cmd+Shift+D`, Next/Previous Tab
  `Cmd+Shift+]`/`Cmd+Shift+[`), `Go` (Enclosing Folder `Cmd+↑`),
  `Tools` (Search `Cmd+Shift+F`, Batch Rename `Cmd+Shift+B`, Calculate Selected Folder
  Size, Calculate All Folder Sizes, Open in Terminal `Cmd+Return`). Ни одно меню и
  шорткат не использует Option-модификатор.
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

## Ядро power-модулей (`src/core/power.h`, `src/core/power.c`) — этап 4A

- `funcler_op_dir_size(path, ctrl, &logical, &disk, &items, &dirs)` — рекурсивный
  обход `opendir/readdir/lstat` без перехода по симлинкам; `.`/`..` пропускаются,
  проверки pause/cancel идут через `FunclerOpControl` (`-ECANCELED`). `logical`
  суммирует `st_size` только регулярных файлов, `disk` — `st_blocks * 512` для всех
  не-каталогов, `items` считает не-каталоги (включая симлинки), `dirs` — корень и
  подкаталоги. Нечитаемые вложенные каталоги (`EACCES`/`EPERM`) пропускаются; ошибки
  корня и прочие ошибки возвращаются как `-errno`, `-ENOTDIR` для не-каталога.
- `funcler_dir_compare(left, right, out_left, out_right)` — сравнение снимков
  каталогов за `O((N+M) log(N+M))`: временные массивы индексов сортируются `qsort_r`
  по ASCII case-insensitive имени с точным case-sensitive tie-break, затем списки
  сливаются. Статусы: `SAME`, `ONLY_HERE`, `NEWER`, `OLDER`, `DIFF_SIZE` (размер
  имеет приоритет над mtime; для пары с разным mtime более новый элемент получает
  `NEWER`, а более старый — `OLDER`). Выходные массивы выровнены по `entries`
  соответствующего списка.
- `funcler_batch_rename_plan(dir, old_names, count, options, out_new_names,
  out_status)` — строит план по активным UTF-8 именам без обращения к диску для
  генерации: режимы `FIND_REPLACE` (литеральная замена всех вхождений), `REGEX`
  (POSIX ERE `regcomp`/`regexec`, замена первого совпадения, `&` и `\1`..`\9`),
  `TEMPLATE` (`{name}` — имя без последнего расширения, `{ext}` — расширение без
  точки, `{n}`, `{n:02d}`..`{n:06d}`; нумерация 1-based от `start_index`, `pad`
  для `{n}`). Регистр: `KEEP`/`LOWER`/`UPPER` (ASCII). Пустые имена, `.`, `..`, `/`
  и превышение `NAME_MAX` дают `INVALID`; совпадение старого и нового имени —
  `UNCHANGED`; дубли новых имён и существующие на диске объекты вне batch (проверка
  `lstat` + inode старых элементов для swap/case-only rename) — `COLLISION`.
  Невалидный regex даёт `-EINVAL`, нехватка памяти — `-ENOMEM`. Освобождение —
  `funcler_batch_rename_plan_free`.
- `funcler_batch_rename_apply(dir, old_names, new_names, count, ctrl, cb, ctx)` —
  двухфазное применение: точные совпадения пропускаются; фаза 1 переносит активные
  элементы в уникальные `.funcler_tmp_<pid>_<idx>_<attempt>` через
  `renamex_np(..., RENAME_EXCL)`, фаза 2 — из temp в финальные имена
  (`renamex_np(..., RENAME_EXCL)`), что поддерживает swap и case-only rename на
  case-insensitive APFS. При ошибке или отмене выполняется rollback уже
  перемещённых элементов; прогресс отдаётся через `FunclerOpProgressCallback`.
  Возврат: `0`, `-ECANCELED`, `-EINVAL` или `-errno`.
- `funcler_search_walk(root, query, case_sensitive, include_hidden, ctrl, cb,
  ctx)` — рекурсивный `opendir/readdir/lstat` без перехода по симлинкам; проверяет
  подстроку имени (ASCII case-insensitive либо чувствительно к регистру), скрытые
  элементы (`.`/`UF_HIDDEN`) при выключенном `include_hidden` не отдаёт и в скрытые
  каталоги не заходит. Проверяет cancel/pause через `FunclerOpControl`, пропускает
  нечитаемые подкаталоги (`EACCES`/`EPERM`), для каждого совпадения вызывает callback
  с `FunclerSearchItem` (полный путь, относительный путь, имя, размер, mtime, is_dir).

## UI power-функций (`src/ui/SearchController.*`, `BatchRenameController.*`, `PaneViewController.m`) — этап 4A

- `SearchController` — `NSPanel` со style mask `Titled | Closable | UtilityWindow |
  Resizable`, открывается для каталога активной панели. Содержит `NSSearchField`,
  подпись корня, popup режимов `Spotlight (MDQuery)` / `Recursive walk`, чекбокс
  `Include hidden`, кнопку `Stop`, таблицу `Name`/`Relative Path`/`Size`/`Modified`
  и status label.
  - Spotlight: `MDQueryCreate`, `MDQuerySetSearchScope` по корню,
    `MDQueryExecute(..., kMDQueryWantsUpdates)`, наблюдение за
    `kMDQueryDidFinishNotification`/`kMDQueryDidUpdateNotification` через
    `NSNotificationCenter`. Чтение результатов идёт под
    `MDQueryDisableUpdates`/`MDQueryEnableUpdates`, путь берётся через
    `MDItemCopyAttribute(item, kMDItemPath)` с проверкой `NULL`; на закрытии/новом
    поиске query останавливается (`MDQueryStop`) и освобождается (`CFRelease`),
    observer снимается. Скрытые компоненты пути фильтруются при выключенном
    `Include hidden`.
  - Recursive walk: `funcler_search_walk` в глобальной GCD-очереди, отмена через
    `FunclerOpControl`; результаты копятся в `SearchWalkState` и сбрасываются на
    main queue батчами с троттлингом ~50 мс по `clock_gettime(CLOCK_MONOTONIC)`,
    без `NSTimer`.
  - Клавиши таблицы: `j`/`↓`, `k`/`↑` — навигация, `Enter` — закрыть панель и
    reveal результата (активная панель переходит в родительский каталог и выделяет
    элемент), `Space` — Quick Look через delegate-callback, `Esc` — закрыть.
- `BatchRenameController` — `NSPanel` со style mask `Titled | Closable |
  UtilityWindow | Resizable`, получает каталог и выбранные имена активной панели.
  Элементы: popup режима (`Find & Replace`/`Regex`/`Template`), поля Find/Replace
  или Template, `Start` (стартовый номер), `Pad`, popup `Case` (`Keep`/`lowercase`/
  `UPPERCASE`), preview-таблица `Old Name`/`New Name`/`Status`, status label и
  кнопки `Apply`/`Close`. Любое изменение полей/режима/регистра пересчитывает план
  через `funcler_batch_rename_plan`; `INVALID`/`COLLISION` подсвечиваются красным,
  `Apply` включён только при отсутствии ошибок и наличии хотя бы одного реального
  изменения. Применение — в фоновой GCD-очереди через
  `funcler_batch_rename_apply`, ошибки показываются `NSAlert`, успех отправляет
  `FunclerFileOperationsDidFinishNotification` с `FunclerAffectedDirectoriesKey`
  для обновления панелей; закрытие во время apply отменяет операцию.
- `PaneViewController`:
  - Кэш размеров каталогов: ключ — полный путь, значение — `logical`, `disk`,
    `mtime`; сбрасывается при загрузке/перезагрузке/watcher-reload и завершении
    файловых операций. `gs` считает выбранные каталоги, `gS` — все каталоги
    текущей директории; расчёт идёт в глобальной GCD-очереди через
    `funcler_op_dir_size` с отменой предыдущего `FunclerOpControl` при смене
    каталога/новом расчёте. В колонке `Size` измеренный каталог показывается как
    `~<size>` приглушённым цветом; при курсоре на нём статус добавляет
    `Folder: ~<logical> logical, <disk> on disk`.
  - Сравнение панелей: `gc` / `Cmd+Shift+D` / View → Compare Panes включает или
    выключает overlay одновременно на обеих панелях; вызывается
    `funcler_dir_compare`, строки получают метки `[ONLY]`, `[NEW]`, `[OLD]`,
    `[SIZE]`, цвет текста и лёгкую tint-подсветку строки, а статус — сводку
    `Compare: N only, N new, N old, N size`. Diff пересчитывается при загрузке и
    сортировке панелей; `Esc` не выключает сравнение (только сбрасывает Vim-префикс,
    выделение и cut-состояние).
  - Терминал: `gt` / `Cmd+Return` / Tools → Open in Terminal запускает
    `/usr/bin/open` через `NSTask` с argv (без shell). `NSUserDefaults` ключ
    `FunclerTerminalApp` задаёт приложение; если он не задан и существует
    `/Applications/Alacritty.app`, используется `open -n -a Alacritty --args
    --working-directory <path>`, иначе `open -a Terminal <path>`.
  - Новые методы/делегат: `toggleCompareWithOtherPane`,
    `calculateSelectedFolderSizes`, `calculateAllFolderSizes`, `openInTerminal`,
    `revealPath:` (pending reveal в async-загрузке), `selectedItemNames`;
    `paneDidRequestSearch:`/`paneDidRequestBatchRename:` в `AppDelegate`.
    `AppDelegate` владеет сильными ссылками на оба контроллера, реализует их
    delegate-протоколы (reveal, Quick Look, возврат фокуса) и создаёт новые пункты
    меню Tools/View.

## Архивный VFS (`src/core/archive.h`, `src/core/archive.c`) — этап 4B

- `funcler_archive_is_supported(path)` сравнивает ASCII-регистр расширений
  `.zip`, `.tar`, `.tgz`, `.tar.gz`, `.tbz2`, `.tar.bz2`, `.txz`, `.tar.xz`.
- `funcler_archive_index_read(archive, ctrl, &index)` запускает строго
  `/usr/bin/bsdtar -tvf <absolute-archive>` через `posix_spawn` и pipe для stdout;
  оболочка не вызывается, все аргументы передаются отдельно. Парсер verbose
  `ls -l`-формата отделяет 8 полей метаданных от оставшегося имени, сохраняет
  пробелы и обрабатывает последний разделитель ` -> ` у symlink. Типы — FILE/DIR/
  SYMLINK, размер берётся из listing, mtime извлекается best-effort из даты.
  Нормализуются ведущие `./` и завершающий `/`; абсолютные пути и любой сегмент
  `..` отбрасываются. При отмене `FunclerOpControl` дочерний процесс получает
  `SIGTERM`, индекс освобождается, возвращается `-ECANCELED`.
- `FunclerArchiveIndex` хранит записи и NUL-terminated пути в двух растущих буферах;
  `funcler_archive_entry_path` возвращает путь, `funcler_archive_index_free`
  освобождает индекс.
- `funcler_archive_list_dir(index, inner, &list)` выдаёт только непосредственных
  детей каталога архива в стандартном `FunclerDirList`; промежуточные каталоги
  синтезируются, повторные basename не дублируются. Результат совместим с
  `funcler_dir_sort` и `funcler_dir_filter`.
- `funcler_archive_extract_member(archive, member, dst, ctrl, out, cap)` запускает
  `/usr/bin/bsdtar -xf <archive> -C <dst> -- <member>` через posix_spawn + pipe.
  Отклоняются абсолютные пути и сегменты `..`; перед запуском проверяются уже
  существующие промежуточные компоненты назначения (symlink/non-directory — отказ)
  и запрет перезаписи существующего конечного пути. Ошибки bsdtar возвращаются как
  `-EIO`, отмена — `-ECANCELED`.

## Архивы и вкладки в UI — этап 4B

- В `PaneViewController` на `l`/`Enter`/двойной клик поддерживаемый архив открывается
  как виртуальная директория. `FunclerArchiveIndex` загружается асинхронно в GCD,
  устаревшие ответы отбрасываются `loadGeneration`; watcher направлен на сам файл
  архива. Поле пути показывает `<archive>::/<inner_dir>`. Внутри архива `l`/`Enter`
  входит в папку; `h`/`Backspace`/`Cmd+↑` поднимается выше, из корня возвращает в
  родительский filesystem-каталог и выделяет исходный архив.
- Quick Look (`Space`) асинхронно извлекает выбранный файл в
  `NSTemporaryDirectory()/funcler-archive-<pid>/<archive-hash>/<uuid>/...` и передаёт
  URL в Quick Look; `Enter` по файлу извлекает и открывает его через `NSWorkspace`.
  Временное дерево чистится при `applicationWillTerminate:`.
- `Y`/`F5` в архиве отправляет выбранные member paths в последовательную очередь
  `FileOpsController`; извлечение идёт в каталог противоположной панели, проверяются
  конфликты, а по завершении уведомление обновляет целевой каталог. Архивы остаются
  read-only: `dd`, `p`, `a`, `cw`, `D`, `X`, `gb`, `M`/`F6`, переименование и прочие
  mutating-команды показывают `Archive is read-only`; `Y`/`F5` — единственный путь
  копирования наружу.
- У каждой панели отдельный массив tab-state: путь/фильтр/hidden/sort/направление,
  archive path и inner directory, имя выделения и индекс архива. Полоса над полем пути
  скрыта при одной вкладке, при нескольких показывает имя каталога/архива; клик
  переключает состояние. `gn`/`Cmd+T` создаёт вкладку-клон текущего состояния;
  `gx` закрывает вкладку (единственная — no-op); `Cmd+W` закрывает вкладку, а если
  она одна — окно; `]`/`Cmd+Shift+]` и `[`/`Cmd+Shift+[` переключают вкладки.
- `application:openURLs:` принимает только file URL; папка открывается в активной
  панели, файл — через родительский каталог с выделением файла, окно поднимается на
  передний план. До создания окна URL накапливаются и обрабатываются после запуска.
  `Info.plist` объявляет `public.folder` как Viewer с `LSHandlerRank=Alternate`;
  приложение само не меняет системный `NSFileViewer`.
- Ручная настройка (не выполняется приложением):
  `defaults write -g NSFileViewer -string com.funcler.app`.
  Откат: `defaults delete -g NSFileViewer`.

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
| `h` / `←` / `Backspace`, `Cmd+↑` | на уровень вверх; в архиве — выйти из архива или подняться внутри него |
| `l` / `→` / `Enter` | войти в каталог/архив; файл архива извлекается во временный кэш |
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
| `Cmd+Shift+F` | открыть окно поиска для каталога активной панели |
| `gs` | посчитать размеры выбранных каталогов |
| `gS` | посчитать размеры всех каталогов текущей директории |
| `gb` / `Cmd+Shift+B` | открыть Batch Rename для выбранных элементов |
| `gc` / `Cmd+Shift+D` | включить/выключить сравнение левой и правой панелей |
| `gt` / `Cmd+Return` | открыть текущий каталог в терминале |
| `gn` / `Cmd+T` | создать вкладку-клон текущего состояния |
| `gx` | закрыть текущую вкладку (если она единственная — no-op) |
| `]` / `Cmd+Shift+]` | следующая вкладка |
| `[` / `Cmd+Shift+[` | предыдущая вкладка |
| `Cmd+W` | закрыть вкладку; если она единственная — закрыть окно |
| `yy` / `Cmd+C` | скопировать выбранные пути в clipboard |
| `dd` / `Cmd+X` | вырезать выбранные пути в clipboard |
| `p` / `Cmd+V` | вставить в текущий каталог (Move после cut, иначе Copy) |
| `Y` / `F5` | копировать выбранное в противоположную панель; в архиве — извлечь |
| `M` / `F6` | переместить выбранное в противоположную панель; в архиве запрещено |
| `a` / `F7` / `Cmd+Shift+N` | диалог создания новой папки |
| `cw` / `R` / `F2` | диалог переименования (имя без расширения выделено) |
| `D` / `F8` / `Cmd+Backspace` | переместить выбранное в Trash |
| `X` / `Cmd+Shift+Backspace` | безвозвратно удалить после обязательного `NSAlert`-подтверждения |

## Сборка

- `build/Funcler.app`: `vfs.c`, `watcher.c`, `ops.c`, `power.c`, `archive.c` (C17),
  `PaneViewController.m`, `FileOpsController.m`, `SearchController.m`,
  `BatchRenameController.m`, `main.m` (ObjC/ARC) компилируются раздельно под `arm64`
  и `x86_64` с
  `-O2 -Wall -Wextra -Werror -Wno-deprecated-declarations -mmacosx-version-min=12.0`;
  бинарники линкуются с `-framework AppKit -framework Foundation -framework Quartz
  -framework CoreServices`, склеиваются `lipo -create` в
  `Contents/MacOS/Funcler`, `Info.plist` копируется в `Contents/Info.plist`, в конце
  `codesign --force --deep --sign - build/Funcler.app`.
- `build/funcler-test`: `bench_main.c`, `vfs.c`, `watcher.c`, `ops.c`, `power.c`, `archive.c`
  собираются в один нативный бинарник без `-arch`.

## Ограничения текущей реализации

- Регистронезависимость сортировки и фильтра — только ASCII (байты UTF-8 с
  не-ASCII символами сравниваются как есть).
- `name_len` — `uint16_t` (реальный лимит macOS `NAME_MAX` = 255 байт;
  превышение вернёт `-ENAMETOOLONG`), `name_offset` — `uint32_t` (arena до 4 ГиБ).
- `ERANGE` от `getattrlistbulk()` пробрасывается как `-ERANGE` без повторной попытки
  с буфером больше 64 КБ.
- Сравнение имён, регистронезависимый поиск, regex и шаблоны работают в ASCII;
  не-ASCII байты UTF-8 сравниваются как есть.
- Spotlight-режим поиска зависит от индексации `mdfind`/Spotlight и может не
  показывать ещё не проиндексированные файлы; recursive walk читает диск напрямую.
- `funcler_op_dir_size` считает жёсткие ссылки как отдельные элементы, а `disk`
  отражает выделенные блоки (`st_blocks * 512`), что на APFS-клонах/сжатии может
  отличаться от округлённого Finder размера.
- `gs`/`gS` считают размеры в фоне без прогресса по элементам и отменяются только
  при новом расчёте, смене каталога или завершении/перезагрузке панели.
- Архивный индекс строится полной командой `bsdtar -tvf`; для больших архивов
  начальное открытие пропорционально размеру списка, доступ к неиндексированным
  архивным форматам и поиск по содержимому не реализованы. `mtime` зависит от
  доступности даты в verbose listing и является best-effort.

## Следующие этапы

Закладки и восстановление сессии, расширенные метаданные, история/отмена операций,
сравнение/поиск по содержимому архивов и дальнейшая оптимизация UI.
