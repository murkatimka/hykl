#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <Quartz/Quartz.h>
#import <unistd.h>

#import "BatchRenameController.h"
#import "HyklWindow.h"
#import "KeybindingsManager.h"
#import "PaneViewController.h"
#import "PinnedBarView.h"
#import "SearchController.h"
#import "SettingsController.h"
#import "ShortcutsOverlayView.h"
#import "ThemeManager.h"
#import "TransferPickerController.h"
#import "vfs.h"

@interface HyklSplitView : NSSplitView
@property (nonatomic, strong) NSColor *separatorColor;
@end

@implementation HyklSplitView
- (CGFloat)dividerThickness
{
    return 1.0;
}
- (void)drawDividerInRect:(NSRect)rect
{
    [self.separatorColor setFill];
    NSRectFill(rect);
}
@end

static NSString *HyklQueryValue(NSURLComponents *components, NSString *name)
{
    for (NSURLQueryItem *item in components.queryItems ?: @[]) {
        if (![item.name isEqualToString:name]) {
            continue;
        }
        NSString *value = item.value ?: @"";
        if ([value containsString:@"%"]) {
            NSString *decoded = [value stringByRemovingPercentEncoding];
            if (decoded != nil) {
                value = decoded;
            }
        }
        return value;
    }
    return nil;
}

static BOOL HyklURLIsThemeLink(NSURL *url)
{
    if (![url isKindOfClass:[NSURL class]] || url.isFileURL) {
        return NO;
    }
    if (![url.scheme.lowercaseString isEqualToString:@"hykl"]) {
        return NO;
    }
    NSURLComponents *components =
        [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    return [components.host.lowercaseString isEqualToString:@"theme"];
}

@interface AppDelegate : NSObject <NSApplicationDelegate, PaneViewControllerDelegate,
                                  SearchControllerDelegate, BatchRenameControllerDelegate,
                                  PinnedBarViewDelegate, TransferPickerControllerDelegate,
                                  QLPreviewPanelDataSource, QLPreviewPanelDelegate>
@property (nonatomic, strong) HyklWindow *window;
@property (nonatomic, strong) NSSplitView *splitView;
@property (nonatomic, strong) PinnedBarView *pinnedBar;
@property (nonatomic, strong) PaneViewController *leftPane;
@property (nonatomic, strong) PaneViewController *rightPane;
@property (nonatomic, weak) PaneViewController *activePane;
@property (nonatomic, strong, nullable) NSURL *previewURL;
@property (nonatomic, strong, nullable) id eventMonitor;
@property (nonatomic, strong, nullable) SearchController *searchController;
@property (nonatomic, strong, nullable) BatchRenameController *batchRenameController;
@property (nonatomic, strong, nullable) TransferPickerController *transferPickerController;
@property (nonatomic, strong, nullable) SettingsController *settingsController;
@property (nonatomic, weak, nullable) PaneViewController *transferSourcePane;
@property (nonatomic, assign) BOOL transferMove;
@property (nonatomic, copy) NSArray<NSString *> *recentPaths;
@property (nonatomic, copy) NSArray<NSURL *> *pendingOpenURLs;
@property (nonatomic, copy) NSString *archiveCacheRoot;
@property (nonatomic, strong, nullable) NSMenu *themeMenu;
@property (nonatomic, strong, nullable) ShortcutsOverlayView *shortcutsOverlay;
@property (nonatomic, strong, nullable) NSMutableDictionary<NSString *, NSMenuItem *> *actionMenuItems;
@end

@interface AppDelegate ()
- (void)buildMainMenu;
- (void)setActivePane:(PaneViewController *)pane focusTable:(BOOL)focusTable;
- (void)switchActivePane;
- (void)createFolderAction:(id)sender;
- (void)renameAction:(id)sender;
- (void)trashAction:(id)sender;
- (void)deletePermanentlyAction:(id)sender;
- (void)copyToOtherPaneAction:(id)sender;
- (void)moveToOtherPaneAction:(id)sender;
- (void)searchAction:(id)sender;
- (void)batchRenameAction:(id)sender;
- (void)calculateSelectedFolderSizeAction:(id)sender;
- (void)calculateAllFolderSizesAction:(id)sender;
- (void)openInTerminalAction:(id)sender;
- (void)showSearchPanel;
- (void)showBatchRenamePanel;
- (void)toggleQuickLook;
- (void)processOpenURLs:(NSArray<NSURL *> *)urls;
- (BOOL)handleHyklURL:(NSURL *)url;
- (nullable NSString *)resolvedPathFromQueryValue:(nullable NSString *)value;
- (PaneViewController *)targetPaneForQueryValue:(nullable NSString *)value;
- (void)newTabAction:(id)sender;
- (void)closeTabOrWindowAction:(id)sender;
- (void)nextTabAction:(id)sender;
- (void)previousTabAction:(id)sender;
- (void)settingsAction:(id)sender;
- (void)showSettingsPanel;
- (void)showTransferPickerForPane:(PaneViewController *)pane move:(BOOL)move;
- (void)recordRecentPath:(NSString *)path;
- (NSString *)normalizedTransferPath:(NSString *)path;
- (NSString *)transferTitleForPath:(NSString *)path fallback:(NSString *)fallback;
- (void)themeDidChange:(NSNotification *)notification;
- (void)applyCurrentTheme;
- (void)updateThemeMenu;
- (void)selectThemeAction:(NSMenuItem *)sender;
- (void)cycleThemeAction:(id)sender;
- (void)registerMenuItem:(NSMenuItem *)item forAction:(NSString *)action;
- (void)syncMenuKeyEquivalents;
- (void)keybindingsDidChange:(NSNotification *)notification;
- (void)toggleShortcutsOverlay;
- (NSEvent *)handleMonitoredKeyDown:(NSEvent *)event;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    (void)notification;
    ThemeManager *themeManager = ThemeManager.sharedManager;
    HyklTheme *currentTheme = themeManager.currentTheme;
    [self buildMainMenu];
    if (self.pendingOpenURLs == nil) {
        self.pendingOpenURLs = @[];
    }
    if (self.recentPaths == nil) {
        self.recentPaths = @[];
    }
    self.archiveCacheRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"hykl-archive-%d", getpid()]];
    [[NSFileManager defaultManager] createDirectoryAtPath:self.archiveCacheRoot
                              withIntermediateDirectories:YES attributes:nil error:nil];

    NSRect contentRect = NSMakeRect(0.0, 0.0, 1200.0, 750.0);
    NSWindowStyleMask initialMask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
        | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        | NSWindowStyleMaskFullSizeContentView;
    HyklWindow *window = [[HyklWindow alloc] initWithContentRect:contentRect
                                                             styleMask:initialMask
                                                               backing:NSBackingStoreBuffered
                                                                 defer:NO];
    window.title = @"Hykl";
    window.releasedWhenClosed = NO;
    window.minSize = NSMakeSize(700.0, 450.0);
    window.titlebarAppearsTransparent = YES;
    window.backgroundColor = currentTheme.titlebarBg;
    window.appearance = [NSAppearance appearanceNamed:currentTheme.isDark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    [window applyBorderlessMode:themeManager.borderlessWindow];
    [window center];

    NSView *contentView = [[NSView alloc] initWithFrame:contentRect];
    contentView.wantsLayer = YES;
    contentView.layer.backgroundColor = currentTheme.windowBg.CGColor;
    window.contentView = contentView;

    PaneViewController *leftPane = [[PaneViewController alloc] initWithInitialPath:NSHomeDirectory()];
    leftPane.delegate = self;
    PaneViewController *rightPane = [[PaneViewController alloc] initWithInitialPath:NSHomeDirectory()];
    rightPane.delegate = self;
    leftPane.otherPane = rightPane;
    rightPane.otherPane = leftPane;
    self.leftPane = leftPane;
    self.rightPane = rightPane;

    PinnedBarView *pinnedBar = [[PinnedBarView alloc] initWithFrame:NSZeroRect];
    pinnedBar.translatesAutoresizingMaskIntoConstraints = NO;
    pinnedBar.delegate = self;
    self.pinnedBar = pinnedBar;

    HyklSplitView *splitView = [[HyklSplitView alloc] initWithFrame:NSZeroRect];
    splitView.translatesAutoresizingMaskIntoConstraints = NO;
    splitView.vertical = YES;
    splitView.dividerStyle = NSSplitViewDividerStyleThin;
    splitView.separatorColor = currentTheme.hairline;
    [splitView addArrangedSubview:leftPane.view];
    [splitView addArrangedSubview:rightPane.view];
    [contentView addSubview:pinnedBar];
    [contentView addSubview:splitView];
    [NSLayoutConstraint activateConstraints:@[
        [pinnedBar.topAnchor constraintEqualToAnchor:contentView.topAnchor],
        [pinnedBar.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor],
        [pinnedBar.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor],
        [pinnedBar.heightAnchor constraintEqualToConstant:32.0],
        [splitView.topAnchor constraintEqualToAnchor:pinnedBar.bottomAnchor],
        [splitView.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor],
        [splitView.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor],
        [splitView.bottomAnchor constraintEqualToAnchor:contentView.bottomAnchor],
    ]];
    self.splitView = splitView;
    self.window = window;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(themeDidChange:)
                                                 name:HyklThemeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keybindingsDidChange:)
                                                 name:HyklKeybindingsDidChangeNotification
                                               object:nil];
    BOOL onlyThemeLinks = self.pendingOpenURLs.count > 0;
    for (NSURL *url in self.pendingOpenURLs) {
        if (!HyklURLIsThemeLink(url)) {
            onlyThemeLinks = NO;
            break;
        }
    }
    if (onlyThemeLinks) {
        [window orderFront:nil];
    } else {
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }

    [splitView adjustSubviews];
    CGFloat half = (NSWidth(splitView.bounds) - splitView.dividerThickness) / 2.0;
    [splitView setPosition:half ofDividerAtIndex:0];
    [self setActivePane:leftPane focusTable:YES];

    __weak AppDelegate *weakSelf = self;
    self.eventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                             handler:^NSEvent * _Nullable(NSEvent * _Nonnull event) {
        AppDelegate *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return event;
        }
        return [strongSelf handleMonitoredKeyDown:event];
    }];
    if (self.pendingOpenURLs.count > 0) {
        NSArray<NSURL *> *pending = self.pendingOpenURLs;
        self.pendingOpenURLs = @[];
        [self processOpenURLs:pending];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
    (void)notification;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (self.eventMonitor != nil) {
        [NSEvent removeMonitor:self.eventMonitor];
        self.eventMonitor = nil;
    }
    if (self.archiveCacheRoot.length > 0) {
        [[NSFileManager defaultManager] removeItemAtPath:self.archiveCacheRoot error:nil];
    }
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls
{
    (void)application;
    if (self.window == nil) {
        NSMutableArray<NSURL *> *pending = [self.pendingOpenURLs mutableCopy] ?: [NSMutableArray array];
        [pending addObjectsFromArray:urls];
        self.pendingOpenURLs = [pending copy];
        return;
    }
    [self processOpenURLs:urls];
}

- (void)processOpenURLs:(NSArray<NSURL *> *)urls
{
    for (NSURL *url in urls) {
        if (![url isKindOfClass:[NSURL class]]) {
            continue;
        }
        if (url.isFileURL) {
            NSString *path = [[url.path stringByExpandingTildeInPath] stringByStandardizingPath];
            if (path.length == 0) {
                continue;
            }
            BOOL isDirectory = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory]
                && isDirectory) {
                [self.activePane navigateToPath:path];
            } else {
                [self.activePane revealPath:path];
            }
            [self.window makeKeyAndOrderFront:nil];
            [NSApp activateIgnoringOtherApps:YES];
            [self.activePane focusTable];
            return;
        }
        if ([url.scheme.lowercaseString isEqualToString:@"hykl"]) {
            [self handleHyklURL:url];
        }
    }
}

- (nullable NSString *)resolvedPathFromQueryValue:(nullable NSString *)value
{
    if (![value isKindOfClass:[NSString class]] || value.length == 0) {
        return nil;
    }
    NSString *expanded = [value stringByExpandingTildeInPath];
    if (expanded.length == 0) {
        return nil;
    }
    NSString *standardized = [expanded stringByStandardizingPath];
    if (standardized.length == 0 || ![standardized isAbsolutePath]) {
        return nil;
    }
    return standardized;
}

- (PaneViewController *)targetPaneForQueryValue:(nullable NSString *)value
{
    NSString *pane = [value isKindOfClass:[NSString class]] ? value.lowercaseString : @"";
    if ([pane isEqualToString:@"left"]) {
        return self.leftPane;
    }
    if ([pane isEqualToString:@"right"]) {
        return self.rightPane;
    }
    return self.activePane;
}

- (BOOL)handleHyklURL:(NSURL *)url
{
    NSURLComponents *components =
        [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (components == nil) {
        return NO;
    }
    NSString *action = components.host.lowercaseString;
    if (action.length == 0) {
        return NO;
    }
    if ([action isEqualToString:@"theme"]) {
        NSString *identifier = HyklQueryValue(components, @"id");
        if (identifier.length == 0) {
            return NO;
        }
        [ThemeManager.sharedManager selectThemeWithIdentifier:identifier];
        return YES;
    }
    if (![action isEqualToString:@"open"] && ![action isEqualToString:@"reveal"]) {
        return NO;
    }
    NSString *path = [self resolvedPathFromQueryValue:HyklQueryValue(components, @"path")];
    if (path == nil) {
        return NO;
    }
    PaneViewController *target =
        [self targetPaneForQueryValue:HyklQueryValue(components, @"pane")];
    if (target == nil) {
        return NO;
    }
    if (target != self.activePane) {
        [self setActivePane:target focusTable:NO];
    }
    if ([action isEqualToString:@"open"]) {
        BOOL isDirectory = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory]
            && isDirectory) {
            [target navigateToPath:path];
        } else {
            [target revealPath:path];
        }
    } else {
        [target revealPath:path];
    }
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [target focusTable];
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
    (void)sender;
    return YES;
}

#pragma mark - Active pane

- (void)setActivePane:(PaneViewController *)pane focusTable:(BOOL)focusTable
{
    if (pane == nil) {
        return;
    }
    if (self.activePane != pane) {
        self.activePane.active = NO;
        pane.active = YES;
        self.activePane = pane;
    }
    if (pane == self.activePane) {
        self.pinnedBar.activePath = pane.currentPath;
    }
    if (focusTable) {
        [pane focusTable];
    }
}

- (void)switchActivePane
{
    PaneViewController *target = self.activePane == self.leftPane ? self.rightPane : self.leftPane;
    [self setActivePane:target focusTable:YES];
}

#pragma mark - PaneViewControllerDelegate

- (void)paneDidBecomeActive:(PaneViewController *)pane
{
    [self setActivePane:pane focusTable:NO];
}

- (void)paneDidRequestSwitchPane:(PaneViewController *)pane
{
    (void)pane;
    [self switchActivePane];
}

- (void)paneDidRequestFocusLeftPane:(PaneViewController *)pane
{
    (void)pane;
    [self setActivePane:self.leftPane focusTable:YES];
}

- (void)paneDidRequestFocusRightPane:(PaneViewController *)pane
{
    (void)pane;
    [self setActivePane:self.rightPane focusTable:YES];
}

- (void)paneDidRequestQuickLook:(PaneViewController *)pane
{
    (void)pane;
    [self toggleQuickLook];
}

- (void)paneDidRequestSearch:(PaneViewController *)pane
{
    (void)pane;
    [self showSearchPanel];
}

- (void)paneDidRequestBatchRename:(PaneViewController *)pane
{
    (void)pane;
    [self showBatchRenamePanel];
}

- (void)paneDidRequestCloseWindow:(PaneViewController *)pane
{
    (void)pane;
    [self.window performClose:nil];
}

- (void)pane:(PaneViewController *)pane didNavigateToPath:(NSString *)path
{
    [self recordRecentPath:path];
    if (pane == self.activePane) {
        self.pinnedBar.activePath = path;
    }
}

- (void)pane:(PaneViewController *)pane didRequestTransferPickerForMove:(BOOL)move
{
    [self showTransferPickerForPane:pane move:move];
}

- (void)pinnedBarView:(PinnedBarView *)view didSelectSlot:(NSUInteger)slot
{
    (void)view;
    [self setActivePane:self.activePane focusTable:YES];
    [self.activePane navigateToPinnedSlot:slot];
}

- (void)transferPicker:(TransferPickerController *)picker didChooseTarget:(HyklTransferTarget *)target
{
    (void)picker;
    PaneViewController *source = self.transferSourcePane;
    BOOL move = self.transferMove;
    self.transferSourcePane = nil;
    if (source == nil) {
        return;
    }
    if (target.isReadOnly) {
        [source showArchiveReadOnlyStatus];
        return;
    }
    [source transferSelectionToDirectory:target.path move:move];
}

- (void)pane:(PaneViewController *)pane didRequestArchivePreviewURL:(NSURL *)url
{
    (void)pane;
    self.previewURL = url;
    QLPreviewPanel *panel = [QLPreviewPanel sharedPreviewPanel];
    [panel updateController];
    [panel reloadData];
    [panel makeKeyAndOrderFront:nil];
}

#pragma mark - Monitored keys

- (NSEvent *)handleMonitoredKeyDown:(NSEvent *)event
{
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (self.settingsController.isPresented && self.settingsController.isRecordingShortcut) {
        return event;
    }
    if (self.settingsController.isPresented) {
        BOOL command = (modifiers & NSEventModifierFlagCommand) != 0;
        BOOL option = (modifiers & NSEventModifierFlagOption) != 0;
        BOOL control = (modifiers & NSEventModifierFlagControl) != 0;
        if (event.keyCode == 53 && !command && !option && !control) {
            [self.settingsController dismissSettings];
            return nil;
        }
        if (command && !option && !control) {
            if (event.keyCode == 13 || event.keyCode == 43) {
                [self.settingsController dismissSettings];
                return nil;
            }
        }
        return event;
    }
    if (self.shortcutsOverlay.isPresented) {
        BOOL command = (modifiers & NSEventModifierFlagCommand) != 0;
        BOOL option = (modifiers & NSEventModifierFlagOption) != 0;
        BOOL control = (modifiers & NSEventModifierFlagControl) != 0;
        if (option) {
            return event;
        }
        if (event.keyCode == 53 && !command && !control) {
            [self.shortcutsOverlay dismissOverlay];
            return nil;
        }
        if (command && !control && event.keyCode == 13) {
            [self.shortcutsOverlay dismissOverlay];
            return nil;
        }
        NSString *action = [KeybindingsManager.sharedManager
            actionForKeyCode:event.keyCode modifiers:modifiers chordPrefix:nil];
        if ([action isEqualToString:HyklActionShortcutsHelp]) {
            [self.shortcutsOverlay dismissOverlay];
            return nil;
        }
        return event;
    }
    if ((modifiers & NSEventModifierFlagOption) == 0) {
        NSString *action = [KeybindingsManager.sharedManager
            actionForKeyCode:event.keyCode modifiers:modifiers chordPrefix:nil];
        if ([action isEqualToString:HyklActionShortcutsHelp]) {
            [self toggleShortcutsOverlay];
            return nil;
        }
        if (event.window == self.window
            && [action hasPrefix:HyklActionPinnedSlotPrefix]) {
            NSString *suffix = [action substringFromIndex:HyklActionPinnedSlotPrefix.length];
            NSInteger slot = suffix.integerValue;
            if (slot >= 1 && slot <= 9) {
                [self.activePane navigateToPinnedSlot:(NSUInteger)(slot - 1)];
                return nil;
            }
        }
    }
    if (event.keyCode == 49
        && (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl)) == 0) {
        if ([QLPreviewPanel sharedPreviewPanelExists]
            && [[QLPreviewPanel sharedPreviewPanel] isVisible]) {
            [self toggleQuickLook];
            return nil;
        }
    }
    return event;
}

#pragma mark - Quick Look

- (NSURL *)selectedFileURLInActivePane
{
    NSURL *url = self.activePane.selectedURL;
    if (url == nil) {
        return nil;
    }
    BOOL isDirectory = NO;
    if ([[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&isDirectory] && isDirectory) {
        return nil;
    }
    return url;
}

- (void)toggleQuickLook
{
    QLPreviewPanel *panel = [QLPreviewPanel sharedPreviewPanel];
    if ([panel isVisible]) {
        [panel orderOut:nil];
        [self.window makeKeyAndOrderFront:nil];
        [self.activePane focusTable];
        return;
    }
    NSURL *url = [self selectedFileURLInActivePane];
    if (url == nil) {
        return;
    }
    self.previewURL = url;
    [panel updateController];
    [panel reloadData];
    [panel makeKeyAndOrderFront:nil];
}

- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel
{
    (void)panel;
    return YES;
}

- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel
{
    panel.dataSource = self;
    panel.delegate = self;
}

- (void)endPreviewPanelControl:(QLPreviewPanel *)panel
{
    panel.dataSource = nil;
    panel.delegate = nil;
}

- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel
{
    (void)panel;
    return self.previewURL != nil ? 1 : 0;
}

- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index
{
    (void)panel;
    (void)index;
    return (id<QLPreviewItem>)self.previewURL;
}

#pragma mark - Menu actions

- (void)closeWindowAction:(id)sender
{
    if (self.shortcutsOverlay.isPresented) {
        [self.shortcutsOverlay dismissOverlay];
        return;
    }
    if (self.settingsController.isPresented) {
        [self.settingsController dismissSettings];
        return;
    }
    if (self.activePane.tabCount > 1) {
        [self.activePane closeCurrentTab];
    } else {
        [self.window performClose:sender];
    }
}

- (void)newTabAction:(id)sender
{
    (void)sender;
    [self.activePane newTab];
}

- (void)closeTabOrWindowAction:(id)sender
{
    if (self.shortcutsOverlay.isPresented) {
        [self.shortcutsOverlay dismissOverlay];
        return;
    }
    if (self.settingsController.isPresented) {
        [self.settingsController dismissSettings];
        return;
    }
    [self closeWindowAction:sender];
}

- (void)nextTabAction:(id)sender
{
    (void)sender;
    [self.activePane selectNextTab];
}

- (void)previousTabAction:(id)sender
{
    (void)sender;
    [self.activePane selectPreviousTab];
}

- (void)toggleHiddenFilesAction:(id)sender
{
    (void)sender;
    [self.activePane toggleHiddenFiles];
}

- (void)reloadActivePaneAction:(id)sender
{
    (void)sender;
    [self.activePane reload];
}

- (void)focusPathFieldAction:(id)sender
{
    (void)sender;
    [self.activePane focusPathField];
}

- (void)focusFilterFieldAction:(id)sender
{
    (void)sender;
    [self.activePane focusFilterField];
}

- (void)navigateToParentAction:(id)sender
{
    (void)sender;
    [self.activePane navigateToParent];
}

- (void)createFolderAction:(id)sender
{
    (void)sender;
    [self.activePane createFolder];
}

- (void)renameAction:(id)sender
{
    (void)sender;
    [self.activePane renameCurrentItem];
}

- (void)trashAction:(id)sender
{
    (void)sender;
    [self.activePane trashSelectedItems];
}

- (void)deletePermanentlyAction:(id)sender
{
    (void)sender;
    [self.activePane deleteSelectedItemsPermanently];
}

- (void)copyToOtherPaneAction:(id)sender
{
    (void)sender;
    [self.activePane copySelectedToOtherPane];
}

- (void)moveToOtherPaneAction:(id)sender
{
    (void)sender;
    [self.activePane moveSelectedToOtherPane];
}

- (void)toggleQuickLookAction:(id)sender
{
    (void)sender;
    [self toggleQuickLook];
}

- (void)showSearchPanel
{
    PaneViewController *pane = self.activePane;
    if (pane == nil || pane.currentPath.length == 0) {
        return;
    }
    if (self.searchController == nil) {
        SearchController *controller = [[SearchController alloc] init];
        controller.delegate = self;
        self.searchController = controller;
    }
    [self.searchController showForDirectory:pane.currentPath];
}

- (void)showBatchRenamePanel
{
    PaneViewController *pane = self.activePane;
    if (pane.isBrowsingArchive) {
        [pane showArchiveReadOnlyStatus];
        return;
    }
    if (pane == nil || pane.currentPath.length == 0) {
        return;
    }
    NSArray<NSString *> *names = [pane selectedItemNames];
    if (names.count == 0) {
        NSBeep();
        return;
    }
    if (self.batchRenameController == nil) {
        BatchRenameController *controller = [[BatchRenameController alloc] init];
        controller.delegate = self;
        self.batchRenameController = controller;
    }
    [self.batchRenameController showForDirectory:pane.currentPath names:names];
}

- (void)showSettingsPanel
{
    if (self.settingsController == nil) {
        SettingsController *controller =
            [[SettingsController alloc] initWithHostView:self.window.contentView];
        __weak AppDelegate *weakSelf = self;
        controller.onDismiss = ^{
            [weakSelf.activePane focusTable];
        };
        self.settingsController = controller;
    }
    [self.settingsController showSettings];
}

- (void)settingsAction:(id)sender
{
    (void)sender;
    if (self.settingsController.isPresented) {
        [self.settingsController dismissSettings];
        return;
    }
    if (self.shortcutsOverlay.isPresented) {
        [self.shortcutsOverlay dismissOverlay];
    }
    [self showSettingsPanel];
}

- (void)toggleShortcutsOverlay
{
    if (self.window == nil) {
        return;
    }
    if (self.shortcutsOverlay == nil) {
        ShortcutsOverlayView *overlay =
            [[ShortcutsOverlayView alloc] initWithHostView:self.window.contentView];
        __weak AppDelegate *weakSelf = self;
        overlay.onDismiss = ^{
            [weakSelf.activePane focusTable];
        };
        self.shortcutsOverlay = overlay;
    }
    [self.shortcutsOverlay toggleOverlay];
}

- (NSString *)normalizedTransferPath:(NSString *)path
{
    if (path.length == 0) {
        return @"";
    }
    return [[path stringByExpandingTildeInPath] stringByStandardizingPath];
}

- (NSString *)transferTitleForPath:(NSString *)path fallback:(NSString *)fallback
{
    NSString *last = [[path stringByExpandingTildeInPath] stringByStandardizingPath].lastPathComponent;
    return last.length > 0 ? last : fallback;
}

- (void)showTransferPickerForPane:(PaneViewController *)pane move:(BOOL)move
{
    NSArray<NSString *> *paths = [pane transferSelectionPaths];
    if (paths.count == 0) {
        NSBeep();
        return;
    }
    ThemeManager *themeManager = ThemeManager.sharedManager;
    NSString *current = [self normalizedTransferPath:pane.currentPath];
    NSMutableArray<HyklTransferTarget *> *targets = [NSMutableArray array];
    for (NSUInteger slot = 0; slot < 9; slot++) {
        NSString *path = [themeManager pinnedPathAtIndex:slot];
        NSString *normalized = [self normalizedTransferPath:path];
        if (path.length > 0 && ![normalized isEqualToString:current]) {
            NSString *title = [NSString stringWithFormat:@"[%lu] %@", (unsigned long)(slot + 1),
                               [self transferTitleForPath:path fallback:path]];
            [targets addObject:[[HyklTransferTarget alloc] initWithTitle:title path:path readOnly:NO]];
        }
    }
    PaneViewController *other = pane.otherPane;
    if (other != nil && other.currentPath.length > 0) {
        NSString *path = other.currentPath;
        NSString *normalized = [self normalizedTransferPath:path];
        if (![normalized isEqualToString:current]) {
            NSString *title = other.isBrowsingArchive ? @"Other Pane (archive, read-only)" : @"Other Pane";
            [targets addObject:[[HyklTransferTarget alloc] initWithTitle:title path:path
                                                                    readOnly:other.isBrowsingArchive]];
        }
    }
    NSArray<PaneViewController *> *panes = @[self.leftPane, self.rightPane];
    for (PaneViewController *candidatePane in panes) {
        for (NSDictionary<NSString *, id> *tab in [candidatePane tabTransferTargets]) {
            NSString *path = [tab[@"path"] isKindOfClass:[NSString class]] ? tab[@"path"] : @"";
            if (path.length == 0 || [[self normalizedTransferPath:path] isEqualToString:current]) {
                continue;
            }
            NSString *title = [NSString stringWithFormat:@"Tab: %@", tab[@"title"] ?: [self transferTitleForPath:path fallback:path]];
            [targets addObject:[[HyklTransferTarget alloc] initWithTitle:title path:path
                                                                    readOnly:[tab[@"readOnly"] boolValue]]];
        }
    }
    for (NSString *path in self.recentPaths) {
        if (path.length > 0 && ![[self normalizedTransferPath:path] isEqualToString:current]) {
            [targets addObject:[[HyklTransferTarget alloc] initWithTitle:
                [NSString stringWithFormat:@"Recent: %@", [self transferTitleForPath:path fallback:path]]
                                                                         path:path readOnly:NO]];
        }
    }
    if (targets.count == 0) {
        NSBeep();
        return;
    }
    if (self.transferPickerController == nil) {
        self.transferPickerController = [[TransferPickerController alloc] init];
        self.transferPickerController.delegate = self;
    }
    self.transferSourcePane = pane;
    self.transferMove = move;
    [self.transferPickerController showWithPaths:paths targets:targets
                                            mode:move ? HyklTransferModeMove : HyklTransferModeCopy];
}

- (void)recordRecentPath:(NSString *)path
{
    NSString *normalized = [self normalizedTransferPath:path];
    if (normalized.length == 0) {
        return;
    }
    NSMutableArray<NSString *> *recent = [self.recentPaths mutableCopy] ?: [NSMutableArray array];
    [recent removeObject:normalized];
    [recent insertObject:normalized atIndex:0];
    if (recent.count > 15) {
        [recent removeObjectsInRange:NSMakeRange(15, recent.count - 15)];
    }
    self.recentPaths = recent;
}

- (void)applyCurrentTheme
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    if (self.window != nil) {
        self.window.titlebarAppearsTransparent = YES;
        self.window.backgroundColor = theme.titlebarBg;
        self.window.appearance = [NSAppearance appearanceNamed:theme.isDark
            ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        if (self.window.contentView != nil) {
            self.window.contentView.wantsLayer = YES;
            self.window.contentView.layer.backgroundColor = theme.windowBg.CGColor;
        }
    }
    if ([self.splitView isKindOfClass:[HyklSplitView class]]) {
        ((HyklSplitView *)self.splitView).separatorColor = theme.hairline;
    }
    [self.splitView setNeedsDisplay:YES];
}

- (void)registerMenuItem:(NSMenuItem *)item forAction:(NSString *)action
{
    if (item == nil || action.length == 0) {
        return;
    }
    if (self.actionMenuItems == nil) {
        self.actionMenuItems = [NSMutableDictionary dictionary];
    }
    self.actionMenuItems[action] = item;
}

- (void)syncMenuKeyEquivalents
{
    KeybindingsManager *manager = KeybindingsManager.sharedManager;
    for (NSString *action in self.actionMenuItems) {
        NSMenuItem *item = self.actionMenuItems[action];
        HyklKeyBinding *binding = [manager menuBindingForAction:action];
        NSString *keyEquivalent = binding != nil
            ? [KeybindingsManager menuKeyEquivalentForKeyCode:binding.keyCode] : @"";
        if (binding == nil || keyEquivalent.length == 0) {
            item.keyEquivalent = @"";
            item.keyEquivalentModifierMask = 0;
            continue;
        }
        item.keyEquivalent = keyEquivalent;
        item.keyEquivalentModifierMask =
            [KeybindingsManager normalizedModifiers:binding.modifiers];
    }
}

- (void)keybindingsDidChange:(NSNotification *)notification
{
    (void)notification;
    [self syncMenuKeyEquivalents];
}

- (void)updateThemeMenu
{
    NSString *current = ThemeManager.sharedManager.currentTheme.identifier;
    for (NSMenuItem *item in self.themeMenu.itemArray) {
        if (![item.representedObject isKindOfClass:[NSString class]]) {
            continue;
        }
        item.state = [item.representedObject isEqualToString:current]
            ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    [self.window applyBorderlessMode:ThemeManager.sharedManager.borderlessWindow];
    [self applyCurrentTheme];
    [self updateThemeMenu];
    self.pinnedBar.activePath = self.activePane.currentPath ?: @"";
    [self.pinnedBar reloadPinnedPaths];
}

- (void)selectThemeAction:(NSMenuItem *)sender
{
    if ([sender.representedObject isKindOfClass:[NSString class]]) {
        [ThemeManager.sharedManager selectThemeWithIdentifier:sender.representedObject];
    }
}

- (void)cycleThemeAction:(id)sender
{
    (void)sender;
    ThemeManager *manager = ThemeManager.sharedManager;
    NSArray<HyklTheme *> *themes = manager.allThemes;
    if (themes.count == 0) {
        return;
    }
    NSUInteger index = [themes indexOfObject:manager.currentTheme];
    NSUInteger next = index == NSNotFound ? 0 : (index + 1) % themes.count;
    [manager selectThemeWithIdentifier:themes[next].identifier];
}

- (void)searchAction:(id)sender
{
    (void)sender;
    [self showSearchPanel];
}

- (void)batchRenameAction:(id)sender
{
    (void)sender;
    [self showBatchRenamePanel];
}

- (void)calculateSelectedFolderSizeAction:(id)sender
{
    (void)sender;
    [self.activePane calculateSelectedFolderSizes];
}

- (void)calculateAllFolderSizesAction:(id)sender
{
    (void)sender;
    [self.activePane calculateAllFolderSizes];
}

- (void)openInTerminalAction:(id)sender
{
    (void)sender;
    [self.activePane openInTerminal];
}

#pragma mark - Search / Batch rename delegates

- (void)searchController:(SearchController *)controller revealPath:(NSString *)path
{
    (void)controller;
    [self.window makeKeyAndOrderFront:nil];
    [self.activePane revealPath:path];
    [self.activePane focusTable];
}

- (void)searchController:(SearchController *)controller previewURL:(NSURL *)url
{
    QLPreviewPanel *panel = [QLPreviewPanel sharedPreviewPanel];
    if ([panel isVisible]) {
        [panel orderOut:nil];
        [controller focusTable];
        return;
    }
    self.previewURL = url;
    [panel updateController];
    [panel reloadData];
    [panel makeKeyAndOrderFront:nil];
}

- (void)batchRenameControllerDidClose:(BatchRenameController *)controller
{
    (void)controller;
    [self.window makeKeyAndOrderFront:nil];
    [self.activePane focusTable];
}

#pragma mark - Main menu

- (void)buildMainMenu
{
    self.actionMenuItems = [NSMutableDictionary dictionary];
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main Menu"];

    NSMenuItem *appMenuItem = [[NSMenuItem alloc] initWithTitle:@"Hykl"
                                                          action:nil
                                                   keyEquivalent:@""];
    [mainMenu addItem:appMenuItem];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Hykl"];
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Settings…"
                                                          action:@selector(settingsAction:)
                                                   keyEquivalent:@","];
    settingsItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    settingsItem.target = self;
    [appMenu addItem:settingsItem];
    [self registerMenuItem:settingsItem forAction:HyklActionSettings];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit Hykl"
                                                     action:@selector(terminate:)
                                              keyEquivalent:@"q"];
    quitItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    quitItem.target = NSApp;
    [appMenu addItem:quitItem];
    [self registerMenuItem:quitItem forAction:HyklActionQuit];
    appMenuItem.submenu = appMenu;

    NSMenuItem *fileMenuItem = [[NSMenuItem alloc] initWithTitle:@"File"
                                                          action:nil
                                                   keyEquivalent:@""];
    [mainMenu addItem:fileMenuItem];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    NSMenuItem *newTabItem = [[NSMenuItem alloc] initWithTitle:@"New Tab"
                                                        action:@selector(newTabAction:)
                                                 keyEquivalent:@"t"];
    newTabItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    newTabItem.target = self;
    [fileMenu addItem:newTabItem];
    [self registerMenuItem:newTabItem forAction:HyklActionNewTab];
    NSMenuItem *closeItem = [[NSMenuItem alloc] initWithTitle:@"Close Tab / Window"
                                                       action:@selector(closeTabOrWindowAction:)
                                                keyEquivalent:@"w"];
    closeItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    closeItem.target = self;
    [fileMenu addItem:closeItem];
    [self registerMenuItem:closeItem forAction:HyklActionCloseTab];
    [fileMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *newFolderItem = [[NSMenuItem alloc] initWithTitle:@"New Folder"
                                                           action:@selector(createFolderAction:)
                                                    keyEquivalent:@"n"];
    newFolderItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    newFolderItem.target = self;
    [fileMenu addItem:newFolderItem];
    [self registerMenuItem:newFolderItem forAction:HyklActionCreateFolder];
    NSMenuItem *renameItem = [[NSMenuItem alloc] initWithTitle:@"Rename"
                                                        action:@selector(renameAction:)
                                                 keyEquivalent:@""];
    renameItem.target = self;
    [fileMenu addItem:renameItem];
    [self registerMenuItem:renameItem forAction:HyklActionRename];
    NSMenuItem *trashItem = [[NSMenuItem alloc] initWithTitle:@"Move to Trash"
                                                       action:@selector(trashAction:)
                                                keyEquivalent:@""];
    trashItem.target = self;
    [fileMenu addItem:trashItem];
    [self registerMenuItem:trashItem forAction:HyklActionTrash];
    NSMenuItem *deleteItem = [[NSMenuItem alloc] initWithTitle:@"Delete Permanently…"
                                                        action:@selector(deletePermanentlyAction:)
                                                 keyEquivalent:@""];
    deleteItem.target = self;
    [fileMenu addItem:deleteItem];
    [self registerMenuItem:deleteItem forAction:HyklActionDeletePermanently];
    [fileMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *copyOtherItem = [[NSMenuItem alloc] initWithTitle:@"Copy to Other Pane"
                                                           action:@selector(copyToOtherPaneAction:)
                                                    keyEquivalent:@""];
    copyOtherItem.target = self;
    [fileMenu addItem:copyOtherItem];
    [self registerMenuItem:copyOtherItem forAction:HyklActionCopyToOtherPane];
    NSMenuItem *moveOtherItem = [[NSMenuItem alloc] initWithTitle:@"Move to Other Pane"
                                                           action:@selector(moveToOtherPaneAction:)
                                                    keyEquivalent:@""];
    moveOtherItem.target = self;
    [fileMenu addItem:moveOtherItem];
    [self registerMenuItem:moveOtherItem forAction:HyklActionMoveToOtherPane];
    fileMenuItem.submenu = fileMenu;

    NSMenuItem *editMenuItem = [[NSMenuItem alloc] initWithTitle:@"Edit"
                                                          action:nil
                                                   keyEquivalent:@""];
    [mainMenu addItem:editMenuItem];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    NSMenuItem *undoItem = [[NSMenuItem alloc] initWithTitle:@"Undo"
                                                      action:@selector(undo:)
                                               keyEquivalent:@"z"];
    undoItem.target = nil;
    [editMenu addItem:undoItem];
    NSMenuItem *redoItem = [[NSMenuItem alloc] initWithTitle:@"Redo"
                                                      action:@selector(redo:)
                                               keyEquivalent:@"z"];
    redoItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    redoItem.target = nil;
    [editMenu addItem:redoItem];
    [editMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *cutItem = [[NSMenuItem alloc] initWithTitle:@"Cut"
                                                     action:@selector(cut:)
                                              keyEquivalent:@"x"];
    cutItem.target = nil;
    [editMenu addItem:cutItem];
    [self registerMenuItem:cutItem forAction:HyklActionCut];
    NSMenuItem *copyItem = [[NSMenuItem alloc] initWithTitle:@"Copy"
                                                      action:@selector(copy:)
                                               keyEquivalent:@"c"];
    copyItem.target = nil;
    [editMenu addItem:copyItem];
    [self registerMenuItem:copyItem forAction:HyklActionCopy];
    NSMenuItem *pasteItem = [[NSMenuItem alloc] initWithTitle:@"Paste"
                                                       action:@selector(paste:)
                                                keyEquivalent:@"v"];
    pasteItem.target = nil;
    [editMenu addItem:pasteItem];
    [self registerMenuItem:pasteItem forAction:HyklActionPaste];
    NSMenuItem *selectAllItem = [[NSMenuItem alloc] initWithTitle:@"Select All"
                                                           action:@selector(selectAll:)
                                                    keyEquivalent:@"a"];
    selectAllItem.target = nil;
    [editMenu addItem:selectAllItem];
    editMenuItem.submenu = editMenu;

    NSMenuItem *viewMenuItem = [[NSMenuItem alloc] initWithTitle:@"View"
                                                          action:nil
                                                   keyEquivalent:@""];
    [mainMenu addItem:viewMenuItem];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"View"];
    NSMenuItem *hiddenItem = [[NSMenuItem alloc] initWithTitle:@"Toggle Hidden Files"
                                                        action:@selector(toggleHiddenFilesAction:)
                                                 keyEquivalent:@"."];
    hiddenItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    hiddenItem.target = self;
    [viewMenu addItem:hiddenItem];
    [self registerMenuItem:hiddenItem forAction:HyklActionToggleHidden];
    NSMenuItem *reloadItem = [[NSMenuItem alloc] initWithTitle:@"Reload"
                                                        action:@selector(reloadActivePaneAction:)
                                                 keyEquivalent:@"r"];
    reloadItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    reloadItem.target = self;
    [viewMenu addItem:reloadItem];
    [self registerMenuItem:reloadItem forAction:HyklActionReload];
    [viewMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *pathItem = [[NSMenuItem alloc] initWithTitle:@"Focus Path Field"
                                                      action:@selector(focusPathFieldAction:)
                                               keyEquivalent:@"l"];
    pathItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    pathItem.target = self;
    [viewMenu addItem:pathItem];
    [self registerMenuItem:pathItem forAction:HyklActionFocusPathField];
    NSMenuItem *filterItem = [[NSMenuItem alloc] initWithTitle:@"Focus Filter Field"
                                                        action:@selector(focusFilterFieldAction:)
                                                 keyEquivalent:@"f"];
    filterItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    filterItem.target = self;
    [viewMenu addItem:filterItem];
    [self registerMenuItem:filterItem forAction:HyklActionFocusFilterField];
    [viewMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quickLookItem = [[NSMenuItem alloc] initWithTitle:@"Quick Look"
                                                           action:@selector(toggleQuickLookAction:)
                                                    keyEquivalent:@""];
    quickLookItem.target = self;
    [viewMenu addItem:quickLookItem];
    [self registerMenuItem:quickLookItem forAction:HyklActionQuickLook];
    [viewMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *nextTabItem = [[NSMenuItem alloc] initWithTitle:@"Next Tab"
                                                         action:@selector(nextTabAction:)
                                                  keyEquivalent:@"]"];
    nextTabItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    nextTabItem.target = self;
    [viewMenu addItem:nextTabItem];
    [self registerMenuItem:nextTabItem forAction:HyklActionNextTab];
    NSMenuItem *previousTabItem = [[NSMenuItem alloc] initWithTitle:@"Previous Tab"
                                                            action:@selector(previousTabAction:)
                                                     keyEquivalent:@"["];
    previousTabItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    previousTabItem.target = self;
    [viewMenu addItem:previousTabItem];
    [self registerMenuItem:previousTabItem forAction:HyklActionPreviousTab];
    [viewMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *themeMenuItem = [[NSMenuItem alloc] initWithTitle:@"Theme"
                                                           action:nil
                                                    keyEquivalent:@""];
    NSMenu *themeMenu = [[NSMenu alloc] initWithTitle:@"Theme"];
    for (HyklTheme *theme in ThemeManager.sharedManager.allThemes) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:theme.displayName
                                                      action:@selector(selectThemeAction:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = theme.identifier;
        [themeMenu addItem:item];
    }
    [themeMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *cycleThemeItem = [[NSMenuItem alloc] initWithTitle:@"Cycle Theme"
                                                            action:@selector(cycleThemeAction:)
                                                     keyEquivalent:@"t"];
    cycleThemeItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    cycleThemeItem.target = self;
    [themeMenu addItem:cycleThemeItem];
    [self registerMenuItem:cycleThemeItem forAction:HyklActionCycleTheme];
    themeMenuItem.submenu = themeMenu;
    [viewMenu addItem:themeMenuItem];
    self.themeMenu = themeMenu;
    [self updateThemeMenu];
    viewMenuItem.submenu = viewMenu;

    NSMenuItem *goMenuItem = [[NSMenuItem alloc] initWithTitle:@"Go"
                                                        action:nil
                                                 keyEquivalent:@""];
    [mainMenu addItem:goMenuItem];
    NSMenu *goMenu = [[NSMenu alloc] initWithTitle:@"Go"];
    NSString *upArrow = [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey];
    NSMenuItem *parentItem = [[NSMenuItem alloc] initWithTitle:@"Enclosing Folder"
                                                        action:@selector(navigateToParentAction:)
                                                 keyEquivalent:upArrow];
    parentItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    parentItem.target = self;
    [goMenu addItem:parentItem];
    [self registerMenuItem:parentItem forAction:HyklActionParentDirectory];
    goMenuItem.submenu = goMenu;

    NSMenuItem *toolsMenuItem = [[NSMenuItem alloc] initWithTitle:@"Tools"
                                                           action:nil
                                                    keyEquivalent:@""];
    [mainMenu addItem:toolsMenuItem];
    NSMenu *toolsMenu = [[NSMenu alloc] initWithTitle:@"Tools"];
    NSMenuItem *searchItem = [[NSMenuItem alloc] initWithTitle:@"Search…"
                                                        action:@selector(searchAction:)
                                                 keyEquivalent:@"f"];
    searchItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    searchItem.target = self;
    [toolsMenu addItem:searchItem];
    [self registerMenuItem:searchItem forAction:HyklActionSearch];
    NSMenuItem *batchItem = [[NSMenuItem alloc] initWithTitle:@"Batch Rename…"
                                                       action:@selector(batchRenameAction:)
                                                keyEquivalent:@"b"];
    batchItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    batchItem.target = self;
    [toolsMenu addItem:batchItem];
    [self registerMenuItem:batchItem forAction:HyklActionBatchRename];
    [toolsMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *selectedSizeItem = [[NSMenuItem alloc] initWithTitle:@"Calculate Selected Folder Size"
                                                              action:@selector(calculateSelectedFolderSizeAction:)
                                                       keyEquivalent:@""];
    selectedSizeItem.target = self;
    [toolsMenu addItem:selectedSizeItem];
    NSMenuItem *allSizeItem = [[NSMenuItem alloc] initWithTitle:@"Calculate All Folder Sizes"
                                                         action:@selector(calculateAllFolderSizesAction:)
                                                  keyEquivalent:@""];
    allSizeItem.target = self;
    [toolsMenu addItem:allSizeItem];
    [toolsMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *terminalItem = [[NSMenuItem alloc] initWithTitle:@"Open in Terminal"
                                                          action:@selector(openInTerminalAction:)
                                                   keyEquivalent:@"\r"];
    terminalItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    terminalItem.target = self;
    [toolsMenu addItem:terminalItem];
    [self registerMenuItem:terminalItem forAction:HyklActionOpenInTerminal];
    toolsMenuItem.submenu = toolsMenu;

    [self syncMenuKeyEquivalents];
    NSApp.mainMenu = mainMenu;
}

@end

/* NSApplication holds its delegate weakly, so the process keeps its own
   strong reference for the whole application lifetime. */
static AppDelegate *gAppDelegate = nil;

int main(void)
{
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];

        gAppDelegate = [[AppDelegate alloc] init];
        application.delegate = gAppDelegate;

        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        [application run];
    }

    return 0;
}
