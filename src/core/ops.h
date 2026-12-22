#ifndef HYKL_CORE_OPS_H
#define HYKL_CORE_OPS_H

#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

typedef enum {
    HYKL_CONFLICT_ASK = 0,
    HYKL_CONFLICT_REPLACE,
    HYKL_CONFLICT_SKIP,
    HYKL_CONFLICT_KEEP_BOTH,
    HYKL_CONFLICT_MERGE,
    HYKL_CONFLICT_CANCEL_ALL
} HyklConflictAction;

typedef struct {
    const char *current_path;
    uint64_t items_done;
    uint64_t items_total;
    uint64_t bytes_done;
    uint64_t bytes_total;
    int err_code;
} HyklOpProgress;

typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t cond;
    bool paused;
    bool cancelled;
    HyklConflictAction apply_all_action;
} HyklOpControl;

typedef void (*HyklOpProgressCallback)(const HyklOpProgress *progress, void *ctx);
typedef HyklConflictAction (*HyklOpConflictCallback)(const char *src, const char *dst,
                                                            bool is_dir, void *ctx);

int hykl_op_control_init(HyklOpControl *ctrl);
void hykl_op_control_destroy(HyklOpControl *ctrl);
void hykl_op_control_set_paused(HyklOpControl *ctrl, bool paused);
void hykl_op_control_cancel(HyklOpControl *ctrl);
void hykl_op_control_set_apply_all(HyklOpControl *ctrl, HyklConflictAction action);

int hykl_op_mkdir(const char *path);
int hykl_op_rename(const char *src, const char *dst);

int hykl_op_copy_path(const char *src, const char *dst_dir, HyklOpControl *ctrl,
                         HyklOpProgressCallback progress_cb,
                         HyklOpConflictCallback conflict_cb, void *ctx);
int hykl_op_move_path(const char *src, const char *dst_dir, HyklOpControl *ctrl,
                         HyklOpProgressCallback progress_cb,
                         HyklOpConflictCallback conflict_cb, void *ctx);
int hykl_op_delete_recursive(const char *path, HyklOpControl *ctrl,
                                HyklOpProgressCallback progress_cb, void *ctx);

#endif /* HYKL_CORE_OPS_H */
