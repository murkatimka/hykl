#import <AppKit/AppKit.h>
#include "vfs.h"

NS_ASSUME_NONNULL_BEGIN

@interface HyklFileIconProvider : NSObject
+ (NSImage *)imageForEntry:(const HyklEntry *)entry
                      name:(NSString *)name
                  fullPath:(NSString *)fullPath;
+ (NSColor *)tintForEntry:(const HyklEntry *)entry name:(NSString *)name;
+ (void)clearCache;
@end

NS_ASSUME_NONNULL_END
