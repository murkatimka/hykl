#include "power.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <regex.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/stat.h>
#include <unistd.h>

static char *power_strdup(const char *s)
{
    if (s == NULL) {
        return NULL;
    }
    size_t len = strlen(s);
    char *copy = malloc(len + 1);
    if (copy != NULL) {
        memcpy(copy, s, len + 1);
    }
    return copy;
}

static char *power_join_path(const char *dir, const char *name)
{
    if (dir == NULL || name == NULL) {
        return NULL;
    }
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

static unsigned char ascii_lower(unsigned char c)
{
    if (c >= 'A' && c <= 'Z') {
        return (unsigned char)(c - 'A' + 'a');
    }
    return c;
}

static unsigned char ascii_upper(unsigned char c)
{
    if (c >= 'a' && c <= 'z') {
        return (unsigned char)(c - 'a' + 'A');
    }
    return c;
}

/* ---- directory size ----------------------------------------------------- */

typedef struct {
    FunclerOpControl *ctrl;
    uint64_t logical;
    uint64_t disk;
    uint64_t items;
    uint64_t dirs;
} DirSizeState;

static int dir_size_walk(const char *path, DirSizeState *state, bool is_root)
{
    int wait_rc = control_wait(state->ctrl);
    if (wait_rc != 0) {
        return wait_rc;
    }
    DIR *d = opendir(path);
    if (d == NULL) {
        int err = errno;
        if (!is_root && (err == EACCES || err == EPERM)) {
            return 0;
        }
        return -err;
    }
    state->dirs++;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) {
            continue;
        }
        wait_rc = control_wait(state->ctrl);
        if (wait_rc != 0) {
            closedir(d);
            return wait_rc;
        }
        char *child = power_join_path(path, de->d_name);
        if (child == NULL) {
            closedir(d);
            return -ENOMEM;
        }
        struct stat st;
        if (lstat(child, &st) != 0) {
            int err = errno;
            free(child);
            if (err == ENOENT || err == EACCES || err == EPERM) {
                continue;
            }
            closedir(d);
            return -err;
        }
        if (S_ISDIR(st.st_mode)) {
            int rc = dir_size_walk(child, state, false);
            free(child);
            if (rc == -EACCES || rc == -EPERM) {
                /* Unreadable nested directory: skip it. */
                continue;
            }
            if (rc != 0) {
                closedir(d);
                return rc;
            }
        } else {
            state->items++;
            if (S_ISREG(st.st_mode)) {
                state->logical += (uint64_t)st.st_size;
            }
            state->disk += (uint64_t)st.st_blocks * 512ULL;
            free(child);
        }
    }
    closedir(d);
    return 0;
}

int funcler_op_dir_size(const char *path, FunclerOpControl *ctrl,
                        uint64_t *out_logical_bytes, uint64_t *out_disk_bytes,
                        uint64_t *out_items, uint64_t *out_dirs)
{
    if (path == NULL || path[0] == '\0') {
        return -EINVAL;
    }
    struct stat root_st;
    if (lstat(path, &root_st) != 0) {
        return -errno;
    }
    if (!S_ISDIR(root_st.st_mode)) {
        return -ENOTDIR;
    }
    DirSizeState state;
    memset(&state, 0, sizeof(state));
    state.ctrl = ctrl;
    int rc = dir_size_walk(path, &state, true);
    if (rc != 0) {
        return rc;
    }
    if (out_logical_bytes != NULL) {
        *out_logical_bytes = state.logical;
    }
    if (out_disk_bytes != NULL) {
        *out_disk_bytes = state.disk;
    }
    if (out_items != NULL) {
        *out_items = state.items;
    }
    if (out_dirs != NULL) {
        *out_dirs = state.dirs;
    }
    return 0;
}

/* ---- directory comparison ----------------------------------------------- */

typedef struct {
    const FunclerDirList *list;
} CompareSortContext;

static int compare_name_ci_cs(const char *a, size_t a_len, const char *b, size_t b_len)
{
    size_t min_len = a_len < b_len ? a_len : b_len;
    for (size_t i = 0; i < min_len; i++) {
        unsigned char ca = ascii_lower((unsigned char)a[i]);
        unsigned char cb = ascii_lower((unsigned char)b[i]);
        if (ca != cb) {
            return ca < cb ? -1 : 1;
        }
    }
    if (a_len != b_len) {
        return a_len < b_len ? -1 : 1;
    }
    for (size_t i = 0; i < min_len; i++) {
        unsigned char ca = (unsigned char)a[i];
        unsigned char cb = (unsigned char)b[i];
        if (ca != cb) {
            return ca < cb ? -1 : 1;
        }
    }
    return 0;
}

static int compare_indices(void *ctx_ptr, const void *a_ptr, const void *b_ptr)
{
    const FunclerDirList *list = ((const CompareSortContext *)ctx_ptr)->list;
    size_t ia = *(const size_t *)a_ptr;
    size_t ib = *(const size_t *)b_ptr;
    const FunclerEntry *ea = &list->entries[ia];
    const FunclerEntry *eb = &list->entries[ib];
    const char *na = funcler_entry_name(list, ea);
    const char *nb = funcler_entry_name(list, eb);
    if (na == NULL) {
        na = "";
    }
    if (nb == NULL) {
        nb = "";
    }
    int cmp = compare_name_ci_cs(na, (size_t)ea->name_len, nb, (size_t)eb->name_len);
    if (cmp != 0) {
        return cmp;
    }
    if (ia < ib) {
        return -1;
    }
    if (ia > ib) {
        return 1;
    }
    return 0;
}

int funcler_dir_compare(const FunclerDirList *left, const FunclerDirList *right,
                        FunclerDiffStatus *out_left, FunclerDiffStatus *out_right)
{
    if (left == NULL || right == NULL) {
        return -EINVAL;
    }
    if ((left->count > 0 && out_left == NULL) || (right->count > 0 && out_right == NULL)) {
        return -EINVAL;
    }
    for (size_t i = 0; i < left->count; i++) {
        out_left[i] = FUNCLER_DIFF_ONLY_HERE;
    }
    for (size_t i = 0; i < right->count; i++) {
        out_right[i] = FUNCLER_DIFF_ONLY_HERE;
    }
    if (left->count == 0 || right->count == 0) {
        return 0;
    }
    size_t *left_idx = malloc(left->count * sizeof(size_t));
    size_t *right_idx = malloc(right->count * sizeof(size_t));
    if (left_idx == NULL || right_idx == NULL) {
        free(left_idx);
        free(right_idx);
        return -ENOMEM;
    }
    for (size_t i = 0; i < left->count; i++) {
        left_idx[i] = i;
    }
    for (size_t i = 0; i < right->count; i++) {
        right_idx[i] = i;
    }
    CompareSortContext left_ctx = { left };
    CompareSortContext right_ctx = { right };
    qsort_r(left_idx, left->count, sizeof(size_t), &left_ctx, compare_indices);
    qsort_r(right_idx, right->count, sizeof(size_t), &right_ctx, compare_indices);

    size_t li = 0;
    size_t ri = 0;
    while (li < left->count && ri < right->count) {
        size_t il = left_idx[li];
        size_t ir = right_idx[ri];
        const FunclerEntry *el = &left->entries[il];
        const FunclerEntry *er = &right->entries[ir];
        const char *nl = funcler_entry_name(left, el);
        const char *nr = funcler_entry_name(right, er);
        if (nl == NULL) {
            nl = "";
        }
        if (nr == NULL) {
            nr = "";
        }
        int cmp = compare_name_ci_cs(nl, (size_t)el->name_len, nr, (size_t)er->name_len);
        if (cmp < 0) {
            li++;
            continue;
        }
        if (cmp > 0) {
            ri++;
            continue;
        }
        if (el->size != er->size) {
            out_left[il] = FUNCLER_DIFF_DIFF_SIZE;
            out_right[ir] = FUNCLER_DIFF_DIFF_SIZE;
        } else if (el->mtime_sec > er->mtime_sec) {
            out_left[il] = FUNCLER_DIFF_NEWER;
            out_right[ir] = FUNCLER_DIFF_OLDER;
        } else if (el->mtime_sec < er->mtime_sec) {
            out_left[il] = FUNCLER_DIFF_OLDER;
            out_right[ir] = FUNCLER_DIFF_NEWER;
        } else {
            out_left[il] = FUNCLER_DIFF_SAME;
            out_right[ir] = FUNCLER_DIFF_SAME;
        }
        li++;
        ri++;
    }
    free(left_idx);
    free(right_idx);
    return 0;
}

/* ---- batch rename ------------------------------------------------------- */

static bool append_bytes(char **buf, size_t *len, size_t *cap, const char *data, size_t n)
{
    if (*len + n + 1 > *cap) {
        size_t new_cap = *cap == 0 ? 64 : *cap;
        while (new_cap < *len + n + 1) {
            if (new_cap > SIZE_MAX / 2) {
                return false;
            }
            new_cap *= 2;
        }
        char *grown = realloc(*buf, new_cap);
        if (grown == NULL) {
            return false;
        }
        *buf = grown;
        *cap = new_cap;
    }
    memcpy(*buf + *len, data, n);
    *len += n;
    (*buf)[*len] = '\0';
    return true;
}

static char *replace_literal(const char *name, const char *find, const char *replace)
{
    if (find == NULL || find[0] == '\0') {
        return power_strdup(name);
    }
    if (replace == NULL) {
        replace = "";
    }
    size_t name_len = strlen(name);
    size_t find_len = strlen(find);
    size_t repl_len = strlen(replace);
    char *out = NULL;
    size_t out_len = 0;
    size_t out_cap = 0;
    size_t pos = 0;
    while (pos <= name_len) {
        const char *hit = NULL;
        if (pos + find_len <= name_len) {
            hit = strstr(name + pos, find);
        }
        if (hit == NULL) {
            if (!append_bytes(&out, &out_len, &out_cap, name + pos, name_len - pos)) {
                free(out);
                return NULL;
            }
            break;
        }
        size_t hit_pos = (size_t)(hit - name);
        if (!append_bytes(&out, &out_len, &out_cap, name + pos, hit_pos - pos) ||
            !append_bytes(&out, &out_len, &out_cap, replace, repl_len)) {
            free(out);
            return NULL;
        }
        pos = hit_pos + find_len;
    }
    if (out == NULL) {
        return power_strdup("");
    }
    return out;
}

static char *replace_regex(const char *name, regex_t *regex, const char *replace)
{
    if (replace == NULL) {
        replace = "";
    }
    regmatch_t matches[10];
    int rc = regexec(regex, name, 10, matches, 0);
    if (rc != 0) {
        return power_strdup(name);
    }
    size_t start = matches[0].rm_so >= 0 ? (size_t)matches[0].rm_so : 0;
    size_t end = matches[0].rm_eo >= 0 ? (size_t)matches[0].rm_eo : start;
    char *out = NULL;
    size_t out_len = 0;
    size_t out_cap = 0;
    if (!append_bytes(&out, &out_len, &out_cap, name, start)) {
        free(out);
        return NULL;
    }
    size_t repl_len = strlen(replace);
    size_t i = 0;
    while (i < repl_len) {
        char c = replace[i];
        if (c == '&') {
            if (!append_bytes(&out, &out_len, &out_cap, name + start, end - start)) {
                free(out);
                return NULL;
            }
            i++;
        } else if (c == '\\' && i + 1 < repl_len) {
            char next = replace[i + 1];
            if (next >= '0' && next <= '9') {
                int group = next - '0';
                if (group < 10 && matches[group].rm_so >= 0 && matches[group].rm_eo >= matches[group].rm_so) {
                    size_t gs = (size_t)matches[group].rm_so;
                    size_t ge = (size_t)matches[group].rm_eo;
                    if (!append_bytes(&out, &out_len, &out_cap, name + gs, ge - gs)) {
                        free(out);
                        return NULL;
                    }
                }
                i += 2;
            } else if (next == '\\' || next == '&') {
                if (!append_bytes(&out, &out_len, &out_cap, &next, 1)) {
                    free(out);
                    return NULL;
                }
                i += 2;
            } else {
                if (!append_bytes(&out, &out_len, &out_cap, &replace[i], 1)) {
                    free(out);
                    return NULL;
                }
                i++;
            }
        } else {
            if (!append_bytes(&out, &out_len, &out_cap, &c, 1)) {
                free(out);
                return NULL;
            }
            i++;
        }
    }
    if (!append_bytes(&out, &out_len, &out_cap, name + end, strlen(name) - end)) {
        free(out);
        return NULL;
    }
    return out;
}

static size_t split_name_ext(const char *name, size_t name_len, size_t *ext_start, size_t *ext_len)
{
    const char *dot = NULL;
    for (size_t i = 1; i < name_len; i++) {
        if (name[i] == '.') {
            dot = name + i;
        }
    }
    if (dot == NULL) {
        *ext_start = name_len;
        *ext_len = 0;
        return name_len;
    }
    *ext_start = (size_t)(dot - name) + 1;
    *ext_len = name_len - *ext_start;
    return (size_t)(dot - name);
}

static bool append_number(char **buf, size_t *len, size_t *cap, uint64_t value, unsigned int width)
{
    if (width > 18) {
        width = 18;
    }
    char tmp[64];
    int n;
    if (width > 0) {
        n = snprintf(tmp, sizeof(tmp), "%0*llu", (int)width, (unsigned long long)value);
    } else {
        n = snprintf(tmp, sizeof(tmp), "%llu", (unsigned long long)value);
    }
    if (n < 0 || (size_t)n >= sizeof(tmp)) {
        return false;
    }
    return append_bytes(buf, len, cap, tmp, (size_t)n);
}

static char *apply_template(const char *name, const FunclerBatchRenameOptions *options,
                            uint64_t index)
{
    size_t name_len = strlen(name);
    size_t ext_start = 0;
    size_t ext_len = 0;
    size_t base_len = split_name_ext(name, name_len, &ext_start, &ext_len);
    const char *tpl = options->template_str != NULL ? options->template_str : "";
    char *out = NULL;
    size_t out_len = 0;
    size_t out_cap = 0;
    size_t i = 0;
    size_t tpl_len = strlen(tpl);
    while (i < tpl_len) {
        char c = tpl[i];
        if (c == '{') {
            if (i + 6 <= tpl_len && memcmp(tpl + i, "{name}", 6) == 0) {
                if (!append_bytes(&out, &out_len, &out_cap, name, base_len)) {
                    free(out);
                    return NULL;
                }
                i += 6;
                continue;
            }
            if (i + 5 <= tpl_len && memcmp(tpl + i, "{ext}", 5) == 0) {
                if (!append_bytes(&out, &out_len, &out_cap, name + ext_start, ext_len)) {
                    free(out);
                    return NULL;
                }
                i += 5;
                continue;
            }
            if (i + 4 <= tpl_len && memcmp(tpl + i, "{n}", 4) == 0) {
                if (!append_number(&out, &out_len, &out_cap, index, options->pad)) {
                    free(out);
                    return NULL;
                }
                i += 4;
                continue;
            }
            if (i + 3 < tpl_len && tpl[i + 1] == 'n' && tpl[i + 2] == ':') {
                size_t j = i + 3;
                unsigned int width = 0;
                while (j < tpl_len && tpl[j] >= '0' && tpl[j] <= '9') {
                    if (width < 100) {
                        width = width * 10 + (unsigned int)(tpl[j] - '0');
                    }
                    j++;
                }
                if (j < tpl_len && tpl[j] == 'd' && j + 1 < tpl_len && tpl[j + 1] == '}' &&
                    width >= 1 && width <= 9) {
                    if (!append_number(&out, &out_len, &out_cap, index, width)) {
                        free(out);
                        return NULL;
                    }
                    i = j + 2;
                    continue;
                }
            }
        }
        if (!append_bytes(&out, &out_len, &out_cap, &c, 1)) {
            free(out);
            return NULL;
        }
        i++;
    }
    if (out == NULL) {
        return power_strdup("");
    }
    return out;
}

static void apply_case_mode(char *s, FunclerRenameCaseMode mode)
{
    if (s == NULL || mode == FUNCLER_CASE_KEEP) {
        return;
    }
    for (size_t i = 0; s[i] != '\0'; i++) {
        unsigned char c = (unsigned char)s[i];
        if (mode == FUNCLER_CASE_LOWER) {
            s[i] = (char)ascii_lower(c);
        } else if (mode == FUNCLER_CASE_UPPER) {
            s[i] = (char)ascii_upper(c);
        }
    }
}

static bool valid_new_name(const char *name)
{
    if (name == NULL || name[0] == '\0') {
        return false;
    }
    if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) {
        return false;
    }
    if (strchr(name, '/') != NULL) {
        return false;
    }
    if (strlen(name) > NAME_MAX) {
        return false;
    }
    return true;
}

static bool names_equal_exact(const char *a, const char *b)
{
    return a != NULL && b != NULL && strcmp(a, b) == 0;
}

void funcler_batch_rename_plan_free(char **new_names, size_t count)
{
    if (new_names == NULL) {
        return;
    }
    for (size_t i = 0; i < count; i++) {
        free(new_names[i]);
        new_names[i] = NULL;
    }
}

int funcler_batch_rename_plan(const char *dir,
                              const char *const *old_names, size_t count,
                              const FunclerBatchRenameOptions *options,
                              char **out_new_names,
                              FunclerBatchRenameStatus *out_status)
{
    if (dir == NULL || old_names == NULL || options == NULL ||
        (count > 0 && (out_new_names == NULL || out_status == NULL))) {
        return -EINVAL;
    }
    if (count == 0) {
        return 0;
    }
    regex_t regex;
    bool has_regex = false;
    if (options->mode == FUNCLER_BATCH_MODE_REGEX) {
        if (options->find == NULL) {
            return -EINVAL;
        }
        int rc = regcomp(&regex, options->find, REG_EXTENDED);
        if (rc != 0) {
            return -EINVAL;
        }
        has_regex = true;
    }
    for (size_t i = 0; i < count; i++) {
        out_new_names[i] = NULL;
        out_status[i] = FUNCLER_BATCH_STATUS_UNCHANGED;
    }
    bool ok = true;
    unsigned int start = options->start_index == 0 ? 1u : options->start_index;
    for (size_t i = 0; i < count; i++) {
        if (old_names[i] == NULL) {
            ok = false;
            break;
        }
        char *generated = NULL;
        if (options->mode == FUNCLER_BATCH_MODE_FIND_REPLACE) {
            generated = replace_literal(old_names[i], options->find, options->replace);
        } else if (options->mode == FUNCLER_BATCH_MODE_REGEX) {
            generated = replace_regex(old_names[i], &regex, options->replace);
        } else {
            generated = apply_template(old_names[i], options, (uint64_t)start + (uint64_t)i);
        }
        if (generated == NULL) {
            ok = false;
            break;
        }
        apply_case_mode(generated, options->case_mode);
        out_new_names[i] = generated;
    }
    if (has_regex) {
        regfree(&regex);
    }
    if (!ok) {
        funcler_batch_rename_plan_free(out_new_names, count);
        return -ENOMEM;
    }

    /* Validate names and mark unchanged entries. */
    for (size_t i = 0; i < count; i++) {
        if (!valid_new_name(out_new_names[i])) {
            out_status[i] = FUNCLER_BATCH_STATUS_INVALID;
        } else if (names_equal_exact(old_names[i], out_new_names[i])) {
            out_status[i] = FUNCLER_BATCH_STATUS_UNCHANGED;
        } else {
            out_status[i] = FUNCLER_BATCH_STATUS_OK;
        }
    }

    /* Duplicate new names inside the batch. */
    for (size_t i = 0; i < count; i++) {
        if (out_status[i] == FUNCLER_BATCH_STATUS_INVALID) {
            continue;
        }
        for (size_t j = i + 1; j < count; j++) {
            if (out_status[j] == FUNCLER_BATCH_STATUS_INVALID) {
                continue;
            }
            if (strcmp(out_new_names[i], out_new_names[j]) == 0) {
                if (out_status[i] != FUNCLER_BATCH_STATUS_UNCHANGED) {
                    out_status[i] = FUNCLER_BATCH_STATUS_COLLISION;
                }
                if (out_status[j] != FUNCLER_BATCH_STATUS_UNCHANGED) {
                    out_status[j] = FUNCLER_BATCH_STATUS_COLLISION;
                }
                if (out_status[i] == FUNCLER_BATCH_STATUS_UNCHANGED &&
                    out_status[j] == FUNCLER_BATCH_STATUS_UNCHANGED) {
                    /* Identical old names would be malformed input; flag both. */
                    out_status[i] = FUNCLER_BATCH_STATUS_COLLISION;
                }
            }
        }
    }

    /* Collisions with existing entries outside the batch (lstat). */
    dev_t *old_devs = calloc(count, sizeof(dev_t));
    ino_t *old_inos = calloc(count, sizeof(ino_t));
    bool *old_valid = calloc(count, sizeof(bool));
    if ((count > 0) && (old_devs == NULL || old_inos == NULL || old_valid == NULL)) {
        free(old_devs);
        free(old_inos);
        free(old_valid);
        funcler_batch_rename_plan_free(out_new_names, count);
        return -ENOMEM;
    }
    for (size_t i = 0; i < count; i++) {
        char *old_path = power_join_path(dir, old_names[i]);
        if (old_path == NULL) {
            free(old_devs);
            free(old_inos);
            free(old_valid);
            funcler_batch_rename_plan_free(out_new_names, count);
            return -ENOMEM;
        }
        struct stat st;
        if (lstat(old_path, &st) == 0) {
            old_devs[i] = st.st_dev;
            old_inos[i] = st.st_ino;
            old_valid[i] = true;
        }
        free(old_path);
    }
    for (size_t i = 0; i < count; i++) {
        if (out_status[i] != FUNCLER_BATCH_STATUS_OK) {
            continue;
        }
        char *new_path = power_join_path(dir, out_new_names[i]);
        if (new_path == NULL) {
            free(old_devs);
            free(old_inos);
            free(old_valid);
            funcler_batch_rename_plan_free(out_new_names, count);
            return -ENOMEM;
        }
        struct stat st;
        if (lstat(new_path, &st) == 0) {
            bool in_batch = false;
            for (size_t j = 0; j < count; j++) {
                if (old_valid[j] && old_devs[j] == st.st_dev && old_inos[j] == st.st_ino) {
                    in_batch = true;
                    break;
                }
            }
            if (!in_batch) {
                out_status[i] = FUNCLER_BATCH_STATUS_COLLISION;
            }
        }
        free(new_path);
    }
    free(old_devs);
    free(old_inos);
    free(old_valid);
    return 0;
}

static bool unique_temp_path(const char *dir, size_t idx, unsigned int attempt, char **out_path)
{
    char name[128];
    int n = snprintf(name, sizeof(name), ".funcler_tmp_%ld_%zu_%u",
                     (long)getpid(), idx, attempt);
    if (n < 0 || (size_t)n >= sizeof(name)) {
        return false;
    }
    char *path = power_join_path(dir, name);
    if (path == NULL) {
        return false;
    }
    *out_path = path;
    return true;
}

static void emit_progress(FunclerOpProgressCallback progress_cb, void *progress_ctx,
                          const char *path, uint64_t done, uint64_t total)
{
    if (progress_cb == NULL) {
        return;
    }
    FunclerOpProgress progress;
    memset(&progress, 0, sizeof(progress));
    progress.current_path = path != NULL ? path : "";
    progress.items_done = done;
    progress.items_total = total;
    progress_cb(&progress, progress_ctx);
}

static void rollback_temps_to_old(const char *dir, const char *const *old_names,
                                  char *const *temps, const size_t *active_idx,
                                  size_t moved, size_t total)
{
    (void)dir;
    for (size_t j = moved; j > 0; j--) {
        size_t a = active_idx[j - 1];
        char *old_path = power_join_path(dir, old_names[a]);
        if (old_path != NULL) {
            renamex_np(temps[a], old_path, RENAME_EXCL);
            free(old_path);
        }
    }
    (void)total;
}

int funcler_batch_rename_apply(const char *dir,
                               const char *const *old_names,
                               const char *const *new_names, size_t count,
                               FunclerOpControl *ctrl,
                               FunclerOpProgressCallback progress_cb,
                               void *progress_ctx)
{
    if (dir == NULL || (count > 0 && (old_names == NULL || new_names == NULL))) {
        return -EINVAL;
    }
    size_t *active_idx = NULL;
    char **temps = NULL;
    size_t active_count = 0;
    if (count > 0) {
        active_idx = calloc(count, sizeof(size_t));
        temps = calloc(count, sizeof(char *));
        if (active_idx == NULL || temps == NULL) {
            free(active_idx);
            free(temps);
            return -ENOMEM;
        }
    }
    /* Collect active entries after validating names. */
    for (size_t i = 0; i < count; i++) {
        if (!valid_new_name(old_names[i]) || !valid_new_name(new_names[i])) {
            free(active_idx);
            free(temps);
            return -EINVAL;
        }
        if (strcmp(old_names[i], new_names[i]) == 0) {
            continue;
        }
        active_idx[active_count++] = i;
    }
    if (active_count == 0) {
        free(active_idx);
        free(temps);
        return 0;
    }

    int result = 0;
    size_t phase1_done = 0;
    for (size_t k = 0; k < active_count; k++) {
        int wait_rc = control_wait(ctrl);
        if (wait_rc != 0) {
            result = wait_rc;
            break;
        }
        size_t i = active_idx[k];
        char *old_path = power_join_path(dir, old_names[i]);
        if (old_path == NULL) {
            result = -ENOMEM;
            break;
        }
        char *temp_path = NULL;
        unsigned int attempt = 0;
        int err = EEXIST;
        for (; attempt < 1000; attempt++) {
            if (!unique_temp_path(dir, i, attempt, &temp_path)) {
                err = ENOMEM;
                break;
            }
            if (renamex_np(old_path, temp_path, RENAME_EXCL) == 0) {
                err = 0;
                break;
            }
            err = errno;
            free(temp_path);
            temp_path = NULL;
            if (err != EEXIST) {
                break;
            }
        }
        free(old_path);
        if (err != 0) {
            result = -err;
            break;
        }
        temps[i] = temp_path;
        phase1_done++;
        emit_progress(progress_cb, progress_ctx, old_names[i], phase1_done, (uint64_t)active_count * 2);
    }
    if (result != 0) {
        rollback_temps_to_old(dir, old_names, temps, active_idx, phase1_done, active_count);
        for (size_t k = 0; k < phase1_done; k++) {
            free(temps[active_idx[k]]);
        }
        free(active_idx);
        free(temps);
        return result;
    }

    size_t phase2_done = 0;
    for (size_t k = 0; k < active_count; k++) {
        int wait_rc = control_wait(ctrl);
        if (wait_rc != 0) {
            result = wait_rc;
            break;
        }
        size_t i = active_idx[k];
        char *new_path = power_join_path(dir, new_names[i]);
        if (new_path == NULL) {
            result = -ENOMEM;
            break;
        }
        if (renamex_np(temps[i], new_path, RENAME_EXCL) != 0) {
            result = -errno;
            free(new_path);
            break;
        }
        free(temps[i]);
        temps[i] = NULL;
        phase2_done++;
        emit_progress(progress_cb, progress_ctx, new_names[i],
                      (uint64_t)active_count + phase2_done, (uint64_t)active_count * 2);
    }
    if (result != 0) {
        /* Move already-finalized targets back to their temporary names. */
        for (size_t k = phase2_done; k > 0; k--) {
            size_t i = active_idx[k - 1];
            char *new_path = power_join_path(dir, new_names[i]);
            char *temp_path = NULL;
            if (new_path != NULL && unique_temp_path(dir, i, 100000, &temp_path)) {
                if (renamex_np(new_path, temp_path, RENAME_EXCL) == 0) {
                    temps[i] = temp_path;
                } else {
                    free(temp_path);
                }
            }
            free(new_path);
        }
        /* Every active entry must now be at either a temp path or a new path;
           rollback_temps_to_old expects all at temps, so recover remaining. */
        for (size_t k = 0; k < active_count; k++) {
            size_t i = active_idx[k];
            if (temps[i] == NULL) {
                char *new_path = power_join_path(dir, new_names[i]);
                char *temp_path = NULL;
                if (new_path != NULL && unique_temp_path(dir, i, 200000, &temp_path)) {
                    if (renamex_np(new_path, temp_path, RENAME_EXCL) == 0) {
                        temps[i] = temp_path;
                    } else {
                        free(temp_path);
                    }
                }
                free(new_path);
            }
        }
        for (size_t k = 0; k < active_count; k++) {
            size_t i = active_idx[k];
            if (temps[i] != NULL) {
                char *old_path = power_join_path(dir, old_names[i]);
                if (old_path != NULL) {
                    renamex_np(temps[i], old_path, RENAME_EXCL);
                    free(old_path);
                }
                free(temps[i]);
                temps[i] = NULL;
            }
        }
    } else {
        for (size_t k = 0; k < active_count; k++) {
            free(temps[active_idx[k]]);
        }
    }
    free(active_idx);
    free(temps);
    return result;
}

/* ---- recursive search --------------------------------------------------- */

typedef struct {
    const char *query;
    size_t query_len;
    bool case_sensitive;
    bool include_hidden;
    FunclerOpControl *ctrl;
    FunclerSearchCallback cb;
    void *ctx;
} SearchState;

static bool contains_query(const char *name, const SearchState *state)
{
    if (state->query_len == 0) {
        return true;
    }
    size_t name_len = strlen(name);
    if (state->query_len > name_len) {
        return false;
    }
    if (state->case_sensitive) {
        return strstr(name, state->query) != NULL;
    }
    for (size_t i = 0; i + state->query_len <= name_len; i++) {
        bool match = true;
        for (size_t j = 0; j < state->query_len; j++) {
            if (ascii_lower((unsigned char)name[i + j]) !=
                ascii_lower((unsigned char)state->query[j])) {
                match = false;
                break;
            }
        }
        if (match) {
            return true;
        }
    }
    return false;
}

static bool entry_is_hidden(const char *name, const struct stat *st)
{
    if (name[0] == '.') {
        return true;
    }
#ifdef UF_HIDDEN
    if ((st->st_flags & UF_HIDDEN) != 0) {
        return true;
    }
#else
    (void)st;
#endif
    return false;
}

static int search_walk_dir(const char *root, const char *dir_path, const char *rel_prefix,
                           SearchState *state)
{
    int wait_rc = control_wait(state->ctrl);
    if (wait_rc != 0) {
        return wait_rc;
    }
    DIR *d = opendir(dir_path);
    if (d == NULL) {
        int err = errno;
        if (err == EACCES || err == EPERM) {
            return 0;
        }
        return -err;
    }
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) {
            continue;
        }
        wait_rc = control_wait(state->ctrl);
        if (wait_rc != 0) {
            closedir(d);
            return wait_rc;
        }
        char *full_path = power_join_path(dir_path, de->d_name);
        if (full_path == NULL) {
            closedir(d);
            return -ENOMEM;
        }
        char *rel_path = NULL;
        if (rel_prefix != NULL && rel_prefix[0] != '\0') {
            rel_path = power_join_path(rel_prefix, de->d_name);
        } else {
            rel_path = power_strdup(de->d_name);
        }
        if (rel_path == NULL) {
            free(full_path);
            closedir(d);
            return -ENOMEM;
        }
        struct stat st;
        if (lstat(full_path, &st) != 0) {
            int err = errno;
            free(full_path);
            free(rel_path);
            if (err == ENOENT || err == EACCES || err == EPERM) {
                continue;
            }
            closedir(d);
            return -err;
        }
        bool hidden = entry_is_hidden(de->d_name, &st);
        bool is_dir = S_ISDIR(st.st_mode);
        if (!hidden || state->include_hidden) {
            if (contains_query(de->d_name, state) && state->cb != NULL) {
                FunclerSearchItem item;
                item.full_path = full_path;
                item.relative_path = rel_path;
                item.name = de->d_name;
                item.size = S_ISREG(st.st_mode) ? (uint64_t)st.st_size : 0;
                item.mtime_sec = (int64_t)st.st_mtime;
                item.is_dir = is_dir;
                state->cb(&item, state->ctx);
            }
            if (is_dir) {
                int rc = search_walk_dir(root, full_path, rel_path, state);
                if (rc != 0) {
                    free(full_path);
                    free(rel_path);
                    closedir(d);
                    return rc;
                }
            }
        }
        free(full_path);
        free(rel_path);
    }
    closedir(d);
    (void)root;
    return 0;
}

int funcler_search_walk(const char *root, const char *query, bool case_sensitive,
                        bool include_hidden, FunclerOpControl *ctrl,
                        FunclerSearchCallback cb, void *ctx)
{
    if (root == NULL || query == NULL || root[0] == '\0') {
        return -EINVAL;
    }
    SearchState state;
    memset(&state, 0, sizeof(state));
    state.query = query;
    state.query_len = strlen(query);
    state.case_sensitive = case_sensitive;
    state.include_hidden = include_hidden;
    state.ctrl = ctrl;
    state.cb = cb;
    state.ctx = ctx;
    return search_walk_dir(root, root, "", &state);
}
