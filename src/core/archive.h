#ifndef HYKL_CORE_ARCHIVE_H
#define HYKL_CORE_ARCHIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops.h"
#include "vfs.h"

/* Returns true for the supported read-only archive extensions, compared
   ASCII case-insensitively: .zip, .tar, .tgz, .tar.gz, .tbz2, .tar.bz2,
   .txz and .tar.xz. */
bool hykl_archive_is_supported(const char *path);

/* One entry in the flat archive index. The normalized path inside the archive
   (no leading slash and no leading "./") lives in HyklArchiveIndex.arena at
   [path_offset, path_offset + path_len], NUL-terminated. */
typedef struct {
    uint32_t path_offset;
    uint32_t path_len;
    uint8_t type;       /* HyklEntryType: FILE, DIR or SYMLINK */
    uint8_t is_hidden;  /* 1 if the base name starts with '.' */
    uint64_t size;
    int64_t mtime_sec;  /* best-effort from the verbose listing, 0 if unknown */
} HyklArchiveEntry;

typedef struct {
    HyklArchiveEntry *entries;
    size_t count;
    size_t capacity;
    char *arena;
    size_t arena_used;
    size_t arena_cap;
} HyklArchiveIndex;

/* Returns the NUL-terminated path of `entry` inside `index`, or NULL. */
const char *hykl_archive_entry_path(const HyklArchiveIndex *index,
                                       const HyklArchiveEntry *entry);

/* Reads the flat member index of `archive_path` by running
   `/usr/bin/bsdtar -tvf <archive_path>` through posix_spawn() and a pipe.
   Unsafe member paths (leading '/' or any ".." segment) are discarded.
   Cancellation through `ctrl` sends SIGTERM to the child and returns
   -ECANCELED. `out_index` is always initialized and is empty on failure. */
int hykl_archive_index_read(const char *archive_path, HyklOpControl *ctrl,
                               HyklArchiveIndex *out_index);

/* Releases the index buffers. Safe on NULL and already-freed indexes. */
void hykl_archive_index_free(HyklArchiveIndex *index);

/* Builds a directory listing for the virtual directory `inner_dir` ("" for the
   archive root, "sub/dir" for a subdirectory), synthesizing missing parent
   directories and avoiding duplicates. The result can be used with
   hykl_dir_sort() and hykl_dir_filter(). `out_list` is initialized on
   entry and left empty on failure. */
int hykl_archive_list_dir(const HyklArchiveIndex *index, const char *inner_dir,
                             HyklDirList *out_list);

/* Safely extracts one member (file or directory) from `archive_path` into
   `dst_dir` using `/usr/bin/bsdtar -xf ... -C ... -- <member>` via posix_spawn.
   `member_path` is validated against leading '/' and ".." segments; existing
   destination members and symlinked/non-directory parents are refused. If
   `out_extracted_path` is non-NULL, the extracted filesystem path is written
   there (truncation is an error). Returns 0, -ECANCELED, -EINVAL, -ENOMEM,
   -ENAMETOOLONG, -errno or -EIO when bsdtar fails. */
int hykl_archive_extract_member(const char *archive_path, const char *member_path,
                                   const char *dst_dir, HyklOpControl *ctrl,
                                   char *out_extracted_path, size_t out_cap);

#endif /* HYKL_CORE_ARCHIVE_H */
