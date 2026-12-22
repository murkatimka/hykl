#ifndef FUNCLER_CORE_OPS_H
#define FUNCLER_CORE_OPS_H

#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

typedef enum {
    FUNCLER_CONFLICT_ASK = 0,
    FUNCLER_CONFLICT_REPLACE,
    FUNCLER_CONFLICT_SKIP,
    FUNCLER_CONFLICT_KEEP_BOTH,
    FUNCLER_CONFLICT_MERGE,
    FUNCLER_CONFLICT_CANCEL_ALL
} FunclerConflictAction;

typedef struct {
    const char *current_path;
    uint64_t items_done;
    uint64_t items_total;
    uint64_t bytes_done;
    uint64_t bytes_total;
    int err_code;
} FunclerOpProgress;

typedef struct {
    pthread_mutex_t mutex;
    pthread_cond_t cond;
    bool paused;
    bool cancelled;
    FunclerConflictAction apply_all_action;
} FunclerOpControl;

typedef void (*FunclerOpProgressCallback)(const FunclerOpProgress *progress, void *ctx);
typedef FunclerConflictAction (*FunclerOpConflictCallback)(const char *src, const char *dst,
                                                            bool is_dir, void *ctx);

int funcler_op_control_init(FunclerOpControl *ctrl);
void funcler_op_control_destroy(FunclerOpControl *ctrl);
void funcler_op_control_set_paused(FunclerOpControl *ctrl, bool paused);
void funcler_op_control_cancel(FunclerOpControl *ctrl);
void funcler_op_control_set_apply_all(FunclerOpControl *ctrl, FunclerConflictAction action);

int funcler_op_mkdir(const char *path);
int funcler_op_rename(const char *src, const char *dst);

int funcler_op_copy_path(const char *src, const char *dst_dir, FunclerOpControl *ctrl,
                         FunclerOpProgressCallback progress_cb,
                         FunclerOpConflictCallback conflict_cb, void *ctx);
int funcler_op_move_path(const char *src, const char *dst_dir, FunclerOpControl *ctrl,
                         FunclerOpProgressCallback progress_cb,
                         FunclerOpConflictCallback conflict_cb, void *ctx);
int funcler_op_delete_recursive(const char *path, FunclerOpControl *ctrl,
                                FunclerOpProgressCallback progress_cb, void *ctx);

#endif /* FUNCLER_CORE_OPS_H */
