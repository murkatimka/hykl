#include "archive.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <spawn.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#define ARCHIVE_TOOL "/usr/bin/bsdtar"
#define ARCHIVE_INITIAL_ENTRIES 128u
#define ARCHIVE_INITIAL_ARENA 8192u
#define HYKL_ARCHIVE_MAX_ENTRIES 50000u

static unsigned char ascii_lower(unsigned char c)
{
    if (c >= 'A' && c <= 'Z') {
        return (unsigned char)(c - 'A' + 'a');
    }
    return c;
}

static bool suffix_equal_ci(const char *path, const char *suffix)
{
    size_t path_len = strlen(path);
    size_t suffix_len = strlen(suffix);
    if (path_len < suffix_len) {
        return false;
    }
    const char *tail = path + path_len - suffix_len;
    for (size_t i = 0; i < suffix_len; i++) {
        if (ascii_lower((unsigned char)tail[i]) != ascii_lower((unsigned char)suffix[i])) {
            return false;
        }
    }
    return true;
}

bool hykl_archive_is_supported(const char *path)
{
    if (path == NULL) {
        return false;
    }
    static const char *const suffixes[] = {
        ".tar.gz", ".tar.bz2", ".tar.xz", ".zip", ".tar", ".tgz", ".tbz2", ".txz"
    };
    for (size_t i = 0; i < sizeof(suffixes) / sizeof(suffixes[0]); i++) {
        if (suffix_equal_ci(path, suffixes[i])) {
            return true;
        }
    }
    return false;
}

static int archive_entries_reserve(HyklArchiveIndex *index, size_t needed)
{
    if (needed <= index->capacity) {
        return 0;
    }
    size_t capacity = index->capacity > 0 ? index->capacity : ARCHIVE_INITIAL_ENTRIES;
    while (capacity < needed) {
        if (capacity > SIZE_MAX / 2) {
            capacity = needed;
            break;
        }
        capacity *= 2;
    }
    if (capacity > SIZE_MAX / sizeof(*index->entries)) {
        return -ENOMEM;
    }
    HyklArchiveEntry *grown = realloc(index->entries, capacity * sizeof(*index->entries));
    if (grown == NULL) {
        return -ENOMEM;
    }
    index->entries = grown;
    index->capacity = capacity;
    return 0;
}

static int archive_arena_append(HyklArchiveIndex *index, const char *path, size_t length,
                                uint32_t *offset_out)
{
    if (index->arena_used > UINT32_MAX || length > UINT32_MAX
        || index->arena_used > SIZE_MAX - length - 1u) {
        return -EOVERFLOW;
    }
    size_t required = index->arena_used + length + 1u;
    if (required > index->arena_cap) {
        size_t capacity = index->arena_cap > 0 ? index->arena_cap : ARCHIVE_INITIAL_ARENA;
        while (capacity < required) {
            if (capacity > SIZE_MAX / 2) {
                capacity = required;
                break;
            }
            capacity *= 2;
        }
        char *grown = realloc(index->arena, capacity);
        if (grown == NULL) {
            return -ENOMEM;
        }
        index->arena = grown;
        index->arena_cap = capacity;
    }
    *offset_out = (uint32_t)index->arena_used;
    memcpy(index->arena + index->arena_used, path, length);
    index->arena[index->arena_used + length] = '\0';
    index->arena_used = required;
    return 0;
}

static int index_add(HyklArchiveIndex *index, const char *path, size_t length,
                     uint8_t type, uint64_t size, int64_t mtime)
{
    if (length == 0 || length > UINT32_MAX) {
        return length == 0 ? 0 : -ENAMETOOLONG;
    }
    if (index->count >= HYKL_ARCHIVE_MAX_ENTRIES) {
        return -EFBIG;
    }
    int rc = archive_entries_reserve(index, index->count + 1u);
    if (rc != 0) {
        return rc;
    }
    uint32_t offset = 0;
    rc = archive_arena_append(index, path, length, &offset);
    if (rc != 0) {
        return rc;
    }
    const char *base = path + length;
    while (base > path && base[-1] != '/') {
        base--;
    }
    HyklArchiveEntry entry;
    entry.path_offset = offset;
    entry.path_len = (uint32_t)length;
    entry.type = type;
    entry.is_hidden = (uint8_t)(base < path + length && base[0] == '.' ? 1u : 0u);
    entry.size = size;
    entry.mtime_sec = mtime;
    index->entries[index->count++] = entry;
    return 0;
}

const char *hykl_archive_entry_path(const HyklArchiveIndex *index,
                                       const HyklArchiveEntry *entry)
{
    if (index == NULL || entry == NULL || index->arena == NULL
        || entry->path_offset >= index->arena_used
        || entry->path_len >= index->arena_used - entry->path_offset) {
        return NULL;
    }
    return index->arena + entry->path_offset;
}

void hykl_archive_index_free(HyklArchiveIndex *index)
{
    if (index == NULL) {
        return;
    }
    free(index->entries);
    free(index->arena);
    memset(index, 0, sizeof(*index));
}

static int control_wait(HyklOpControl *control)
{
    if (control == NULL) {
        return 0;
    }
    int rc = pthread_mutex_lock(&control->mutex);
    if (rc != 0) {
        return -rc;
    }
    while (control->paused && !control->cancelled) {
        rc = pthread_cond_wait(&control->cond, &control->mutex);
        if (rc != 0) {
            pthread_mutex_unlock(&control->mutex);
            return -rc;
        }
    }
    bool cancelled = control->cancelled;
    pthread_mutex_unlock(&control->mutex);
    return cancelled ? -ECANCELED : 0;
}

static bool path_is_safe_member(const char *path)
{
    if (path == NULL || path[0] == '\0' || path[0] == '/') {
        return false;
    }
    const char *segment = path;
    for (const char *p = path;; p++) {
        if (*p == '/' || *p == '\0') {
            size_t length = (size_t)(p - segment);
            if (length == 2 && segment[0] == '.' && segment[1] == '.') {
                return false;
            }
            if (length == 0) {
                return false;
            }
            if (*p == '\0') {
                break;
            }
            segment = p + 1;
        }
    }
    return true;
}

/* Returns 1 for a safe normalized path, 0 for an unsafe/empty path, or a
   negative errno value if normalization could not be completed. */
static int normalize_member_path(const char *raw, char **out_path, size_t *out_length,
                                 bool directory)
{
    *out_path = NULL;
    *out_length = 0;
    if (raw == NULL || raw[0] == '\0' || raw[0] == '/') {
        return 0;
    }
    size_t raw_len = strlen(raw);
    char *normalized = malloc(raw_len + 1u);
    if (normalized == NULL) {
        return -ENOMEM;
    }
    size_t used = 0;
    const char *cursor = raw;
    while (cursor[0] == '.' && cursor[1] == '/') {
        cursor += 2;
    }
    if (*cursor == '/') {
        free(normalized);
        return 0;
    }
    while (*cursor != '\0') {
        const char *slash = strchr(cursor, '/');
        size_t segment_len = slash != NULL ? (size_t)(slash - cursor) : strlen(cursor);
        if (segment_len == 0 || (segment_len == 1 && cursor[0] == '.')) {
            cursor = slash != NULL ? slash + 1 : cursor + segment_len;
            continue;
        }
        if (segment_len == 2 && cursor[0] == '.' && cursor[1] == '.') {
            free(normalized);
            return 0;
        }
        if (used > 0) {
            normalized[used++] = '/';
        }
        memcpy(normalized + used, cursor, segment_len);
        used += segment_len;
        if (slash == NULL) {
            break;
        }
        cursor = slash + 1;
    }
    if (directory && used > 0 && normalized[used - 1] == '/') {
        used--;
    }
    if (used == 0) {
        free(normalized);
        return 0;
    }
    normalized[used] = '\0';
    if (!path_is_safe_member(normalized)) {
        free(normalized);
        return 0;
    }
    *out_path = normalized;
    *out_length = used;
    return 1;
}

static bool parse_u64(const char *text, uint64_t *value_out)
{
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    uint64_t value = 0;
    for (const unsigned char *p = (const unsigned char *)text; *p != '\0'; p++) {
        if (*p < '0' || *p > '9') {
            return false;
        }
        unsigned digit = (unsigned)(*p - '0');
        if (value > (UINT64_MAX - digit) / 10u) {
            return false;
        }
        value = value * 10u + digit;
    }
    *value_out = value;
    return true;
}

static int month_number(const char *month)
{
    static const char *const months[] = {
        "jan", "feb", "mar", "apr", "may", "jun",
        "jul", "aug", "sep", "oct", "nov", "dec"
    };
    if (month == NULL || strlen(month) != 3) {
        return -1;
    }
    for (int i = 0; i < 12; i++) {
        if (ascii_lower((unsigned char)month[0]) == (unsigned char)months[i][0]
            && ascii_lower((unsigned char)month[1]) == (unsigned char)months[i][1]
            && ascii_lower((unsigned char)month[2]) == (unsigned char)months[i][2]) {
            return i;
        }
    }
    return -1;
}

static int64_t parse_listing_time(const char *month, const char *day_text, const char *clock_or_year)
{
    int mon = month_number(month);
    uint64_t day = 0;
    if (mon < 0 || !parse_u64(day_text, &day) || day < 1 || day > 31) {
        return 0;
    }
    struct tm tm_value;
    memset(&tm_value, 0, sizeof(tm_value));
    tm_value.tm_mon = mon;
    tm_value.tm_mday = (int)day;
    tm_value.tm_isdst = -1;
    uint64_t year = 0;
    if (strchr(clock_or_year, ':') == NULL) {
        if (!parse_u64(clock_or_year, &year) || year < 1900 || year > 9999) {
            return 0;
        }
        tm_value.tm_year = (int)year - 1900;
    } else {
        unsigned hour = 0;
        unsigned minute = 0;
        int consumed = 0;
        if (sscanf(clock_or_year, "%u:%u%n", &hour, &minute, &consumed) != 2
            || hour > 23 || minute > 59) {
            return 0;
        }
        if (clock_or_year[consumed] == ':') {
            unsigned second = 0;
            int consumed2 = 0;
            if (sscanf(clock_or_year + consumed + 1, "%u%n", &second, &consumed2) != 1
                || second > 59 || clock_or_year[consumed + 1 + consumed2] != '\0') {
                return 0;
            }
        } else if (clock_or_year[consumed] != '\0') {
            return 0;
        }
        time_t now = time(NULL);
        struct tm now_tm;
        if (now == (time_t)-1 || localtime_r(&now, &now_tm) == NULL) {
            return 0;
        }
        tm_value.tm_year = now_tm.tm_year;
        tm_value.tm_hour = (int)hour;
        tm_value.tm_min = (int)minute;
        /* Listings without a year conventionally refer to the nearest past date. */
        struct tm candidate = tm_value;
        time_t candidate_time = mktime(&candidate);
        if (candidate_time == (time_t)-1) {
            return 0;
        }
        if (candidate_time > now + 24 * 60 * 60) {
            tm_value.tm_year--;
        }
    }
    time_t result = mktime(&tm_value);
    return result == (time_t)-1 ? 0 : (int64_t)result;
}

static int parse_listing_line(HyklArchiveIndex *index, char *line)
{
    char *fields[16];
    size_t field_count = 0;
    size_t month_index = SIZE_MAX;
    char *cursor = line;
    for (;;) {
        while (*cursor == ' ' || *cursor == '\t') {
            cursor++;
        }
        if (*cursor == '\0' || *cursor == '\n' || *cursor == '\r') {
            break;
        }
        if (field_count >= sizeof(fields) / sizeof(fields[0])) {
            return 0;
        }
        char *start = cursor;
        fields[field_count++] = start;
        while (*cursor != '\0' && *cursor != ' ' && *cursor != '\t'
               && *cursor != '\n' && *cursor != '\r') {
            cursor++;
        }
        if (*cursor != '\0') {
            *cursor++ = '\0';
        }
        if (field_count >= 5 && month_number(start) >= 0) {
            month_index = field_count - 1;
            for (size_t extra = 0; extra < 2; extra++) {
                while (*cursor == ' ' || *cursor == '\t') {
                    cursor++;
                }
                if (*cursor == '\0' || *cursor == '\n' || *cursor == '\r') {
                    break;
                }
                if (field_count >= sizeof(fields) / sizeof(fields[0])) {
                    return 0;
                }
                char *token = cursor;
                fields[field_count++] = token;
                while (*cursor != '\0' && *cursor != ' ' && *cursor != '\t'
                       && *cursor != '\n' && *cursor != '\r') {
                    cursor++;
                }
                if (*cursor != '\0') {
                    *cursor++ = '\0';
                }
            }
            break;
        }
    }
    if (month_index == SIZE_MAX || field_count < month_index + 3) {
        return 0;
    }
    while (*cursor == ' ' || *cursor == '\t') {
        cursor++;
    }
    char *name = cursor;
    size_t name_len = strcspn(name, "\r\n");
    name[name_len] = '\0';
    if (name_len == 0 || fields[0][0] == '\0') {
        return 0;
    }

    uint8_t type = HYKL_ENTRY_FILE;
    bool is_directory = fields[0][0] == 'd';
    if (is_directory) {
        type = HYKL_ENTRY_DIR;
    } else if (fields[0][0] == 'l') {
        type = HYKL_ENTRY_SYMLINK;
        char *arrow = NULL;
        for (char *candidate = name; (candidate = strstr(candidate, " -> ")) != NULL; candidate++) {
            arrow = candidate;
        }
        if (arrow != NULL) {
            *arrow = '\0';
            name_len = (size_t)(arrow - name);
        }
    }
    if (is_directory && name_len > 0 && name[name_len - 1] == '/') {
        name[--name_len] = '\0';
    }

    uint64_t size = 0;
    if (type != HYKL_ENTRY_DIR && !parse_u64(fields[month_index - 1], &size)) {
        size = 0;
    }
    int64_t mtime = parse_listing_time(fields[month_index], fields[month_index + 1],
                                       fields[month_index + 2]);
    char *normalized = NULL;
    size_t normalized_len = 0;
    int safe = normalize_member_path(name, &normalized, &normalized_len, is_directory);
    if (safe <= 0) {
        return safe < 0 ? safe : 0;
    }
    int rc = index_add(index, normalized, normalized_len, type, size, mtime);
    free(normalized);
    return rc;
}

static int make_absolute_path(const char *path, char **out)
{
    if (path == NULL || path[0] == '\0') {
        return -EINVAL;
    }
    char *resolved = realpath(path, NULL);
    if (resolved == NULL) {
        return -errno;
    }
    *out = resolved;
    return 0;
}

typedef struct {
    HyklOpControl *control;
    pid_t pid;
    atomic_bool finished;
    atomic_bool cancelled;
} ArchiveChildWatch;

static void *archive_child_cancel_watch(void *opaque)
{
    ArchiveChildWatch *watch = opaque;
    HyklOpControl *control = watch->control;
    if (pthread_mutex_lock(&control->mutex) != 0) {
        return NULL;
    }
    int wait_rc = 0;
    while (!control->cancelled && !atomic_load_explicit(&watch->finished, memory_order_acquire)
           && wait_rc == 0) {
        wait_rc = pthread_cond_wait(&control->cond, &control->mutex);
    }
    bool cancelled = control->cancelled;
    pthread_mutex_unlock(&control->mutex);
    if (cancelled) {
        atomic_store_explicit(&watch->cancelled, true, memory_order_release);
        (void)kill(watch->pid, SIGTERM);
    }
    return NULL;
}

static void archive_child_watch_finish(ArchiveChildWatch *watch, pthread_t thread)
{
    if (watch == NULL) {
        return;
    }
    atomic_store_explicit(&watch->finished, true, memory_order_release);
    pthread_mutex_lock(&watch->control->mutex);
    pthread_cond_broadcast(&watch->control->cond);
    pthread_mutex_unlock(&watch->control->mutex);
    (void)pthread_join(thread, NULL);
}

static int spawn_with_pipe(char *const argv[], HyklOpControl *control,
                           HyklArchiveIndex *index, const char *member,
                           const char *destination, char *out_path, size_t out_cap)
{
    int pipe_fds[2];
    if (pipe(pipe_fds) != 0) {
        return -errno;
    }
    posix_spawn_file_actions_t actions;
    int spawn_rc = posix_spawn_file_actions_init(&actions);
    if (spawn_rc != 0) {
        close(pipe_fds[0]);
        close(pipe_fds[1]);
        return -spawn_rc;
    }
    spawn_rc = posix_spawn_file_actions_adddup2(&actions, pipe_fds[1], STDOUT_FILENO);
    if (spawn_rc == 0) {
        spawn_rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[0]);
    }
    if (spawn_rc == 0) {
        spawn_rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[1]);
    }
    pid_t pid = -1;
    if (spawn_rc == 0) {
        char *archive_envp[] = { "LC_ALL=C", NULL };
        spawn_rc = posix_spawn(&pid, ARCHIVE_TOOL, &actions, NULL, argv, archive_envp);
    }
    posix_spawn_file_actions_destroy(&actions);
    close(pipe_fds[1]);
    if (spawn_rc != 0) {
        close(pipe_fds[0]);
        return -spawn_rc;
    }

    pthread_t cancel_thread;
    ArchiveChildWatch watch;
    ArchiveChildWatch *watch_ptr = NULL;
    if (control != NULL) {
        watch.control = control;
        watch.pid = pid;
        atomic_init(&watch.finished, false);
        atomic_init(&watch.cancelled, false);
        int thread_rc = pthread_create(&cancel_thread, NULL, archive_child_cancel_watch, &watch);
        if (thread_rc != 0) {
            close(pipe_fds[0]);
            (void)kill(pid, SIGTERM);
            int wait_status = 0;
            while (waitpid(pid, &wait_status, 0) < 0 && errno == EINTR) {
            }
            return -thread_rc;
        }
        watch_ptr = &watch;
    }

    int result = 0;
    char *line = NULL;
    size_t line_cap = 0;
    size_t line_len = 0;
    char buffer[8192];
    bool cancelled = false;
    for (;;) {
        int wait_rc = control_wait(control);
        if (wait_rc == -ECANCELED) {
            cancelled = true;
            (void)kill(pid, SIGTERM);
            result = -ECANCELED;
            break;
        }
        if (wait_rc != 0) {
            result = wait_rc;
            (void)kill(pid, SIGTERM);
            break;
        }
        ssize_t amount = read(pipe_fds[0], buffer, sizeof(buffer));
        if (amount < 0) {
            if (errno == EINTR) {
                continue;
            }
            result = -errno;
            (void)kill(pid, SIGTERM);
            break;
        }
        if (amount == 0) {
            break;
        }
        for (ssize_t i = 0; i < amount; i++) {
            if (line_len + 1u >= line_cap) {
                size_t next = line_cap > 0 ? line_cap * 2u : 512u;
                if (next <= line_cap) {
                    result = -ENOMEM;
                    break;
                }
                char *grown = realloc(line, next);
                if (grown == NULL) {
                    result = -ENOMEM;
                    break;
                }
                line = grown;
                line_cap = next;
            }
            if (buffer[i] == '\n') {
                line[line_len] = '\0';
                int parse_rc = index != NULL ? parse_listing_line(index, line) : 0;
                line_len = 0;
                if (parse_rc != 0) {
                    result = parse_rc;
                    break;
                }
            } else {
                line[line_len++] = buffer[i];
            }
        }
        if (result != 0) {
            (void)kill(pid, SIGTERM);
            break;
        }
    }
    if (result == 0 && line_len > 0) {
        line[line_len] = '\0';
        result = index != NULL ? parse_listing_line(index, line) : 0;
    }
    free(line);
    close(pipe_fds[0]);

    int status = 0;
    pid_t waited;
    do {
        waited = waitpid(pid, &status, 0);
    } while (waited < 0 && errno == EINTR);
    if (watch_ptr != NULL) {
        archive_child_watch_finish(watch_ptr, cancel_thread);
        if (atomic_load_explicit(&watch.cancelled, memory_order_acquire)) {
            result = -ECANCELED;
        }
    }
    if (result == 0 && waited < 0) {
        result = -errno;
    }
    if (result == 0 && (!WIFEXITED(status) || WEXITSTATUS(status) != 0)) {
        result = -EIO;
    }
    if (cancelled) {
        return -ECANCELED;
    }
    if (result == 0 && member != NULL && destination != NULL && out_path != NULL) {
        size_t dst_len = strlen(destination);
        size_t member_len = strlen(member);
        bool slash = dst_len > 0 && destination[dst_len - 1] != '/';
        if (dst_len > SIZE_MAX - member_len - (slash ? 2u : 1u)) {
            return -ENAMETOOLONG;
        }
        size_t required = dst_len + (slash ? 1u : 0u) + member_len + 1u;
        if (required > out_cap) {
            return -ENAMETOOLONG;
        }
        memcpy(out_path, destination, dst_len);
        size_t at = dst_len;
        if (slash) {
            out_path[at++] = '/';
        }
        memcpy(out_path + at, member, member_len + 1u);
    }
    return result;
}

int hykl_archive_index_read(const char *archive_path, HyklOpControl *ctrl,
                               HyklArchiveIndex *out_index)
{
    if (out_index == NULL) {
        return -EINVAL;
    }
    memset(out_index, 0, sizeof(*out_index));
    char *absolute = NULL;
    int rc = make_absolute_path(archive_path, &absolute);
    if (rc != 0) {
        return rc;
    }
    char *argv[] = { (char *)ARCHIVE_TOOL, "-tvf", absolute, NULL };
    rc = spawn_with_pipe(argv, ctrl, out_index, NULL, NULL, NULL, 0);
    free(absolute);
    if (rc != 0) {
        hykl_archive_index_free(out_index);
    }
    return rc;
}

static int dir_entries_reserve(HyklDirList *list, size_t needed)
{
    if (needed <= list->capacity) {
        return 0;
    }
    size_t capacity = list->capacity > 0 ? list->capacity : ARCHIVE_INITIAL_ENTRIES;
    while (capacity < needed) {
        if (capacity > SIZE_MAX / 2u) {
            capacity = needed;
            break;
        }
        capacity *= 2u;
    }
    if (capacity > SIZE_MAX / sizeof(*list->entries)) {
        return -ENOMEM;
    }
    HyklEntry *grown = realloc(list->entries, capacity * sizeof(*list->entries));
    if (grown == NULL) {
        return -ENOMEM;
    }
    list->entries = grown;
    list->capacity = capacity;
    return 0;
}

static int dir_arena_append(HyklDirList *list, const char *name, size_t length,
                            uint32_t *offset_out)
{
    if (length > UINT16_MAX || list->arena_used > UINT32_MAX
        || list->arena_used > SIZE_MAX - length - 1u) {
        return -ENAMETOOLONG;
    }
    size_t required = list->arena_used + length + 1u;
    if (required > list->arena_cap) {
        size_t capacity = list->arena_cap > 0 ? list->arena_cap : ARCHIVE_INITIAL_ARENA;
        while (capacity < required) {
            if (capacity > SIZE_MAX / 2u) {
                capacity = required;
                break;
            }
            capacity *= 2u;
        }
        char *grown = realloc(list->arena, capacity);
        if (grown == NULL) {
            return -ENOMEM;
        }
        list->arena = grown;
        list->arena_cap = capacity;
    }
    *offset_out = (uint32_t)list->arena_used;
    memcpy(list->arena + list->arena_used, name, length);
    list->arena[list->arena_used + length] = '\0';
    list->arena_used = required;
    return 0;
}

static ssize_t dir_find_name(const HyklDirList *list, const char *name, size_t length)
{
    for (size_t i = 0; i < list->count; i++) {
        const HyklEntry *entry = &list->entries[i];
        if ((size_t)entry->name_len == length
            && memcmp(list->arena + entry->name_offset, name, length) == 0) {
            return (ssize_t)i;
        }
    }
    return -1;
}

static int dir_add(HyklDirList *list, const char *name, size_t length, uint8_t type,
                   uint64_t size, int64_t mtime, bool replace)
{
    ssize_t found = dir_find_name(list, name, length);
    if (found >= 0) {
        if (replace) {
            HyklEntry *entry = &list->entries[(size_t)found];
            entry->type = type;
            entry->size = size;
            entry->mtime_sec = mtime;
        }
        return 0;
    }
    int rc = dir_entries_reserve(list, list->count + 1u);
    if (rc != 0) {
        return rc;
    }
    uint32_t offset = 0;
    rc = dir_arena_append(list, name, length, &offset);
    if (rc != 0) {
        return rc;
    }
    HyklEntry entry;
    entry.name_offset = offset;
    entry.name_len = (uint16_t)length;
    entry.type = type;
    entry.is_hidden = (uint8_t)(name[0] == '.' ? 1u : 0u);
    entry.size = type == HYKL_ENTRY_FILE ? size : 0;
    entry.mtime_sec = mtime;
    list->entries[list->count++] = entry;
    return 0;
}

static bool directory_path_valid(const char *path)
{
    if (path == NULL || path[0] == '/') {
        return false;
    }
    if (path[0] == '\0') {
        return true;
    }
    size_t length = strlen(path);
    if (path[length - 1] == '/') {
        return false;
    }
    return path_is_safe_member(path);
}

static bool path_has_prefix(const char *path, size_t path_len, const char *prefix,
                            size_t prefix_len)
{
    return path_len > prefix_len && memcmp(path, prefix, prefix_len) == 0
        && path[prefix_len] == '/';
}

int hykl_archive_list_dir(const HyklArchiveIndex *index, const char *inner_dir,
                             HyklDirList *out_list)
{
    if (out_list == NULL) {
        return -EINVAL;
    }
    memset(out_list, 0, sizeof(*out_list));
    if (index == NULL || !directory_path_valid(inner_dir)) {
        return -EINVAL;
    }
    size_t prefix_len = strlen(inner_dir);
    for (size_t i = 0; i < index->count; i++) {
        const HyklArchiveEntry *archive_entry = &index->entries[i];
        const char *path = hykl_archive_entry_path(index, archive_entry);
        if (path == NULL) {
            hykl_dir_free(out_list);
            return -EIO;
        }
        size_t path_len = archive_entry->path_len;
        const char *remainder = path;
        size_t remainder_len = path_len;
        if (prefix_len > 0) {
            if (path_len == prefix_len && memcmp(path, inner_dir, prefix_len) == 0) {
                continue;
            }
            if (!path_has_prefix(path, path_len, inner_dir, prefix_len)) {
                continue;
            }
            remainder = path + prefix_len + 1u;
            remainder_len = path_len - prefix_len - 1u;
        }
        if (remainder_len == 0) {
            continue;
        }
        const char *slash = memchr(remainder, '/', remainder_len);
        size_t child_len = slash != NULL ? (size_t)(slash - remainder) : remainder_len;
        bool synthetic_dir = slash != NULL || archive_entry->type == HYKL_ENTRY_DIR;
        uint8_t type = synthetic_dir ? HYKL_ENTRY_DIR : archive_entry->type;
        int rc = dir_add(out_list, remainder, child_len, type,
                         synthetic_dir ? 0 : archive_entry->size,
                         synthetic_dir ? 0 : archive_entry->mtime_sec,
                         !synthetic_dir || slash == NULL);
        if (rc != 0) {
            hykl_dir_free(out_list);
            return rc;
        }
    }
    return 0;
}

static int check_extract_destination(const char *destination, const char *member)
{
    size_t destination_len = strlen(destination);
    size_t member_len = strlen(member);
    if (destination_len > SIZE_MAX - member_len - 2u) {
        return -ENAMETOOLONG;
    }
    char *candidate = malloc(destination_len + member_len + 2u);
    if (candidate == NULL) {
        return -ENOMEM;
    }
    memcpy(candidate, destination, destination_len);
    size_t used = destination_len;
    if (used == 0 || candidate[used - 1] != '/') {
        candidate[used++] = '/';
    }
    const char *segment = member;
    int result = 0;
    for (const char *p = member;; p++) {
        if (*p != '/' && *p != '\0') {
            continue;
        }
        size_t segment_len = (size_t)(p - segment);
        memcpy(candidate + used, segment, segment_len);
        used += segment_len;
        candidate[used] = '\0';
        bool final = *p == '\0';
        struct stat st;
        if (lstat(candidate, &st) == 0) {
            if (final) {
                result = -EEXIST;
                break;
            }
            if (!S_ISDIR(st.st_mode) || S_ISLNK(st.st_mode)) {
                result = -EPERM;
                break;
            }
        } else if (errno != ENOENT) {
            result = -errno;
            break;
        }
        if (final) {
            break;
        }
        candidate[used++] = '/';
        segment = p + 1;
    }
    free(candidate);
    return result;
}

int hykl_archive_extract_member(const char *archive_path, const char *member_path,
                                   const char *dst_dir, HyklOpControl *ctrl,
                                   char *out_extracted_path, size_t out_cap)
{
    if (out_extracted_path != NULL && out_cap > 0) {
        out_extracted_path[0] = '\0';
    }
    if (archive_path == NULL || dst_dir == NULL || !path_is_safe_member(member_path)) {
        return -EINVAL;
    }
    if (out_extracted_path != NULL && out_cap == 0) {
        return -EINVAL;
    }
    int wait_rc = control_wait(ctrl);
    if (wait_rc != 0) {
        return wait_rc;
    }
    char *absolute_archive = NULL;
    int rc = make_absolute_path(archive_path, &absolute_archive);
    if (rc != 0) {
        return rc;
    }
    char *absolute_destination = realpath(dst_dir, NULL);
    if (absolute_destination == NULL) {
        rc = -errno;
        free(absolute_archive);
        return rc;
    }
    rc = check_extract_destination(absolute_destination, member_path);
    if (rc == 0 && out_extracted_path != NULL) {
        size_t destination_len = strlen(absolute_destination);
        size_t member_len = strlen(member_path);
        bool slash = destination_len > 0 && absolute_destination[destination_len - 1] != '/';
        if (destination_len > SIZE_MAX - member_len - (slash ? 2u : 1u)) {
            rc = -ENAMETOOLONG;
        } else {
            size_t required = destination_len + (slash ? 1u : 0u) + member_len + 1u;
            if (required > out_cap) {
                rc = -ENAMETOOLONG;
            }
        }
    }
    if (rc != 0) {
        free(absolute_archive);
        free(absolute_destination);
        return rc;
    }
    char *argv[] = { (char *)ARCHIVE_TOOL, "-xf", absolute_archive, "-C",
                     absolute_destination, "--", (char *)member_path, NULL };
    rc = spawn_with_pipe(argv, ctrl, NULL, member_path, absolute_destination,
                         out_extracted_path, out_cap);
    free(absolute_archive);
    free(absolute_destination);
    return rc;
}
