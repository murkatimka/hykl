#ifndef FUNCLER_CORE_ARCHIVE_H
#define FUNCLER_CORE_ARCHIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops.h"
#include "vfs.h"

/* Returns true for the supported read-only archive extensions, compared
   ASCII case-insensitively: .zip, .tar, .tgz, .tar.gz, .tbz2, .tar.bz2,
   .txz and .tar.xz. */
bool funcler_archive_is_supported(const char *path);

/* One entry in the flat archive index. The normalized path inside the archive
   (no leading slash and no leading "./") lives in FunclerArchiveIndex.arena at
   [path_offset, path_offset + path_len], NUL-terminated. */
typedef struct {
    uint32_t path_offset;
    uint32_t path_len;
    uint8_t type;       /* FunclerEntryType: FILE, DIR or SYMLINK */
    uint8_t is_hidden;  /* 1 if the base name starts with '.' */
    uint64_t size;
    int64_t mtime_sec;  /* best-effort from the verbose listing, 0 if unknown */
} FunclerArchiveEntry;

typedef struct {
    FunclerArchiveEntry *entries;
    size_t count;
    size_t capacity;
    char *arena;
    size_t arena_used;
    size_t arena_cap;
} FunclerArchiveIndex;

/* Returns the NUL-terminated path of `entry` inside `index`, or NULL. */
const char *funcler_archive_entry_path(const FunclerArchiveIndex *index,
                                       const FunclerArchiveEntry *entry);

/* Reads the flat member index of `archive_path` by running
   `/usr/bin/bsdtar -tvf <archive_path>` through posix_spawn() and a pipe.
   Unsafe member paths (leading '/' or any ".." segment) are discarded.
   Cancellation through `ctrl` sends SIGTERM to the child and returns
   -ECANCELED. `out_index` is always initialized and is empty on failure. */
int funcler_archive_index_read(const char *archive_path, FunclerOpControl *ctrl,
                               FunclerArchiveIndex *out_index);

/* Releases the index buffers. Safe on NULL and already-freed indexes. */
void funcler_archive_index_free(FunclerArchiveIndex *index);

/* Builds a directory listing for the virtual directory `inner_dir` ("" for the
   archive root, "sub/dir" for a subdirectory), synthesizing missing parent
   directories and avoiding duplicates. The result can be used with
   funcler_dir_sort() and funcler_dir_filter(). `out_list` is initialized on
   entry and left empty on failure. */
int funcler_archive_list_dir(const FunclerArchiveIndex *index, const char *inner_dir,
                             FunclerDirList *out_list);

/* Safely extracts one member (file or directory) from `archive_path` into
   `dst_dir` using `/usr/bin/bsdtar -xf ... -C ... -- <member>` via posix_spawn.
   `member_path` is validated against leading '/' and ".." segments; existing
   destination members and symlinked/non-directory parents are refused. If
   `out_extracted_path` is non-NULL, the extracted filesystem path is written
   there (truncation is an error). Returns 0, -ECANCELED, -EINVAL, -ENOMEM,
   -ENAMETOOLONG, -errno or -EIO when bsdtar fails. */
int funcler_archive_extract_member(const char *archive_path, const char *member_path,
                                   const char *dst_dir, FunclerOpControl *ctrl,
                                   char *out_extracted_path, size_t out_cap);

#endif /* FUNCLER_CORE_ARCHIVE_H */
