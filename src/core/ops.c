#include "ops.h"

#include <copyfile.h>
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define FUNCLER_PROGRESS_INTERVAL_NS 50000000ULL

typedef struct {
    uint64_t items;
    uint64_t bytes;
} TreeCount;

typedef struct {
    FunclerOpControl *ctrl;
    FunclerOpProgressCallback progress_cb;
    FunclerOpConflictCallback conflict_cb;
    void *user_ctx;
    uint64_t items_done;
    uint64_t items_total;
    uint64_t bytes_done;
    uint64_t bytes_total;
    const char *current_path;
    uint64_t last_emit_ns;
    bool has_emitted;
    bool cancelled;
    int last_error;
    uint64_t current_file_base;
    uint64_t current_file_size;
} OpContext;

static char *dup_string(const char *s)
{
    size_t len = strlen(s);
    char *copy = malloc(len + 1);
    if (copy != NULL) {
        memcpy(copy, s, len + 1);
    }
    return copy;
}

static char *join_path(const char *dir, const char *name)
{
    size_t dir_len = strlen(dir);
    size_t name_len = strlen(name);
    bool need_slash = dir_len > 0 && dir[dir_len - 1] != '/';
    size_t total = dir_len + (need_slash ? 1 : 0) + name_len + 1;
    char *out = malloc(total);
    if (out == NULL) {
        return NULL;
    }
    memcpy(out, dir, dir_len);
    size_t pos = dir_len;
    if (need_slash) {
        out[pos++] = '/';
    }
    memcpy(out + pos, name, name_len);
    out[pos + name_len] = '\0';
    return out;
}

static char *path_basename_dup(const char *path)
{
    size_t len = strlen(path);
    while (len > 1 && path[len - 1] == '/') {
        len--;
    }
    size_t start = 0;
    for (size_t i = 0; i < len; i++) {
        if (path[i] == '/') {
            start = i + 1;
        }
    }
    if (start >= len) {
        return NULL;
    }
    size_t name_len = len - start;
    char *out = malloc(name_len + 1);
    if (out == NULL) {
        return NULL;
    }
    memcpy(out, path + start, name_len);
    out[name_len] = '\0';
    return out;
}

static bool same_inode(const struct stat *a, const struct stat *b)
{
    return a->st_dev == b->st_dev && a->st_ino == b->st_ino;
}

static uint64_t monotonic_ns(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0;
    }
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static void progress_emit(OpContext *ctx, bool force)
{
    if (ctx->progress_cb == NULL) {
        return;
    }
    uint64_t now = monotonic_ns();
    if (!force && ctx->has_emitted && now - ctx->last_emit_ns < FUNCLER_PROGRESS_INTERVAL_NS) {
        return;
    }
    ctx->last_emit_ns = now;
    ctx->has_emitted = true;
    FunclerOpProgress progress;
    progress.current_path = ctx->current_path != NULL ? ctx->current_path : "";
    progress.items_done = ctx->items_done;
    progress.items_total = ctx->items_total;
    progress.bytes_done = ctx->bytes_done;
    progress.bytes_total = ctx->bytes_total;
    progress.err_code = ctx->last_error != 0 ? -ctx->last_error : 0;
    ctx->progress_cb(&progress, ctx->user_ctx);
}

static int control_wait(FunclerOpControl *ctrl)
{
    if (ctrl == NULL) {
        return 0;
    }
    int rc = pthread_mutex_lock(&ctrl->mutex);
    if (rc != 0) {
        return -rc;
    }
    while (ctrl->paused && !ctrl->cancelled) {
        rc = pthread_cond_wait(&ctrl->cond, &ctrl->mutex);
        if (rc != 0) {
            pthread_mutex_unlock(&ctrl->mutex);
            return -rc;
        }
    }
    bool cancelled = ctrl->cancelled;
    pthread_mutex_unlock(&ctrl->mutex);
    return cancelled ? -ECANCELED : 0;
}

static FunclerConflictAction control_apply_all(FunclerOpControl *ctrl)
{
    if (ctrl == NULL) {
        return FUNCLER_CONFLICT_ASK;
    }
    pthread_mutex_lock(&ctrl->mutex);
    FunclerConflictAction action = ctrl->apply_all_action;
    pthread_mutex_unlock(&ctrl->mutex);
    return action;
}

int funcler_op_control_init(FunclerOpControl *ctrl)
{
    if (ctrl == NULL) {
        return -EINVAL;
    }
    memset(ctrl, 0, sizeof(*ctrl));
    int rc = pthread_mutex_init(&ctrl->mutex, NULL);
    if (rc != 0) {
        return -rc;
    }
    rc = pthread_cond_init(&ctrl->cond, NULL);
    if (rc != 0) {
        pthread_mutex_destroy(&ctrl->mutex);
        return -rc;
    }
    ctrl->paused = false;
    ctrl->cancelled = false;
    ctrl->apply_all_action = FUNCLER_CONFLICT_ASK;
    return 0;
}

void funcler_op_control_destroy(FunclerOpControl *ctrl)
{
    if (ctrl == NULL) {
        return;
    }
    pthread_cond_destroy(&ctrl->cond);
    pthread_mutex_destroy(&ctrl->mutex);
}

void funcler_op_control_set_paused(FunclerOpControl *ctrl, bool paused)
{
    if (ctrl == NULL) {
        return;
    }
    pthread_mutex_lock(&ctrl->mutex);
    ctrl->paused = paused;
    if (!paused) {
        pthread_cond_broadcast(&ctrl->cond);
    }
    pthread_mutex_unlock(&ctrl->mutex);
}

void funcler_op_control_cancel(FunclerOpControl *ctrl)
{
    if (ctrl == NULL) {
        return;
    }
    pthread_mutex_lock(&ctrl->mutex);
    ctrl->cancelled = true;
    ctrl->paused = false;
    pthread_cond_broadcast(&ctrl->cond);
    pthread_mutex_unlock(&ctrl->mutex);
}

void funcler_op_control_set_apply_all(FunclerOpControl *ctrl, FunclerConflictAction action)
{
    if (ctrl == NULL) {
        return;
    }
    pthread_mutex_lock(&ctrl->mutex);
    ctrl->apply_all_action = action;
    pthread_mutex_unlock(&ctrl->mutex);
}

int funcler_op_mkdir(const char *path)
{
    if (path == NULL || path[0] == '\0') {
        return -EINVAL;
    }
    if (mkdir(path, 0755) != 0) {
        return -errno;
    }
    return 0;
}

int funcler_op_rename(const char *src, const char *dst)
{
    if (src == NULL || dst == NULL || src[0] == '\0' || dst[0] == '\0') {
        return -EINVAL;
    }
    if (renamex_np(src, dst, RENAME_EXCL) != 0) {
        return -errno;
    }
    return 0;
}

static char *resolve_path_best_effort(const char *path)
{
    char *resolved = realpath(path, NULL);
    if (resolved != NULL) {
        return resolved;
    }
    size_t len = strlen(path);
    while (len > 1 && path[len - 1] == '/') {
        len--;
    }
    if (len == 0) {
        return NULL;
    }
    char *trimmed = malloc(len + 1);
    if (trimmed == NULL) {
        return NULL;
    }
    memcpy(trimmed, path, len);
    trimmed[len] = '\0';

    char *slash = strrchr(trimmed, '/');
    if (slash == NULL) {
        char *cwd = realpath(".", NULL);
        if (cwd == NULL) {
            free(trimmed);
            return NULL;
        }
        char *out = join_path(cwd, trimmed);
        free(cwd);
        free(trimmed);
        return out;
    }

    const char *tail = slash + 1;
    char *base = NULL;
    if (slash == trimmed) {
        base = dup_string("/");
        if (base == NULL) {
            free(trimmed);
            return NULL;
        }
    } else {
        *slash = '\0';
        base = resolve_path_best_effort(trimmed);
        if (base == NULL) {
            free(trimmed);
            return NULL;
        }
    }
    char *out = join_path(base, tail);
    free(base);
    free(trimmed);
    return out;
}

static bool path_is_same_or_descendant(const char *src, const char *candidate_dir)
{
    char *resolved_src = realpath(src, NULL);
    if (resolved_src == NULL) {
        return false;
    }
    char *resolved_dst = resolve_path_best_effort(candidate_dir);
    if (resolved_dst == NULL) {
        free(resolved_src);
        return false;
    }
    size_t src_len = strlen(resolved_src);
    while (src_len > 1 && resolved_src[src_len - 1] == '/') {
        resolved_src[--src_len] = '\0';
    }
    size_t dst_len = strlen(resolved_dst);
    while (dst_len > 1 && resolved_dst[dst_len - 1] == '/') {
        resolved_dst[--dst_len] = '\0';
    }
    bool inside;
    if (src_len == 1 && resolved_src[0] == '/') {
        inside = resolved_dst[0] == '/';
    } else {
        inside = dst_len >= src_len
                 && memcmp(resolved_dst, resolved_src, src_len) == 0
                 && (dst_len == src_len || resolved_dst[src_len] == '/');
    }
    free(resolved_src);
    free(resolved_dst);
    return inside;
}

static int delete_tree_raw(const char *path)
{
    struct stat st;
    if (lstat(path, &st) != 0) {
        return errno == ENOENT ? 0 : -errno;
    }
    if (!S_ISDIR(st.st_mode)) {
        if (unlink(path) != 0) {
            return -errno;
        }
        return 0;
    }
    DIR *dir = opendir(path);
    if (dir == NULL) {
        return -errno;
    }
    int rc = 0;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (entry == NULL) {
            if (errno != 0) {
                rc = -errno;
            }
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        char *child = join_path(path, entry->d_name);
        if (child == NULL) {
            rc = -ENOMEM;
            break;
        }
        rc = delete_tree_raw(child);
        free(child);
        if (rc != 0) {
            break;
        }
    }
    closedir(dir);
    if (rc != 0) {
        return rc;
    }
    if (rmdir(path) != 0) {
        return -errno;
    }
    return 0;
}

static int count_tree(OpContext *ctx, const char *path, const struct stat *st, TreeCount *count)
{
    count->items += 1;
    if (S_ISREG(st->st_mode) && st->st_size > 0) {
        count->bytes += (uint64_t)st->st_size;
    }
    if (!S_ISDIR(st->st_mode)) {
        return 0;
    }
    DIR *dir = opendir(path);
    if (dir == NULL) {
        return -errno;
    }
    int rc = 0;
    for (;;) {
        if (ctx != NULL) {
            rc = control_wait(ctx->ctrl);
            if (rc != 0) {
                if (rc == -ECANCELED) {
                    ctx->cancelled = true;
                }
                break;
            }
        }
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (entry == NULL) {
            if (errno != 0) {
                rc = -errno;
            }
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        char *child = join_path(path, entry->d_name);
        if (child == NULL) {
            rc = -ENOMEM;
            break;
        }
        struct stat child_st;
        if (lstat(child, &child_st) != 0) {
            rc = -errno;
            free(child);
            break;
        }
        rc = count_tree(ctx, child, &child_st, count);
        free(child);
        if (rc != 0) {
            break;
        }
    }
    closedir(dir);
    return rc;
}

static int prepare_totals(OpContext *ctx, const char *src, const struct stat *st)
{
    TreeCount count = { 0, 0 };
    int rc = count_tree(ctx, src, st, &count);
    if (rc != 0) {
        return rc;
    }
    ctx->items_total = count.items;
    ctx->bytes_total = count.bytes;
    ctx->items_done = 0;
    ctx->bytes_done = 0;
    ctx->current_path = src;
    progress_emit(ctx, true);
    return 0;
}

static int add_skipped_subtree(OpContext *ctx, const char *src, const struct stat *st)
{
    TreeCount count = { 0, 0 };
    int rc = count_tree(ctx, src, st, &count);
    if (rc != 0) {
        return rc;
    }
    ctx->items_done += count.items;
    if (ctx->items_done > ctx->items_total) {
        ctx->items_done = ctx->items_total;
    }
    ctx->bytes_done += count.bytes;
    if (ctx->bytes_done > ctx->bytes_total) {
        ctx->bytes_done = ctx->bytes_total;
    }
    progress_emit(ctx, false);
    return 0;
}

static int copy_status_cb(int what, int stage, copyfile_state_t state,
                          const char *src, const char *dst, void *void_ctx)
{
    OpContext *ctx = (OpContext *)void_ctx;
    int rc = control_wait(ctx->ctrl);
    if (rc != 0) {
        if (rc == -ECANCELED) {
            ctx->cancelled = true;
        }
        return COPYFILE_QUIT;
    }
    if (what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS) {
        off_t copied = 0;
        if (copyfile_state_get(state, COPYFILE_STATE_COPIED, &copied) == 0 && copied >= 0) {
            uint64_t amount = (uint64_t)copied;
            if (amount > ctx->current_file_size) {
                amount = ctx->current_file_size;
            }
            ctx->bytes_done = ctx->current_file_base + amount;
            if (ctx->bytes_done > ctx->bytes_total) {
                ctx->bytes_done = ctx->bytes_total;
            }
            ctx->current_path = dst != NULL ? dst : src;
            progress_emit(ctx, false);
        }
    }
    return COPYFILE_CONTINUE;
}

static int copy_file_raw(OpContext *ctx, const char *src, const char *dst, const struct stat *st)
{
    int wait_rc = control_wait(ctx->ctrl);
    if (wait_rc != 0) {
        if (wait_rc == -ECANCELED) {
            ctx->cancelled = true;
        }
        return wait_rc;
    }
    copyfile_state_t state = copyfile_state_alloc();
    if (state == NULL) {
        return -errno;
    }
    ctx->current_file_base = ctx->bytes_done;
    ctx->current_file_size = S_ISREG(st->st_mode) && st->st_size > 0 ? (uint64_t)st->st_size : 0;
    ctx->current_path = src;
    if (copyfile_state_set(state, COPYFILE_STATE_STATUS_CTX, (const void *)ctx) != 0
        || copyfile_state_set(state, COPYFILE_STATE_STATUS_CB,
                              (const void *)copy_status_cb) != 0) {
        int set_err = errno != 0 ? errno : EIO;
        copyfile_state_free(state);
        return -set_err;
    }
    if (copyfile(src, dst, state, COPYFILE_ALL | COPYFILE_NOFOLLOW) != 0) {
        int err = errno != 0 ? errno : EIO;
        copyfile_state_free(state);
        if (ctx->cancelled) {
            unlink(dst);
            return -ECANCELED;
        }
        wait_rc = control_wait(ctx->ctrl);
        if (wait_rc == -ECANCELED) {
            ctx->cancelled = true;
            unlink(dst);
            return -ECANCELED;
        }
        unlink(dst);
        ctx->last_error = err;
        return -err;
    }
    copyfile_state_free(state);
    ctx->bytes_done = ctx->current_file_base + ctx->current_file_size;
    if (ctx->bytes_done > ctx->bytes_total) {
        ctx->bytes_done = ctx->bytes_total;
    }
    ctx->items_done += 1;
    if (ctx->items_done > ctx->items_total) {
        ctx->items_done = ctx->items_total;
    }
    ctx->last_error = 0;
    progress_emit(ctx, false);
    return 0;
}

static int copy_tree_new(OpContext *ctx, const char *src, const char *dst,
                         const struct stat *st, bool *created_dst)
{
    if (created_dst != NULL) {
        *created_dst = false;
    }
    int wait_rc = control_wait(ctx->ctrl);
    if (wait_rc != 0) {
        if (wait_rc == -ECANCELED) {
            ctx->cancelled = true;
        }
        return wait_rc;
    }
    if (!S_ISDIR(st->st_mode)) {
        return copy_file_raw(ctx, src, dst, st);
    }
    mode_t create_mode = (st->st_mode & 07777) | S_IRWXU;
    if (mkdir(dst, create_mode) != 0) {
        return -errno;
    }
    if (created_dst != NULL) {
        *created_dst = true;
    }
    int rc = 0;
    DIR *dir = opendir(src);
    if (dir == NULL) {
        rc = -errno;
    } else {
        for (;;) {
            wait_rc = control_wait(ctx->ctrl);
            if (wait_rc != 0) {
                if (wait_rc == -ECANCELED) {
                    ctx->cancelled = true;
                }
                rc = wait_rc;
                break;
            }
            errno = 0;
            struct dirent *entry = readdir(dir);
            if (entry == NULL) {
                if (errno != 0) {
                    rc = -errno;
                }
                break;
            }
            if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
                continue;
            }
            char *child_src = join_path(src, entry->d_name);
            char *child_dst = join_path(dst, entry->d_name);
            if (child_src == NULL || child_dst == NULL) {
                free(child_src);
                free(child_dst);
                rc = -ENOMEM;
                break;
            }
            struct stat child_st;
            if (lstat(child_src, &child_st) != 0) {
                rc = -errno;
                free(child_src);
                free(child_dst);
                break;
            }
            rc = copy_tree_new(ctx, child_src, child_dst, &child_st, NULL);
            free(child_src);
            free(child_dst);
            if (rc != 0) {
                break;
            }
        }
        closedir(dir);
    }
    if (rc == 0 && chmod(dst, st->st_mode & 07777) != 0) {
        rc = -errno;
    }
    if (rc != 0) {
        delete_tree_raw(dst);
        return rc;
    }
    ctx->items_done += 1;
    if (ctx->items_done > ctx->items_total) {
        ctx->items_done = ctx->items_total;
    }
    ctx->last_error = 0;
    progress_emit(ctx, false);
    return 0;
}

static char *make_keep_both_path(const char *dst_full, bool is_dir)
{
    const char *slash = strrchr(dst_full, '/');
    const char *base = slash != NULL ? slash + 1 : dst_full;
    size_t dir_len = slash != NULL ? (size_t)(slash - dst_full + 1) : 0;
    size_t base_len = strlen(base);

    size_t stem_len = base_len;
    const char *ext = "";
    if (!is_dir) {
        for (size_t i = base_len; i > 1; i--) {
            if (base[i - 1] == '.') {
                if (i - 1 > 0 && i - 1 < base_len - 1) {
                    stem_len = i - 1;
                    ext = base + i - 1;
                }
                break;
            }
        }
    }
    size_t ext_len = strlen(ext);
    for (unsigned int n = 1; n < 1000000u; n++) {
        char suffix[48];
        if (n == 1) {
            snprintf(suffix, sizeof(suffix), " copy");
        } else {
            snprintf(suffix, sizeof(suffix), " copy %u", n);
        }
        size_t suffix_len = strlen(suffix);
        size_t total = dir_len + stem_len + suffix_len + ext_len + 1;
        char *candidate = malloc(total);
        if (candidate == NULL) {
            return NULL;
        }
        size_t pos = 0;
        memcpy(candidate + pos, dst_full, dir_len);
        pos += dir_len;
        memcpy(candidate + pos, base, stem_len);
        pos += stem_len;
        memcpy(candidate + pos, suffix, suffix_len);
        pos += suffix_len;
        memcpy(candidate + pos, ext, ext_len);
        pos += ext_len;
        candidate[pos] = '\0';
        struct stat st;
        if (lstat(candidate, &st) != 0) {
            return candidate;
        }
        free(candidate);
    }
    return NULL;
}

static int resolve_conflict(OpContext *ctx, const char *src, const char *dst, bool is_dir,
                            FunclerConflictAction *out_action)
{
    FunclerConflictAction action = control_apply_all(ctx->ctrl);
    if (action == FUNCLER_CONFLICT_ASK) {
        if (ctx->conflict_cb == NULL) {
            return -EEXIST;
        }
        action = ctx->conflict_cb(src, dst, is_dir, ctx->user_ctx);
    }
    if (action == FUNCLER_CONFLICT_ASK) {
        return -EEXIST;
    }
    if (action == FUNCLER_CONFLICT_CANCEL_ALL) {
        *out_action = action;
        return 0;
    }
    if (is_dir) {
        if (action == FUNCLER_CONFLICT_REPLACE) {
            action = FUNCLER_CONFLICT_MERGE;
        }
        if (action != FUNCLER_CONFLICT_MERGE && action != FUNCLER_CONFLICT_SKIP
            && action != FUNCLER_CONFLICT_KEEP_BOTH) {
            return -EINVAL;
        }
    } else {
        if (action == FUNCLER_CONFLICT_MERGE) {
            action = FUNCLER_CONFLICT_REPLACE;
        }
        if (action != FUNCLER_CONFLICT_REPLACE && action != FUNCLER_CONFLICT_SKIP
            && action != FUNCLER_CONFLICT_KEEP_BOTH) {
            return -EINVAL;
        }
    }
    *out_action = action;
    return 0;
}

static void cancel_operation(OpContext *ctx)
{
    ctx->cancelled = true;
    if (ctx->ctrl != NULL) {
        funcler_op_control_cancel(ctx->ctrl);
    }
}

static int merge_tree(OpContext *ctx, const char *src, const char *dst, const struct stat *st);

static int apply_child_action(OpContext *ctx, const char *src, const char *dst,
                              const struct stat *st, FunclerConflictAction action)
{
    bool is_dir = S_ISDIR(st->st_mode);
    switch (action) {
        case FUNCLER_CONFLICT_SKIP:
            return add_skipped_subtree(ctx, src, st);
        case FUNCLER_CONFLICT_KEEP_BOTH: {
            char *new_dst = make_keep_both_path(dst, is_dir);
            if (new_dst == NULL) {
                return -ENOMEM;
            }
            int rc = copy_tree_new(ctx, src, new_dst, st, NULL);
            free(new_dst);
            return rc;
        }
        case FUNCLER_CONFLICT_REPLACE: {
            struct stat dst_st;
            if (lstat(dst, &dst_st) == 0) {
                int rm = S_ISDIR(dst_st.st_mode) ? delete_tree_raw(dst) : (unlink(dst) != 0 ? -errno : 0);
                if (rm != 0) {
                    return rm;
                }
            } else if (errno != ENOENT) {
                return -errno;
            }
            return copy_tree_new(ctx, src, dst, st, NULL);
        }
        case FUNCLER_CONFLICT_MERGE: {
            if (!is_dir) {
                return apply_child_action(ctx, src, dst, st, FUNCLER_CONFLICT_REPLACE);
            }
            struct stat dst_st;
            if (lstat(dst, &dst_st) == 0 && S_ISDIR(dst_st.st_mode)) {
                return merge_tree(ctx, src, dst, st);
            }
            if (lstat(dst, &dst_st) == 0) {
                int rm = delete_tree_raw(dst);
                if (rm != 0) {
                    return rm;
                }
            } else if (errno != ENOENT) {
                return -errno;
            }
            return copy_tree_new(ctx, src, dst, st, NULL);
        }
        case FUNCLER_CONFLICT_CANCEL_ALL:
            cancel_operation(ctx);
            return -ECANCELED;
        case FUNCLER_CONFLICT_ASK:
        default:
            return -EINVAL;
    }
}

static int copy_child_existing(OpContext *ctx, const char *src, const char *dst,
                               const struct stat *st)
{
    bool is_dir = S_ISDIR(st->st_mode);
    struct stat dst_st;
    if (lstat(dst, &dst_st) != 0) {
        if (errno != ENOENT) {
            return -errno;
        }
        return copy_tree_new(ctx, src, dst, st, NULL);
    }
    FunclerConflictAction action;
    if (same_inode(st, &dst_st)) {
        action = FUNCLER_CONFLICT_KEEP_BOTH;
    } else {
        int rc = resolve_conflict(ctx, src, dst, is_dir, &action);
        if (rc != 0) {
            return rc;
        }
    }
    if (action == FUNCLER_CONFLICT_CANCEL_ALL) {
        cancel_operation(ctx);
        return -ECANCELED;
    }
    return apply_child_action(ctx, src, dst, st, action);
}

static int merge_tree(OpContext *ctx, const char *src, const char *dst, const struct stat *st)
{
    int wait_rc = control_wait(ctx->ctrl);
    if (wait_rc != 0) {
        if (wait_rc == -ECANCELED) {
            ctx->cancelled = true;
        }
        return wait_rc;
    }
    DIR *dir = opendir(src);
    if (dir == NULL) {
        return -errno;
    }
    ctx->current_path = src;
    ctx->items_done += 1;
    if (ctx->items_done > ctx->items_total) {
        ctx->items_done = ctx->items_total;
    }
    progress_emit(ctx, false);
    int rc = 0;
    for (;;) {
        wait_rc = control_wait(ctx->ctrl);
        if (wait_rc != 0) {
            if (wait_rc == -ECANCELED) {
                ctx->cancelled = true;
            }
            rc = wait_rc;
            break;
        }
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (entry == NULL) {
            if (errno != 0) {
                rc = -errno;
            }
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        char *child_src = join_path(src, entry->d_name);
        char *child_dst = join_path(dst, entry->d_name);
        if (child_src == NULL || child_dst == NULL) {
            free(child_src);
            free(child_dst);
            rc = -ENOMEM;
            break;
        }
        struct stat child_st;
        if (lstat(child_src, &child_st) != 0) {
            rc = -errno;
            free(child_src);
            free(child_dst);
            break;
        }
        rc = copy_child_existing(ctx, child_src, child_dst, &child_st);
        free(child_src);
        free(child_dst);
        if (rc != 0) {
            break;
        }
    }
    closedir(dir);
    (void)st;
    return rc;
}

static int resolve_top_destination(OpContext *ctx, const char *src, const char *dst,
                                   const struct stat *src_st, bool pre_resolved,
                                   FunclerConflictAction forced_action,
                                   char **out_dst, bool *out_exists,
                                   FunclerConflictAction *out_action)
{
    bool is_dir = S_ISDIR(src_st->st_mode);
    struct stat dst_st;
    if (lstat(dst, &dst_st) != 0) {
        if (errno != ENOENT) {
            return -errno;
        }
        *out_dst = dup_string(dst);
        if (*out_dst == NULL) {
            return -ENOMEM;
        }
        *out_exists = false;
        *out_action = FUNCLER_CONFLICT_ASK;
        return 0;
    }
    FunclerConflictAction action;
    if (same_inode(src_st, &dst_st)) {
        action = FUNCLER_CONFLICT_KEEP_BOTH;
    } else if (pre_resolved) {
        action = forced_action;
    } else {
        int rc = resolve_conflict(ctx, src, dst, is_dir, &action);
        if (rc != 0) {
            return rc;
        }
    }
    if (action == FUNCLER_CONFLICT_CANCEL_ALL) {
        cancel_operation(ctx);
        return -ECANCELED;
    }
    if (action == FUNCLER_CONFLICT_SKIP) {
        *out_dst = dup_string(dst);
        if (*out_dst == NULL) {
            return -ENOMEM;
        }
        *out_exists = true;
        *out_action = action;
        return 0;
    }
    if (action == FUNCLER_CONFLICT_KEEP_BOTH) {
        char *unique = make_keep_both_path(dst, is_dir);
        if (unique == NULL) {
            return -ENOMEM;
        }
        *out_dst = unique;
        *out_exists = false;
        *out_action = action;
        return 0;
    }
    if (action == FUNCLER_CONFLICT_REPLACE || action == FUNCLER_CONFLICT_MERGE) {
        if (is_dir) {
            action = FUNCLER_CONFLICT_MERGE;
        } else {
            action = FUNCLER_CONFLICT_REPLACE;
        }
        *out_dst = dup_string(dst);
        if (*out_dst == NULL) {
            return -ENOMEM;
        }
        *out_exists = true;
        *out_action = action;
        return 0;
    }
    return -EINVAL;
}

static int copy_item_top(OpContext *ctx, const char *src, const char *dst,
                         const struct stat *src_st, bool pre_resolved,
                         FunclerConflictAction forced_action, bool force_recursive)
{
    bool is_dir = S_ISDIR(src_st->st_mode);
    if (pre_resolved && forced_action == FUNCLER_CONFLICT_SKIP) {
        return 0;
    }
    char *final_dst = NULL;
    bool dst_exists = false;
    FunclerConflictAction action = FUNCLER_CONFLICT_ASK;
    int rc = resolve_top_destination(ctx, src, dst, src_st, pre_resolved, forced_action,
                                     &final_dst, &dst_exists, &action);
    if (rc != 0) {
        return rc;
    }
    if (action == FUNCLER_CONFLICT_SKIP && dst_exists) {
        if (!pre_resolved) {
            rc = add_skipped_subtree(ctx, src, src_st);
        }
        free(final_dst);
        return rc;
    }
    if (dst_exists) {
        if (action == FUNCLER_CONFLICT_MERGE && is_dir) {
            rc = prepare_totals(ctx, src, src_st);
            if (rc == 0) {
                struct stat dst_st;
                if (lstat(final_dst, &dst_st) == 0 && S_ISDIR(dst_st.st_mode)) {
                    rc = merge_tree(ctx, src, final_dst, src_st);
                } else {
                    if (lstat(final_dst, &dst_st) == 0) {
                        rc = delete_tree_raw(final_dst);
                    } else if (errno != ENOENT) {
                        rc = -errno;
                    }
                    if (rc == 0) {
                        rc = copy_tree_new(ctx, src, final_dst, src_st, NULL);
                    }
                }
            }
            free(final_dst);
            return rc;
        }
        /* REPLACE (or MERGE on a non-directory): recursive fallback is mandatory. */
        rc = prepare_totals(ctx, src, src_st);
        if (rc != 0) {
            free(final_dst);
            return rc;
        }
        struct stat dst_st;
        if (lstat(final_dst, &dst_st) == 0) {
            rc = S_ISDIR(dst_st.st_mode) ? delete_tree_raw(final_dst)
                                         : (unlink(final_dst) != 0 ? -errno : 0);
        } else if (errno != ENOENT) {
            rc = -errno;
        }
        if (rc == 0) {
            rc = copy_tree_new(ctx, src, final_dst, src_st, NULL);
        }
        free(final_dst);
        return rc;
    }

    if (!force_recursive && !S_ISLNK(src_st->st_mode)) {
        if (clonefile(src, final_dst, 0) == 0) {
            ctx->items_total = 1;
            ctx->items_done = 1;
            ctx->bytes_total = (S_ISREG(src_st->st_mode) && src_st->st_size > 0)
                                   ? (uint64_t)src_st->st_size
                                   : 0;
            ctx->bytes_done = ctx->bytes_total;
            ctx->current_path = src;
            ctx->last_error = 0;
            progress_emit(ctx, true);
            free(final_dst);
            return 0;
        }
        int clone_err = errno;
        if (clone_err != EXDEV && clone_err != ENOTSUP) {
            free(final_dst);
            return -clone_err;
        }
    }
    rc = prepare_totals(ctx, src, src_st);
    if (rc != 0) {
        free(final_dst);
        return rc;
    }
    rc = copy_tree_new(ctx, src, final_dst, src_st, NULL);
    free(final_dst);
    return rc;
}

int funcler_op_copy_path(const char *src, const char *dst_dir, FunclerOpControl *ctrl,
                         FunclerOpProgressCallback progress_cb,
                         FunclerOpConflictCallback conflict_cb, void *ctx)
{
    if (src == NULL || dst_dir == NULL || src[0] == '\0' || dst_dir[0] == '\0') {
        return -EINVAL;
    }
    struct stat src_st;
    if (lstat(src, &src_st) != 0) {
        return -errno;
    }
    if (S_ISDIR(src_st.st_mode) && path_is_same_or_descendant(src, dst_dir)) {
        return -EINVAL;
    }
    char *name = path_basename_dup(src);
    if (name == NULL) {
        return -EINVAL;
    }
    char *dst = join_path(dst_dir, name);
    free(name);
    if (dst == NULL) {
        return -ENOMEM;
    }
    OpContext op;
    memset(&op, 0, sizeof(op));
    op.ctrl = ctrl;
    op.progress_cb = progress_cb;
    op.conflict_cb = conflict_cb;
    op.user_ctx = ctx;
    op.current_path = src;
    int rc = control_wait(ctrl);
    if (rc == 0) {
        rc = copy_item_top(&op, src, dst, &src_st, false, FUNCLER_CONFLICT_ASK, false);
    } else if (rc == -ECANCELED) {
        op.cancelled = true;
    }
    if (rc == 0) {
        progress_emit(&op, true);
    }
    free(dst);
    return rc;
}

static int delete_tree_ctx(OpContext *ctx, const char *path, bool track)
{
    struct stat st;
    if (lstat(path, &st) != 0) {
        return errno == ENOENT ? 0 : -errno;
    }
    int wait_rc = control_wait(ctx->ctrl);
    if (wait_rc != 0) {
        if (wait_rc == -ECANCELED) {
            ctx->cancelled = true;
        }
        return wait_rc;
    }
    if (track) {
        ctx->current_path = path;
    }
    if (!S_ISDIR(st.st_mode)) {
        if (unlink(path) != 0) {
            return -errno;
        }
        if (track) {
            ctx->items_done += 1;
            if (ctx->items_done > ctx->items_total) {
                ctx->items_done = ctx->items_total;
            }
            if (S_ISREG(st.st_mode) && st.st_size > 0) {
                ctx->bytes_done += (uint64_t)st.st_size;
                if (ctx->bytes_done > ctx->bytes_total) {
                    ctx->bytes_done = ctx->bytes_total;
                }
            }
            progress_emit(ctx, false);
        }
        return 0;
    }
    DIR *dir = opendir(path);
    if (dir == NULL) {
        return -errno;
    }
    int rc = 0;
    for (;;) {
        wait_rc = control_wait(ctx->ctrl);
        if (wait_rc != 0) {
            if (wait_rc == -ECANCELED) {
                ctx->cancelled = true;
            }
            rc = wait_rc;
            break;
        }
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (entry == NULL) {
            if (errno != 0) {
                rc = -errno;
            }
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        char *child = join_path(path, entry->d_name);
        if (child == NULL) {
            rc = -ENOMEM;
            break;
        }
        rc = delete_tree_ctx(ctx, child, track);
        free(child);
        if (rc != 0) {
            break;
        }
    }
    closedir(dir);
    if (rc != 0) {
        return rc;
    }
    if (rmdir(path) != 0) {
        return -errno;
    }
    if (track) {
        ctx->items_done += 1;
        if (ctx->items_done > ctx->items_total) {
            ctx->items_done = ctx->items_total;
        }
        progress_emit(ctx, false);
    }
    return 0;
}

int funcler_op_delete_recursive(const char *path, FunclerOpControl *ctrl,
                                FunclerOpProgressCallback progress_cb, void *ctx)
{
    if (path == NULL || path[0] == '\0') {
        return -EINVAL;
    }
    struct stat st;
    if (lstat(path, &st) != 0) {
        return -errno;
    }
    OpContext op;
    memset(&op, 0, sizeof(op));
    op.ctrl = ctrl;
    op.progress_cb = progress_cb;
    op.user_ctx = ctx;
    op.current_path = path;
    int rc = control_wait(ctrl);
    if (rc != 0) {
        return rc == -ECANCELED ? -ECANCELED : rc;
    }
    rc = prepare_totals(&op, path, &st);
    if (rc != 0) {
        return rc;
    }
    rc = delete_tree_ctx(&op, path, true);
    if (rc == 0) {
        progress_emit(&op, true);
    }
    return rc;
}

static int move_after_copy(OpContext *ctx, const char *src)
{
    if (ctx->cancelled) {
        return -ECANCELED;
    }
    int wait_rc = control_wait(ctx->ctrl);
    if (wait_rc != 0) {
        if (wait_rc == -ECANCELED) {
            ctx->cancelled = true;
        }
        return wait_rc;
    }
    /* Once source removal starts it must finish, otherwise a move that was
       cancelled mid-delete would leave the source only partially removed. */
    int rc = delete_tree_raw(src);
    if (rc != 0) {
        return rc;
    }
    progress_emit(ctx, true);
    return 0;
}

int funcler_op_move_path(const char *src, const char *dst_dir, FunclerOpControl *ctrl,
                         FunclerOpProgressCallback progress_cb,
                         FunclerOpConflictCallback conflict_cb, void *ctx)
{
    if (src == NULL || dst_dir == NULL || src[0] == '\0' || dst_dir[0] == '\0') {
        return -EINVAL;
    }
    struct stat src_st;
    if (lstat(src, &src_st) != 0) {
        return -errno;
    }
    if (S_ISDIR(src_st.st_mode) && path_is_same_or_descendant(src, dst_dir)) {
        return -EINVAL;
    }
    char *name = path_basename_dup(src);
    if (name == NULL) {
        return -EINVAL;
    }
    char *dst = join_path(dst_dir, name);
    free(name);
    if (dst == NULL) {
        return -ENOMEM;
    }
    if (strcmp(src, dst) == 0) {
        free(dst);
        return 0;
    }
    struct stat dst_st;
    if (lstat(dst, &dst_st) == 0 && same_inode(&src_st, &dst_st)) {
        free(dst);
        return 0;
    }

    OpContext op;
    memset(&op, 0, sizeof(op));
    op.ctrl = ctrl;
    op.progress_cb = progress_cb;
    op.conflict_cb = conflict_cb;
    op.user_ctx = ctx;
    op.current_path = src;

    int rc = control_wait(ctrl);
    if (rc != 0) {
        free(dst);
        return rc;
    }

    errno = 0;
    if (renamex_np(src, dst, RENAME_EXCL) == 0) {
        op.items_total = 1;
        op.items_done = 1;
        op.bytes_total = (S_ISREG(src_st.st_mode) && src_st.st_size > 0)
                             ? (uint64_t)src_st.st_size
                             : 0;
        op.bytes_done = op.bytes_total;
        progress_emit(&op, true);
        free(dst);
        return 0;
    }
    int rename_err = errno;

    if (rename_err == EXDEV) {
        rc = copy_item_top(&op, src, dst, &src_st, false, FUNCLER_CONFLICT_ASK, false);
        if (rc == 0) {
            rc = move_after_copy(&op, src);
        }
        free(dst);
        return rc;
    }
    if (rename_err != EEXIST) {
        free(dst);
        return -rename_err;
    }

    bool is_dir = S_ISDIR(src_st.st_mode);
    FunclerConflictAction action;
    if (lstat(dst, &dst_st) == 0 && same_inode(&src_st, &dst_st)) {
        free(dst);
        return 0;
    }
    rc = resolve_conflict(&op, src, dst, is_dir, &action);
    if (rc != 0) {
        free(dst);
        return rc;
    }
    if (action == FUNCLER_CONFLICT_CANCEL_ALL) {
        cancel_operation(&op);
        free(dst);
        return -ECANCELED;
    }
    if (action == FUNCLER_CONFLICT_SKIP) {
        free(dst);
        return 0;
    }
    if (action == FUNCLER_CONFLICT_KEEP_BOTH) {
        char *target = make_keep_both_path(dst, is_dir);
        if (target == NULL) {
            free(dst);
            return -ENOMEM;
        }
        errno = 0;
        if (renamex_np(src, target, RENAME_EXCL) == 0) {
            op.items_total = 1;
            op.items_done = 1;
            op.bytes_total = (S_ISREG(src_st.st_mode) && src_st.st_size > 0)
                                 ? (uint64_t)src_st.st_size
                                 : 0;
            op.bytes_done = op.bytes_total;
            progress_emit(&op, true);
            free(target);
            free(dst);
            return 0;
        }
        int keep_err = errno;
        if (keep_err == EXDEV) {
            rc = copy_item_top(&op, src, target, &src_st, false, FUNCLER_CONFLICT_ASK, false);
            if (rc == 0) {
                rc = move_after_copy(&op, src);
            }
            free(target);
            free(dst);
            return rc;
        }
        free(target);
        free(dst);
        return -keep_err;
    }
    if (action == FUNCLER_CONFLICT_MERGE && is_dir) {
        rc = copy_item_top(&op, src, dst, &src_st, true, FUNCLER_CONFLICT_MERGE, true);
        if (rc == 0) {
            rc = move_after_copy(&op, src);
        }
        free(dst);
        return rc;
    }

    /* REPLACE: remove existing destination, then rename/fallback copy. */
    if (lstat(dst, &dst_st) == 0) {
        rc = S_ISDIR(dst_st.st_mode) ? delete_tree_raw(dst)
                                     : (unlink(dst) != 0 ? -errno : 0);
    } else if (errno != ENOENT) {
        rc = -errno;
    }
    if (rc != 0) {
        free(dst);
        return rc;
    }
    errno = 0;
    if (renamex_np(src, dst, RENAME_EXCL) == 0) {
        op.items_total = 1;
        op.items_done = 1;
        op.bytes_total = (S_ISREG(src_st.st_mode) && src_st.st_size > 0)
                             ? (uint64_t)src_st.st_size
                             : 0;
        op.bytes_done = op.bytes_total;
        progress_emit(&op, true);
        free(dst);
        return 0;
    }
    int replace_err = errno;
    if (replace_err == EXDEV) {
        rc = copy_item_top(&op, src, dst, &src_st, false, FUNCLER_CONFLICT_ASK, true);
        if (rc == 0) {
            rc = move_after_copy(&op, src);
        }
        free(dst);
        return rc;
    }
    if (replace_err == EEXIST) {
        rc = copy_item_top(&op, src, dst, &src_st, false, FUNCLER_CONFLICT_ASK, true);
        if (rc == 0) {
            rc = move_after_copy(&op, src);
        }
        free(dst);
        return rc;
    }
    free(dst);
    return -replace_err;
}
