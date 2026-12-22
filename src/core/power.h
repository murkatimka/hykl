#ifndef HYKL_CORE_POWER_H
#define HYKL_CORE_POWER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ops.h"
#include "vfs.h"

typedef enum {
    HYKL_DIFF_SAME = 0,
    HYKL_DIFF_ONLY_HERE,
    HYKL_DIFF_NEWER,
    HYKL_DIFF_OLDER,
    HYKL_DIFF_DIFF_SIZE
} HyklDiffStatus;

typedef enum {
    HYKL_BATCH_MODE_FIND_REPLACE = 0,
    HYKL_BATCH_MODE_REGEX,
    HYKL_BATCH_MODE_TEMPLATE
} HyklBatchRenameMode;

typedef enum {
    HYKL_CASE_KEEP = 0,
    HYKL_CASE_LOWER,
    HYKL_CASE_UPPER
} HyklRenameCaseMode;

typedef enum {
    HYKL_BATCH_STATUS_OK = 0,
    HYKL_BATCH_STATUS_UNCHANGED,
    HYKL_BATCH_STATUS_INVALID,
    HYKL_BATCH_STATUS_COLLISION
} HyklBatchRenameStatus;

typedef struct {
    HyklBatchRenameMode mode;
    const char *find;        /* FIND_REPLACE literal or REGEX ERE pattern */
    const char *replace;     /* FIND_REPLACE literal or REGEX replacement */
    const char *template_str;
    unsigned int start_index; /* 1-based {n} start; 0 is treated as 1 */
    unsigned int pad;         /* optional zero-pad width for bare {n} */
    HyklRenameCaseMode case_mode;
} HyklBatchRenameOptions;

typedef struct {
    const char *full_path;
    const char *relative_path;
    const char *name;
    uint64_t size;
    int64_t mtime_sec;
    bool is_dir;
} HyklSearchItem;

typedef void (*HyklSearchCallback)(const HyklSearchItem *item, void *ctx);

/* Recursively measures a directory without following symlinks. Logical bytes
   count regular files, disk bytes use st_blocks * 512 for non-directory
   entries; the root directory itself is counted in out_dirs, non-directory
   entries (including symlinks) in out_items. Unreadable descendants
   (EACCES/EPERM) are skipped. Outputs are optional. */
int hykl_op_dir_size(const char *path, HyklOpControl *ctrl,
                        uint64_t *out_logical_bytes, uint64_t *out_disk_bytes,
                        uint64_t *out_items, uint64_t *out_dirs);

/* Compares two directory snapshots by ASCII case-insensitive name (with a
   case-sensitive tie-break), O((N+M) log (N+M)) time. Status arrays are aligned
   with each list's entries array. Returns 0, -EINVAL or -ENOMEM. */
int hykl_dir_compare(const HyklDirList *left, const HyklDirList *right,
                        HyklDiffStatus *out_left, HyklDiffStatus *out_right);

/* Builds a batch rename plan for old_names in directory dir. Caller provides
   out_new_names (array of count char*) and out_status (array of count statuses).
   Each non-NULL out_new_names[i] must be released with
   hykl_batch_rename_plan_free(). Returns 0, -EINVAL or -ENOMEM; invalid
   names/collisions are reported through out_status. */
int hykl_batch_rename_plan(const char *dir,
                              const char *const *old_names, size_t count,
                              const HyklBatchRenameOptions *options,
                              char **out_new_names,
                              HyklBatchRenameStatus *out_status);
void hykl_batch_rename_plan_free(char **new_names, size_t count);

/* Applies a batch rename in two phases using unique temporary names in dir.
   Exact-equal old/new entries are skipped. On failure/cancellation, completed
   steps are rolled back as far as possible. Returns 0, -ECANCELED or -errno. */
int hykl_batch_rename_apply(const char *dir,
                               const char *const *old_names,
                               const char *const *new_names, size_t count,
                               HyklOpControl *ctrl,
                               HyklOpProgressCallback progress_cb,
                               void *progress_ctx);

/* Recursively walks root looking for entries whose name contains query
   (substring). Symlinks are not followed. Hidden entries (dotfiles and
   UF_HIDDEN) are skipped unless include_hidden is true. Returns 0, -ECANCELED
   or -errno. An empty query matches every visited entry. */
int hykl_search_walk(const char *root, const char *query, bool case_sensitive,
                        bool include_hidden, HyklOpControl *ctrl,
                        HyklSearchCallback cb, void *ctx);

#endif /* HYKL_CORE_POWER_H */
