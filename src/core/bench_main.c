#include "vfs.h"
#include "watcher.h"

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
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
