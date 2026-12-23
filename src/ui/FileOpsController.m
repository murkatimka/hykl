#import "FileOpsController.h"

#import <dispatch/dispatch.h>
#import <errno.h>
#import <pthread.h>
#import <stdio.h>
#import <string.h>
#import <sys/stat.h>

#import "ThemeManager.h"
#import "archive.h"
#import "ops.h"

NSNotificationName const HyklFileOperationsDidFinishNotification = @"HyklFileOperationsDidFinishNotification";
NSString * const HyklAffectedDirectoriesKey = @"directories";
NSNotificationName const HyklClipboardStateDidChangeNotification = @"HyklClipboardStateDidChangeNotification";

typedef struct {
    __unsafe_unretained FileOpsController *controller;
    HyklOpControl *control;
} FileOpCallbackContext;

@class FileOpOutcome;

typedef int (^FileOpBody)(HyklOpControl *control,
                          FileOpCallbackContext *callbackContext,
                          NSMutableSet<NSString *> *affectedDirectories,
                          FileOpOutcome *outcome);

@interface FileOpOutcome : NSObject
@property (nonatomic, copy, nullable) NSString *errorPath;
@property (nonatomic, copy, nullable) NSString *errorMessage;
@end

@implementation FileOpOutcome
@end

@interface FileOpsController () <NSWindowDelegate>
@property (nonatomic, strong) dispatch_queue_t opsQueue;
@property (nonatomic, assign) NSInteger queuedJobs;
@property (nonatomic, assign) NSInteger pasteboardChangeCount;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *cutPaths;

@property (nonatomic, strong, nullable) NSPanel *progressPanel;
@property (nonatomic, strong, nullable) NSTextField *operationTitleLabel;
@property (nonatomic, strong, nullable) NSTextField *currentPathLabel;
@property (nonatomic, strong, nullable) NSProgressIndicator *progressIndicator;
@property (nonatomic, strong, nullable) NSTextField *countersLabel;
@property (nonatomic, strong, nullable) NSTextField *queueLabel;
@property (nonatomic, strong, nullable) NSButton *pauseButton;
@property (nonatomic, strong, nullable) NSButton *cancelButton;

/* Valid only while a job is running; always read/written on the main thread. */
@property (nonatomic, assign) HyklOpControl *activeControl;
@property (nonatomic, assign) BOOL operationPaused;
@property (nonatomic, copy) NSString *currentOperationTitle;

- (void)enqueueOperationWithTitle:(NSString *)title
                        firstPath:(NSString *)firstPath
                 clearCutOnSuccess:(BOOL)clearCutOnSuccess
                             body:(FileOpBody)body;
- (void)copyPathsInternal:(NSArray<NSString *> *)paths
              toDirectory:(NSString *)destinationDirectory
        clearCutOnSuccess:(BOOL)clearCutOnSuccess;
- (void)movePathsInternal:(NSArray<NSString *> *)paths
              toDirectory:(NSString *)destinationDirectory
        clearCutOnSuccess:(BOOL)clearCutOnSuccess;
- (void)beginJobWithTitle:(NSString *)title
                firstPath:(NSString *)firstPath
                  control:(HyklOpControl *)control;
- (void)finishJobWithReturnCode:(int)rc
                      errorPath:(nullable NSString *)errorPath
                   errorMessage:(nullable NSString *)errorMessage
           affectedDirectories:(NSArray<NSString *> *)affectedDirectories
              clearCutOnSuccess:(BOOL)clearCutOnSuccess;
- (void)updateProgressWithPath:(NSString *)path
                     itemsDone:(uint64_t)itemsDone
                    itemsTotal:(uint64_t)itemsTotal
                     bytesDone:(uint64_t)bytesDone
                    bytesTotal:(uint64_t)bytesTotal;
- (void)ensureProgressPanel;
- (void)updateQueueLabel;
- (void)presentErrorAlertWithTitle:(NSString *)title message:(NSString *)message;
- (NSString *)errorMessageForCode:(int)code path:(nullable NSString *)path;
- (NSString *)trashErrorMessageForError:(nullable NSError *)error path:(NSString *)path;
- (HyklConflictAction)promptForConflictFromSource:(NSString *)srcPath
                                         destination:(NSString *)dstPath
                                         isDirectory:(BOOL)isDirectory
                                             control:(HyklOpControl *)control;
- (void)clearCutState;
- (void)clearPasteboardAfterCut;
- (void)applyTheme;
- (void)themeDidChange:(NSNotification *)notification;
@end

static NSArray<NSString *> *NormalizedPaths(NSArray<NSString *> *paths)
{
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (NSString *path in paths) {
        if (![path isKindOfClass:[NSString class]] || path.length == 0) {
            continue;
        }
        NSString *normalized = [[path stringByExpandingTildeInPath] stringByStandardizingPath];
        if (normalized.length > 0 && ![result containsObject:normalized]) {
            [result addObject:normalized];
        }
    }
    return result;
}

static NSString *NormalizedPath(NSString *path)
{
    if (![path isKindOfClass:[NSString class]] || path.length == 0) {
        return @"";
    }
    return [[path stringByExpandingTildeInPath] stringByStandardizingPath];
}

static void AddAffectedDirectory(NSMutableSet<NSString *> *set, NSString *directory)
{
    NSString *normalized = NormalizedPath(directory);
    if (normalized.length > 0) {
        [set addObject:normalized];
    }
}

static NSString *FormatByteCount(uint64_t bytes)
{
    if (bytes < 1024ULL) {
        return [NSString stringWithFormat:@"%llu B", (unsigned long long)bytes];
    }
    NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
    formatter.countStyle = NSByteCountFormatterCountStyleFile;
    formatter.allowsNonnumericFormatting = NO;
    NSString *result = [formatter stringFromByteCount:(long long)bytes];
    return result != nil ? result : [NSString stringWithFormat:@"%llu B", (unsigned long long)bytes];
}

/* Mirrors the pause/cancel condition used by the C core; needed for operations
   (Trash) that execute through NSFileManager instead of ops.c. Returns true when
   cancellation was requested. */
static bool WaitWhilePausedOrCancelled(HyklOpControl *control)
{
    if (control == NULL) {
        return false;
    }
    pthread_mutex_lock(&control->mutex);
    while (control->paused && !control->cancelled) {
        pthread_cond_wait(&control->cond, &control->mutex);
    }
    bool cancelled = control->cancelled;
    pthread_mutex_unlock(&control->mutex);
    return cancelled;
}

static NSTextField *MakePanelLabel(NSRect frame, CGFloat fontSize, BOOL bold)
{
    NSTextField *label = [NSTextField labelWithString:@""];
    label.frame = frame;
    label.font = bold ? [NSFont boldSystemFontOfSize:fontSize] : [NSFont systemFontOfSize:fontSize];
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.usesSingleLineMode = YES;
    return label;
}

static void FileOpProgressCallback(const HyklOpProgress *progress, void *ctx)
{
    FileOpCallbackContext *cb = (FileOpCallbackContext *)ctx;
    FileOpsController *controller = cb->controller;
    NSString *path = @"";
    if (progress->current_path != NULL) {
        NSString *converted = [NSString stringWithUTF8String:progress->current_path];
        if (converted != nil) {
            path = [converted copy];
        }
    }
    uint64_t itemsDone = progress->items_done;
    uint64_t itemsTotal = progress->items_total;
    uint64_t bytesDone = progress->bytes_done;
    uint64_t bytesTotal = progress->bytes_total;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller updateProgressWithPath:path
                                  itemsDone:itemsDone
                                 itemsTotal:itemsTotal
                                  bytesDone:bytesDone
                                 bytesTotal:bytesTotal];
    });
}

static HyklConflictAction FileOpConflictCallback(const char *src, const char *dst,
                                                     bool is_dir, void *ctx)
{
    FileOpCallbackContext *cb = (FileOpCallbackContext *)ctx;
    FileOpsController *controller = cb->controller;
    NSString *srcPath = src != NULL ? ([NSString stringWithUTF8String:src] ?: @"") : @"";
    NSString *dstPath = dst != NULL ? ([NSString stringWithUTF8String:dst] ?: @"") : @"";
    HyklOpControl *control = cb->control;
    __block HyklConflictAction action = HYKL_CONFLICT_CANCEL_ALL;
    dispatch_sync(dispatch_get_main_queue(), ^{
        action = [controller promptForConflictFromSource:srcPath
                                             destination:dstPath
                                             isDirectory:is_dir != false
                                                 control:control];
    });
    return action;
}

@implementation FileOpsController

+ (instancetype)sharedController
{
    static FileOpsController *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[FileOpsController alloc] init];
    });
    return shared;
}

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _opsQueue = dispatch_queue_create("com.hykl.ops", DISPATCH_QUEUE_SERIAL);
        _queuedJobs = 0;
        _pasteboardChangeCount = -1;
        _cutPaths = @[];
        _currentOperationTitle = @"Operation";
        _activeControl = NULL;
        _operationPaused = NO;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:HyklThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Public operations

- (void)extractArchiveMembers:(NSArray<NSString *> *)members
                  fromArchive:(NSString *)archivePath
                  toDirectory:(NSString *)destinationDirectory
{
    NSString *archive = NormalizedPath(archivePath);
    NSString *destination = NormalizedPath(destinationDirectory);
    if (archive.length == 0 || destination.length == 0 || members.count == 0) {
        return;
    }
    NSArray<NSString *> *memberCopy = [members copy];
    __weak FileOpsController *weakSelf = self;
    [self enqueueOperationWithTitle:@"Extract from Archive"
                          firstPath:archive
                  clearCutOnSuccess:NO
                               body:^int(HyklOpControl *control,
                                         FileOpCallbackContext *callbackContext,
                                         NSMutableSet<NSString *> *affectedDirectories,
                                         FileOpOutcome *outcome) {
        (void)callbackContext;
        FileOpsController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return -ECANCELED;
        }
        AddAffectedDirectory(affectedDirectories, destination);
        uint64_t total = (uint64_t)memberCopy.count;
        uint64_t done = 0;
        for (NSString *member in memberCopy) {
            if (WaitWhilePausedOrCancelled(control)) {
                outcome.errorPath = member;
                return -ECANCELED;
            }
            NSString *target = [destination stringByAppendingPathComponent:member];
            struct stat st;
            if (lstat(target.fileSystemRepresentation, &st) == 0) {
                outcome.errorPath = target;
                outcome.errorMessage = [NSString stringWithFormat:@"The destination already exists:\\n%@", target];
                return -EEXIST;
            }
            if (errno != ENOENT) {
                outcome.errorPath = target;
                return -errno;
            }
            int rc = hykl_archive_extract_member(archive.fileSystemRepresentation,
                                                     member.fileSystemRepresentation,
                                                     destination.fileSystemRepresentation,
                                                     control, NULL, 0);
            if (rc != 0) {
                outcome.errorPath = member;
                return rc;
            }
            done++;
            NSString *currentMember = member;
            uint64_t completed = done;
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf updateProgressWithPath:currentMember
                                          itemsDone:completed
                                         itemsTotal:total
                                          bytesDone:0
                                         bytesTotal:0];
            });
        }
        return 0;
    }];
}

- (void)copyPaths:(NSArray<NSString *> *)sourcePaths toDirectory:(NSString *)destinationDirectory
{
    [self copyPathsInternal:sourcePaths toDirectory:destinationDirectory clearCutOnSuccess:NO];
}

- (void)movePaths:(NSArray<NSString *> *)sourcePaths toDirectory:(NSString *)destinationDirectory
{
    [self movePathsInternal:sourcePaths toDirectory:destinationDirectory clearCutOnSuccess:NO];
}

- (void)copyPathsInternal:(NSArray<NSString *> *)paths
              toDirectory:(NSString *)destinationDirectory
        clearCutOnSuccess:(BOOL)clearCutOnSuccess
{
    NSArray<NSString *> *sources = NormalizedPaths(paths);
    NSString *destination = NormalizedPath(destinationDirectory);
    if (sources.count == 0 || destination.length == 0) {
        return;
    }
    __weak FileOpsController *weakSelf = self;
    [self enqueueOperationWithTitle:@"Copy"
                          firstPath:sources.firstObject
                  clearCutOnSuccess:clearCutOnSuccess
                               body:^int(HyklOpControl *control,
                                         FileOpCallbackContext *callbackContext,
                                         NSMutableSet<NSString *> *affectedDirectories,
                                         FileOpOutcome *outcome) {
        FileOpsController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return -ECANCELED;
        }
        AddAffectedDirectory(affectedDirectories, destination);
        for (NSString *source in sources) {
            AddAffectedDirectory(affectedDirectories, [source stringByDeletingLastPathComponent]);
            int rc = hykl_op_copy_path(source.fileSystemRepresentation,
                                          destination.fileSystemRepresentation,
                                          control,
                                          FileOpProgressCallback,
                                          FileOpConflictCallback,
                                          callbackContext);
            if (rc != 0) {
                outcome.errorPath = source;
                return rc;
            }
        }
        return 0;
    }];
}

- (void)movePathsInternal:(NSArray<NSString *> *)paths
              toDirectory:(NSString *)destinationDirectory
        clearCutOnSuccess:(BOOL)clearCutOnSuccess
{
    NSArray<NSString *> *sources = NormalizedPaths(paths);
    NSString *destination = NormalizedPath(destinationDirectory);
    if (sources.count == 0 || destination.length == 0) {
        return;
    }
    __weak FileOpsController *weakSelf = self;
    [self enqueueOperationWithTitle:@"Move"
                          firstPath:sources.firstObject
                  clearCutOnSuccess:clearCutOnSuccess
                               body:^int(HyklOpControl *control,
                                         FileOpCallbackContext *callbackContext,
                                         NSMutableSet<NSString *> *affectedDirectories,
                                         FileOpOutcome *outcome) {
        FileOpsController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return -ECANCELED;
        }
        AddAffectedDirectory(affectedDirectories, destination);
        for (NSString *source in sources) {
            AddAffectedDirectory(affectedDirectories, [source stringByDeletingLastPathComponent]);
            int rc = hykl_op_move_path(source.fileSystemRepresentation,
                                          destination.fileSystemRepresentation,
                                          control,
                                          FileOpProgressCallback,
                                          FileOpConflictCallback,
                                          callbackContext);
            if (rc != 0) {
                outcome.errorPath = source;
                return rc;
            }
        }
        return 0;
    }];
}

- (void)trashPaths:(NSArray<NSString *> *)paths
{
    NSArray<NSString *> *sources = NormalizedPaths(paths);
    if (sources.count == 0) {
        return;
    }
    __weak FileOpsController *weakSelf = self;
    [self enqueueOperationWithTitle:@"Move to Trash"
                          firstPath:sources.firstObject
                  clearCutOnSuccess:NO
                               body:^int(HyklOpControl *control,
                                         FileOpCallbackContext *callbackContext,
                                         NSMutableSet<NSString *> *affectedDirectories,
                                         FileOpOutcome *outcome) {
        (void)callbackContext;
        FileOpsController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return -ECANCELED;
        }
        NSFileManager *fileManager = [NSFileManager defaultManager];
        uint64_t total = (uint64_t)sources.count;
        uint64_t done = 0;
        NSString *firstPath = sources.firstObject;
        dispatch_async(dispatch_get_main_queue(), ^{
            [strongSelf updateProgressWithPath:firstPath
                                     itemsDone:0
                                    itemsTotal:total
                                     bytesDone:0
                                    bytesTotal:0];
        });
        for (NSString *source in sources) {
            AddAffectedDirectory(affectedDirectories, [source stringByDeletingLastPathComponent]);
            if (WaitWhilePausedOrCancelled(control)) {
                outcome.errorPath = source;
                return -ECANCELED;
            }
            NSURL *url = [NSURL fileURLWithPath:source];
            NSURL *resultingURL = nil;
            NSError *error = nil;
            BOOL trashed = [fileManager trashItemAtURL:url resultingItemURL:&resultingURL error:&error];
            if (!trashed) {
                outcome.errorPath = source;
                outcome.errorMessage = [strongSelf trashErrorMessageForError:error path:source];
                if (error != nil && [error.domain isEqualToString:NSPOSIXErrorDomain]) {
                    return -(int)error.code;
                }
                return -EIO;
            }
            done += 1;
            uint64_t doneCopy = done;
            NSString *pathCopy = source;
            dispatch_async(dispatch_get_main_queue(), ^{
                [strongSelf updateProgressWithPath:pathCopy
                                         itemsDone:doneCopy
                                        itemsTotal:total
                                         bytesDone:0
                                        bytesTotal:0];
            });
        }
        return 0;
    }];
}

- (void)deletePathsPermanently:(NSArray<NSString *> *)paths
{
    NSArray<NSString *> *sources = NormalizedPaths(paths);
    if (sources.count == 0) {
        return;
    }
    __weak FileOpsController *weakSelf = self;
    [self enqueueOperationWithTitle:@"Delete Permanently"
                          firstPath:sources.firstObject
                  clearCutOnSuccess:NO
                               body:^int(HyklOpControl *control,
                                         FileOpCallbackContext *callbackContext,
                                         NSMutableSet<NSString *> *affectedDirectories,
                                         FileOpOutcome *outcome) {
        FileOpsController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return -ECANCELED;
        }
        for (NSString *source in sources) {
            AddAffectedDirectory(affectedDirectories, [source stringByDeletingLastPathComponent]);
            int rc = hykl_op_delete_recursive(source.fileSystemRepresentation,
                                                 control,
                                                 FileOpProgressCallback,
                                                 callbackContext);
            if (rc != 0) {
                outcome.errorPath = source;
                return rc;
            }
        }
        return 0;
    }];
}

- (void)createDirectoryAtPath:(NSString *)path
{
    NSString *normalized = NormalizedPath(path);
    if (normalized.length == 0) {
        return;
    }
    __weak FileOpsController *weakSelf = self;
    dispatch_async(self.opsQueue, ^{
        @autoreleasepool {
            int rc = hykl_op_mkdir(normalized.fileSystemRepresentation);
            dispatch_async(dispatch_get_main_queue(), ^{
                FileOpsController *strongSelf = weakSelf;
                if (strongSelf == nil) {
                    return;
                }
                if (rc != 0) {
                    [strongSelf presentErrorAlertWithTitle:@"New Folder Failed"
                                                   message:[strongSelf errorMessageForCode:-rc path:normalized]];
                    return;
                }
                NSArray<NSString *> *directories = @[[normalized stringByDeletingLastPathComponent]];
                [[NSNotificationCenter defaultCenter]
                    postNotificationName:HyklFileOperationsDidFinishNotification
                                  object:strongSelf
                                userInfo:@{ HyklAffectedDirectoriesKey : directories }];
            });
        }
    });
}

- (void)renamePath:(NSString *)sourcePath toPath:(NSString *)destinationPath
{
    NSString *source = NormalizedPath(sourcePath);
    NSString *destination = NormalizedPath(destinationPath);
    if (source.length == 0 || destination.length == 0) {
        return;
    }
    __weak FileOpsController *weakSelf = self;
    dispatch_async(self.opsQueue, ^{
        @autoreleasepool {
            int rc = hykl_op_rename(source.fileSystemRepresentation, destination.fileSystemRepresentation);
            dispatch_async(dispatch_get_main_queue(), ^{
                FileOpsController *strongSelf = weakSelf;
                if (strongSelf == nil) {
                    return;
                }
                if (rc != 0) {
                    [strongSelf presentErrorAlertWithTitle:@"Rename Failed"
                                                   message:[strongSelf errorMessageForCode:-rc path:destination]];
                    return;
                }
                NSMutableSet<NSString *> *directories = [NSMutableSet set];
                AddAffectedDirectory(directories, [source stringByDeletingLastPathComponent]);
                AddAffectedDirectory(directories, [destination stringByDeletingLastPathComponent]);
                [[NSNotificationCenter defaultCenter]
                    postNotificationName:HyklFileOperationsDidFinishNotification
                                  object:strongSelf
                                userInfo:@{ HyklAffectedDirectoriesKey : [directories allObjects] }];
            });
        }
    });
}

#pragma mark - Queue and job lifecycle

- (void)enqueueOperationWithTitle:(NSString *)title
                        firstPath:(NSString *)firstPath
                 clearCutOnSuccess:(BOOL)clearCutOnSuccess
                             body:(FileOpBody)body
{
    self.queuedJobs += 1;
    [self updateQueueLabel];
    __weak FileOpsController *weakSelf = self;
    dispatch_async(self.opsQueue, ^{
        @autoreleasepool {
            FileOpsController *strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            HyklOpControl control;
            int initRc = hykl_op_control_init(&control);
            if (initRc != 0) {
                dispatch_sync(dispatch_get_main_queue(), ^{
                    [strongSelf finishJobWithReturnCode:initRc
                                              errorPath:firstPath
                                           errorMessage:nil
                                   affectedDirectories:@[]
                                      clearCutOnSuccess:NO];
                });
                return;
            }
            HyklOpControl *controlPointer = &control;
            FileOpCallbackContext callbackContext = { strongSelf, controlPointer };
            dispatch_sync(dispatch_get_main_queue(), ^{
                [strongSelf beginJobWithTitle:title firstPath:firstPath control:controlPointer];
            });

            NSMutableSet<NSString *> *affectedDirectories = [NSMutableSet set];
            FileOpOutcome *outcome = [[FileOpOutcome alloc] init];
            int rc = body(controlPointer, &callbackContext, affectedDirectories, outcome);
            NSArray<NSString *> *affected = [affectedDirectories allObjects];
            NSString *errorPath = outcome.errorPath;
            NSString *errorMessage = outcome.errorMessage;

            dispatch_sync(dispatch_get_main_queue(), ^{
                [strongSelf finishJobWithReturnCode:rc
                                          errorPath:errorPath
                                       errorMessage:errorMessage
                               affectedDirectories:affected
                                  clearCutOnSuccess:clearCutOnSuccess];
            });
            hykl_op_control_destroy(&control);
        }
    });
}

- (void)beginJobWithTitle:(NSString *)title
                firstPath:(NSString *)firstPath
                  control:(HyklOpControl *)control
{
    self.activeControl = control;
    self.operationPaused = NO;
    self.currentOperationTitle = title;
    [self ensureProgressPanel];
    if (self.progressPanel == nil) {
        return;
    }
    if (self.queuedJobs > 1) {
        self.operationTitleLabel.stringValue =
            [NSString stringWithFormat:@"%@ (%ld queued)", title, (long)(self.queuedJobs - 1)];
    } else {
        self.operationTitleLabel.stringValue = title;
    }
    self.currentPathLabel.stringValue = firstPath ?: @"";
    self.progressIndicator.doubleValue = 0.0;
    self.countersLabel.stringValue = @"0 items";
    self.pauseButton.title = @"Pause";
    self.pauseButton.enabled = YES;
    self.cancelButton.enabled = YES;
    [self applyTheme];
    [self updateQueueLabel];
    if (!self.progressPanel.isVisible) {
        [self.progressPanel center];
    }
    [self.progressPanel orderFront:nil];
}

- (void)finishJobWithReturnCode:(int)rc
                      errorPath:(nullable NSString *)errorPath
                   errorMessage:(nullable NSString *)errorMessage
           affectedDirectories:(NSArray<NSString *> *)affectedDirectories
              clearCutOnSuccess:(BOOL)clearCutOnSuccess
{
    self.activeControl = NULL;
    self.operationPaused = NO;
    if (self.queuedJobs > 0) {
        self.queuedJobs -= 1;
    }
    [self updateQueueLabel];
    if (self.queuedJobs == 0) {
        [self.progressPanel orderOut:nil];
        self.pauseButton.title = @"Pause";
        [self applyTheme];
    }
    if (rc == 0 && clearCutOnSuccess) {
        [self clearPasteboardAfterCut];
    }
    if (affectedDirectories.count > 0) {
        [[NSNotificationCenter defaultCenter]
            postNotificationName:HyklFileOperationsDidFinishNotification
                          object:self
                        userInfo:@{ HyklAffectedDirectoriesKey : affectedDirectories }];
    }
    if (rc < 0 && rc != -ECANCELED) {
        int code = -rc;
        NSString *message = errorMessage;
        if (message.length == 0) {
            message = [self errorMessageForCode:code path:errorPath];
        }
        NSString *alertTitle = [NSString stringWithFormat:@"%@ Failed", self.currentOperationTitle];
        [self presentErrorAlertWithTitle:alertTitle message:message];
    }
}

- (void)updateProgressWithPath:(NSString *)path
                     itemsDone:(uint64_t)itemsDone
                    itemsTotal:(uint64_t)itemsTotal
                     bytesDone:(uint64_t)bytesDone
                    bytesTotal:(uint64_t)bytesTotal
{
    if (self.activeControl == NULL || self.progressPanel == nil) {
        return;
    }
    self.currentPathLabel.stringValue = path.length > 0 ? path : @"";
    self.countersLabel.stringValue =
        [NSString stringWithFormat:@"%llu / %llu items  ·  %@ / %@",
                                   (unsigned long long)itemsDone,
                                   (unsigned long long)itemsTotal,
                                   FormatByteCount(bytesDone),
                                   FormatByteCount(bytesTotal)];
    double fraction = 0.0;
    if (bytesTotal > 0) {
        fraction = (double)bytesDone / (double)bytesTotal;
    } else if (itemsTotal > 0) {
        fraction = (double)itemsDone / (double)itemsTotal;
    }
    if (fraction < 0.0) {
        fraction = 0.0;
    } else if (fraction > 1.0) {
        fraction = 1.0;
    }
    self.progressIndicator.doubleValue = fraction;
}

- (void)updateQueueLabel
{
    if (self.queueLabel == nil) {
        return;
    }
    self.queueLabel.stringValue = [NSString stringWithFormat:@"Queue: %ld", (long)self.queuedJobs];
}

#pragma mark - Progress panel

- (void)ensureProgressPanel
{
    if (self.progressPanel != nil) {
        return;
    }
    NSRect contentRect = NSMakeRect(0.0, 0.0, 460.0, 172.0);
    NSWindowStyleMask styleMask = NSWindowStyleMaskTitled
                                | NSWindowStyleMaskClosable
                                | NSWindowStyleMaskUtilityWindow;
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:contentRect
                                                styleMask:styleMask
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.title = @"File Operations";
    panel.floatingPanel = YES;
    panel.hidesOnDeactivate = NO;
    panel.becomesKeyOnlyIfNeeded = YES;
    panel.releasedWhenClosed = NO;
    panel.delegate = self;
    panel.minSize = contentRect.size;
    panel.maxSize = contentRect.size;

    NSView *content = [[NSView alloc] initWithFrame:contentRect];

    NSTextField *titleLabel = MakePanelLabel(NSMakeRect(16.0, 140.0, 428.0, 20.0), 13.0, YES);
    titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    NSTextField *pathLabel = MakePanelLabel(NSMakeRect(16.0, 114.0, 428.0, 18.0), 11.0, NO);
    pathLabel.textColor = [NSColor secondaryLabelColor];

    NSProgressIndicator *indicator = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(16.0, 88.0, 428.0, 16.0)];
    indicator.style = NSProgressIndicatorStyleBar;
    indicator.indeterminate = NO;
    indicator.minValue = 0.0;
    indicator.maxValue = 1.0;
    indicator.doubleValue = 0.0;
    indicator.controlSize = NSControlSizeSmall;

    NSTextField *counters = MakePanelLabel(NSMakeRect(16.0, 60.0, 276.0, 18.0), 11.0, NO);
    counters.lineBreakMode = NSLineBreakByTruncatingTail;
    NSTextField *queueLabel = MakePanelLabel(NSMakeRect(296.0, 60.0, 148.0, 18.0), 11.0, NO);
    queueLabel.alignment = NSTextAlignmentRight;
    queueLabel.textColor = [NSColor secondaryLabelColor];

    NSButton *pauseButton = [NSButton buttonWithTitle:@"Pause"
                                               target:self
                                               action:@selector(pauseButtonClicked:)];
    pauseButton.frame = NSMakeRect(252.0, 16.0, 92.0, 30.0);
    pauseButton.bezelStyle = NSBezelStyleRounded;
    NSButton *cancelButton = [NSButton buttonWithTitle:@"Cancel"
                                                target:self
                                                action:@selector(cancelButtonClicked:)];
    cancelButton.frame = NSMakeRect(352.0, 16.0, 92.0, 30.0);
    cancelButton.bezelStyle = NSBezelStyleRounded;

    [content addSubview:titleLabel];
    [content addSubview:pathLabel];
    [content addSubview:indicator];
    [content addSubview:counters];
    [content addSubview:queueLabel];
    [content addSubview:pauseButton];
    [content addSubview:cancelButton];
    panel.contentView = content;

    self.progressPanel = panel;
    self.operationTitleLabel = titleLabel;
    self.currentPathLabel = pathLabel;
    self.progressIndicator = indicator;
    self.countersLabel = counters;
    self.queueLabel = queueLabel;
    self.pauseButton = pauseButton;
    self.cancelButton = cancelButton;
    [self applyTheme];
    [self updateQueueLabel];
}

- (void)applyTheme
{
    if (self.progressPanel == nil) {
        return;
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSFont *smallFont = [ThemeManager uiSmallFont];
    self.progressPanel.appearance = [NSAppearance appearanceNamed:theme.isDark
        ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    self.progressPanel.backgroundColor = theme.windowBg;
    NSView *content = self.progressPanel.contentView;
    content.wantsLayer = YES;
    content.layer.backgroundColor = theme.windowBg.CGColor;
    self.operationTitleLabel.textColor = theme.textPrimary;
    self.currentPathLabel.textColor = theme.textSecondary;
    self.countersLabel.textColor = theme.textPrimary;
    self.queueLabel.textColor = theme.textSecondary;
    NSArray<NSButton *> *buttons = @[self.pauseButton, self.cancelButton];
    for (NSButton *button in buttons) {
        NSString *title = button.title;
        button.bordered = NO;
        button.wantsLayer = YES;
        button.font = smallFont;
        button.attributedTitle = [[NSAttributedString alloc] initWithString:title ?: @"" attributes:@{
            NSFontAttributeName: smallFont,
            NSForegroundColorAttributeName: theme.textPrimary
        }];
        button.contentTintColor = theme.accent;
        button.layer.backgroundColor = theme.paneActiveBg.CGColor;
        button.layer.borderColor = theme.hairline.CGColor;
        button.layer.borderWidth = 1.0;
        button.layer.cornerRadius = 3.0;
    }
    [content setNeedsDisplay:YES];
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    [self applyTheme];
}

- (void)pauseButtonClicked:(id)sender
{
    (void)sender;
    if (self.activeControl == NULL) {
        return;
    }
    self.operationPaused = !self.operationPaused;
    hykl_op_control_set_paused(self.activeControl, self.operationPaused);
    self.pauseButton.title = self.operationPaused ? @"Resume" : @"Pause";
    [self applyTheme];
}

- (void)cancelButtonClicked:(id)sender
{
    (void)sender;
    if (self.activeControl == NULL) {
        return;
    }
    self.operationPaused = NO;
    self.pauseButton.title = @"Pause";
    self.cancelButton.enabled = NO;
    hykl_op_control_cancel(self.activeControl);
}

- (BOOL)windowShouldClose:(NSWindow *)sender
{
    (void)sender;
    if (self.activeControl != NULL) {
        self.operationPaused = NO;
        self.pauseButton.title = @"Pause";
        hykl_op_control_cancel(self.activeControl);
    }
    return YES;
}

#pragma mark - Alerts

- (HyklConflictAction)promptForConflictFromSource:(NSString *)srcPath
                                         destination:(NSString *)dstPath
                                         isDirectory:(BOOL)isDirectory
                                             control:(HyklOpControl *)control
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = isDirectory ? @"Folder Already Exists" : @"File Already Exists";
    NSString *name = dstPath.lastPathComponent;
    NSString *parent = dstPath.stringByDeletingLastPathComponent;
    alert.informativeText = [NSString stringWithFormat:@"“%@” already exists in “%@”.\nSource: %@",
                                                       name.length > 0 ? name : dstPath,
                                                       parent.length > 0 ? parent : @"/",
                                                       srcPath];
    [alert addButtonWithTitle:isDirectory ? @"Merge" : @"Replace"];
    [alert addButtonWithTitle:@"Skip"];
    [alert addButtonWithTitle:@"Keep Both"];
    [alert addButtonWithTitle:@"Cancel"];

    NSButton *applyAll = [NSButton checkboxWithTitle:@"Apply to all" target:nil action:nil];
    applyAll.frame = NSMakeRect(4.0, 3.0, 220.0, 22.0);
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 240.0, 28.0)];
    [accessory addSubview:applyAll];
    alert.accessoryView = accessory;

    NSModalResponse response = [alert runModal];
    HyklConflictAction action;
    if (response == NSAlertFirstButtonReturn) {
        action = isDirectory ? HYKL_CONFLICT_MERGE : HYKL_CONFLICT_REPLACE;
    } else if (response == NSAlertSecondButtonReturn) {
        action = HYKL_CONFLICT_SKIP;
    } else if (response == NSAlertThirdButtonReturn) {
        action = HYKL_CONFLICT_KEEP_BOTH;
    } else {
        action = HYKL_CONFLICT_CANCEL_ALL;
    }
    if (applyAll.state == NSControlStateValueOn && control != NULL) {
        hykl_op_control_set_apply_all(control, action);
    }
    return action;
}

- (void)presentErrorAlertWithTitle:(NSString *)title message:(NSString *)message
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title;
    alert.informativeText = message.length > 0 ? message : @"The operation failed.";
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

- (NSString *)errorMessageForCode:(int)code path:(nullable NSString *)path
{
    const char *raw = strerror(code);
    NSString *reason = raw != NULL ? ([NSString stringWithUTF8String:raw] ?: @"Unknown error")
                                   : [NSString stringWithFormat:@"Error %d", code];
    NSMutableString *message = [NSMutableString stringWithString:reason];
    if (path.length > 0) {
        [message appendFormat:@"\n%@", path];
    }
    if (code == EACCES || code == EPERM) {
        [message appendString:@"\n\nPermission denied. If this location is protected, grant Hykl Full Disk Access in System Settings > Privacy & Security."];
    }
    return message;
}

- (NSString *)trashErrorMessageForError:(nullable NSError *)error path:(NSString *)path
{
    NSString *reason = error.localizedDescription ?: @"Could not move the item to the Trash.";
    NSMutableString *message = [NSMutableString stringWithFormat:@"%@\n%@", reason, path];
    BOOL permissionDenied = NO;
    if (error != nil) {
        if ([error.domain isEqualToString:NSCocoaErrorDomain]
            && (error.code == NSFileReadNoPermissionError || error.code == NSFileWriteNoPermissionError)) {
            permissionDenied = YES;
        } else if ([error.domain isEqualToString:NSPOSIXErrorDomain]
                   && (error.code == EACCES || error.code == EPERM)) {
            permissionDenied = YES;
        }
    }
    if (permissionDenied) {
        [message appendString:@"\n\nPermission denied. If this location is protected, grant Hykl Full Disk Access in System Settings > Privacy & Security."];
    }
    return message;
}

#pragma mark - Clipboard

- (void)writePasteboardPaths:(NSArray<NSString *> *)paths isCut:(BOOL)isCut
{
    NSArray<NSString *> *normalized = NormalizedPaths(paths);
    if (normalized.count == 0) {
        return;
    }
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithCapacity:normalized.count];
    for (NSString *path in normalized) {
        [urls addObject:[NSURL fileURLWithPath:path]];
    }
    [pasteboard writeObjects:urls];
    self.pasteboardChangeCount = pasteboard.changeCount;
    self.cutPaths = isCut ? normalized : @[];
    [[NSNotificationCenter defaultCenter] postNotificationName:HyklClipboardStateDidChangeNotification
                                                        object:self];
}

- (void)copyPathsToPasteboard:(NSArray<NSString *> *)sourcePaths
{
    [self writePasteboardPaths:sourcePaths isCut:NO];
}

- (void)cutPathsToPasteboard:(NSArray<NSString *> *)sourcePaths
{
    [self writePasteboardPaths:sourcePaths isCut:YES];
}

- (NSArray<NSString *> *)filePathsOnPasteboard
{
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    NSDictionary *options = @{ NSPasteboardURLReadingFileURLsOnlyKey : @YES };
    NSArray<NSURL *> *urls = [pasteboard readObjectsForClasses:@[[NSURL class]] options:options];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (id object in urls) {
        if (![object isKindOfClass:[NSURL class]]) {
            continue;
        }
        NSURL *url = (NSURL *)object;
        if (url.isFileURL && url.path.length > 0) {
            [paths addObject:url.path];
        }
    }
    return NormalizedPaths(paths);
}

- (void)pasteIntoDirectory:(NSString *)destinationDirectory
{
    NSString *destination = NormalizedPath(destinationDirectory);
    if (destination.length == 0) {
        return;
    }
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    NSInteger changeCount = pasteboard.changeCount;
    BOOL isCut = NO;
    NSArray<NSString *> *paths = nil;
    if (changeCount == self.pasteboardChangeCount && self.cutPaths.count > 0) {
        isCut = YES;
        paths = self.cutPaths;
    } else {
        if (changeCount != self.pasteboardChangeCount) {
            BOOL hadCutPaths = self.cutPaths.count > 0;
            self.pasteboardChangeCount = changeCount;
            if (hadCutPaths) {
                self.cutPaths = @[];
                [[NSNotificationCenter defaultCenter] postNotificationName:HyklClipboardStateDidChangeNotification
                                                                    object:self];
            }
        }
        paths = [self filePathsOnPasteboard];
    }
    if (paths.count == 0) {
        return;
    }
    if (isCut) {
        [self movePathsInternal:paths toDirectory:destination clearCutOnSuccess:YES];
    } else {
        [self copyPathsInternal:paths toDirectory:destination clearCutOnSuccess:NO];
    }
}

- (BOOL)isPathCut:(NSString *)path
{
    if (self.cutPaths.count == 0 || path.length == 0) {
        return false;
    }
    NSString *normalized = NormalizedPath(path);
    return [self.cutPaths containsObject:normalized];
}

- (void)clearCutState
{
    if (self.cutPaths.count == 0) {
        return;
    }
    self.cutPaths = @[];
    [[NSNotificationCenter defaultCenter] postNotificationName:HyklClipboardStateDidChangeNotification
                                                        object:self];
}

- (void)clearPasteboardAfterCut
{
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    self.pasteboardChangeCount = pasteboard.changeCount;
    self.cutPaths = @[];
    [[NSNotificationCenter defaultCenter] postNotificationName:HyklClipboardStateDidChangeNotification
                                                        object:self];
}

@end
