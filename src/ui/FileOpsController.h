#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const FunclerFileOperationsDidFinishNotification;
extern NSString * const FunclerAffectedDirectoriesKey;
extern NSNotificationName const FunclerClipboardStateDidChangeNotification;

/* Serialized file-operation queue (copy, move, trash, delete, mkdir, rename),
   floating progress panel, conflict/error alerts and the internal clipboard. */
@interface FileOpsController : NSObject

+ (instancetype)sharedController;

@property (nonatomic, copy, readonly) NSArray<NSString *> *cutPaths;

- (void)copyPaths:(NSArray<NSString *> *)sourcePaths
      toDirectory:(NSString *)destinationDirectory;
- (void)movePaths:(NSArray<NSString *> *)sourcePaths
      toDirectory:(NSString *)destinationDirectory;
- (void)extractArchiveMembers:(NSArray<NSString *> *)members
                  fromArchive:(NSString *)archivePath
                  toDirectory:(NSString *)destinationDirectory;
- (void)trashPaths:(NSArray<NSString *> *)paths;
- (void)deletePathsPermanently:(NSArray<NSString *> *)paths;

- (void)createDirectoryAtPath:(NSString *)path;
- (void)renamePath:(NSString *)sourcePath toPath:(NSString *)destinationPath;

- (void)copyPathsToPasteboard:(NSArray<NSString *> *)sourcePaths;
- (void)cutPathsToPasteboard:(NSArray<NSString *> *)sourcePaths;
- (void)pasteIntoDirectory:(NSString *)destinationDirectory;
- (BOOL)isPathCut:(NSString *)path;
- (void)clearCutState;

@end

NS_ASSUME_NONNULL_END
