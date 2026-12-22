#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class PaneViewController;

@protocol PaneViewControllerDelegate <NSObject>
@optional
- (void)paneDidBecomeActive:(PaneViewController *)pane;
- (void)paneDidRequestSwitchPane:(PaneViewController *)pane;
- (void)paneDidRequestQuickLook:(PaneViewController *)pane;
@end

/* One file-manager pane: path field, live filter, virtualized table,
   status bar, async directory loading and an event-driven vnode watcher. */
@interface PaneViewController : NSViewController

@property (nonatomic, weak, nullable) id<PaneViewControllerDelegate> delegate;
@property (nonatomic, copy, readonly) NSString *currentPath;
@property (nonatomic, assign) BOOL showHidden; /* default NO */
@property (nonatomic, assign, getter=isActive) BOOL active;
@property (nonatomic, copy, readonly, nullable) NSURL *selectedURL;

- (instancetype)initWithInitialPath:(NSString *)path;

- (void)navigateToPath:(NSString *)path;
- (void)navigateToParent;
- (void)reload;
- (void)toggleHiddenFiles;
- (void)focusPathField;
- (void)focusFilterField;
- (void)focusTable;

@end

NS_ASSUME_NONNULL_END
