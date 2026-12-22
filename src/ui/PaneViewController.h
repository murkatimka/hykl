#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class PaneViewController;

@protocol PaneViewControllerDelegate <NSObject>
@optional
- (void)paneDidBecomeActive:(PaneViewController *)pane;
- (void)paneDidRequestSwitchPane:(PaneViewController *)pane;
- (void)paneDidRequestFocusLeftPane:(PaneViewController *)pane;
- (void)paneDidRequestFocusRightPane:(PaneViewController *)pane;
- (void)paneDidRequestQuickLook:(PaneViewController *)pane;
- (void)paneDidRequestSearch:(PaneViewController *)pane;
- (void)paneDidRequestBatchRename:(PaneViewController *)pane;
- (void)paneDidRequestCloseWindow:(PaneViewController *)pane;
- (void)pane:(PaneViewController *)pane didRequestTransferPickerForMove:(BOOL)move;
- (void)pane:(PaneViewController *)pane didNavigateToPath:(NSString *)path;
- (void)pane:(PaneViewController *)pane didRequestArchivePreviewURL:(NSURL *)url;
@end

/* One file-manager pane: path field, live filter, virtualized table,
   status bar, async directory loading and an event-driven vnode watcher. */
@interface PaneViewController : NSViewController

@property (nonatomic, weak, nullable) id<PaneViewControllerDelegate> delegate;
@property (nonatomic, weak, nullable) PaneViewController *otherPane;
@property (nonatomic, copy, readonly) NSString *currentPath;
@property (nonatomic, assign, readonly, getter=isBrowsingArchive) BOOL browsingArchive;
@property (nonatomic, assign, readonly) NSUInteger tabCount;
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

/* File operations / Vim commands, also used by menu items. */
- (void)createFolder;
- (void)renameCurrentItem;
- (void)trashSelectedItems;
- (void)deleteSelectedItemsPermanently;
- (void)copySelectedToClipboard;
- (void)cutSelectedToClipboard;
- (void)pasteFromClipboard;
- (void)copySelectedToOtherPane;
- (void)moveSelectedToOtherPane;

/* Power features (Stage 4A). */
- (void)toggleCompareWithOtherPane;
- (void)calculateSelectedFolderSizes;
- (void)calculateAllFolderSizes;
- (void)openInTerminal;
- (void)revealPath:(NSString *)path;
- (NSArray<NSString *> *)selectedItemNames;
- (void)newTab;
- (void)closeCurrentTab;
- (void)selectNextTab;
- (void)selectPreviousTab;
- (void)quickLookSelectedItem;
- (void)showArchiveReadOnlyStatus;
- (void)showStatusMessage:(NSString *)message;
- (void)navigateToPinnedSlot:(NSUInteger)slot;
- (NSArray<NSString *> *)transferSelectionPaths;
- (NSArray<NSDictionary<NSString *, id> *> *)tabTransferTargets;
- (void)transferSelectionToDirectory:(NSString *)directory move:(BOOL)move;

@end

NS_ASSUME_NONNULL_END
