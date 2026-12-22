#ifndef HYKL_CORE_WATCHER_H
#define HYKL_CORE_WATCHER_H

/* Event-driven watcher for a single directory (kqueue EVFILT_VNODE). */
typedef struct HyklWatcher HyklWatcher;

/* Opens `path` with O_EVTONLY and registers EVFILT_VNODE for
   NOTE_WRITE | NOTE_DELETE | NOTE_RENAME | NOTE_ATTRIB (EV_ADD | EV_CLEAR).
   Returns NULL and sets errno on failure. */
HyklWatcher *hykl_watcher_create(const char *path);

/* Blocks in kevent() until the directory changes or the timeout expires.
   timeout_ms < 0 waits indefinitely, 0 checks without blocking.
   Returns 1 on an event, 0 on timeout, -1 on error (errno is set). */
int hykl_watcher_wait(HyklWatcher *w, int timeout_ms);

/* Closes the kqueue and directory descriptors and frees the watcher.
   Safe on NULL. */
void hykl_watcher_destroy(HyklWatcher *w);

#endif /* HYKL_CORE_WATCHER_H */
