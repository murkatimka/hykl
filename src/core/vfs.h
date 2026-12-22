#ifndef FUNCLER_CORE_VFS_H
#define FUNCLER_CORE_VFS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Type of a directory entry. Stored in FunclerEntry.type (uint8_t). */
typedef enum {
    FUNCLER_ENTRY_FILE = 0,
    FUNCLER_ENTRY_DIR = 1,
    FUNCLER_ENTRY_SYMLINK = 2,
    FUNCLER_ENTRY_OTHER = 3
} FunclerEntryType;

/* One directory entry. The name lives in FunclerDirList.arena at
   [name_offset, name_offset + name_len], NUL-terminated. */
typedef struct {
    uint32_t name_offset;
    uint16_t name_len;
    uint8_t type;       /* FunclerEntryType */
    uint8_t is_hidden;  /* 1 if the name starts with '.' or UF_HIDDEN is set */
    uint64_t size;      /* data fork length for regular files, 0 otherwise */
    int64_t mtime_sec;
} FunclerEntry;

/* Flat directory listing: entries in one dynamic array and all names in one
   growing string arena. Release with funcler_dir_free(). */
typedef struct {
    FunclerEntry *entries;
    size_t count;
    size_t capacity;
    char *arena;
    size_t arena_used;
    size_t arena_cap;
} FunclerDirList;

typedef enum {
    FUNCLER_SORT_NAME = 0, /* ASCII case-insensitive, then case-sensitive */
    FUNCLER_SORT_SIZE = 1,
    FUNCLER_SORT_MTIME = 2
} FunclerSortKey;

/* Returns the core library version string (static storage, never NULL). */
const char *funcler_core_version(void);

/* Reads all entries of directory `path` with open(O_DIRECTORY) and
   getattrlistbulk(). Returns 0 on success or -errno on failure; `out_list` is
   always initialized and is left empty on failure. */
int funcler_dir_read(const char *path, FunclerDirList *out_list);

/* Releases the entries array and the arena. Safe on NULL and on a zeroed or
   already freed list. */
void funcler_dir_free(FunclerDirList *list);

/* Returns the NUL-terminated name of `e` inside `list`, or NULL if invalid. */
const char *funcler_entry_name(const FunclerDirList *list, const FunclerEntry *e);

/* Sorts entries in place. When `dirs_first` is true, directories always come
   before non-directories; `ascending` applies to the key and its name
   tie-breaker. */
void funcler_dir_sort(FunclerDirList *list, FunclerSortKey key, bool ascending, bool dirs_first);

/* Appends to `out_indices` (at most `max_indices`) the indices of entries whose
   name contains `query` (ASCII case-insensitive substring) and that pass the
   hidden filter. Returns the number of indices written. Entries keep the
   current order of `list`. */
size_t funcler_dir_filter(const FunclerDirList *list, const char *query, bool show_hidden,
                          uint32_t *out_indices, size_t max_indices);

#endif /* FUNCLER_CORE_VFS_H */
