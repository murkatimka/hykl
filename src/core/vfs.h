#ifndef HYKL_CORE_VFS_H
#define HYKL_CORE_VFS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Type of a directory entry. Stored in HyklEntry.type (uint8_t). */
typedef enum {
    HYKL_ENTRY_FILE = 0,
    HYKL_ENTRY_DIR = 1,
    HYKL_ENTRY_SYMLINK = 2,
    HYKL_ENTRY_OTHER = 3
} HyklEntryType;

/* One directory entry. The name lives in HyklDirList.arena at
   [name_offset, name_offset + name_len], NUL-terminated. */
typedef struct {
    uint32_t name_offset;
    uint16_t name_len;
    uint8_t type;       /* HyklEntryType */
    uint8_t is_hidden;  /* 1 if the name starts with '.' or UF_HIDDEN is set */
    uint64_t size;      /* data fork length for regular files, 0 otherwise */
    int64_t mtime_sec;
} HyklEntry;

/* Flat directory listing: entries in one dynamic array and all names in one
   growing string arena. Release with hykl_dir_free(). */
typedef struct {
    HyklEntry *entries;
    size_t count;
    size_t capacity;
    char *arena;
    size_t arena_used;
    size_t arena_cap;
} HyklDirList;

typedef enum {
    HYKL_SORT_NAME = 0, /* ASCII case-insensitive, then case-sensitive */
    HYKL_SORT_SIZE = 1,
    HYKL_SORT_MTIME = 2
} HyklSortKey;

/* Returns the core library version string (static storage, never NULL). */
const char *hykl_core_version(void);

/* Reads all entries of directory `path` with open(O_DIRECTORY) and
   getattrlistbulk(). Returns 0 on success or -errno on failure; `out_list` is
   always initialized and is left empty on failure. */
int hykl_dir_read(const char *path, HyklDirList *out_list);

/* Releases the entries array and the arena. Safe on NULL and on a zeroed or
   already freed list. */
void hykl_dir_free(HyklDirList *list);

/* Returns the NUL-terminated name of `e` inside `list`, or NULL if invalid. */
const char *hykl_entry_name(const HyklDirList *list, const HyklEntry *e);

/* Sorts entries in place. When `dirs_first` is true, directories always come
   before non-directories; `ascending` applies to the key and its name
   tie-breaker. */
void hykl_dir_sort(HyklDirList *list, HyklSortKey key, bool ascending, bool dirs_first);

/* Appends to `out_indices` (at most `max_indices`) the indices of entries whose
   name contains `query` (ASCII case-insensitive substring) and that pass the
   hidden filter. Returns the number of indices written. Entries keep the
   current order of `list`. */
size_t hykl_dir_filter(const HyklDirList *list, const char *query, bool show_hidden,
                          uint32_t *out_indices, size_t max_indices);

#endif /* HYKL_CORE_VFS_H */
