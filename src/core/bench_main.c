#include "vfs.h"
#include "watcher.h"
#include "ops.h"

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define TEST_TIMEOUT_MS 3000
#define TEST_QUIET_TIMEOUT_MS 50
#define BENCH_FIRST_N 5u

#define SELFTEST_CHECK(cond, msg)                                               \
    do {                                                                        \
        if (!(cond)) {                                                          \
            fprintf(stderr, "selftest: FAIL (line %d): %s\n", __LINE__, (msg)); \
            goto cleanup;                                                       \
        }                                                                       \
    } while (0)

static double now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
}

static const char *entry_type_name(uint8_t type)
{
    switch (type) {
        case FUNCLER_ENTRY_FILE:
            return "FILE";
        case FUNCLER_ENTRY_DIR:
            return "DIR";
        case FUNCLER_ENTRY_SYMLINK:
            return "SYMLINK";
        default:
            return "OTHER";
    }
}

/* ---- bench -------------------------------------------------------------- */

static int run_bench(const char *path)
{
    FunclerDirList list;
    double t0 = now_ms();
    int rc = funcler_dir_read(path, &list);
    double t1 = now_ms();
    if (rc != 0) {
        fprintf(stderr, "bench: cannot read '%s': %s (%d)\n", path, strerror(-rc), rc);
        return 1;
    }

    double t2 = now_ms();
    funcler_dir_sort(&list, FUNCLER_SORT_NAME, true, true);
    double t3 = now_ms();

    printf("path:    %s\n", path);
    printf("entries: %zu\n", list.count);
    printf("read:    %.3f ms\n", t1 - t0);
    printf("sort:    %.3f ms\n", t3 - t2);
    printf("arena:   %.2f KB used, %.2f KB capacity (%zu bytes used)\n",
           (double)list.arena_used / 1024.0, (double)list.arena_cap / 1024.0, list.arena_used);

    size_t shown = list.count < BENCH_FIRST_N ? list.count : BENCH_FIRST_N;
    printf("first %zu entries:\n", shown);
    for (size_t i = 0; i < shown; i++) {
        const FunclerEntry *e = &list.entries[i];
        const char *name = funcler_entry_name(&list, e);
        if (name == NULL) {
            name = "?";
        }
        printf("  %-7s %10" PRIu64 "  %" PRId64 "  %s%s\n",
               entry_type_name(e->type), e->size, e->mtime_sec, name,
               e->is_hidden != 0 ? "  [hidden]" : "");
    }

    funcler_dir_free(&list);
    return 0;
}

/* ---- selftest ----------------------------------------------------------- */

enum {
    TEST_HIDDEN = 0,
    TEST_ALPHA,
    TEST_BETA,
    TEST_NOTES,
    TEST_SUBDIR,
    TEST_FLAGGED,
    TEST_DELETE,
    TEST_PATH_COUNT
};

static const char *const kTestNames[TEST_PATH_COUNT] = {
    ".hidden", "Alpha.txt", "beta.log", "notes.txt", "subdir", "flagged.txt", "delete-me.tmp"
};

static const char *const kOrderNameAscDirsFirst[] = {
    "subdir", ".hidden", "Alpha.txt", "beta.log", "flagged.txt", "notes.txt"
};
static const char *const kOrderNameDescDirsFirst[] = {
    "subdir", "notes.txt", "flagged.txt", "beta.log", "Alpha.txt", ".hidden"
};
static const char *const kOrderNameAsc[] = {
    ".hidden", "Alpha.txt", "beta.log", "flagged.txt", "notes.txt", "subdir"
};
static const char *const kOrderSizeAscDirsFirst[] = {
    "subdir", ".hidden", "Alpha.txt", "notes.txt", "beta.log", "flagged.txt"
};
static const char *const kOrderSizeDescDirsFirst[] = {
    "subdir", "flagged.txt", "beta.log", "notes.txt", "Alpha.txt", ".hidden"
};

static const char *const kFilterTxtVisible[] = { "Alpha.txt", "notes.txt" };
static const char *const kFilterTxtAll[] = { "Alpha.txt", "flagged.txt", "notes.txt" };
static const char *const kFilterHidden[] = { ".hidden" };
static const char *const kFilterFlagged[] = { "flagged.txt" };
static const char *const kFilterSub[] = { "subdir" };
static const char *const kFilterAllVisible[] = { "subdir", "Alpha.txt", "beta.log", "notes.txt" };
static const char *const kFilterAll[] = {
    "subdir", ".hidden", "Alpha.txt", "beta.log", "flagged.txt", "notes.txt"
};

static bool make_path(char *buf, size_t cap, const char *dir, const char *name)
{
    int n = snprintf(buf, cap, "%s/%s", dir, name);
    return n > 0 && (size_t)n < cap;
}

static int write_file(const char *path, const char *content)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) {
        return -1;
    }

    size_t len = strlen(content);
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, content + off, len - off);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            int saved_errno = errno;
            close(fd);
            errno = saved_errno;
            return -1;
        }
        off += (size_t)n;
    }

    return close(fd);
}

static const FunclerEntry *find_entry(const FunclerDirList *list, const char *name)
{
    size_t len = strlen(name);
    for (size_t i = 0; i < list->count; i++) {
        const FunclerEntry *e = &list->entries[i];
        const char *e_name = funcler_entry_name(list, e);
        if (e_name != NULL && (size_t)e->name_len == len && memcmp(e_name, name, len) == 0) {
            return e;
        }
    }
    return NULL;
}

static bool order_equals(const FunclerDirList *list, const char *const *expected, size_t expected_count)
{
    if (list->count != expected_count) {
        return false;
    }
    for (size_t i = 0; i < expected_count; i++) {
        const FunclerEntry *e = &list->entries[i];
        const char *name = funcler_entry_name(list, e);
        if (name == NULL || strlen(name) != (size_t)e->name_len || strcmp(name, expected[i]) != 0) {
            return false;
        }
    }
    return true;
}

static bool filter_equals(const FunclerDirList *list, const char *query, bool show_hidden,
                          uint32_t *indices, size_t max_indices,
                          const char *const *expected, size_t expected_count)
{
    size_t n = funcler_dir_filter(list, query, show_hidden, indices, max_indices);
    if (n != expected_count) {
        return false;
    }
    for (size_t i = 0; i < n; i++) {
        if (indices[i] >= list->count) {
            return false;
        }
        const FunclerEntry *e = &list->entries[indices[i]];
        const char *name = funcler_entry_name(list, e);
        if (name == NULL || strlen(name) != (size_t)e->name_len || strcmp(name, expected[i]) != 0) {
            return false;
        }
    }
    return true;
}

/* ---- operations selftest ------------------------------------------------ */

#define OPS_CHECK(cond, msg)                                                        \
    do {                                                                            \
        if (!(cond)) {                                                              \
            fprintf(stderr, "selftest(ops): FAIL (line %d): %s\n", __LINE__, (msg)); \
            goto cleanup;                                                           \
        }                                                                           \
    } while (0)

typedef struct {
    FunclerConflictAction action;
    int calls;
    bool saw_dir;
} TestConflict;

typedef struct {
    FunclerOpControl *ctrl;
    bool cancel_on_first;
    int calls;
    uint64_t items_total;
} TestProgress;

typedef struct {
    TestConflict conflict;
    TestProgress progress;
} TestContext;

typedef struct {
    FunclerOpControl *ctrl;
    const char *src;
    const char *dst_dir;
    int rc;
    atomic_bool done;
} PauseWorker;

static FunclerConflictAction test_conflict_cb(const char *src, const char *dst, bool is_dir, void *ctx)
{
    (void)src;
    (void)dst;
    TestContext *test = (TestContext *)ctx;
    test->conflict.calls++;
    if (is_dir) {
        test->conflict.saw_dir = true;
    }
    return test->conflict.action;
}

static void test_progress_cb(const FunclerOpProgress *progress, void *ctx)
{
    TestContext *test = (TestContext *)ctx;
    TestProgress *tp = &test->progress;
    tp->calls++;
    if (progress->items_total > tp->items_total) {
        tp->items_total = progress->items_total;
    }
    if (tp->cancel_on_first && tp->ctrl != NULL) {
        funcler_op_control_cancel(tp->ctrl);
    }
}

static void *pause_worker_main(void *arg)
{
    PauseWorker *w = (PauseWorker *)arg;
    w->rc = funcler_op_copy_path(w->src, w->dst_dir, w->ctrl, NULL, NULL, NULL);
    atomic_store(&w->done, true);
    return NULL;
}

static bool path_exists(const char *path)
{
    struct stat st;
    return lstat(path, &st) == 0;
}

static bool path_is_dir(const char *path)
{
    struct stat st;
    return lstat(path, &st) == 0 && S_ISDIR(st.st_mode);
}

static bool path_is_symlink_to(const char *path, const char *expected)
{
    struct stat st;
    if (lstat(path, &st) != 0 || !S_ISLNK(st.st_mode)) {
        return false;
    }
    char target[PATH_MAX];
    ssize_t n = readlink(path, target, sizeof(target) - 1);
    if (n < 0) {
        return false;
    }
    target[n] = '\0';
    return strcmp(target, expected) == 0;
}

static bool write_file_replace(const char *path, const char *content)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) {
        return false;
    }
    size_t len = strlen(content);
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, content + off, len - off);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            close(fd);
            return false;
        }
        off += (size_t)n;
    }
    return close(fd) == 0;
}

static bool file_equals(const char *path, const char *expected)
{
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        return false;
    }
    char buffer[256];
    size_t expected_len = strlen(expected);
    if (expected_len >= sizeof(buffer)) {
        close(fd);
        return false;
    }
    size_t got = 0;
    while (got < sizeof(buffer)) {
        ssize_t n = read(fd, buffer + got, sizeof(buffer) - got);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            close(fd);
            return false;
        }
        if (n == 0) {
            break;
        }
        got += (size_t)n;
    }
    close(fd);
    return got == expected_len && memcmp(buffer, expected, expected_len) == 0;
}

static int run_ops_selftest(const char *parent)
{
    int exit_code = 1;
    char root[PATH_MAX];
    char path[PATH_MAX];
    char path2[PATH_MAX];
    char path3[PATH_MAX];
    char src[PATH_MAX];
    char dst[PATH_MAX];
    char link_target[PATH_MAX];
    bool root_created = false;

    if (snprintf(root, sizeof(root), "%s/ops", parent) >= (int)sizeof(root)) {
        return 1;
    }
    if (funcler_op_mkdir(root) != 0) {
        fprintf(stderr, "selftest(ops): cannot create %s\n", root);
        return 1;
    }
    root_created = true;

    /* mkdir */
    {
        snprintf(path, sizeof(path), "%s/dir_a", root);
        OPS_CHECK(funcler_op_mkdir(path) == 0, "mkdir must create a directory");
        OPS_CHECK(path_is_dir(path), "mkdir directory is missing");
        OPS_CHECK(funcler_op_mkdir(path) == -EEXIST, "mkdir must fail with -EEXIST");
        snprintf(path, sizeof(path), "%s/missing/child", root);
        OPS_CHECK(funcler_op_mkdir(path) == -ENOENT, "mkdir must fail with -ENOENT");
        OPS_CHECK(funcler_op_mkdir(NULL) == -EINVAL, "mkdir must reject NULL");
    }

    /* rename */
    {
        snprintf(src, sizeof(src), "%s/ren_a.txt", root);
        snprintf(dst, sizeof(dst), "%s/ren_b.txt", root);
        snprintf(path, sizeof(path), "%s/ren_c.txt", root);
        OPS_CHECK(write_file(src, "A") == 0, "cannot create rename source");
        OPS_CHECK(funcler_op_rename(src, dst) == 0, "rename must succeed");
        OPS_CHECK(!path_exists(src) && file_equals(dst, "A"), "rename result is wrong");
        OPS_CHECK(write_file(path, "C") == 0, "cannot create rename collision file");
        OPS_CHECK(funcler_op_rename(dst, path) == -EEXIST, "rename must fail with -EEXIST");
        OPS_CHECK(file_equals(dst, "A") && file_equals(path, "C"),
                  "rename EEXIST must preserve both files");
        OPS_CHECK(funcler_op_rename(NULL, dst) == -EINVAL, "rename must reject NULL");
    }

    /* copy file: basic, SKIP, KEEP_BOTH, REPLACE, self-copy, CANCEL_ALL, apply-all */
    {
        snprintf(src, sizeof(src), "%s/src.txt", root);
        snprintf(dst, sizeof(dst), "%s/dst", root);
        snprintf(path, sizeof(path), "%s/src.txt", root); /* source inside dst is not used */
        OPS_CHECK(funcler_op_mkdir(dst) == 0, "cannot create copy destination directory");
        OPS_CHECK(write_file(src, "one") == 0, "cannot create copy source");

        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, NULL, NULL, NULL) == 0, "basic copy failed");
        snprintf(path, sizeof(path), "%s/src.txt", dst);
        OPS_CHECK(file_equals(path, "one") && file_equals(src, "one"),
                  "basic copy content is wrong");

        TestContext tc; memset(&tc, 0, sizeof(tc)); tc.conflict.action = FUNCLER_CONFLICT_SKIP;
        OPS_CHECK(write_file_replace(src, "two"), "cannot update copy source");
        OPS_CHECK(write_file_replace(path, "existing"), "cannot seed destination");
        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, test_progress_cb, test_conflict_cb, &tc) == 0,
                  "copy with SKIP failed");
        OPS_CHECK(tc.conflict.calls == 1 && tc.conflict.saw_dir == false, "SKIP conflict callback call count is wrong");
        OPS_CHECK(file_equals(path, "existing"), "SKIP must not overwrite destination");

        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_KEEP_BOTH;
        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "copy with KEEP_BOTH failed");
        OPS_CHECK(tc.conflict.calls == 1, "KEEP_BOTH conflict callback call count is wrong");
        snprintf(path2, sizeof(path2), "%s/src copy.txt", dst);
        OPS_CHECK(file_equals(path, "existing") && file_equals(path2, "two"),
                  "KEEP_BOTH first copy is wrong");
        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "second copy with KEEP_BOTH failed");
        snprintf(path2, sizeof(path2), "%s/src copy 2.txt", dst);
        OPS_CHECK(file_equals(path2, "two"), "KEEP_BOTH second copy name/content is wrong");

        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_REPLACE;
        OPS_CHECK(write_file_replace(src, "three"), "cannot update copy source for REPLACE");
        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, test_progress_cb, test_conflict_cb, &tc) == 0,
                  "copy with REPLACE failed");
        OPS_CHECK(file_equals(path, "three"), "REPLACE did not overwrite destination");
        OPS_CHECK(tc.conflict.calls == 1, "REPLACE conflict callback call count is wrong");
        OPS_CHECK(tc.progress.calls > 0 && tc.progress.items_total >= 1, "progress callback was not called");
        OPS_CHECK(file_equals(src, "three"), "REPLACE must preserve the source");

        /* Self-copy (source already in destination directory) -> immediate KEEP_BOTH. */
        snprintf(src, sizeof(src), "%s/self.txt", root);
        OPS_CHECK(write_file(src, "self") == 0, "cannot create self-copy source");
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_SKIP;
        OPS_CHECK(funcler_op_copy_path(src, root, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "self-directory copy failed");
        OPS_CHECK(tc.conflict.calls == 0, "same-inode conflict must not invoke the callback");
        snprintf(path, sizeof(path), "%s/self copy.txt", root);
        OPS_CHECK(file_equals(path, "self"), "self-copy must create 'name copy.txt'");

        /* CANCEL_ALL conflict. */
        snprintf(src, sizeof(src), "%s/src.txt", root);
        OPS_CHECK(write_file_replace(src, "four"), "cannot update source for CANCEL_ALL");
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_CANCEL_ALL;
        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, NULL, test_conflict_cb, &tc) == -ECANCELED,
                  "CANCEL_ALL conflict must return -ECANCELED");
        OPS_CHECK(tc.conflict.calls == 1 && file_equals(src, "four"), "CANCEL_ALL must preserve source");

        /* apply_all on control suppresses the conflict callback. */
        FunclerOpControl control;
        OPS_CHECK(funcler_op_control_init(&control) == 0, "control init failed");
        funcler_op_control_set_apply_all(&control, FUNCLER_CONFLICT_REPLACE);
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_SKIP;
        OPS_CHECK(write_file_replace(src, "five"), "cannot update source for apply-all");
        int rc = funcler_op_copy_path(src, dst, &control, NULL, test_conflict_cb, &tc);
        funcler_op_control_destroy(&control);
        OPS_CHECK(rc == 0 && tc.conflict.calls == 0, "apply-all must bypass conflict callback");
        snprintf(path, sizeof(path), "%s/src.txt", dst);
        OPS_CHECK(file_equals(path, "five"), "apply-all REPLACE did not replace destination");
    }

    /* copy symlink (must copy the link itself) */
    {
        snprintf(link_target, sizeof(link_target), "%s/link_target.txt", root);
        snprintf(src, sizeof(src), "%s/link_src.txt", root);
        snprintf(dst, sizeof(dst), "%s/link_dst", root);
        OPS_CHECK(write_file(link_target, "target") == 0, "cannot create symlink target");
        OPS_CHECK(symlink("link_target.txt", src) == 0, "cannot create source symlink");
        OPS_CHECK(funcler_op_mkdir(dst) == 0, "cannot create symlink copy destination");
        OPS_CHECK(funcler_op_copy_path(src, dst, NULL, NULL, NULL, NULL) == 0, "symlink copy failed");
        snprintf(path, sizeof(path), "%s/link_src.txt", dst);
        OPS_CHECK(path_is_symlink_to(path, "link_target.txt"),
                  "copied symlink must remain a symlink with the same target");
    }

    /* copy directory: basic, KEEP_BOTH names, MERGE, loop prohibition */
    {
        char folder_src[PATH_MAX];
        char folder_dst[PATH_MAX];
        char sub[PATH_MAX];
        snprintf(folder_src, sizeof(folder_src), "%s/folder_src", root);
        snprintf(folder_dst, sizeof(folder_dst), "%s/folder_dst", root);
        snprintf(path, sizeof(path), "%s/folder_src/sub", root);
        snprintf(path2, sizeof(path2), "%s/folder_src/root.txt", root);
        snprintf(path3, sizeof(path3), "%s/folder_src/sub/child.txt", root);
        OPS_CHECK(funcler_op_mkdir(folder_src) == 0 && funcler_op_mkdir(path) == 0,
                  "cannot create source folder tree");
        OPS_CHECK(write_file(path2, "root") == 0 && write_file(path3, "child") == 0,
                  "cannot create folder files");
        snprintf(path, sizeof(path), "%s/folder_src/rel_link", root);
        OPS_CHECK(symlink("root.txt", path) == 0, "cannot create folder symlink");
        OPS_CHECK(funcler_op_mkdir(folder_dst) == 0, "cannot create folder destination");

        OPS_CHECK(funcler_op_copy_path(folder_src, folder_dst, NULL, NULL, NULL, NULL) == 0,
                  "folder copy failed");
        snprintf(sub, sizeof(sub), "%s/folder_src/sub/child.txt", folder_dst);
        snprintf(path, sizeof(path), "%s/folder_src/root.txt", folder_dst);
        snprintf(path2, sizeof(path2), "%s/folder_src/rel_link", folder_dst);
        OPS_CHECK(file_equals(sub, "child") && file_equals(path, "root"),
                  "folder copy content is wrong");
        OPS_CHECK(path_is_symlink_to(path2, "root.txt"), "folder copy symlink is wrong");

        TestContext tc; memset(&tc, 0, sizeof(tc)); tc.conflict.action = FUNCLER_CONFLICT_KEEP_BOTH;
        OPS_CHECK(funcler_op_copy_path(folder_src, folder_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "folder KEEP_BOTH copy failed");
        OPS_CHECK(tc.conflict.calls == 1 && tc.conflict.saw_dir == true, "folder KEEP_BOTH callback details are wrong");
        snprintf(path, sizeof(path), "%s/folder_src copy/sub/child.txt", folder_dst);
        OPS_CHECK(file_equals(path, "child"), "folder KEEP_BOTH first copy is missing");
        OPS_CHECK(funcler_op_copy_path(folder_src, folder_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "folder second KEEP_BOTH copy failed");
        snprintf(path, sizeof(path), "%s/folder_src copy 2", folder_dst);
        OPS_CHECK(path_is_dir(path), "folder KEEP_BOTH second copy name is wrong");

        /* MERGE into an existing folder tree. */
        char merge_dst[PATH_MAX];
        snprintf(merge_dst, sizeof(merge_dst), "%s/merge_dst", root);
        OPS_CHECK(funcler_op_mkdir(merge_dst) == 0, "cannot create merge destination");
        snprintf(path, sizeof(path), "%s/folder_src", merge_dst);
        snprintf(path2, sizeof(path2), "%s/folder_src/sub", merge_dst);
        OPS_CHECK(funcler_op_mkdir(path) == 0 && funcler_op_mkdir(path2) == 0,
                  "cannot create merge destination tree");
        snprintf(path, sizeof(path), "%s/folder_src/keep.txt", merge_dst);
        snprintf(path2, sizeof(path2), "%s/folder_src/root.txt", merge_dst);
        snprintf(path3, sizeof(path3), "%s/folder_src/sub/extra.txt", merge_dst);
        OPS_CHECK(write_file(path, "keep") == 0 && write_file(path2, "oldroot") == 0 &&
                      write_file(path3, "extra") == 0,
                  "cannot create merge destination files");
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_MERGE;
        OPS_CHECK(funcler_op_copy_path(folder_src, merge_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "folder MERGE failed");
        OPS_CHECK(tc.conflict.calls > 0 && tc.conflict.saw_dir == true, "MERGE conflicts were not reported");
        snprintf(path, sizeof(path), "%s/folder_src/keep.txt", merge_dst);
        snprintf(path2, sizeof(path2), "%s/folder_src/root.txt", merge_dst);
        snprintf(path3, sizeof(path3), "%s/folder_src/sub/extra.txt", merge_dst);
        OPS_CHECK(file_equals(path, "keep") && file_equals(path2, "root") &&
                      file_equals(path3, "extra"),
                  "MERGE content is wrong");
        snprintf(path, sizeof(path), "%s/folder_src/sub/child.txt", merge_dst);
        OPS_CHECK(file_equals(path, "child"), "MERGE did not copy new child file");
        snprintf(path, sizeof(path), "%s/folder_src/rel_link", merge_dst);
        OPS_CHECK(path_is_symlink_to(path, "root.txt"), "MERGE symlink is wrong");

        snprintf(path, sizeof(path), "%s/folder_src/sub", folder_src);
        OPS_CHECK(funcler_op_copy_path(folder_src, path, NULL, NULL, NULL, NULL) == -EINVAL,
                  "copying a folder into its descendant must fail with -EINVAL");
        OPS_CHECK(funcler_op_copy_path(folder_src, folder_src, NULL, NULL, NULL, NULL) == -EINVAL,
                  "copying a folder into itself must fail with -EINVAL");
        snprintf(path, sizeof(path), "%s/no_such_file", root);
        OPS_CHECK(funcler_op_copy_path(path, folder_dst, NULL, NULL, NULL, NULL) == -ENOENT,
                  "copying a missing path must fail with -ENOENT");
    }

    /* move: normal, no-op, conflicts, folder MERGE, loop */
    {
        char move_src[PATH_MAX];
        char move_dst[PATH_MAX];
        snprintf(move_src, sizeof(move_src), "%s/move_src", root);
        snprintf(move_dst, sizeof(move_dst), "%s/move_dst", root);
        OPS_CHECK(funcler_op_mkdir(move_src) == 0 && funcler_op_mkdir(move_dst) == 0,
                  "cannot create move directories");

        snprintf(src, sizeof(src), "%s/m.txt", move_src);
        OPS_CHECK(write_file(src, "move") == 0, "cannot create move source file");
        OPS_CHECK(funcler_op_move_path(src, move_dst, NULL, NULL, NULL, NULL) == 0, "move failed");
        snprintf(dst, sizeof(dst), "%s/m.txt", move_dst);
        OPS_CHECK(!path_exists(src) && file_equals(dst, "move"), "move result is wrong");

        OPS_CHECK(funcler_op_move_path(dst, move_dst, NULL, NULL, NULL, NULL) == 0,
                  "move to the same directory must be a no-op");
        OPS_CHECK(file_equals(dst, "move"), "move no-op must keep the file");

        /* SKIP leaves both files in place. */
        snprintf(src, sizeof(src), "%s/n.txt", move_src);
        snprintf(dst, sizeof(dst), "%s/n.txt", move_dst);
        OPS_CHECK(write_file(src, "new") == 0 && write_file(dst, "old") == 0,
                  "cannot seed move conflict files");
        TestContext tc; memset(&tc, 0, sizeof(tc)); tc.conflict.action = FUNCLER_CONFLICT_SKIP;
        OPS_CHECK(funcler_op_move_path(src, move_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "move SKIP failed");
        OPS_CHECK(tc.conflict.calls == 1 && file_equals(src, "new") && file_equals(dst, "old"),
                  "move SKIP result is wrong");

        /* REPLACE overwrites destination and removes source. */
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_REPLACE;
        OPS_CHECK(funcler_op_move_path(src, move_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "move REPLACE failed");
        OPS_CHECK(tc.conflict.calls == 1 && !path_exists(src) && file_equals(dst, "new"),
                  "move REPLACE result is wrong");

        /* KEEP_BOTH moves source to a unique name. */
        snprintf(src, sizeof(src), "%s/p.txt", move_src);
        snprintf(dst, sizeof(dst), "%s/p.txt", move_dst);
        OPS_CHECK(write_file(src, "keepboth") == 0 && write_file(dst, "existing") == 0,
                  "cannot seed move KEEP_BOTH files");
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_KEEP_BOTH;
        OPS_CHECK(funcler_op_move_path(src, move_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "move KEEP_BOTH failed");
        snprintf(path, sizeof(path), "%s/p copy.txt", move_dst);
        OPS_CHECK(!path_exists(src) && file_equals(dst, "existing") && file_equals(path, "keepboth"),
                  "move KEEP_BOTH result is wrong");

        /* MERGE directory in move path. */
        snprintf(path, sizeof(path), "%s/dir", move_src);
        snprintf(path2, sizeof(path2), "%s/dir/sub", move_src);
        OPS_CHECK(funcler_op_mkdir(path) == 0 && funcler_op_mkdir(path2) == 0,
                  "cannot create move merge source tree");
        snprintf(path3, sizeof(src), "%s/dir/sub/child.txt", move_src);
        OPS_CHECK(write_file(path3, "mchild") == 0, "cannot create move merge child");
        snprintf(path, sizeof(path), "%s/dir", move_dst);
        OPS_CHECK(funcler_op_mkdir(path) == 0, "cannot create move merge destination dir");
        snprintf(dst, sizeof(dst), "%s/dir/existing.txt", move_dst);
        OPS_CHECK(write_file(dst, "existing") == 0, "cannot create move merge destination file");
        memset(&tc, 0, sizeof(tc));
        tc.conflict.action = FUNCLER_CONFLICT_MERGE;
        /* Move the source folder over the existing destination folder. */
        snprintf(path, sizeof(path), "%s/dir", move_src);
        OPS_CHECK(funcler_op_move_path(path, move_dst, NULL, NULL, test_conflict_cb, &tc) == 0,
                  "move MERGE failed");
        OPS_CHECK(!path_exists(path), "move MERGE must remove the source folder");
        snprintf(path2, sizeof(path2), "%s/dir/sub/child.txt", move_dst);
        OPS_CHECK(file_equals(path2, "mchild") && file_equals(dst, "existing"),
                  "move MERGE content is wrong");

        /* Loop prohibition. */
        snprintf(path, sizeof(path), "%s/loop", root);
        snprintf(path2, sizeof(path2), "%s/loop/child", root);
        OPS_CHECK(funcler_op_mkdir(path) == 0 && funcler_op_mkdir(path2) == 0,
                  "cannot create loop directories");
        OPS_CHECK(funcler_op_move_path(path, path2, NULL, NULL, NULL, NULL) == -EINVAL,
                  "moving a folder into its descendant must fail with -EINVAL");
        OPS_CHECK(path_is_dir(path), "failed loop move must keep the source directory");
    }

    /* cancellation, pause/resume, progress and delete_recursive */
    {
        char cancel_src[PATH_MAX];
        char cancel_dst[PATH_MAX];
        snprintf(cancel_src, sizeof(cancel_src), "%s/cancel_src.txt", root);
        snprintf(cancel_dst, sizeof(cancel_dst), "%s/cancel_dst", root);
        OPS_CHECK(write_file(cancel_src, "cancel") == 0, "cannot create cancel source");
        OPS_CHECK(funcler_op_mkdir(cancel_dst) == 0, "cannot create cancel destination");

        FunclerOpControl control;
        OPS_CHECK(funcler_op_control_init(&control) == 0, "control init failed");
        funcler_op_control_cancel(&control);
        int rc = funcler_op_copy_path(cancel_src, cancel_dst, &control, NULL, NULL, NULL);
        OPS_CHECK(rc == -ECANCELED, "cancelled copy must return -ECANCELED");
        snprintf(path, sizeof(path), "%s/cancel_src.txt", cancel_dst);
        OPS_CHECK(!path_exists(path) && file_equals(cancel_src, "cancel"),
                  "cancelled copy must leave source intact and no destination");

        snprintf(path, sizeof(path), "%s/cancel_move.txt", root);
        OPS_CHECK(write_file(path, "cmove") == 0, "cannot create cancel move source");
        rc = funcler_op_move_path(path, cancel_dst, &control, NULL, NULL, NULL);
        OPS_CHECK(rc == -ECANCELED, "cancelled move must return -ECANCELED");
        snprintf(path2, sizeof(path2), "%s/cancel_move.txt", cancel_dst);
        OPS_CHECK(path_exists(path) && !path_exists(path2),
                  "cancelled move must preserve source and create nothing");
        funcler_op_control_destroy(&control);

        /* Pause via pthread_cond_wait, verify the worker is blocked, then resume. */
        snprintf(src, sizeof(src), "%s/pause_src.txt", root);
        snprintf(dst, sizeof(dst), "%s/pause_dst", root);
        OPS_CHECK(write_file(src, "pause") == 0 && funcler_op_mkdir(dst) == 0,
                  "cannot create pause test files");
        OPS_CHECK(funcler_op_control_init(&control) == 0, "control init failed");
        funcler_op_control_set_paused(&control, true);
        PauseWorker worker;
        memset(&worker, 0, sizeof(worker));
        worker.ctrl = &control;
        worker.src = src;
        worker.dst_dir = dst;
        atomic_init(&worker.done, false);
        pthread_t thread;
        OPS_CHECK(pthread_create(&thread, NULL, pause_worker_main, &worker) == 0,
                  "cannot start paused worker thread");
        struct timespec nap = { 0, 50000000L };
        nanosleep(&nap, NULL);
        bool finished_while_paused = atomic_load(&worker.done);
        funcler_op_control_set_paused(&control, false);
        pthread_join(thread, NULL);
        funcler_op_control_destroy(&control);
        OPS_CHECK(!finished_while_paused, "paused copy must block until resumed");
        OPS_CHECK(worker.rc == 0, "resumed copy failed");
        snprintf(path, sizeof(path), "%s/pause_src.txt", dst);
        OPS_CHECK(file_equals(path, "pause"), "resumed copy content is wrong");

        /* Cancel during delete via progress callback. */
        snprintf(path, sizeof(path), "%s/cancel_del", root);
        snprintf(path2, sizeof(path2), "%s/cancel_del/keep.txt", root);
        OPS_CHECK(funcler_op_mkdir(path) == 0 && write_file(path2, "keep") == 0,
                  "cannot create cancel-delete tree");
        OPS_CHECK(funcler_op_control_init(&control) == 0, "control init failed");
        TestContext ctx;
        memset(&ctx, 0, sizeof(ctx));
        ctx.progress.ctrl = &control;
        ctx.progress.cancel_on_first = true;
        rc = funcler_op_delete_recursive(path, &control, test_progress_cb, &ctx);
        funcler_op_control_destroy(&control);
        OPS_CHECK(rc == -ECANCELED, "cancelled delete must return -ECANCELED");
        OPS_CHECK(ctx.progress.calls > 0, "delete progress callback was not called");
        OPS_CHECK(path_is_dir(path) && file_equals(path2, "keep"),
                  "cancelled delete must leave the tree intact");

        /* delete_recursive: symlink targets outside the tree survive. */
        char keep_dir[PATH_MAX];
        char victim[PATH_MAX];
        snprintf(keep_dir, sizeof(keep_dir), "%s/keep_dir", root);
        snprintf(path, sizeof(path), "%s/keep_dir/target.txt", root);
        OPS_CHECK(funcler_op_mkdir(keep_dir) == 0 && write_file(path, "target") == 0,
                  "cannot create symlink target directory");
        snprintf(victim, sizeof(victim), "%s/victim", root);
        snprintf(path, sizeof(path), "%s/victim/inner", root);
        snprintf(path2, sizeof(path2), "%s/victim/file.txt", root);
        snprintf(path3, sizeof(path3), "%s/victim/inner/deep.txt", root);
        OPS_CHECK(funcler_op_mkdir(victim) == 0 && funcler_op_mkdir(path) == 0 &&
                      write_file(path2, "v") == 0 && write_file(path3, "d") == 0,
                  "cannot create delete tree");
        snprintf(path, sizeof(path), "%s/victim/link_file", root);
        snprintf(path2, sizeof(path2), "%s/victim/link_dir", root);
        OPS_CHECK(symlink("../keep_dir/target.txt", path) == 0 &&
                      symlink("../keep_dir", path2) == 0,
                  "cannot create delete tree symlinks");
        memset(&ctx, 0, sizeof(ctx));
        rc = funcler_op_delete_recursive(victim, NULL, test_progress_cb, &ctx);
        OPS_CHECK(rc == 0, "delete_recursive failed");
        OPS_CHECK(!path_exists(victim), "delete_recursive must remove the tree");
        OPS_CHECK(ctx.progress.calls > 0 && ctx.progress.items_total >= 5, "delete progress totals are wrong");
        snprintf(path, sizeof(path), "%s/keep_dir/target.txt", root);
        OPS_CHECK(file_equals(path, "target") && path_is_dir(keep_dir),
                  "symlink target outside the tree must survive");
    }

    exit_code = 0;

cleanup:
    if (root_created) {
        funcler_op_delete_recursive(root, NULL, NULL, NULL);
    }
    return exit_code;
}

static int run_selftest(void)
{
    int exit_code = 1;
    char dir_template[] = "/tmp/funcler_test_XXXXXX";
    char *dir = mkdtemp(dir_template);
    if (dir == NULL) {
        fprintf(stderr, "selftest: mkdtemp failed: %s\n", strerror(errno));
        return 1;
    }

    bool ok = false;
    FunclerWatcher *watcher = NULL;
    FunclerDirList list;
    FunclerDirList failed;
    memset(&list, 0, sizeof(list));
    memset(&failed, 0, sizeof(failed));
    char paths[TEST_PATH_COUNT][PATH_MAX];
    memset(paths, 0, sizeof(paths));
    uint32_t indices[TEST_PATH_COUNT];
    int rc = 0;
    int ev = 0;

    for (size_t i = 0; i < TEST_PATH_COUNT; i++) {
        SELFTEST_CHECK(make_path(paths[i], sizeof(paths[i]), dir, kTestNames[i]),
                       "temporary path is too long");
    }

    /* Watcher: timeout, create events, delete events, EV_CLEAR. */
    watcher = funcler_watcher_create(dir);
    SELFTEST_CHECK(watcher != NULL, "funcler_watcher_create failed");

    ev = funcler_watcher_wait(watcher, TEST_QUIET_TIMEOUT_MS);
    SELFTEST_CHECK(ev == 0, "watcher must time out while the directory is unchanged");

    SELFTEST_CHECK(write_file(paths[TEST_HIDDEN], "x") == 0, "cannot create .hidden");
    SELFTEST_CHECK(write_file(paths[TEST_ALPHA], "alpha") == 0, "cannot create Alpha.txt");
    SELFTEST_CHECK(write_file(paths[TEST_BETA], "beta!!") == 0, "cannot create beta.log");
    SELFTEST_CHECK(write_file(paths[TEST_NOTES], "notes") == 0, "cannot create notes.txt");
    SELFTEST_CHECK(mkdir(paths[TEST_SUBDIR], 0700) == 0, "cannot create subdir");
    SELFTEST_CHECK(write_file(paths[TEST_FLAGGED], "flagged") == 0, "cannot create flagged.txt");
    SELFTEST_CHECK(chflags(paths[TEST_FLAGGED], UF_HIDDEN) == 0, "cannot set UF_HIDDEN on flagged.txt");
    SELFTEST_CHECK(write_file(paths[TEST_DELETE], "bye") == 0, "cannot create delete-me.tmp");

    ev = funcler_watcher_wait(watcher, TEST_TIMEOUT_MS);
    SELFTEST_CHECK(ev == 1, "watcher must report newly created entries");

    SELFTEST_CHECK(unlink(paths[TEST_DELETE]) == 0, "cannot remove delete-me.tmp");
    ev = funcler_watcher_wait(watcher, TEST_TIMEOUT_MS);
    SELFTEST_CHECK(ev == 1, "watcher must report the deleted file");

    ev = funcler_watcher_wait(watcher, TEST_QUIET_TIMEOUT_MS);
    SELFTEST_CHECK(ev == 0, "watcher event must be cleared after delivery");

    errno = 0;
    FunclerWatcher *missing_watcher = funcler_watcher_create("/nonexistent/funcler-selftest");
    int missing_errno = errno;
    SELFTEST_CHECK(missing_watcher == NULL, "watcher must fail on a missing directory");
    SELFTEST_CHECK(missing_errno == ENOENT, "watcher on a missing directory must fail with ENOENT");
    SELFTEST_CHECK(funcler_watcher_create(NULL) == NULL, "watcher must reject a NULL path");
    SELFTEST_CHECK(funcler_watcher_wait(NULL, 0) == -1, "watcher wait must reject a NULL watcher");

    /* Directory listing: count, names, types, sizes, hidden flags, mtime. */
    rc = funcler_dir_read(dir, &list);
    SELFTEST_CHECK(rc == 0, "funcler_dir_read failed");
    SELFTEST_CHECK(list.count == 6, "unexpected entry count (deleted file must be absent)");
    SELFTEST_CHECK(list.entries != NULL && list.arena != NULL && list.arena_used > 0,
                   "listing buffers must be allocated");

    {
        time_t now = time(NULL);
        for (size_t i = 0; i < list.count; i++) {
            const FunclerEntry *e = &list.entries[i];
            const char *name = funcler_entry_name(&list, e);
            SELFTEST_CHECK(name != NULL, "entry name must be resolvable");
            SELFTEST_CHECK(strlen(name) == (size_t)e->name_len, "entry name length mismatch");
            SELFTEST_CHECK(e->mtime_sec >= (int64_t)now - 300 && e->mtime_sec <= (int64_t)now + 300,
                           "mtime is not close to the current time");
            SELFTEST_CHECK(e->type <= (uint8_t)FUNCLER_ENTRY_OTHER, "unknown entry type");
            SELFTEST_CHECK(e->is_hidden <= 1, "is_hidden must be 0 or 1");
        }
    }
    SELFTEST_CHECK(funcler_entry_name(&list, NULL) == NULL, "NULL entry must yield NULL name");

    {
        const FunclerEntry *e = find_entry(&list, ".hidden");
        SELFTEST_CHECK(e != NULL && e->type == (uint8_t)FUNCLER_ENTRY_FILE &&
                           e->is_hidden == 1 && e->size == 1,
                       ".hidden fields are wrong");
        e = find_entry(&list, "Alpha.txt");
        SELFTEST_CHECK(e != NULL && e->type == (uint8_t)FUNCLER_ENTRY_FILE &&
                           e->is_hidden == 0 && e->size == 5,
                       "Alpha.txt fields are wrong");
        e = find_entry(&list, "beta.log");
        SELFTEST_CHECK(e != NULL && e->type == (uint8_t)FUNCLER_ENTRY_FILE &&
                           e->is_hidden == 0 && e->size == 6,
                       "beta.log fields are wrong");
        e = find_entry(&list, "notes.txt");
        SELFTEST_CHECK(e != NULL && e->type == (uint8_t)FUNCLER_ENTRY_FILE &&
                           e->is_hidden == 0 && e->size == 5,
                       "notes.txt fields are wrong");
        e = find_entry(&list, "flagged.txt");
        SELFTEST_CHECK(e != NULL && e->type == (uint8_t)FUNCLER_ENTRY_FILE &&
                           e->is_hidden == 1 && e->size == 7,
                       "UF_HIDDEN file fields are wrong");
        e = find_entry(&list, "subdir");
        SELFTEST_CHECK(e != NULL && e->type == (uint8_t)FUNCLER_ENTRY_DIR &&
                           e->is_hidden == 0 && e->size == 0,
                       "subdir fields are wrong");
        SELFTEST_CHECK(find_entry(&list, "delete-me.tmp") == NULL, "deleted file must not be listed");
    }

    /* Error paths. */
    memset(&failed, 0xAB, sizeof(failed));
    rc = funcler_dir_read("/nonexistent/funcler-selftest", &failed);
    SELFTEST_CHECK(rc == -ENOENT, "missing directory must return -ENOENT");
    SELFTEST_CHECK(failed.entries == NULL && failed.arena == NULL && failed.count == 0 &&
                       failed.capacity == 0 && failed.arena_used == 0 && failed.arena_cap == 0,
                   "out_list must be zeroed on error");
    funcler_dir_free(&failed);

    memset(&failed, 0xAB, sizeof(failed));
    rc = funcler_dir_read(paths[TEST_ALPHA], &failed);
    SELFTEST_CHECK(rc == -ENOTDIR, "regular file must return -ENOTDIR");
    funcler_dir_free(&failed);

    /* Sorting. */
    funcler_dir_sort(&list, FUNCLER_SORT_NAME, true, true);
    SELFTEST_CHECK(order_equals(&list, kOrderNameAscDirsFirst, 6),
                   "NAME ascending + dirs_first order is wrong");

    funcler_dir_sort(&list, FUNCLER_SORT_NAME, false, true);
    SELFTEST_CHECK(order_equals(&list, kOrderNameDescDirsFirst, 6),
                   "NAME descending + dirs_first order is wrong");

    funcler_dir_sort(&list, FUNCLER_SORT_NAME, true, false);
    SELFTEST_CHECK(order_equals(&list, kOrderNameAsc, 6),
                   "NAME ascending order without dirs_first is wrong");

    funcler_dir_sort(&list, FUNCLER_SORT_SIZE, true, true);
    SELFTEST_CHECK(order_equals(&list, kOrderSizeAscDirsFirst, 6),
                   "SIZE ascending + dirs_first order is wrong");

    funcler_dir_sort(&list, FUNCLER_SORT_SIZE, false, true);
    SELFTEST_CHECK(order_equals(&list, kOrderSizeDescDirsFirst, 6),
                   "SIZE descending + dirs_first order is wrong");

    funcler_dir_sort(&list, FUNCLER_SORT_MTIME, true, true);
    SELFTEST_CHECK(list.count == 6 && list.entries[0].type == (uint8_t)FUNCLER_ENTRY_DIR,
                   "MTIME ascending + dirs_first must keep the directory first");
    for (size_t i = 2; i < list.count; i++) {
        SELFTEST_CHECK(list.entries[i - 1].mtime_sec <= list.entries[i].mtime_sec,
                       "MTIME ascending order is wrong");
    }

    funcler_dir_sort(&list, FUNCLER_SORT_MTIME, false, true);
    SELFTEST_CHECK(list.count == 6 && list.entries[0].type == (uint8_t)FUNCLER_ENTRY_DIR,
                   "MTIME descending + dirs_first must keep the directory first");
    for (size_t i = 2; i < list.count; i++) {
        SELFTEST_CHECK(list.entries[i - 1].mtime_sec >= list.entries[i].mtime_sec,
                       "MTIME descending order is wrong");
    }

    /* Filtering: case-insensitive substring, hidden entries, truncation. */
    funcler_dir_sort(&list, FUNCLER_SORT_NAME, true, true);
    SELFTEST_CHECK(filter_equals(&list, "TXT", false, indices, TEST_PATH_COUNT,
                                 kFilterTxtVisible, 2),
                   "filter must be case-insensitive and skip hidden entries");
    SELFTEST_CHECK(filter_equals(&list, "TXT", true, indices, TEST_PATH_COUNT,
                                 kFilterTxtAll, 3),
                   "filter with show_hidden=true is wrong");
    SELFTEST_CHECK(filter_equals(&list, "HIDDEN", false, indices, TEST_PATH_COUNT, NULL, 0),
                   "filter must exclude dot-hidden entries when show_hidden=false");
    SELFTEST_CHECK(filter_equals(&list, "HIDDEN", true, indices, TEST_PATH_COUNT,
                                 kFilterHidden, 1),
                   "filter must include dot-hidden entries when show_hidden=true");
    SELFTEST_CHECK(filter_equals(&list, "FLAGGED", false, indices, TEST_PATH_COUNT, NULL, 0),
                   "filter must exclude UF_HIDDEN entries when show_hidden=false");
    SELFTEST_CHECK(filter_equals(&list, "FLAGGED", true, indices, TEST_PATH_COUNT,
                                 kFilterFlagged, 1),
                   "filter must include UF_HIDDEN entries when show_hidden=true");
    SELFTEST_CHECK(filter_equals(&list, "", false, indices, TEST_PATH_COUNT,
                                 kFilterAllVisible, 4),
                   "empty query must match all visible entries");
    SELFTEST_CHECK(filter_equals(&list, "", true, indices, TEST_PATH_COUNT, kFilterAll, 6),
                   "empty query must match every entry when show_hidden=true");
    SELFTEST_CHECK(filter_equals(&list, "sUb", true, indices, TEST_PATH_COUNT, kFilterSub, 1),
                   "filter must match a mixed-case query");
    SELFTEST_CHECK(filter_equals(&list, "TXT", true, indices, 1, kFilterTxtVisible, 1),
                   "filter must respect max_indices");
    SELFTEST_CHECK(filter_equals(&list, "zzz", true, indices, TEST_PATH_COUNT, NULL, 0),
                   "filter must return zero for no matches");
    SELFTEST_CHECK(funcler_dir_filter(&list, NULL, true, indices, TEST_PATH_COUNT) == 0,
                   "NULL query must yield zero matches");

    SELFTEST_CHECK(run_ops_selftest(dir) == 0, "operations selftest failed");

    ok = true;

cleanup:
    funcler_dir_free(&list);
    funcler_watcher_destroy(watcher);
    for (size_t i = 0; i < TEST_PATH_COUNT; i++) {
        if (i == (size_t)TEST_SUBDIR) {
            rmdir(paths[i]);
        } else {
            unlink(paths[i]);
        }
    }
    rmdir(dir);

    if (ok) {
        printf("selftest: PASS\n");
        exit_code = 0;
    }
    return exit_code;
}

int main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "selftest") == 0) {
        return run_selftest();
    }
    if (argc == 3 && strcmp(argv[1], "bench") == 0) {
        return run_bench(argv[2]);
    }

    fprintf(stderr, "usage: %s selftest\n", argv[0]);
    fprintf(stderr, "       %s bench <path>\n", argv[0]);
    return 2;
}
