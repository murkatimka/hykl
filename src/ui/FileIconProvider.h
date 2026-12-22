#import <AppKit/AppKit.h>
#include "vfs.h"

NS_ASSUME_NONNULL_BEGIN

@interface HyklFileIconProvider : NSObject
+ (NSImage *)imageForEntry:(const HyklEntry *)entry name:(NSString *)name;
+ (NSColor *)tintForEntry:(const HyklEntry *)entry name:(NSString *)name;
@end

NS_ASSUME_NONNULL_END
