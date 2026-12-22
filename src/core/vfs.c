#include "vfs.h"

#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/vnode.h>
#include <unistd.h>

#define FUNCLER_ATTR_BUF_SIZE (64u * 1024u)
#define FUNCLER_ENTRIES_INITIAL_CAP 256u
#define FUNCLER_ARENA_INITIAL_CAP (16u * 1024u)

const char *funcler_core_version(void)
{
    return "0.1.0";
}

static int entries_reserve(FunclerDirList *list, size_t needed)
{
    if (needed <= list->capacity) {
        return 0;
    }

    size_t new_cap = list->capacity > 0 ? list->capacity : FUNCLER_ENTRIES_INITIAL_CAP;
    while (new_cap < needed) {
        if (new_cap > SIZE_MAX / 2) {
            new_cap = needed;
            break;
        }
        new_cap *= 2;
    }
    if (new_cap > SIZE_MAX / sizeof(FunclerEntry)) {
        return -ENOMEM;
    }

    FunclerEntry *grown = realloc(list->entries, new_cap * sizeof(FunclerEntry));
    if (grown == NULL) {
        return -ENOMEM;
    }
    list->entries = grown;
    list->capacity = new_cap;
    return 0;
}

static int arena_append(FunclerDirList *list, const char *name, size_t len, uint32_t *offset_out)
{
    /* name_offset is a uint32_t, so the arena may never start a name beyond
       4 GiB even on 64-bit systems. */
    if (list->arena_used > (size_t)UINT32_MAX) {
        return -EOVERFLOW;
    }

    size_t need = len + 1u; /* name bytes plus NUL terminator */
    if (list->arena_used > SIZE_MAX - need) {
        return -ENOMEM;
    }
    size_t required = list->arena_used + need;

    if (required > list->arena_cap) {
        size_t new_cap = list->arena_cap > 0 ? list->arena_cap : FUNCLER_ARENA_INITIAL_CAP;
        while (new_cap < required) {
            if (new_cap > SIZE_MAX / 2) {
                new_cap = required;
                break;
            }
            new_cap *= 2;
        }
        char *grown = realloc(list->arena, new_cap);
        if (grown == NULL) {
            return -ENOMEM;
        }
        list->arena = grown;
        list->arena_cap = new_cap;
    }

    uint32_t offset = (uint32_t)list->arena_used;
    memcpy(list->arena + list->arena_used, name, len);
    list->arena[list->arena_used + len] = '\0';
    list->arena_used = required;
    *offset_out = offset;
    return 0;
}

/* Parses one getattrlistbulk() entry group:
     uint32_t length;
     attribute_set_t returned;              // ATTR_CMN_RETURNED_ATTRS
     attrreference_t name;                  // ATTR_CMN_NAME
     fsobj_type_t obj_type;                 // ATTR_CMN_OBJTYPE
     struct timespec mtime;                 // ATTR_CMN_MODTIME
     uint32_t flags;                        // ATTR_CMN_FLAGS
     off_t data_length;                     // ATTR_FILE_DATALENGTH (regular files only)
   Every field is read only if its bit is set in returned.commonattr /
   returned.fileattr. The attributes are 4-byte aligned and packed in this
   order, so all loads go through memcpy(). */
static int parse_attr_entry(const uint8_t *entry, const uint8_t *limit,
                            FunclerEntry *out_entry, uint32_t *out_entry_len,
                            const char **out_name, size_t *out_name_len)
{
    size_t available = (size_t)(limit - entry);
    if (available < sizeof(uint32_t)) {
        return -EIO;
    }

    uint32_t entry_len = 0;
    memcpy(&entry_len, entry, sizeof(entry_len));
    if (entry_len < sizeof(uint32_t) || (size_t)entry_len > available) {
        return -EIO;
    }

    const uint8_t *p = entry + sizeof(uint32_t);
    const uint8_t *end = entry + entry_len;

    if ((size_t)(end - p) < sizeof(attribute_set_t)) {
        return -EIO;
    }
    attribute_set_t returned;
    memcpy(&returned, p, sizeof(returned));
    p += sizeof(returned);

    /* ATTR_CMN_NAME is mandatory for getattrlistbulk(). */
    if ((returned.commonattr & ATTR_CMN_NAME) == 0) {
        return -EIO;
    }
    if ((size_t)(end - p) < sizeof(attrreference_t)) {
        return -EIO;
    }
    attrreference_t name_ref;
    memcpy(&name_ref, p, sizeof(name_ref));
    const uint8_t *name_ref_addr = p;
    p += sizeof(name_ref);

    if (name_ref.attr_length == 0) {
        return -EIO;
    }
    int64_t name_offset = (int64_t)(name_ref_addr - entry) + (int64_t)name_ref.attr_dataoffset;
    if (name_offset < 0 || (uint64_t)name_offset >= (uint64_t)entry_len) {
        return -EIO;
    }
    size_t name_start = (size_t)name_offset;
    if ((size_t)name_ref.attr_length > (size_t)entry_len - name_start) {
        return -EIO;
    }

    const char *name = (const char *)(entry + name_start);
    const char *name_nul = memchr(name, '\0', name_ref.attr_length);
    if (name_nul == NULL) {
        return -EIO;
    }
    size_t name_len = (size_t)(name_nul - name);
    if (name_len == 0) {
        return -EIO;
    }
    if (name_len > UINT16_MAX) {
        return -ENAMETOOLONG;
    }

    fsobj_type_t obj_type = 0;
    bool has_obj_type = false;
    if (returned.commonattr & ATTR_CMN_OBJTYPE) {
        if ((size_t)(end - p) < sizeof(obj_type)) {
            return -EIO;
        }
        memcpy(&obj_type, p, sizeof(obj_type));
        p += sizeof(obj_type);
        has_obj_type = true;
    }

    int64_t mtime_sec = 0;
    if (returned.commonattr & ATTR_CMN_MODTIME) {
        struct timespec mod_time;
        if ((size_t)(end - p) < sizeof(mod_time)) {
            return -EIO;
        }
        memcpy(&mod_time, p, sizeof(mod_time));
        p += sizeof(mod_time);
        mtime_sec = (int64_t)mod_time.tv_sec;
    }

    uint32_t flags = 0;
    if (returned.commonattr & ATTR_CMN_FLAGS) {
        if ((size_t)(end - p) < sizeof(flags)) {
            return -EIO;
        }
        memcpy(&flags, p, sizeof(flags));
        p += sizeof(flags);
    }

    uint64_t size = 0;
    if (returned.fileattr & ATTR_FILE_DATALENGTH) {
        off_t data_length = 0;
        if ((size_t)(end - p) < sizeof(data_length)) {
            return -EIO;
        }
        memcpy(&data_length, p, sizeof(data_length));
        p += sizeof(data_length);
        /* The data length is meaningful only for regular files. */
        if (has_obj_type && obj_type == (fsobj_type_t)VREG && data_length > 0) {
            size = (uint64_t)data_length;
        }
    }

    uint8_t type = (uint8_t)FUNCLER_ENTRY_OTHER;
    if (has_obj_type) {
        if (obj_type == (fsobj_type_t)VREG) {
            type = (uint8_t)FUNCLER_ENTRY_FILE;
        } else if (obj_type == (fsobj_type_t)VDIR) {
            type = (uint8_t)FUNCLER_ENTRY_DIR;
        } else if (obj_type == (fsobj_type_t)VLNK) {
            type = (uint8_t)FUNCLER_ENTRY_SYMLINK;
        }
    }
    if (type != (uint8_t)FUNCLER_ENTRY_FILE) {
        size = 0;
    }

    out_entry->name_offset = 0; /* filled in by the caller */
    out_entry->name_len = (uint16_t)name_len;
    out_entry->type = type;
    out_entry->is_hidden = (uint8_t)((name[0] == '.' || (flags & UF_HIDDEN) != 0) ? 1u : 0u);
    out_entry->size = size;
    out_entry->mtime_sec = mtime_sec;

    *out_entry_len = entry_len;
    *out_name = name;
    *out_name_len = name_len;
    return 0;
}

int funcler_dir_read(const char *path, FunclerDirList *out_list)
{
    if (path == NULL || out_list == NULL) {
        return -EINVAL;
    }
    memset(out_list, 0, sizeof(*out_list));

    int fd = open(path, O_RDONLY | O_DIRECTORY);
    if (fd < 0) {
        return -errno;
    }

    struct attrlist attr_list;
    memset(&attr_list, 0, sizeof(attr_list));
    attr_list.bitmapcount = ATTR_BIT_MAP_COUNT;
    attr_list.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE |
                           ATTR_CMN_MODTIME | ATTR_CMN_FLAGS;
    attr_list.fileattr = ATTR_FILE_DATALENGTH;

    _Alignas(8) uint8_t attr_buf[FUNCLER_ATTR_BUF_SIZE];

    int result = 0;
    for (;;) {
        int count;
        do {
            count = getattrlistbulk(fd, &attr_list, attr_buf, sizeof(attr_buf), 0);
        } while (count < 0 && errno == EINTR);

        if (count < 0) {
            result = -errno;
            break;
        }
        if (count == 0) {
            break;
        }

        const uint8_t *cursor = attr_buf;
        const uint8_t *buf_end = attr_buf + sizeof(attr_buf);

        for (int i = 0; i < count; i++) {
            FunclerEntry entry;
            uint32_t entry_len = 0;
            const char *name = NULL;
            size_t name_len = 0;

            result = parse_attr_entry(cursor, buf_end, &entry, &entry_len, &name, &name_len);
            if (result != 0) {
                break;
            }

            if (out_list->count == SIZE_MAX) {
                result = -ENOMEM;
                break;
            }
            result = entries_reserve(out_list, out_list->count + 1);
            if (result != 0) {
                break;
            }

            uint32_t name_offset = 0;
            result = arena_append(out_list, name, name_len, &name_offset);
            if (result != 0) {
                break;
            }

            entry.name_offset = name_offset;
            out_list->entries[out_list->count] = entry;
            out_list->count++;
            cursor += entry_len;
        }

        if (result != 0) {
            break;
        }
    }

    close(fd);
    if (result != 0) {
        funcler_dir_free(out_list);
        return result;
    }
    return 0;
}

void funcler_dir_free(FunclerDirList *list)
{
    if (list == NULL) {
        return;
    }
    free(list->entries);
    free(list->arena);
    memset(list, 0, sizeof(*list));
}

const char *funcler_entry_name(const FunclerDirList *list, const FunclerEntry *e)
{
    if (list == NULL || e == NULL || list->arena == NULL) {
        return NULL;
    }
    size_t offset = (size_t)e->name_offset;
    size_t len = (size_t)e->name_len;
    /* The NUL terminator must live inside the used part of the arena. */
    if (offset >= list->arena_used || len >= list->arena_used - offset) {
        return NULL;
    }
    return list->arena + offset;
}

static unsigned char ascii_lower(unsigned char c)
{
    if (c >= (unsigned char)'A' && c <= (unsigned char)'Z') {
        return (unsigned char)(c + ((unsigned char)'a' - (unsigned char)'A'));
    }
    return c;
}

static int compare_names_ci(const char *a, size_t a_len, const char *b, size_t b_len)
{
    size_t common = a_len < b_len ? a_len : b_len;
    for (size_t i = 0; i < common; i++) {
        unsigned char ca = ascii_lower((unsigned char)a[i]);
        unsigned char cb = ascii_lower((unsigned char)b[i]);
        if (ca != cb) {
            return ca < cb ? -1 : 1;
        }
    }
    if (a_len != b_len) {
        return a_len < b_len ? -1 : 1;
    }
    return 0;
}

static int compare_names_cs(const char *a, size_t a_len, const char *b, size_t b_len)
{
    size_t common = a_len < b_len ? a_len : b_len;
    int cmp = common > 0 ? memcmp(a, b, common) : 0;
    if (cmp != 0) {
        return cmp < 0 ? -1 : 1;
    }
    if (a_len != b_len) {
        return a_len < b_len ? -1 : 1;
    }
    return 0;
}

typedef struct {
    const FunclerDirList *list;
    FunclerSortKey key;
    bool ascending;
    bool dirs_first;
} SortContext;

/* Darwin qsort_r() passes the context first. */
static int entry_compare(void *ctx_ptr, const void *a_ptr, const void *b_ptr)
{
    const FunclerEntry *a = a_ptr;
    const FunclerEntry *b = b_ptr;
    const SortContext *ctx = ctx_ptr;

    if (ctx->dirs_first) {
        bool a_is_dir = a->type == (uint8_t)FUNCLER_ENTRY_DIR;
        bool b_is_dir = b->type == (uint8_t)FUNCLER_ENTRY_DIR;
        if (a_is_dir != b_is_dir) {
            return a_is_dir ? -1 : 1;
        }
    }

    int cmp = 0;
    if (ctx->key == FUNCLER_SORT_SIZE) {
        if (a->size != b->size) {
            cmp = a->size < b->size ? -1 : 1;
        }
    } else if (ctx->key == FUNCLER_SORT_MTIME) {
        if (a->mtime_sec != b->mtime_sec) {
            cmp = a->mtime_sec < b->mtime_sec ? -1 : 1;
        }
    }

    if (cmp == 0) {
        /* Name is both the NAME key and the deterministic tie-breaker for
           SIZE and MTIME. */
        const char *a_name = ctx->list->arena + a->name_offset;
        const char *b_name = ctx->list->arena + b->name_offset;
        cmp = compare_names_ci(a_name, (size_t)a->name_len, b_name, (size_t)b->name_len);
        if (cmp == 0) {
            cmp = compare_names_cs(a_name, (size_t)a->name_len, b_name, (size_t)b->name_len);
        }
    }

    if (!ctx->ascending) {
        cmp = -cmp;
    }
    return cmp;
}

void funcler_dir_sort(FunclerDirList *list, FunclerSortKey key, bool ascending, bool dirs_first)
{
    if (list == NULL || list->entries == NULL || list->count < 2) {
        return;
    }
    if (key != FUNCLER_SORT_SIZE && key != FUNCLER_SORT_MTIME) {
        key = FUNCLER_SORT_NAME;
    }

    SortContext ctx;
    ctx.list = list;
    ctx.key = key;
    ctx.ascending = ascending;
    ctx.dirs_first = dirs_first;

    qsort_r(list->entries, list->count, sizeof(FunclerEntry), &ctx, entry_compare);
}

static bool name_contains_ci(const char *name, size_t name_len, const char *needle, size_t needle_len)
{
    if (needle_len == 0) {
        return true;
    }
    if (needle_len > name_len) {
        return false;
    }

    unsigned char first = ascii_lower((unsigned char)needle[0]);
    size_t last_start = name_len - needle_len;
    for (size_t i = 0; i <= last_start; i++) {
        if (ascii_lower((unsigned char)name[i]) != first) {
            continue;
        }
        size_t j = 1;
        while (j < needle_len &&
               ascii_lower((unsigned char)name[i + j]) == ascii_lower((unsigned char)needle[j])) {
            j++;
        }
        if (j == needle_len) {
            return true;
        }
    }
    return false;
}

size_t funcler_dir_filter(const FunclerDirList *list, const char *query, bool show_hidden,
                          uint32_t *out_indices, size_t max_indices)
{
    if (list == NULL || list->entries == NULL || list->arena == NULL ||
        query == NULL || out_indices == NULL || max_indices == 0 || list->count == 0) {
        return 0;
    }

    size_t needle_len = strlen(query);
    size_t written = 0;
    for (size_t i = 0; i < list->count && written < max_indices; i++) {
        const FunclerEntry *e = &list->entries[i];
        if (!show_hidden && e->is_hidden != 0) {
            continue;
        }
        const char *name = list->arena + e->name_offset;
        if (name_contains_ci(name, (size_t)e->name_len, query, needle_len)) {
            out_indices[written] = (uint32_t)i;
            written++;
        }
    }
    return written;
}
