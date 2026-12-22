#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class HyklThemeManager;

@interface HyklPaneAppearance : NSObject
+ (void)applyTheme:(HyklThemeManager *)theme
             root:(NSView *)root
            table:(NSTableView *)table
         pathField:(NSTextField *)pathField
       filterField:(NSSearchField *)filterField
           tabBar:(NSStackView *)tabBar
       statusField:(NSTextField *)statusField
            active:(BOOL)active;
@end

NS_ASSUME_NONNULL_END
