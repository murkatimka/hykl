#ifndef FUNCLER_CORE_WATCHER_H
#define FUNCLER_CORE_WATCHER_H

/* Event-driven watcher for a single directory (kqueue EVFILT_VNODE). */
typedef struct FunclerWatcher FunclerWatcher;

/* Opens `path` with O_EVTONLY and registers EVFILT_VNODE for
   NOTE_WRITE | NOTE_DELETE | NOTE_RENAME | NOTE_ATTRIB (EV_ADD | EV_CLEAR).
   Returns NULL and sets errno on failure. */
FunclerWatcher *funcler_watcher_create(const char *path);

/* Blocks in kevent() until the directory changes or the timeout expires.
   timeout_ms < 0 waits indefinitely, 0 checks without blocking.
   Returns 1 on an event, 0 on timeout, -1 on error (errno is set). */
int funcler_watcher_wait(FunclerWatcher *w, int timeout_ms);

/* Closes the kqueue and directory descriptors and frees the watcher.
   Safe on NULL. */
void funcler_watcher_destroy(FunclerWatcher *w);

#endif /* FUNCLER_CORE_WATCHER_H */
