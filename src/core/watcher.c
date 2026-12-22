#include "watcher.h"

#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/event.h>
#include <time.h>
#include <unistd.h>

struct FunclerWatcher {
    int kq;
    int dir_fd;
};

FunclerWatcher *funcler_watcher_create(const char *path)
{
    if (path == NULL) {
        errno = EINVAL;
        return NULL;
    }

    int dir_fd = open(path, O_EVTONLY);
    if (dir_fd < 0) {
        return NULL;
    }

    int kq = kqueue();
    if (kq < 0) {
        int saved_errno = errno;
        close(dir_fd);
        errno = saved_errno;
        return NULL;
    }

    struct kevent change;
    EV_SET(&change, (uintptr_t)dir_fd, EVFILT_VNODE, EV_ADD | EV_CLEAR,
           NOTE_WRITE | NOTE_DELETE | NOTE_RENAME | NOTE_ATTRIB, 0, NULL);

    if (kevent(kq, &change, 1, NULL, 0, NULL) < 0) {
        int saved_errno = errno;
        close(kq);
        close(dir_fd);
        errno = saved_errno;
        return NULL;
    }

    FunclerWatcher *watcher = malloc(sizeof(*watcher));
    if (watcher == NULL) {
        int saved_errno = errno;
        close(kq);
        close(dir_fd);
        errno = saved_errno;
        return NULL;
    }

    watcher->kq = kq;
    watcher->dir_fd = dir_fd;
    return watcher;
}

int funcler_watcher_wait(FunclerWatcher *w, int timeout_ms)
{
    if (w == NULL || w->kq < 0) {
        errno = EINVAL;
        return -1;
    }

    struct timespec timeout;
    const struct timespec *timeout_ptr = NULL;
    if (timeout_ms >= 0) {
        timeout.tv_sec = (time_t)(timeout_ms / 1000);
        timeout.tv_nsec = (long)(timeout_ms % 1000) * 1000000L;
        timeout_ptr = &timeout;
    }

    struct kevent event;
    for (;;) {
        int n = kevent(w->kq, NULL, 0, &event, 1, timeout_ptr);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        return n == 0 ? 0 : 1;
    }
}

void funcler_watcher_destroy(FunclerWatcher *w)
{
    if (w == NULL) {
        return;
    }
    if (w->kq >= 0) {
        close(w->kq);
    }
    if (w->dir_fd >= 0) {
        close(w->dir_fd);
    }
    free(w);
}
