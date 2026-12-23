#import "PaneViewController.h"

#import <dispatch/dispatch.h>
#import <fcntl.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>
#import <time.h>
#import <unistd.h>

#import "FileOpsController.h"
#import "FileIconProvider.h"
#import "PaneAppearance.h"
#import "ThemeManager.h"
#import "archive.h"
#import "power.h"
#import "vfs.h"

@protocol HyklTableViewEvents <NSObject>
- (BOOL)hyklTableView:(NSTableView *)tableView handleKeyDown:(NSEvent *)event;
- (void)hyklTableViewBecameFirstResponder:(NSTableView *)tableView;
- (void)hyklTableViewMouseDown:(NSTableView *)tableView;
@end

@interface HyklTableView : NSTableView
@property (nonatomic, weak) id<HyklTableViewEvents> paneOwner;
@end

@implementation HyklTableView

- (BOOL)becomeFirstResponder
{
    BOOL became = [super becomeFirstResponder];
    if (became) {
        [self.paneOwner hyklTableViewBecameFirstResponder:self];
    }
    return became;
}

- (void)mouseDown:(NSEvent *)event
{
    [self.paneOwner hyklTableViewMouseDown:self];
    [super mouseDown:event];
}

- (void)keyDown:(NSEvent *)event
{
    if ([self.paneOwner hyklTableView:self handleKeyDown:event]) {
        return;
    }
    [super keyDown:event];
}

@end

@interface HyklTableHeaderCell : NSTableHeaderCell
@end

@implementation HyklTableHeaderCell

- (void)drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView
{
    (void)controlView;
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSString *title = self.stringValue ?: @"";
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = self.alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: theme.textMuted,
        NSParagraphStyleAttributeName: style
    }];
    NSRect textRect = NSInsetRect(cellFrame, 8.0, 0.0);
    textRect.size.height = string.size.height;
    textRect.origin.y = NSMidY(cellFrame) - textRect.size.height / 2.0;
    [string drawInRect:textRect];
}

@end

@interface HyklTableHeaderView : NSTableHeaderView
@property (nonatomic, assign) BOOL paneActive;
@end

@implementation HyklTableHeaderView

- (void)setPaneActive:(BOOL)paneActive
{
    if (_paneActive != paneActive) {
        _paneActive = paneActive;
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSColor *background = self.paneActive ? theme.chromeActiveBg : theme.chromeInactiveBg;
    [background setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    [theme.hairline setFill];
    CGFloat y = self.isFlipped ? NSMaxY(self.bounds) - 1.0 : NSMinY(self.bounds);
    NSRectFill(NSMakeRect(NSMinX(self.bounds), y, NSWidth(self.bounds), 1.0));
    NSArray<NSTableColumn *> *columns = self.tableView.tableColumns;
    for (NSUInteger index = 0; index < columns.count; index++) {
        NSRect cellFrame = [self headerRectOfColumn:(NSInteger)index];
        if (NSIntersectsRect(cellFrame, dirtyRect)) {
            [columns[index].headerCell drawWithFrame:cellFrame inView:self];
        }
    }
}

@end

typedef NS_ENUM(NSInteger, HyklHairlineEdge) {
    HyklHairlineEdgeNone = 0,
    HyklHairlineEdgeTop,
    HyklHairlineEdgeBottom,
};

@interface HyklPaneView : NSView
@property (nonatomic, assign, getter=isActive) BOOL active;
@end

@implementation HyklPaneView

- (void)setActive:(BOOL)active
{
    if (_active != active) {
        _active = active;
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSColor *background = self.active ? theme.paneActiveBg : theme.paneInactiveBg;
    [background setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    if (self.active) {
        [theme.accent setFill];
        NSRect accent = NSMakeRect(NSMinX(self.bounds), NSMaxY(self.bounds) - 1.0,
                                   NSWidth(self.bounds), 1.0);
        NSRectFill(accent);
    }
}

@end

@interface HyklBarView : NSView
@property (nonatomic, strong, nullable) NSColor *fillColor;
@property (nonatomic, strong, nullable) NSColor *edgeColor;
@property (nonatomic, assign) HyklHairlineEdge edge;
@end

@implementation HyklBarView

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    if (self.fillColor != nil) {
        [self.fillColor setFill];
        NSRectFillUsingOperation(bounds, NSCompositingOperationSourceOver);
    }
    if (self.edgeColor != nil && self.edge != HyklHairlineEdgeNone) {
        [self.edgeColor setFill];
        NSRect line = self.edge == HyklHairlineEdgeTop
            ? NSMakeRect(NSMinX(bounds), NSMaxY(bounds) - 1.0, NSWidth(bounds), 1.0)
            : NSMakeRect(NSMinX(bounds), NSMinY(bounds), NSWidth(bounds), 1.0);
        NSRectFill(line);
    }
}

@end

@interface HyklTableRowView : NSTableRowView
@property (nonatomic, strong, nullable) NSColor *diffTint;
@property (nonatomic, assign) BOOL paneActive;
@property (nonatomic, assign) BOOL cursorRow;
@property (nonatomic, assign) BOOL multiSelected;
@end

@implementation HyklTableRowView

- (void)drawBackgroundInRect:(NSRect)dirtyRect
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    if (self.diffTint != nil) {
        [self.diffTint setFill];
        NSRectFillUsingOperation(dirtyRect, NSCompositingOperationSourceOver);
    }
    if (!self.cursorRow && !self.multiSelected) {
        return;
    }
    NSRect selectionRect = self.bounds;
    if (radius > 0.0) {
        selectionRect = NSInsetRect(selectionRect, 4.0, 0.0);
    }
    NSColor *fill = self.cursorRow
        ? (self.paneActive ? theme.rowCursorActive : theme.rowCursorInactive)
        : theme.rowMultiSelectBg;
    [fill setFill];
    if (radius > 0.0) {
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:selectionRect
                                                              xRadius:radius
                                                              yRadius:radius];
        [path fill];
    } else {
        NSRectFillUsingOperation(selectionRect, NSCompositingOperationSourceOver);
    }
    NSColor *bar = self.cursorRow
        ? (self.paneActive ? theme.accent : theme.hairline) : theme.rowMultiSelectBar;
    [bar setFill];
    NSRectFill(NSMakeRect(NSMinX(selectionRect), NSMinY(selectionRect), 2.0,
                          NSHeight(selectionRect)));
}

- (void)drawSelectionInRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
}

@end

@interface HyklDiffBadgeView : NSView
@property (nonatomic, copy) NSString *badgeText;
@property (nonatomic, strong, nullable) NSColor *foregroundColor;
@property (nonatomic, strong, nullable) NSColor *badgeFillColor;
- (void)configureWithText:(NSString *)text foreground:(nullable NSColor *)foreground
                     fill:(nullable NSColor *)fill;
@end

@implementation HyklDiffBadgeView

- (NSSize)intrinsicContentSize
{
    if (self.badgeText.length == 0) {
        return NSMakeSize(0.0, 0.0);
    }
    NSDictionary<NSAttributedStringKey, id> *attributes = @{
        NSFontAttributeName: [ThemeManager badgeFont]
    };
    NSSize size = [self.badgeText sizeWithAttributes:attributes];
    return NSMakeSize(ceil(size.width) + 8.0, ceil(size.height) + 2.0);
}

- (void)configureWithText:(NSString *)text foreground:(nullable NSColor *)foreground
                     fill:(nullable NSColor *)fill
{
    self.badgeText = text ?: @"";
    self.foregroundColor = foreground;
    self.badgeFillColor = fill;
    [self invalidateIntrinsicContentSize];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    if (self.badgeText.length == 0 || self.badgeFillColor == nil
        || self.foregroundColor == nil) {
        return;
    }
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    NSRect bounds = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:bounds
                                                          xRadius:radius
                                                          yRadius:radius];
    [self.badgeFillColor setFill];
    [path fill];
    NSDictionary<NSAttributedStringKey, id> *attributes = @{
        NSFontAttributeName: [ThemeManager badgeFont],
        NSForegroundColorAttributeName: self.foregroundColor
    };
    NSSize textSize = [self.badgeText sizeWithAttributes:attributes];
    NSPoint point = NSMakePoint((NSWidth(self.bounds) - textSize.width) / 2.0,
                                (NSHeight(self.bounds) - textSize.height) / 2.0);
    [self.badgeText drawAtPoint:point withAttributes:attributes];
}

@end

@interface HyklNameCellView : NSTableCellView
@property (nonatomic, strong) HyklDiffBadgeView *badgeView;
@property (nonatomic, strong) NSLayoutConstraint *textTrailingConstraint;
@end

@implementation HyklNameCellView
@end

static NSString *HyklFormatByteCount(uint64_t bytes)
{
    if (bytes < 1024ULL) {
        return [NSString stringWithFormat:@"%llu B", (unsigned long long)bytes];
    }
    double value = (double)bytes;
    if (bytes < 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.1f KB", value / 1024.0];
    }
    if (bytes < 1024ULL * 1024ULL * 1024ULL) {
        return [NSString stringWithFormat:@"%.1f MB", value / (1024.0 * 1024.0)];
    }
    return [NSString stringWithFormat:@"%.1f GB", value / (1024.0 * 1024.0 * 1024.0)];
}

static NSString *HyklFormatSize(const HyklEntry *entry)
{
    if (entry->type == HYKL_ENTRY_DIR) {
        return @"\u2014";
    }
    return HyklFormatByteCount(entry->size);
}

static NSString *HyklFormatDate(int64_t seconds)
{
    time_t when = (time_t)seconds;
    struct tm local;
    if (localtime_r(&when, &local) == NULL) {
        return @"";
    }
    char buffer[32];
    if (strftime(buffer, sizeof(buffer), "%Y-%m-%d %H:%M", &local) == 0) {
        return @"";
    }
    NSString *result = [NSString stringWithUTF8String:buffer];
    return result != nil ? result : @"";
}

@interface HyklPaneTabState : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *filter;
@property (nonatomic, assign) BOOL showHidden;
@property (nonatomic, assign) HyklSortKey sortKey;
@property (nonatomic, assign) BOOL ascending;
@property (nonatomic, copy, nullable) NSString *archivePath;
@property (nonatomic, copy) NSString *innerDirectory;
@property (nonatomic, copy, nullable) NSString *selectedName;
@property (nonatomic, assign) HyklArchiveIndex *archiveIndex;
@end

@implementation HyklPaneTabState
- (void)dealloc
{
    if (_archiveIndex != NULL) {
        hykl_archive_index_free(_archiveIndex);
        free(_archiveIndex);
        _archiveIndex = NULL;
    }
}
@end

@interface PaneViewController () <NSTableViewDataSource, NSTableViewDelegate,
                                 NSSearchFieldDelegate, HyklTableViewEvents>
{
    HyklDirList _dirList;
    uint32_t *_filteredIndices;
    size_t _filteredCapacity;
    size_t _filteredCount;
    HyklDiffStatus *_diffStatus;
    size_t _diffStatusCount;
    HyklOpControl *_sizeControl;
}

@property (nonatomic, assign) uint64_t loadGeneration;
@property (nonatomic, assign) int lastError;
@property (nonatomic, assign) HyklSortKey sortKey;
@property (nonatomic, assign) BOOL sortAscending;
@property (nonatomic, assign) NSUInteger watcherGeneration;
@property (nonatomic, assign) BOOL updatingSortDescriptors;
@property (nonatomic, copy, readwrite) NSString *currentPath;
@property (nonatomic, strong) HyklTableView *tableView;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) HyklBarView *pathBar;
@property (nonatomic, strong) NSTextField *pathField;
@property (nonatomic, strong) HyklBarView *filterBar;
@property (nonatomic, strong) NSSearchField *filterField;
@property (nonatomic, strong) HyklBarView *statusBar;
@property (nonatomic, strong) NSTextField *statusField;
@property (nonatomic, strong) NSStackView *tabBar;
@property (nonatomic, strong) NSLayoutConstraint *tabBarHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *filterBarHeightConstraint;
@property (nonatomic, strong) NSMutableArray<HyklPaneTabState *> *tabs;
@property (nonatomic, assign) NSUInteger activeTabIndex;
@property (nonatomic, copy, nullable) NSString *archivePath;
@property (nonatomic, copy) NSString *innerDirectory;
@property (nonatomic, assign) HyklArchiveIndex *archiveIndex;
@property (nonatomic, assign) HyklOpControl *archiveLoadControl;
@property (nonatomic, copy, nullable) NSString *transientStatus;
@property (nonatomic, strong) dispatch_queue_t loadQueue;
@property (nonatomic, strong) dispatch_queue_t watchQueue;
@property (nonatomic, strong, nullable) dispatch_source_t watcherSource;
@property (nonatomic, strong) NSMutableIndexSet *markedRows;
@property (nonatomic, assign) NSInteger cursorRow;
@property (nonatomic, copy) NSString *pendingPrefix;
@property (nonatomic, assign) BOOL updatingSelection;
@property (nonatomic, assign) BOOL compareEnabled;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *folderSizeCache;
@property (nonatomic, assign) uint64_t sizeGeneration;
@property (nonatomic, copy, nullable) NSString *pendingRevealDirectory;
@property (nonatomic, copy, nullable) NSString *pendingRevealName;

- (void)loadPath:(NSString *)path;
- (void)loadArchiveDirectory:(NSString *)innerDirectory reloadIndex:(BOOL)reloadIndex;
- (void)enterArchiveAtPath:(NSString *)path;
- (void)finishArchiveList:(HyklDirList)list error:(int)error generation:(uint64_t)generation
                    state:(HyklPaneTabState *)state loadedIndex:(HyklArchiveIndex *)loadedIndex;
- (void)syncActiveTabState;
- (void)refreshTabBar;
- (void)archiveReadOnly;
- (NSArray<NSString *> *)selectedArchiveMembers;
- (void)extractSelectedArchiveMemberForPreview:(BOOL)preview;
- (void)finishExtractedArchiveURL:(NSURL *)url preview:(BOOL)preview;
- (void)finishLoadingList:(HyklDirList)list
                    error:(int)error
                     path:(NSString *)path
               generation:(uint64_t)generation
                  sortKey:(HyklSortKey)key
                ascending:(BOOL)ascending;
- (void)recomputeFilter;
- (void)reloadTablePreservingSelection;
- (void)updateStatus;
- (void)updateActiveAppearance;
- (void)applyTheme;
- (void)themeDidChange:(NSNotification *)notification;
- (void)showFilterBar;
- (void)hideFilterBar;
- (void)clearList;
- (void)clearSelectionState;
- (void)syncTableSelection;
- (void)updateCutAppearance;
- (void)applyCutAppearanceToRowView:(NSTableRowView *)rowView row:(NSInteger)row;
- (void)clearDiff;
- (void)recomputeOwnDiff;
- (HyklDiffStatus)diffStatusForEntry:(const HyklEntry *)entry;
- (NSString *)diffLabelForStatus:(HyklDiffStatus)status;
- (NSColor *)diffColorForStatus:(HyklDiffStatus)status;
- (NSColor *)diffBackgroundColorForStatus:(HyklDiffStatus)status;
- (void)cancelSizeTask;
- (NSDictionary *)cachedSizeForEntry:(const HyklEntry *)entry name:(NSString *)name;
- (void)calculateFolderSizesForNames:(NSArray<NSString *> *)names mtimes:(NSDictionary *)mtimes;
- (void)requestSearch;
- (void)requestBatchRename;
- (void)requestTransferPickerForMove:(BOOL)move;
- (void)pinCurrentDirectory;
- (void)transferSelectionToPinnedSlot:(NSUInteger)slot move:(BOOL)move;
- (void)handleFileOpsFinished:(NSNotification *)notification;
- (void)handleClipboardChanged:(NSNotification *)notification;
- (NSArray<NSString *> *)actionPaths;
- (NSIndexSet *)rowsForAction;
- (NSInteger)currentRowIndex;
- (NSInteger)halfPageRows;
- (BOOL)isTableFirstResponder;
- (BOOL)isValidItemName:(NSString *)name;
- (void)moveCursorBy:(NSInteger)delta clearMarks:(BOOL)clearMarks;
- (void)moveCursorToRow:(NSInteger)row clearMarks:(BOOL)clearMarks;
- (void)toggleMarkAndAdvance;
- (void)toggleMultiSelectionOrSelectAll;
- (NSString *)promptForNameWithTitle:(NSString *)title
                             message:(NSString *)message
                        initialValue:(NSString *)initialValue
                       selectionLength:(NSUInteger)selectionLength;
- (void)showInvalidNameAlert;
- (void)resetPendingPrefix;
- (void)resetPendingPrefixAndClearSelection;
- (BOOL)isEditingText;
- (void)copy:(id)sender;
- (void)cut:(id)sender;
- (void)paste:(id)sender;
- (const HyklEntry *)entryForRow:(NSInteger)row;
- (NSString *)nameForEntry:(const HyklEntry *)entry;
- (NSString *)selectedEntryName;
- (void)selectEntryNamed:(NSString *)name;
- (void)openSelectedItem;
- (void)startWatcherForPath:(NSString *)path;
- (void)stopWatcher;
- (NSString *)errorTextForCode:(int)code;

@end

@implementation PaneViewController

@synthesize active = _active;

- (instancetype)initWithInitialPath:(NSString *)path
{
    self = [super initWithNibName:nil bundle:nil];
    if (self != nil) {
        NSString *start = path.length > 0 ? path : NSHomeDirectory();
        _currentPath = [[start stringByExpandingTildeInPath] copy];
        _showHidden = NO;
        _sortKey = HYKL_SORT_NAME;
        _sortAscending = YES;
        _lastError = 0;
        _filteredIndices = NULL;
        _filteredCapacity = 0;
        _filteredCount = 0;
        _diffStatus = NULL;
        _diffStatusCount = 0;
        _sizeControl = NULL;
        _compareEnabled = NO;
        _sizeGeneration = 0;
        _folderSizeCache = [NSMutableDictionary dictionary];
        _tabs = [NSMutableArray array];
        _activeTabIndex = 0;
        _archivePath = nil;
        _innerDirectory = @"";
        _archiveIndex = NULL;
        _archiveLoadControl = NULL;
        _transientStatus = nil;
        HyklPaneTabState *initialTab = [[HyklPaneTabState alloc] init];
        initialTab.path = _currentPath;
        initialTab.filter = @"";
        initialTab.showHidden = _showHidden;
        initialTab.sortKey = _sortKey;
        initialTab.ascending = _sortAscending;
        initialTab.innerDirectory = @"";
        [_tabs addObject:initialTab];
        _loadGeneration = 0;
        _watcherGeneration = 0;
        _markedRows = [NSMutableIndexSet indexSet];
        _cursorRow = -1;
        _pendingPrefix = @"";
        _updatingSelection = NO;
        _loadQueue = dispatch_queue_create("com.hykl.pane.load", DISPATCH_QUEUE_SERIAL);
        _watchQueue = dispatch_queue_create("com.hykl.pane.watch", DISPATCH_QUEUE_SERIAL);
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self
                   selector:@selector(handleFileOpsFinished:)
                       name:HyklFileOperationsDidFinishNotification
                     object:nil];
        [center addObserver:self
                   selector:@selector(handleClipboardChanged:)
                       name:HyklClipboardStateDidChangeNotification
                     object:nil];
        [center addObserver:self
                   selector:@selector(themeDidChange:)
                       name:HyklThemeDidChangeNotification
                     object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_watcherSource != nil) {
        dispatch_source_t source = _watcherSource;
        _watcherSource = nil;
        dispatch_source_cancel(source);
    }
    if (_sizeControl != NULL) {
        hykl_op_control_cancel(_sizeControl);
        _sizeControl = NULL;
    }
    if (_archiveLoadControl != NULL) {
        hykl_op_control_cancel(_archiveLoadControl);
        _archiveLoadControl = NULL;
    }
    hykl_dir_free(&_dirList);
    free(_filteredIndices);
    _filteredIndices = NULL;
    free(_diffStatus);
    _diffStatus = NULL;
    _diffStatusCount = 0;
}

- (void)loadView
{
    HyklPaneView *root = [[HyklPaneView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 560.0, 700.0)];
    self.view = root;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    HyklPaneView *root = (HyklPaneView *)self.view;

    NSStackView *tabBar = [[NSStackView alloc] initWithFrame:NSZeroRect];
    tabBar.translatesAutoresizingMaskIntoConstraints = NO;
    tabBar.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    tabBar.alignment = NSLayoutAttributeCenterY;
    tabBar.spacing = 0.0;
    tabBar.edgeInsets = NSEdgeInsetsMake(0.0, 4.0, 0.0, 4.0);
    tabBar.wantsLayer = YES;

    NSButton *addTabButton = [NSButton buttonWithTitle:@"+" target:self action:@selector(newTabAction:)];
    addTabButton.bordered = NO;
    addTabButton.font = [ThemeManager uiSmallFont];
    [tabBar addArrangedSubview:addTabButton];

    HyklBarView *pathBar = [[HyklBarView alloc] initWithFrame:NSZeroRect];
    pathBar.translatesAutoresizingMaskIntoConstraints = NO;
    pathBar.edge = HyklHairlineEdgeBottom;

    NSTextField *pathField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    pathField.translatesAutoresizingMaskIntoConstraints = NO;
    pathField.editable = YES;
    pathField.selectable = YES;
    pathField.bezeled = NO;
    pathField.drawsBackground = NO;
    pathField.backgroundColor = NSColor.clearColor;
    pathField.focusRingType = NSFocusRingTypeNone;
    pathField.usesSingleLineMode = YES;
    pathField.font = [ThemeManager uiSmallFont];
    pathField.textColor = self.isActive ? theme.textPrimary : theme.textSecondary;
    pathField.placeholderString = @"Path";
    pathField.delegate = self;
    pathField.target = self;
    pathField.action = @selector(pathFieldAction:);
    [pathBar addSubview:pathField];

    HyklBarView *filterBar = [[HyklBarView alloc] initWithFrame:NSZeroRect];
    filterBar.translatesAutoresizingMaskIntoConstraints = NO;
    filterBar.edge = HyklHairlineEdgeBottom;
    filterBar.fillColor = theme.filterInputBg;
    filterBar.hidden = YES;

    NSSearchField *filterField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    filterField.translatesAutoresizingMaskIntoConstraints = NO;
    filterField.placeholderString = @"Filter...";
    filterField.font = [ThemeManager uiSmallFont];
    filterField.textColor = theme.textPrimary;
    filterField.bezeled = NO;
    filterField.drawsBackground = NO;
    filterField.backgroundColor = NSColor.clearColor;
    filterField.focusRingType = NSFocusRingTypeNone;
    filterField.delegate = self;
    filterField.sendsSearchStringImmediately = YES;
    filterField.target = self;
    filterField.action = @selector(filterFieldAction:);
    [filterBar addSubview:filterField];

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = YES;
    scrollView.backgroundColor = self.isActive ? theme.paneActiveBg : theme.paneInactiveBg;
    scrollView.contentView.drawsBackground = YES;
    scrollView.contentView.backgroundColor = self.isActive ? theme.paneActiveBg : theme.paneInactiveBg;

    HyklTableView *tableView = [[HyklTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 540.0, 500.0)];
    tableView.paneOwner = self;
    tableView.dataSource = self;
    tableView.delegate = self;
    tableView.allowsMultipleSelection = YES;
    tableView.allowsEmptySelection = YES;
    tableView.usesAlternatingRowBackgroundColors = NO;
    tableView.backgroundColor = self.isActive ? theme.paneActiveBg : theme.paneInactiveBg;
    tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    tableView.rowHeight = ThemeManager.sharedManager.rowHeight;
    tableView.intercellSpacing = NSMakeSize(0.0, 0.0);
    tableView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    tableView.target = self;
    tableView.doubleAction = @selector(tableViewDoubleClick:);
    tableView.allowsColumnReordering = NO;
    HyklTableHeaderView *headerView = [[HyklTableHeaderView alloc] initWithFrame:
        NSMakeRect(0.0, 0.0, 540.0, [ThemeManager colHeaderH])];
    headerView.paneActive = self.isActive;
    tableView.headerView = headerView;

    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    nameColumn.title = @"Name";
    nameColumn.width = 280.0;
    nameColumn.minWidth = 120.0;
    nameColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    nameColumn.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES];

    NSTableColumn *sizeColumn = [[NSTableColumn alloc] initWithIdentifier:@"size"];
    sizeColumn.title = @"Size";
    sizeColumn.width = 90.0;
    sizeColumn.minWidth = 70.0;
    sizeColumn.resizingMask = NSTableColumnUserResizingMask;
    sizeColumn.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:@"size" ascending:YES];

    NSTableColumn *modifiedColumn = [[NSTableColumn alloc] initWithIdentifier:@"mtime"];
    modifiedColumn.title = @"Modified";
    modifiedColumn.width = 140.0;
    modifiedColumn.minWidth = 120.0;
    modifiedColumn.resizingMask = NSTableColumnUserResizingMask;
    modifiedColumn.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:@"mtime" ascending:YES];

    [tableView addTableColumn:nameColumn];
    [tableView addTableColumn:sizeColumn];
    [tableView addTableColumn:modifiedColumn];
    for (NSTableColumn *column in tableView.tableColumns) {
        HyklTableHeaderCell *cell = [[HyklTableHeaderCell alloc] init];
        cell.stringValue = column.title;
        cell.alignment = NSTextAlignmentLeft;
        column.headerCell = cell;
    }
    scrollView.documentView = tableView;

    HyklBarView *statusBar = [[HyklBarView alloc] initWithFrame:NSZeroRect];
    statusBar.translatesAutoresizingMaskIntoConstraints = NO;
    statusBar.edge = HyklHairlineEdgeTop;

    NSTextField *statusField = [NSTextField labelWithString:@""];
    statusField.translatesAutoresizingMaskIntoConstraints = NO;
    statusField.editable = NO;
    statusField.selectable = NO;
    statusField.bezeled = NO;
    statusField.drawsBackground = NO;
    statusField.usesSingleLineMode = YES;
    statusField.lineBreakMode = NSLineBreakByTruncatingTail;
    statusField.font = [ThemeManager monoFont];
    statusField.textColor = theme.textSecondary;
    [statusBar addSubview:statusField];

    [root addSubview:tabBar];
    [root addSubview:pathBar];
    [root addSubview:filterBar];
    [root addSubview:scrollView];
    [root addSubview:statusBar];

    self.tabBarHeightConstraint = [tabBar.heightAnchor constraintEqualToConstant:[ThemeManager tabbarH]];
    self.filterBarHeightConstraint = [filterBar.heightAnchor constraintEqualToConstant:0.0];
    [NSLayoutConstraint activateConstraints:@[
        [tabBar.topAnchor constraintEqualToAnchor:root.topAnchor constant:1.0],
        [tabBar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [tabBar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        self.tabBarHeightConstraint,

        [pathBar.topAnchor constraintEqualToAnchor:tabBar.bottomAnchor],
        [pathBar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [pathBar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [pathBar.heightAnchor constraintEqualToConstant:[ThemeManager pathbarH]],

        [pathField.topAnchor constraintEqualToAnchor:pathBar.topAnchor],
        [pathField.bottomAnchor constraintEqualToAnchor:pathBar.bottomAnchor],
        [pathField.leadingAnchor constraintEqualToAnchor:pathBar.leadingAnchor constant:[ThemeManager padX]],
        [pathField.trailingAnchor constraintEqualToAnchor:pathBar.trailingAnchor constant:-[ThemeManager padX]],

        [filterBar.topAnchor constraintEqualToAnchor:pathBar.bottomAnchor],
        [filterBar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [filterBar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        self.filterBarHeightConstraint,

        [filterField.topAnchor constraintEqualToAnchor:filterBar.topAnchor],
        [filterField.bottomAnchor constraintEqualToAnchor:filterBar.bottomAnchor constant:-1.0],
        [filterField.leadingAnchor constraintEqualToAnchor:filterBar.leadingAnchor constant:[ThemeManager padX]],
        [filterField.trailingAnchor constraintEqualToAnchor:filterBar.trailingAnchor constant:-[ThemeManager padX]],

        [scrollView.topAnchor constraintEqualToAnchor:filterBar.bottomAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:statusBar.topAnchor],

        [statusBar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [statusBar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [statusBar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [statusBar.heightAnchor constraintEqualToConstant:[ThemeManager statusbarH]],

        [statusField.leadingAnchor constraintEqualToAnchor:statusBar.leadingAnchor constant:[ThemeManager padX]],
        [statusField.trailingAnchor constraintEqualToAnchor:statusBar.trailingAnchor constant:-[ThemeManager padX]],
        [statusField.centerYAnchor constraintEqualToAnchor:statusBar.centerYAnchor],
    ]];

    self.tabBar = tabBar;
    self.pathBar = pathBar;
    self.pathField = pathField;
    self.filterBar = filterBar;
    self.filterField = filterField;
    self.scrollView = scrollView;
    self.tableView = tableView;
    self.statusBar = statusBar;
    self.statusField = statusField;

    self.updatingSortDescriptors = YES;
    self.tableView.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]];
    self.updatingSortDescriptors = NO;

    [self updateActiveAppearance];
    [self refreshTabBar];
    [self loadPath:self.currentPath];
}

- (void)setActive:(BOOL)active
{
    if (_active == active) {
        return;
    }
    _active = active;
    if ([self.view isKindOfClass:[HyklPaneView class]]) {
        ((HyklPaneView *)self.view).active = active;
    }
    [self updateActiveAppearance];
}

- (void)updateActiveAppearance
{
    if ([self.view isKindOfClass:[HyklPaneView class]]) {
        ((HyklPaneView *)self.view).active = self.isActive;
    }
    [self applyTheme];
    if (self.tableView != nil) {
        [self.tableView reloadData];
        [self updateCutAppearance];
        [self updateStatus];
    }
}

- (void)applyTheme
{
    if (self.pathField == nil || self.statusField == nil || self.tableView == nil) {
        return;
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    BOOL active = self.isActive;
    NSColor *paneBg = active ? theme.paneActiveBg : theme.paneInactiveBg;
    if ([self.view isKindOfClass:[HyklPaneView class]]) {
        HyklPaneView *root = (HyklPaneView *)self.view;
        root.active = active;
        [root setNeedsDisplay:YES];
    }

    self.tabBar.wantsLayer = YES;
    self.tabBar.layer.backgroundColor = (active ? theme.chromeActiveBg : theme.chromeInactiveBg).CGColor;
    self.tabBar.layer.borderColor = theme.hairline.CGColor;
    self.tabBar.layer.borderWidth = 1.0;
    self.tabBar.layer.cornerRadius = 0.0;
    for (NSView *view in self.tabBar.arrangedSubviews) {
        if (![view isKindOfClass:[NSButton class]]) {
            continue;
        }
        NSButton *button = (NSButton *)view;
        button.bordered = NO;
        button.font = [ThemeManager uiSmallFont];
        button.wantsLayer = YES;
        button.layer.cornerRadius = 0.0;
        if (button.action == @selector(tabButtonAction:) && button.tag >= 0
            && (NSUInteger)button.tag < self.tabs.count) {
            BOOL activeTab = (NSUInteger)button.tag == self.activeTabIndex;
            button.layer.backgroundColor = activeTab ? theme.paneActiveBg.CGColor
                                                     : NSColor.clearColor.CGColor;
            button.layer.borderWidth = activeTab ? 1.0 : 0.0;
            button.layer.borderColor = theme.hairline.CGColor;
            button.contentTintColor = activeTab ? theme.textPrimary : theme.textSecondary;
        } else {
            button.layer.backgroundColor = NSColor.clearColor.CGColor;
            button.layer.borderWidth = 0.0;
            button.contentTintColor = theme.textSecondary;
        }
    }

    self.pathBar.fillColor = nil;
    self.pathBar.edgeColor = theme.hairlineSubtle;
    [self.pathBar setNeedsDisplay:YES];
    self.pathField.bezeled = NO;
    self.pathField.drawsBackground = NO;
    self.pathField.backgroundColor = NSColor.clearColor;
    self.pathField.focusRingType = NSFocusRingTypeNone;
    self.pathField.font = [ThemeManager uiSmallFont];
    self.pathField.textColor = active ? theme.textPrimary : theme.textSecondary;

    self.filterBar.fillColor = theme.filterInputBg;
    self.filterBar.edgeColor = theme.hairline;
    [self.filterBar setNeedsDisplay:YES];
    self.filterField.bezeled = NO;
    self.filterField.drawsBackground = NO;
    self.filterField.backgroundColor = NSColor.clearColor;
    self.filterField.focusRingType = NSFocusRingTypeNone;
    self.filterField.font = [ThemeManager uiSmallFont];
    self.filterField.textColor = theme.textPrimary;

    self.scrollView.borderType = NSNoBorder;
    self.scrollView.drawsBackground = YES;
    self.scrollView.backgroundColor = paneBg;
    self.scrollView.contentView.drawsBackground = YES;
    self.scrollView.contentView.backgroundColor = paneBg;
    if ([self.tableView.headerView isKindOfClass:[HyklTableHeaderView class]]) {
        HyklTableHeaderView *headerView = (HyklTableHeaderView *)self.tableView.headerView;
        headerView.paneActive = active;
        [headerView setNeedsDisplay:YES];
    }
    self.tableView.backgroundColor = paneBg;
    self.tableView.usesAlternatingRowBackgroundColors = NO;
    self.tableView.rowHeight = ThemeManager.sharedManager.rowHeight;
    self.tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    self.tableView.gridColor = theme.hairlineSubtle;
    [self.tableView setNeedsDisplay:YES];

    self.statusBar.fillColor = active ? theme.chromeActiveBg : theme.chromeInactiveBg;
    self.statusBar.edgeColor = theme.hairline;
    [self.statusBar setNeedsDisplay:YES];
    self.statusField.font = [ThemeManager monoFont];
    self.statusField.textColor = theme.textSecondary;
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    NSClipView *clipView = self.scrollView.contentView;
    NSPoint scrollOrigin = clipView.bounds.origin;
    NSIndexSet *selection = [self.tableView.selectedRowIndexes copy];
    NSInteger cursorRow = self.cursorRow;
    NSIndexSet *marks = [self.markedRows copy];
    [HyklFileIconProvider clearCache];
    [self applyTheme];
    [self refreshTabBar];
    [self.tableView reloadData];
    self.cursorRow = cursorRow;
    self.markedRows = [marks mutableCopy];
    self.updatingSelection = YES;
    [self.tableView selectRowIndexes:selection byExtendingSelection:NO];
    self.updatingSelection = NO;
    [clipView scrollToPoint:scrollOrigin];
    [self.scrollView reflectScrolledClipView:clipView];
    [self updateCutAppearance];
    [self updateStatus];
}

#pragma mark - Tabs

- (NSUInteger)tabCount
{
    return self.tabs.count;
}

- (BOOL)isBrowsingArchive
{
    return self.archivePath.length > 0;
}

- (void)syncActiveTabState
{
    if (self.activeTabIndex >= self.tabs.count) {
        return;
    }
    HyklPaneTabState *state = self.tabs[self.activeTabIndex];
    state.path = self.currentPath ?: @"";
    state.filter = self.filterField.stringValue ?: @"";
    state.showHidden = self.showHidden;
    state.sortKey = self.sortKey;
    state.ascending = self.sortAscending;
    state.archivePath = self.archivePath;
    state.innerDirectory = self.innerDirectory ?: @"";
    state.selectedName = [self selectedEntryName];
    if (self.archiveIndex != NULL) {
        state.archiveIndex = self.archiveIndex;
    }
}

- (NSString *)tabTitleForState:(HyklPaneTabState *)state
{
    NSString *base = state.archivePath.length > 0 ? state.archivePath.lastPathComponent
                                                   : state.path.lastPathComponent;
    if (base.length == 0) {
        base = state.path.length > 0 ? state.path : @"Home";
    }
    if (state.archivePath.length > 0 && state.innerDirectory.length > 0) {
        return [NSString stringWithFormat:@"%@ / %@", base, state.innerDirectory.lastPathComponent];
    }
    return base;
}

- (void)refreshTabBar
{
    if (self.tabBar == nil) {
        return;
    }
    while (self.tabBar.arrangedSubviews.count > 1) {
        NSView *view = self.tabBar.arrangedSubviews.firstObject;
        [self.tabBar removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    BOOL hidden = self.tabs.count < 2;
    self.tabBar.hidden = hidden;
    if (self.tabBarHeightConstraint != nil) {
        self.tabBarHeightConstraint.constant = hidden ? 0.0 : [ThemeManager tabbarH];
    }
    if (hidden) {
        [self applyTheme];
        return;
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    for (NSUInteger i = 0; i < self.tabs.count; i++) {
        HyklPaneTabState *state = self.tabs[i];
        NSButton *button = [NSButton buttonWithTitle:[self tabTitleForState:state]
                                               target:self
                                               action:@selector(tabButtonAction:)];
        button.tag = (NSInteger)i;
        button.bordered = NO;
        button.contentTintColor = i == self.activeTabIndex
            ? theme.textPrimary : theme.textSecondary;
        [self.tabBar insertArrangedSubview:button atIndex:self.tabBar.arrangedSubviews.count - 1];
    }
    [self applyTheme];
}

- (void)tabButtonAction:(NSButton *)sender
{
    if (sender.tag >= 0) {
        [self activateTabAtIndex:(NSUInteger)sender.tag];
    }
}

- (void)newTabAction:(id)sender
{
    (void)sender;
    [self newTab];
}

- (void)activateTabAtIndex:(NSUInteger)index
{
    if (index >= self.tabs.count || index == self.activeTabIndex) {
        return;
    }
    [self syncActiveTabState];
    self.activeTabIndex = index;
    HyklPaneTabState *state = self.tabs[index];
    self.currentPath = state.path;
    self.showHidden = state.showHidden;
    self.sortKey = state.sortKey;
    self.sortAscending = state.ascending;
    self.archivePath = state.archivePath;
    self.innerDirectory = state.innerDirectory ?: @"";
    self.archiveIndex = state.archiveIndex;
    self.filterField.stringValue = state.filter ?: @"";
    self.pathField.stringValue = self.archivePath.length > 0
        ? [NSString stringWithFormat:@"%@::/%@", self.archivePath, self.innerDirectory]
        : self.currentPath;
    self.pendingRevealDirectory = nil;
    self.pendingRevealName = state.selectedName;
    self.transientStatus = nil;
    [self refreshTabBar];
    if (self.archivePath.length > 0) {
        [self loadArchiveDirectory:self.innerDirectory reloadIndex:(self.archiveIndex == NULL)];
    } else {
        [self loadPath:self.currentPath];
    }
}

- (void)newTab
{
    [self syncActiveTabState];
    HyklPaneTabState *current = self.tabs[self.activeTabIndex];
    HyklPaneTabState *state = [[HyklPaneTabState alloc] init];
    state.path = current.path;
    state.filter = current.filter;
    state.showHidden = current.showHidden;
    state.sortKey = current.sortKey;
    state.ascending = current.ascending;
    state.archivePath = current.archivePath;
    state.innerDirectory = current.innerDirectory;
    state.selectedName = current.selectedName;
    [self.tabs addObject:state];
    NSUInteger newIndex = self.tabs.count - 1;
    self.activeTabIndex = newIndex;
    self.currentPath = state.path;
    self.archivePath = state.archivePath;
    self.innerDirectory = state.innerDirectory;
    self.archiveIndex = NULL;
    self.showHidden = state.showHidden;
    self.sortKey = state.sortKey;
    self.sortAscending = state.ascending;
    self.filterField.stringValue = state.filter ?: @"";
    self.pendingRevealName = state.selectedName;
    [self refreshTabBar];
    if (self.archivePath.length > 0) {
        [self loadArchiveDirectory:self.innerDirectory reloadIndex:YES];
    } else {
        [self loadPath:self.currentPath];
    }
}

- (void)closeCurrentTab
{
    if (self.tabs.count <= 1) {
        return;
    }
    [self syncActiveTabState];
    [self.tabs removeObjectAtIndex:self.activeTabIndex];
    if (self.activeTabIndex >= self.tabs.count) {
        self.activeTabIndex = self.tabs.count - 1;
    }
    NSUInteger target = self.activeTabIndex;
    self.activeTabIndex = NSNotFound;
    [self activateTabAtIndex:target];
}

- (void)selectNextTab
{
    if (self.tabs.count < 2) {
        return;
    }
    [self activateTabAtIndex:(self.activeTabIndex + 1) % self.tabs.count];
}

- (void)selectPreviousTab
{
    if (self.tabs.count < 2) {
        return;
    }
    NSUInteger previous = self.activeTabIndex == 0 ? self.tabs.count - 1 : self.activeTabIndex - 1;
    [self activateTabAtIndex:previous];
}

#pragma mark - Navigation

- (void)navigateToPath:(NSString *)path
{
    if (path == nil) {
        return;
    }
    NSString *expanded = [path stringByExpandingTildeInPath];
    if (![expanded isAbsolutePath]) {
        expanded = [self.currentPath stringByAppendingPathComponent:expanded];
    }
    NSString *standardized = [expanded stringByStandardizingPath];
    if (standardized.length == 0) {
        return;
    }
    [self loadPath:standardized];
}

- (void)navigateToPinnedSlot:(NSUInteger)slot
{
    if (slot >= 9) {
        return;
    }
    NSString *path = [[ThemeManager sharedManager] pinnedPathAtIndex:slot];
    if (path.length == 0) {
        [self showStatusMessage:[NSString stringWithFormat:@"Pinned slot %lu is empty", (unsigned long)(slot + 1)]];
        return;
    }
    self.transientStatus = nil;
    [self navigateToPath:path];
}

- (void)pinCurrentDirectory
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSInteger slot = [[ThemeManager sharedManager] togglePinnedPath:self.currentPath];
    if (slot > 0) {
        [self showStatusMessage:[NSString stringWithFormat:@"Pinned to slot %ld", (long)slot]];
    } else if (slot == 0) {
        [self showStatusMessage:@"Unpinned"];
    } else {
        [self showStatusMessage:@"No free pin slots"];
    }
}

- (void)transferSelectionToPinnedSlot:(NSUInteger)slot move:(BOOL)move
{
    if (slot >= 9) {
        return;
    }
    NSString *path = [[ThemeManager sharedManager] pinnedPathAtIndex:slot];
    if (path.length == 0) {
        [self showStatusMessage:[NSString stringWithFormat:@"Pinned slot %lu is empty", (unsigned long)(slot + 1)]];
        return;
    }
    [self transferSelectionToDirectory:path move:move];
}

- (void)navigateToParent
{
    if (self.isBrowsingArchive) {
        if (self.innerDirectory.length > 0) {
            NSString *leavingName = self.innerDirectory.lastPathComponent;
            NSString *parentInner = [self.innerDirectory stringByDeletingLastPathComponent];
            if ([parentInner isEqualToString:@"."]) {
                parentInner = @"";
            }
            self.innerDirectory = parentInner;
            self.pendingRevealName = leavingName;
            [self loadArchiveDirectory:parentInner reloadIndex:NO];
            return;
        }
        NSString *archive = self.archivePath;
        NSString *parentDirectory = archive.stringByDeletingLastPathComponent;
        self.pendingRevealDirectory = parentDirectory;
        self.pendingRevealName = archive.lastPathComponent;
        self.archivePath = nil;
        self.archiveIndex = NULL;
        self.innerDirectory = @"";
        [self navigateToPath:parentDirectory];
        return;
    }
    NSString *current = self.currentPath;
    if (current.length == 0) {
        return;
    }
    NSString *parent = [current stringByDeletingLastPathComponent];
    if (parent.length == 0 || [parent isEqualToString:current]) {
        return;
    }
    [self navigateToPath:parent];
}

- (void)reload
{
    if (self.isBrowsingArchive) {
        if (self.activeTabIndex < self.tabs.count) {
            self.tabs[self.activeTabIndex].selectedName = [self selectedEntryName];
        }
        [self loadArchiveDirectory:self.innerDirectory reloadIndex:YES];
        return;
    }
    if (self.currentPath.length == 0) {
        return;
    }
    [self loadPath:self.currentPath];
}

- (void)toggleHiddenFiles
{
    self.showHidden = !self.showHidden;
    [self reloadTablePreservingSelection];
}

- (void)loadPath:(NSString *)path
{
    BOOL pathChanged = ![self.currentPath isEqualToString:path];
    if (self.archiveLoadControl != NULL) {
        hykl_op_control_cancel(self.archiveLoadControl);
        self.archiveLoadControl = NULL;
    }
    self.archivePath = nil;
    self.innerDirectory = @"";
    self.archiveIndex = NULL;
    self.transientStatus = nil;
    if (pathChanged && self.tableView != nil) {
        [self clearList];
    }
    [self.folderSizeCache removeAllObjects];
    [self cancelSizeTask];
    if (self.pendingRevealDirectory != nil && ![self.pendingRevealDirectory isEqualToString:path]) {
        self.pendingRevealDirectory = nil;
        self.pendingRevealName = nil;
    }
    self.currentPath = [path copy];
    self.pathField.stringValue = self.currentPath;
    if (self.activeTabIndex < self.tabs.count) {
        HyklPaneTabState *state = self.tabs[self.activeTabIndex];
        state.path = self.currentPath;
        state.archivePath = nil;
        state.innerDirectory = @"";
    }
    [self refreshTabBar];
    self.lastError = 0;
    self.loadGeneration += 1;
    uint64_t generation = self.loadGeneration;

    if (pathChanged || self.watcherSource == nil) {
        [self startWatcherForPath:self.currentPath];
    }

    HyklSortKey key = self.sortKey;
    BOOL ascending = self.sortAscending;
    NSString *pathCopy = [self.currentPath copy];
    __weak PaneViewController *weakSelf = self;

    dispatch_async(self.loadQueue, ^{
        HyklDirList list;
        memset(&list, 0, sizeof(list));
        int error = hykl_dir_read(pathCopy.fileSystemRepresentation, &list);
        if (error == 0) {
            hykl_dir_sort(&list, key, ascending ? true : false, true);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            HyklDirList result = list;
            PaneViewController *strongSelf = weakSelf;
            if (strongSelf == nil) {
                hykl_dir_free(&result);
                return;
            }
            [strongSelf finishLoadingList:result
                                    error:error
                                     path:pathCopy
                               generation:generation
                                  sortKey:key
                                ascending:ascending];
        });
    });
}

- (void)loadArchiveDirectory:(NSString *)innerDirectory reloadIndex:(BOOL)reloadIndex
{
    if (!self.isBrowsingArchive || self.activeTabIndex >= self.tabs.count) {
        return;
    }
    HyklPaneTabState *state = self.tabs[self.activeTabIndex];
    if (self.archiveLoadControl != NULL) {
        hykl_op_control_cancel(self.archiveLoadControl);
        self.archiveLoadControl = NULL;
    }
    [self.folderSizeCache removeAllObjects];
    [self cancelSizeTask];
    self.innerDirectory = innerDirectory ?: @"";
    self.currentPath = self.archivePath;
    state.path = self.currentPath;
    state.archivePath = self.archivePath;
    state.innerDirectory = self.innerDirectory;
    state.filter = self.filterField.stringValue ?: @"";
    state.showHidden = self.showHidden;
    state.sortKey = self.sortKey;
    state.ascending = self.sortAscending;
    [self clearList];
    self.pathField.stringValue = [NSString stringWithFormat:@"%@::/%@", self.archivePath,
                                                               self.innerDirectory];
    [self refreshTabBar];
    self.lastError = 0;
    self.transientStatus = nil;
    self.loadGeneration++;
    uint64_t generation = self.loadGeneration;
    NSString *archive = [self.archivePath copy];
    NSString *inner = [self.innerDirectory copy];
    [self startWatcherForPath:archive];

    HyklArchiveIndex *cachedIndex = state.archiveIndex;
    BOOL needsIndex = reloadIndex || cachedIndex == NULL;
    HyklArchiveIndex *newIndex = needsIndex ? calloc(1, sizeof(*newIndex)) : NULL;
    HyklOpControl *control = needsIndex ? malloc(sizeof(*control)) : NULL;
    if (needsIndex && (newIndex == NULL || control == NULL)) {
        free(newIndex);
        free(control);
        self.lastError = -ENOMEM;
        [self updateStatus];
        return;
    }
    if (needsIndex && hykl_op_control_init(control) != 0) {
        free(newIndex);
        free(control);
        self.lastError = -ENOMEM;
        [self updateStatus];
        return;
    }
    if (needsIndex) {
        self.archiveLoadControl = control;
    }
    HyklArchiveIndex *existingIndex = needsIndex ? NULL : cachedIndex;
    HyklSortKey key = self.sortKey;
    BOOL ascending = self.sortAscending;
    __weak PaneViewController *weakSelf = self;
    dispatch_async(self.loadQueue, ^{
        HyklArchiveIndex *index = existingIndex;
        int error = needsIndex
            ? hykl_archive_index_read(archive.fileSystemRepresentation, control, newIndex) : 0;
        if (error == 0 && needsIndex) {
            index = newIndex;
        }
        __block HyklDirList list;
        memset(&list, 0, sizeof(list));
        if (error == 0) {
            error = hykl_archive_list_dir(index, inner.UTF8String, &list);
        }
        if (error == 0) {
            hykl_dir_sort(&list, key, ascending ? true : false, true);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            PaneViewController *strong = weakSelf;
            if (needsIndex) {
                if (strong != nil && strong.archiveLoadControl == control) {
                    strong.archiveLoadControl = NULL;
                }
                hykl_op_control_destroy(control);
                free(control);
            }
            if (strong == nil) {
                hykl_dir_free(&list);
                if (needsIndex) {
                    hykl_archive_index_free(newIndex);
                    free(newIndex);
                }
                return;
            }
            [strong finishArchiveList:list error:error generation:generation state:state
                          loadedIndex:needsIndex && error == 0 ? newIndex : NULL];
            if (needsIndex && error != 0) {
                hykl_archive_index_free(newIndex);
                free(newIndex);
            }
        });
    });
}

- (void)finishArchiveList:(HyklDirList)list error:(int)error generation:(uint64_t)generation
                    state:(HyklPaneTabState *)state loadedIndex:(HyklArchiveIndex *)loadedIndex
{
    if (generation != self.loadGeneration || self.activeTabIndex >= self.tabs.count
        || state != self.tabs[self.activeTabIndex] || !self.isBrowsingArchive) {
        hykl_dir_free(&list);
        if (loadedIndex != NULL) {
            hykl_archive_index_free(loadedIndex);
            free(loadedIndex);
        }
        return;
    }
    if (error != 0) {
        hykl_dir_free(&list);
        self.lastError = error;
        [self clearList];
        [self updateStatus];
        return;
    }
    if (loadedIndex != NULL && loadedIndex != state.archiveIndex) {
        if (state.archiveIndex != NULL) {
            hykl_archive_index_free(state.archiveIndex);
            free(state.archiveIndex);
        }
        state.archiveIndex = loadedIndex;
    }
    self.archiveIndex = state.archiveIndex;
    NSString *selectedName = self.pendingRevealName ?: state.selectedName;
    self.pendingRevealName = nil;
    hykl_dir_free(&_dirList);
    [self clearDiff];
    _dirList = list;
    self.lastError = 0;
    [self recomputeFilter];
    [self.tableView reloadData];
    [self updateCutAppearance];
    if (selectedName.length > 0) {
        [self selectEntryNamed:selectedName];
    } else {
        [self clearSelectionState];
    }
    [self updateStatus];
}

- (void)finishLoadingList:(HyklDirList)list
                    error:(int)error
                     path:(NSString *)path
               generation:(uint64_t)generation
                  sortKey:(HyklSortKey)key
                ascending:(BOOL)ascending
{
    if (generation != self.loadGeneration || ![self.currentPath isEqualToString:path]) {
        hykl_dir_free(&list);
        return;
    }
    if (error < 0) {
        hykl_dir_free(&list);
        [self clearList];
        self.lastError = error;
        if (self.pendingRevealDirectory != nil && [self.pendingRevealDirectory isEqualToString:path]) {
            self.pendingRevealDirectory = nil;
            self.pendingRevealName = nil;
        }
        [self stopWatcher];
        if (self.compareEnabled && self.otherPane != nil && self.otherPane != self
            && self.otherPane.compareEnabled) {
            PaneViewController *other = self.otherPane;
            [other recomputeOwnDiff];
            [other reloadTablePreservingSelection];
            [other updateCutAppearance];
        }
        [self updateStatus];
        return;
    }
    if (key != self.sortKey || ascending != self.sortAscending) {
        hykl_dir_sort(&list, self.sortKey, self.sortAscending, true);
    }
    NSString *selectedName = nil;
    if (self.pendingRevealDirectory != nil && [self.pendingRevealDirectory isEqualToString:path]) {
        selectedName = self.pendingRevealName;
        self.pendingRevealDirectory = nil;
        self.pendingRevealName = nil;
    } else if (self.pendingRevealDirectory == nil && self.pendingRevealName != nil) {
        selectedName = self.pendingRevealName;
        self.pendingRevealName = nil;
    } else {
        selectedName = [self selectedEntryName];
    }
    hykl_dir_free(&_dirList);
    [self clearDiff];
    _dirList = list;
    self.lastError = 0;
    [self recomputeFilter];
    [self recomputeOwnDiff];
    [self.tableView reloadData];
    [self updateCutAppearance];
    if (selectedName != nil) {
        [self selectEntryNamed:selectedName];
    } else {
        [self clearSelectionState];
    }
    [self updateStatus];
    if (self.compareEnabled && self.otherPane != nil && self.otherPane != self
        && self.otherPane.compareEnabled) {
        PaneViewController *other = self.otherPane;
        [other recomputeOwnDiff];
        [other.tableView reloadData];
        [other updateCutAppearance];
        [other updateStatus];
    }
    if ([self.delegate respondsToSelector:@selector(pane:didNavigateToPath:)]) {
        [self.delegate pane:self didNavigateToPath:self.currentPath];
    }
}

- (void)clearList
{
    hykl_dir_free(&_dirList);
    [self clearDiff];
    _filteredCount = 0;
    self.pendingPrefix = @"";
    [self.tableView reloadData];
    [self clearSelectionState];
}

- (void)clearSelectionState
{
    [self.markedRows removeAllIndexes];
    self.cursorRow = -1;
    self.updatingSelection = YES;
    [self.tableView deselectAll:nil];
    self.updatingSelection = NO;
}

- (void)syncTableSelection
{
    NSInteger rowCount = (NSInteger)_filteredCount;
    NSMutableIndexSet *validMarks = [NSMutableIndexSet indexSet];
    NSUInteger index = [self.markedRows firstIndex];
    while (index != NSNotFound) {
        if ((NSInteger)index < rowCount) {
            [validMarks addIndex:index];
        }
        index = [self.markedRows indexGreaterThanIndex:index];
    }
    self.markedRows = validMarks;
    if (self.cursorRow >= rowCount) {
        self.cursorRow = rowCount > 0 ? rowCount - 1 : -1;
    }
    NSMutableIndexSet *selection = [validMarks mutableCopy];
    if (self.cursorRow >= 0 && self.cursorRow < rowCount) {
        [selection addIndex:(NSUInteger)self.cursorRow];
    }
    self.updatingSelection = YES;
    [self.tableView selectRowIndexes:selection byExtendingSelection:NO];
    self.updatingSelection = NO;
    if (self.cursorRow >= 0 && self.cursorRow < rowCount) {
        [self.tableView scrollRowToVisible:self.cursorRow];
    }
    [self updateCutAppearance];
    [self updateStatus];
}

- (void)updateCutAppearance
{
    NSInteger rowCount = (NSInteger)_filteredCount;
    for (NSInteger row = 0; row < rowCount; row++) {
        NSTableRowView *rowView = [self.tableView rowViewAtRow:row makeIfNecessary:NO];
        if (rowView != nil) {
            [self applyCutAppearanceToRowView:rowView row:row];
        }
    }
}

- (void)applyCutAppearanceToRowView:(NSTableRowView *)rowView row:(NSInteger)row
{
    const HyklEntry *entry = [self entryForRow:row];
    NSString *name = [self nameForEntry:entry];
    NSString *fullPath = name.length > 0
        ? [self.currentPath stringByAppendingPathComponent:name]
        : @"";
    BOOL cut = fullPath.length > 0 && [[FileOpsController sharedController] isPathCut:fullPath];
    rowView.alphaValue = cut ? 0.65 : 1.0;
    if ([rowView isKindOfClass:[HyklTableRowView class]]) {
        HyklDiffStatus status = [self diffStatusForEntry:entry];
        BOOL showDiff = self.compareEnabled && status != HYKL_DIFF_SAME;
        HyklTableRowView *hyklRow = (HyklTableRowView *)rowView;
        hyklRow.diffTint = showDiff ? [self diffBackgroundColorForStatus:status] : nil;
        hyklRow.paneActive = self.isActive;
        hyklRow.cursorRow = (row == self.cursorRow);
        hyklRow.multiSelected = [self.markedRows containsIndex:(NSUInteger)row];
        [rowView setNeedsDisplay:YES];
    }
}

#pragma mark - Filtering, sorting, status

- (void)recomputeFilter
{
    if (_dirList.count > _filteredCapacity) {
        size_t newCapacity = _dirList.count;
        uint32_t *newBuffer = realloc(_filteredIndices, newCapacity * sizeof(uint32_t));
        if (newBuffer == NULL) {
            _filteredCount = 0;
            return;
        }
        _filteredIndices = newBuffer;
        _filteredCapacity = newCapacity;
    }
    const char *query = self.filterField.stringValue.UTF8String;
    if (query == NULL) {
        query = "";
    }
    if (_filteredIndices == NULL && _filteredCapacity == 0) {
        _filteredCount = 0;
        return;
    }
    _filteredCount = hykl_dir_filter(&_dirList, query, self.showHidden != NO,
                                        _filteredIndices, _filteredCapacity);
}

- (void)reloadTablePreservingSelection
{
    NSString *selectedName = [self selectedEntryName];
    [self recomputeFilter];
    [self.tableView reloadData];
    [self updateCutAppearance];
    if (selectedName != nil) {
        [self selectEntryNamed:selectedName];
    } else {
        [self clearSelectionState];
    }
    [self updateStatus];
}

- (void)updateStatus
{
    NSString *baseStatus;
    if (self.lastError < 0) {
        baseStatus = [self errorTextForCode:-self.lastError];
    } else if (self.filterField.stringValue.length > 0) {
        size_t visibleTotal = 0;
        for (size_t i = 0; i < _dirList.count; i++) {
            if (self.showHidden || !_dirList.entries[i].is_hidden) {
                visibleTotal++;
            }
        }
        baseStatus = [NSString stringWithFormat:@"%zu / %zu items", _filteredCount, visibleTotal];
    } else {
        baseStatus = [NSString stringWithFormat:@"%zu items", _filteredCount];
    }
    NSMutableString *status = [baseStatus mutableCopy];
    if (self.compareEnabled && _diffStatus != NULL && _diffStatusCount > 0) {
        NSUInteger only = 0;
        NSUInteger newer = 0;
        NSUInteger older = 0;
        NSUInteger sizeDiff = 0;
        for (size_t i = 0; i < _diffStatusCount; i++) {
            switch (_diffStatus[i]) {
                case HYKL_DIFF_ONLY_HERE:
                    only++;
                    break;
                case HYKL_DIFF_NEWER:
                    newer++;
                    break;
                case HYKL_DIFF_OLDER:
                    older++;
                    break;
                case HYKL_DIFF_DIFF_SIZE:
                    sizeDiff++;
                    break;
                case HYKL_DIFF_SAME:
                    break;
            }
        }
        [status appendFormat:@" | Compare: %lu only, %lu new, %lu old, %lu size",
                             (unsigned long)only, (unsigned long)newer,
                             (unsigned long)older, (unsigned long)sizeDiff];
    }
    if (self.lastError >= 0) {
        NSInteger row = [self currentRowIndex];
        const HyklEntry *entry = [self entryForRow:row];
        if (entry != NULL && (entry->type == HYKL_ENTRY_DIR || entry->type == HYKL_ENTRY_SYMLINK)) {
            if (entry->type == HYKL_ENTRY_DIR) {
                NSString *name = [self nameForEntry:entry];
                NSDictionary *sizeInfo = [self cachedSizeForEntry:entry name:name];
                if (sizeInfo != nil) {
                    uint64_t logical = [sizeInfo[@"logical"] unsignedLongLongValue];
                    uint64_t disk = [sizeInfo[@"disk"] unsignedLongLongValue];
                    [status appendFormat:@" | Folder: ~%@ logical, %@ on disk",
                                         HyklFormatByteCount(logical),
                                         HyklFormatByteCount(disk)];
                }
            }
        }
    }
    if (self.transientStatus.length > 0) {
        [status appendFormat:@" | %@", self.transientStatus];
    }
    NSString *prefixToken = self.pendingPrefix.length > 0
        ? [NSString stringWithFormat:@"[%@] ", self.pendingPrefix]
        : @"";
    NSString *display = [prefixToken stringByAppendingString:status];
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSMutableAttributedString *attributed = [[NSMutableAttributedString alloc] initWithString:display
        attributes:@{
            NSFontAttributeName: [ThemeManager monoFont],
            NSForegroundColorAttributeName: theme.textSecondary
        }];
    if (prefixToken.length > 0) {
        [attributed addAttribute:NSForegroundColorAttributeName
                           value:theme.accent
                           range:NSMakeRange(0, prefixToken.length)];
    }
    self.statusField.attributedStringValue = attributed;
}

- (NSString *)errorTextForCode:(int)code
{
    const char *message = strerror(code);
    if (message == NULL) {
        return [NSString stringWithFormat:@"Error %d", code];
    }
    NSString *text = [NSString stringWithUTF8String:message];
    return text != nil ? text : [NSString stringWithFormat:@"Error %d", code];
}

- (const HyklEntry *)entryForRow:(NSInteger)row
{
    if (row < 0 || (size_t)row >= _filteredCount) {
        return NULL;
    }
    uint32_t index = _filteredIndices[(size_t)row];
    if (index >= _dirList.count) {
        return NULL;
    }
    return &_dirList.entries[index];
}

- (NSString *)nameForEntry:(const HyklEntry *)entry
{
    if (entry == NULL) {
        return @"";
    }
    const char *raw = hykl_entry_name(&_dirList, entry);
    if (raw == NULL) {
        return @"";
    }
    NSString *name = [NSString stringWithUTF8String:raw];
    return name != nil ? name : @"";
}

- (NSString *)selectedEntryName
{
    NSInteger row = [self currentRowIndex];
    const HyklEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return nil;
    }
    return [self nameForEntry:entry];
}

- (void)selectEntryNamed:(NSString *)name
{
    if (name == nil) {
        return;
    }
    const char *wanted = name.UTF8String;
    for (size_t row = 0; row < _filteredCount; row++) {
        const HyklEntry *entry = [self entryForRow:(NSInteger)row];
        const char *candidate = entry != NULL ? hykl_entry_name(&_dirList, entry) : NULL;
        if (candidate != NULL && wanted != NULL && strcmp(candidate, wanted) == 0) {
            self.cursorRow = (NSInteger)row;
            [self.markedRows removeAllIndexes];
            [self syncTableSelection];
            return;
        }
    }
    [self clearSelectionState];
}

- (NSInteger)currentRowIndex
{
    if (self.cursorRow >= 0 && self.cursorRow < (NSInteger)_filteredCount) {
        return self.cursorRow;
    }
    return self.tableView.selectedRow;
}

- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors
{
    (void)oldDescriptors;
    if (self.updatingSortDescriptors) {
        return;
    }
    NSSortDescriptor *descriptor = tableView.sortDescriptors.firstObject;
    if (descriptor == nil) {
        return;
    }
    HyklSortKey newKey = HYKL_SORT_NAME;
    if ([descriptor.key isEqualToString:@"size"]) {
        newKey = HYKL_SORT_SIZE;
    } else if ([descriptor.key isEqualToString:@"mtime"]) {
        newKey = HYKL_SORT_MTIME;
    } else {
        newKey = HYKL_SORT_NAME;
    }
    self.sortKey = newKey;
    self.sortAscending = descriptor.ascending;
    if (_dirList.count > 0) {
        hykl_dir_sort(&_dirList, self.sortKey, self.sortAscending, true);
    }
    [self recomputeOwnDiff];
    if (self.compareEnabled && self.otherPane != nil && self.otherPane != self
        && self.otherPane.compareEnabled) {
        PaneViewController *other = self.otherPane;
        [other recomputeOwnDiff];
        [other updateCutAppearance];
        [other updateStatus];
    }
    [self reloadTablePreservingSelection];
}

#pragma mark - Table data source and views

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    (void)tableView;
    return (NSInteger)_filteredCount;
}

- (NSImage *)iconForEntry:(const HyklEntry *)entry name:(NSString *)name
{
    if (entry == NULL) {
        return [[NSImage alloc] initWithSize:NSMakeSize(16.0, 16.0)];
    }
    NSString *fullPath = name.length > 0
        ? [self.currentPath stringByAppendingPathComponent:name] : @"";
    return [HyklFileIconProvider imageForEntry:entry name:name fullPath:fullPath];
}

- (NSTableCellView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(NSTableColumn *)tableColumn
                           row:(NSInteger)row
{
    const HyklEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return nil;
    }
    NSString *identifier = tableColumn.identifier;
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        if ([identifier isEqualToString:@"name"]) {
            HyklNameCellView *nameCell = [[HyklNameCellView alloc] initWithFrame:NSZeroRect];
            nameCell.identifier = identifier;
            NSTextField *textField = [NSTextField labelWithString:@""];
            textField.translatesAutoresizingMaskIntoConstraints = NO;
            textField.usesSingleLineMode = YES;
            textField.bezeled = NO;
            textField.drawsBackground = NO;
            textField.font = [ThemeManager uiFont];
            textField.lineBreakMode = NSLineBreakByTruncatingMiddle;
            [nameCell addSubview:textField];
            nameCell.textField = textField;

            NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.imageScaling = NSImageScaleProportionallyDown;
            [nameCell addSubview:imageView];
            nameCell.imageView = imageView;

            HyklDiffBadgeView *badge = [[HyklDiffBadgeView alloc] initWithFrame:NSZeroRect];
            badge.translatesAutoresizingMaskIntoConstraints = NO;
            badge.hidden = YES;
            [nameCell addSubview:badge];
            nameCell.badgeView = badge;
            nameCell.textTrailingConstraint =
                [textField.trailingAnchor constraintEqualToAnchor:badge.leadingAnchor constant:0.0];
            [NSLayoutConstraint activateConstraints:@[
                [imageView.leadingAnchor constraintEqualToAnchor:nameCell.leadingAnchor constant:8.0],
                [imageView.centerYAnchor constraintEqualToAnchor:nameCell.centerYAnchor],
                [imageView.widthAnchor constraintEqualToConstant:16.0],
                [imageView.heightAnchor constraintEqualToConstant:16.0],
                [textField.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:6.0],
                nameCell.textTrailingConstraint,
                [textField.centerYAnchor constraintEqualToAnchor:nameCell.centerYAnchor],
                [badge.trailingAnchor constraintEqualToAnchor:nameCell.trailingAnchor constant:-8.0],
                [badge.centerYAnchor constraintEqualToAnchor:nameCell.centerYAnchor],
            ]];
            cell = nameCell;
        } else {
            cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
            cell.identifier = identifier;
            NSTextField *textField = [NSTextField labelWithString:@""];
            textField.translatesAutoresizingMaskIntoConstraints = NO;
            textField.usesSingleLineMode = YES;
            textField.bezeled = NO;
            textField.drawsBackground = NO;
            textField.font = [ThemeManager monoFont];
            textField.lineBreakMode = NSLineBreakByTruncatingTail;
            textField.alignment = NSTextAlignmentRight;
            textField.textColor = theme.textSecondary;
            [cell addSubview:textField];
            cell.textField = textField;
            [NSLayoutConstraint activateConstraints:@[
                [textField.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:[ThemeManager padX]],
                [textField.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-[ThemeManager padX]],
                [textField.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            ]];
        }
    }

    NSString *name = [self nameForEntry:entry];
    NSString *fullPath = name.length > 0
        ? [self.currentPath stringByAppendingPathComponent:name]
        : @"";
    BOOL cut = fullPath.length > 0 && [[FileOpsController sharedController] isPathCut:fullPath];
    if ([identifier isEqualToString:@"name"]) {
        cell.textField.font = [ThemeManager uiFont];
        HyklDiffStatus diff = [self diffStatusForEntry:entry];
        BOOL showDiff = self.compareEnabled && diff != HYKL_DIFF_SAME;
        NSColor *nameColor = cut ? theme.textCut : theme.textPrimary;
        NSMutableAttributedString *attributed = [[NSMutableAttributedString alloc] initWithString:name
            attributes:@{
                NSFontAttributeName: [ThemeManager uiFont],
                NSForegroundColorAttributeName: nameColor
            }];
        cell.textField.attributedStringValue = attributed;
        if ([cell isKindOfClass:[HyklNameCellView class]]) {
            HyklNameCellView *nameCell = (HyklNameCellView *)cell;
            if (showDiff) {
                NSString *badge = [NSString stringWithFormat:@"[%@]", [self diffLabelForStatus:diff]];
                [nameCell.badgeView configureWithText:badge
                                           foreground:[self diffColorForStatus:diff]
                                                 fill:[self diffBackgroundColorForStatus:diff]];
                nameCell.badgeView.hidden = NO;
                nameCell.textTrailingConstraint.constant = -6.0;
            } else {
                [nameCell.badgeView configureWithText:@"" foreground:nil fill:nil];
                nameCell.badgeView.hidden = YES;
                nameCell.textTrailingConstraint.constant = 0.0;
            }
            [nameCell setNeedsLayout:YES];
        }
        cell.imageView.image = [self iconForEntry:entry name:name];
        BOOL minimalIcons = ThemeManager.sharedManager.iconStyle == HyklIconStyleMinimal;
        if (minimalIcons && cut) {
            cell.imageView.contentTintColor = theme.textCut;
        } else if (minimalIcons && entry->type == HYKL_ENTRY_DIR) {
            cell.imageView.contentTintColor = self.isActive ? theme.folderIconActive
                                                            : theme.folderIconInactive;
        } else if (minimalIcons) {
            cell.imageView.contentTintColor = theme.textSecondary;
        } else {
            cell.imageView.contentTintColor = nil;
        }
    } else {
        cell.textField.font = [ThemeManager monoFont];
        cell.textField.alignment = NSTextAlignmentRight;
        cell.textField.textColor = cut ? theme.textCut : theme.textSecondary;
        if ([identifier isEqualToString:@"size"]) {
            if (entry->type == HYKL_ENTRY_DIR) {
                NSDictionary *sizeInfo = [self cachedSizeForEntry:entry name:name];
                if (sizeInfo != nil) {
                    uint64_t logical = [sizeInfo[@"logical"] unsignedLongLongValue];
                    cell.textField.stringValue = [@"~" stringByAppendingString:HyklFormatByteCount(logical)];
                } else {
                    cell.textField.stringValue = @"\u2014";
                }
            } else {
                cell.textField.stringValue = HyklFormatSize(entry);
            }
        } else if ([identifier isEqualToString:@"mtime"]) {
            cell.textField.stringValue = HyklFormatDate(entry->mtime_sec);
        }
    }
    return cell;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row
{
    (void)tableView;
    (void)row;
    return YES;
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row
{
    (void)tableView;
    (void)row;
    return [[HyklTableRowView alloc] initWithFrame:NSZeroRect];
}

- (void)tableView:(NSTableView *)tableView didAddRowView:(NSTableRowView *)rowView forRow:(NSInteger)row
{
    (void)tableView;
    [self applyCutAppearanceToRowView:rowView row:row];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    (void)notification;
    if (self.updatingSelection) {
        return;
    }
    NSIndexSet *selection = self.tableView.selectedRowIndexes;
    if (selection.count == 0) {
        self.cursorRow = -1;
        [self.markedRows removeAllIndexes];
    } else {
        NSInteger clicked = self.tableView.clickedRow;
        NSInteger anchor = clicked >= 0 && [selection containsIndex:(NSUInteger)clicked]
            ? clicked
            : (NSInteger)selection.firstIndex;
        self.cursorRow = anchor;
        NSMutableIndexSet *marks = [selection mutableCopy];
        [marks removeIndex:(NSUInteger)anchor];
        self.markedRows = marks;
    }
    if (self.activeTabIndex < self.tabs.count) {
        self.tabs[self.activeTabIndex].selectedName = [self selectedEntryName];
    }
    [self updateCutAppearance];
    [self updateStatus];
}

#pragma mark - Opening items

- (void)enterArchiveAtPath:(NSString *)path
{
    NSString *standardized = [[path stringByExpandingTildeInPath] stringByStandardizingPath];
    if (!hykl_archive_is_supported(standardized.fileSystemRepresentation)) {
        return;
    }
    HyklPaneTabState *state = self.tabs[self.activeTabIndex];
    BOOL sameArchive = [state.archivePath isEqualToString:standardized];
    state.path = standardized;
    state.archivePath = standardized;
    state.innerDirectory = @"";
    state.selectedName = nil;
    self.currentPath = standardized;
    self.archivePath = standardized;
    self.innerDirectory = @"";
    self.archiveIndex = sameArchive ? state.archiveIndex : NULL;
    self.pendingRevealName = nil;
    [self loadArchiveDirectory:@"" reloadIndex:(!sameArchive || state.archiveIndex == NULL)];
}

- (void)openSelectedItem
{
    NSInteger row = [self currentRowIndex];
    const HyklEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return;
    }
    NSString *name = [self nameForEntry:entry];
    if (self.isBrowsingArchive) {
        if (entry->type == HYKL_ENTRY_DIR) {
            NSString *inner = self.innerDirectory.length > 0
                ? [self.innerDirectory stringByAppendingFormat:@"/%@", name] : name;
            self.pendingRevealName = nil;
            [self loadArchiveDirectory:inner reloadIndex:NO];
            self.tabs[self.activeTabIndex].selectedName = nil;
        } else {
            [self extractSelectedArchiveMemberForPreview:NO];
        }
        return;
    }
    NSString *fullPath = [self.currentPath stringByAppendingPathComponent:name];
    if (entry->type == HYKL_ENTRY_DIR) {
        [self navigateToPath:fullPath];
        return;
    }
    if (hykl_archive_is_supported(fullPath.fileSystemRepresentation)) {
        [self enterArchiveAtPath:fullPath];
        return;
    }
    if (entry->type == HYKL_ENTRY_SYMLINK) {
        BOOL isDirectory = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:fullPath isDirectory:&isDirectory] && isDirectory) {
            [self navigateToPath:fullPath];
            return;
        }
    }
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:fullPath]];
}

- (void)tableViewDoubleClick:(id)sender
{
    (void)sender;
    if (self.tableView.clickedRow >= 0) {
        [self openSelectedItem];
    }
}

#pragma mark - Power features

- (void)clearDiff
{
    free(_diffStatus);
    _diffStatus = NULL;
    _diffStatusCount = 0;
}

- (void)recomputeOwnDiff
{
    [self clearDiff];
    PaneViewController *other = self.otherPane;
    if (!self.compareEnabled || other == nil || other == self) {
        return;
    }
    size_t ownCount = _dirList.count;
    size_t otherCount = other->_dirList.count;
    HyklDiffStatus *ownStatus = ownCount > 0 ? calloc(ownCount, sizeof(HyklDiffStatus)) : NULL;
    HyklDiffStatus *otherStatus = otherCount > 0 ? calloc(otherCount, sizeof(HyklDiffStatus)) : NULL;
    if ((ownCount > 0 && ownStatus == NULL) || (otherCount > 0 && otherStatus == NULL)) {
        free(ownStatus);
        free(otherStatus);
        return;
    }
    int rc = hykl_dir_compare(&_dirList, &other->_dirList, ownStatus, otherStatus);
    if (rc == 0) {
        _diffStatus = ownStatus;
        _diffStatusCount = ownCount;
    } else {
        free(ownStatus);
    }
    free(otherStatus);
}

- (HyklDiffStatus)diffStatusForEntry:(const HyklEntry *)entry
{
    if (!self.compareEnabled || entry == NULL || _diffStatus == NULL || _dirList.entries == NULL) {
        return HYKL_DIFF_SAME;
    }
    NSInteger index = (NSInteger)(entry - _dirList.entries);
    if (index < 0 || (size_t)index >= _diffStatusCount) {
        return HYKL_DIFF_SAME;
    }
    return _diffStatus[index];
}

- (NSString *)diffLabelForStatus:(HyklDiffStatus)status
{
    switch (status) {
        case HYKL_DIFF_ONLY_HERE:
            return @"ONLY";
        case HYKL_DIFF_NEWER:
            return @"NEW";
        case HYKL_DIFF_OLDER:
            return @"OLD";
        case HYKL_DIFF_DIFF_SIZE:
            return @"SIZE";
        case HYKL_DIFF_SAME:
            return @"";
    }
    return @"";
}

- (NSColor *)diffColorForStatus:(HyklDiffStatus)status
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    switch (status) {
        case HYKL_DIFF_ONLY_HERE:
            return theme.diffOnlyFg;
        case HYKL_DIFF_NEWER:
            return theme.diffNewFg;
        case HYKL_DIFF_OLDER:
            return theme.diffOldFg;
        case HYKL_DIFF_DIFF_SIZE:
            return theme.diffSizeFg;
        case HYKL_DIFF_SAME:
            return theme.textSecondary;
    }
    return theme.textSecondary;
}

- (NSColor *)diffBackgroundColorForStatus:(HyklDiffStatus)status
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    switch (status) {
        case HYKL_DIFF_ONLY_HERE:
            return theme.diffOnlyBg;
        case HYKL_DIFF_NEWER:
            return theme.diffNewBg;
        case HYKL_DIFF_OLDER:
            return theme.diffOldBg;
        case HYKL_DIFF_DIFF_SIZE:
            return theme.diffSizeBg;
        case HYKL_DIFF_SAME:
            return NSColor.clearColor;
    }
    return NSColor.clearColor;
}

- (void)toggleCompareWithOtherPane
{
    PaneViewController *other = self.otherPane;
    if (other == nil || other == self) {
        return;
    }
    BOOL enable = !self.compareEnabled;
    self.compareEnabled = enable;
    other.compareEnabled = enable;
    if (enable) {
        [self recomputeOwnDiff];
        [other recomputeOwnDiff];
    } else {
        [self clearDiff];
        [other clearDiff];
    }
    [self.tableView reloadData];
    [other.tableView reloadData];
    [self updateCutAppearance];
    [other updateCutAppearance];
    [self updateStatus];
    [other updateStatus];
}

- (void)cancelSizeTask
{
    self.sizeGeneration += 1;
    if (_sizeControl != NULL) {
        hykl_op_control_cancel(_sizeControl);
        _sizeControl = NULL;
    }
}

- (NSDictionary *)cachedSizeForEntry:(const HyklEntry *)entry name:(NSString *)name
{
    if (entry == NULL || entry->type != HYKL_ENTRY_DIR || name.length == 0) {
        return nil;
    }
    NSString *fullPath = [self.currentPath stringByAppendingPathComponent:name];
    NSDictionary *info = self.folderSizeCache[fullPath];
    if (info == nil) {
        return nil;
    }
    NSNumber *mtime = info[@"mtime"];
    if (![mtime isKindOfClass:[NSNumber class]] || mtime.longLongValue != entry->mtime_sec) {
        return nil;
    }
    return info;
}

- (void)calculateFolderSizesForNames:(NSArray<NSString *> *)names mtimes:(NSDictionary *)mtimes
{
    if (names.count == 0 || self.currentPath.length == 0) {
        return;
    }
    [self cancelSizeTask];
    HyklOpControl *ctrl = malloc(sizeof(HyklOpControl));
    if (ctrl == NULL) {
        return;
    }
    if (hykl_op_control_init(ctrl) != 0) {
        free(ctrl);
        return;
    }
    _sizeControl = ctrl;
    uint64_t generation = self.sizeGeneration;
    NSString *basePath = [self.currentPath copy];
    NSArray<NSString *> *namesCopy = [names copy];
    NSDictionary *mtimesCopy = [mtimes copy];
    __weak PaneViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (NSString *name in namesCopy) {
            uint64_t logical = 0;
            uint64_t disk = 0;
            uint64_t items = 0;
            uint64_t dirs = 0;
            NSString *fullPath = [basePath stringByAppendingPathComponent:name];
            int rc = hykl_op_dir_size(fullPath.fileSystemRepresentation, ctrl,
                                         &logical, &disk, &items, &dirs);
            if (rc == -ECANCELED) {
                break;
            }
            if (rc != 0) {
                continue;
            }
            NSDictionary *info = @{
                @"logical": @(logical),
                @"disk": @(disk),
                @"mtime": mtimesCopy[name] ?: @(0),
            };
            dispatch_async(dispatch_get_main_queue(), ^{
                PaneViewController *strong = weakSelf;
                if (strong == nil) {
                    return;
                }
                if (strong.sizeGeneration != generation
                    || ![strong.currentPath isEqualToString:basePath]) {
                    return;
                }
                strong.folderSizeCache[fullPath] = info;
                [strong.tableView reloadData];
                [strong updateCutAppearance];
                [strong updateStatus];
            });
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            hykl_op_control_destroy(ctrl);
            free(ctrl);
            PaneViewController *strong = weakSelf;
            if (strong != nil && strong->_sizeControl == ctrl) {
                strong->_sizeControl = NULL;
            }
        });
    });
}

- (void)calculateSelectedFolderSizes
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSIndexSet *rows = [self rowsForAction];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary *mtimes = [NSMutableDictionary dictionary];
    NSUInteger index = rows.firstIndex;
    while (index != NSNotFound) {
        const HyklEntry *entry = [self entryForRow:(NSInteger)index];
        NSString *name = [self nameForEntry:entry];
        if (entry != NULL && entry->type == HYKL_ENTRY_DIR && name.length > 0) {
            [names addObject:name];
            mtimes[name] = @(entry->mtime_sec);
        }
        index = [rows indexGreaterThanIndex:index];
    }
    if (names.count == 0) {
        NSBeep();
        return;
    }
    [self calculateFolderSizesForNames:names mtimes:mtimes];
}

- (void)calculateAllFolderSizes
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableDictionary *mtimes = [NSMutableDictionary dictionary];
    for (size_t index = 0; index < _dirList.count; index++) {
        const HyklEntry *entry = &_dirList.entries[index];
        NSString *name = [self nameForEntry:entry];
        if (entry->type == HYKL_ENTRY_DIR && name.length > 0) {
            [names addObject:name];
            mtimes[name] = @(entry->mtime_sec);
        }
    }
    if (names.count == 0) {
        NSBeep();
        return;
    }
    [self calculateFolderSizesForNames:names mtimes:mtimes];
}

- (void)openInTerminal
{
    NSString *directory = self.isBrowsingArchive
        ? self.archivePath.stringByDeletingLastPathComponent : self.currentPath;
    if (directory.length == 0) {
        return;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *configured = [defaults stringForKey:@"HyklTerminalApp"];
    configured = [configured stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<NSString *> *arguments = nil;
    if (configured.length > 0) {
        BOOL isAlacritty = [configured.lastPathComponent.lowercaseString containsString:@"alacritty"];
        if (isAlacritty) {
            arguments = @[@"-n", @"-a", configured, @"--args", @"--working-directory", directory];
        } else {
            arguments = @[@"-a", configured, directory];
        }
    } else if ([[NSFileManager defaultManager] fileExistsAtPath:@"/Applications/Alacritty.app"]) {
        arguments = @[@"-n", @"-a", @"Alacritty", @"--args", @"--working-directory", directory];
    } else {
        arguments = @[@"-a", @"Terminal", directory];
    }
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
    task.arguments = arguments;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @"Unable to Open Terminal";
        alert.informativeText = error.localizedDescription ?: @"The terminal application could not be launched.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        [self focusTable];
    }
}

- (void)revealPath:(NSString *)path
{
    if (path.length == 0) {
        return;
    }
    NSString *standardized = [[path stringByExpandingTildeInPath] stringByStandardizingPath];
    NSString *name = standardized.lastPathComponent;
    NSString *parent = standardized.stringByDeletingLastPathComponent;
    if (name.length == 0 || parent.length == 0 || [name isEqualToString:@"/"]) {
        return;
    }
    self.pendingRevealDirectory = parent;
    self.pendingRevealName = name;
    [self navigateToPath:parent];
    [self focusTable];
}

- (NSArray<NSString *> *)selectedItemNames
{
    NSIndexSet *rows = [self rowsForAction];
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:rows.count];
    NSUInteger index = rows.firstIndex;
    while (index != NSNotFound) {
        const HyklEntry *entry = [self entryForRow:(NSInteger)index];
        NSString *name = [self nameForEntry:entry];
        if (name.length > 0) {
            [names addObject:name];
        }
        index = [rows indexGreaterThanIndex:index];
    }
    return names;
}

- (NSArray<NSString *> *)selectedArchiveMembers
{
    if (!self.isBrowsingArchive) {
        return @[];
    }
    NSIndexSet *rows = [self rowsForAction];
    NSMutableArray<NSString *> *members = [NSMutableArray arrayWithCapacity:rows.count];
    NSUInteger row = rows.firstIndex;
    while (row != NSNotFound) {
        const HyklEntry *entry = [self entryForRow:(NSInteger)row];
        NSString *name = [self nameForEntry:entry];
        if (name.length > 0) {
            NSString *member = self.innerDirectory.length > 0
                ? [self.innerDirectory stringByAppendingFormat:@"/%@", name] : name;
            [members addObject:member];
        }
        row = [rows indexGreaterThanIndex:row];
    }
    return members;
}

- (NSArray<NSString *> *)transferSelectionPaths
{
    return self.isBrowsingArchive ? [self selectedArchiveMembers] : [self actionPaths];
}

- (NSArray<NSDictionary<NSString *, id> *> *)tabTransferTargets
{
    NSMutableArray<NSDictionary<NSString *, id> *> *targets = [NSMutableArray arrayWithCapacity:self.tabs.count];
    for (HyklPaneTabState *state in self.tabs) {
        NSString *path = state.archivePath.length > 0 ? state.archivePath : state.path;
        if (path.length == 0) {
            continue;
        }
        [targets addObject:@{
            @"title" : [self tabTitleForState:state],
            @"path" : path,
            @"readOnly" : @(state.archivePath.length > 0),
        }];
    }
    return targets;
}

- (void)transferSelectionToDirectory:(NSString *)directory move:(BOOL)move
{
    if (directory.length == 0) {
        return;
    }
    if (self.isBrowsingArchive) {
        if (move) {
            [self archiveReadOnly];
            return;
        }
        NSArray<NSString *> *members = [self selectedArchiveMembers];
        if (members.count > 0) {
            [[FileOpsController sharedController] extractArchiveMembers:members
                                                             fromArchive:self.archivePath
                                                             toDirectory:directory];
        }
        return;
    }
    NSArray<NSString *> *paths = [self actionPaths];
    if (paths.count == 0) {
        return;
    }
    if (move) {
        [[FileOpsController sharedController] movePaths:paths toDirectory:directory];
    } else {
        [[FileOpsController sharedController] copyPaths:paths toDirectory:directory];
    }
}

- (void)extractSelectedArchiveMemberForPreview:(BOOL)preview
{
    NSInteger row = [self currentRowIndex];
    const HyklEntry *entry = [self entryForRow:row];
    if (!self.isBrowsingArchive || entry == NULL || entry->type == HYKL_ENTRY_DIR) {
        return;
    }
    NSString *name = [self nameForEntry:entry];
    NSString *member = self.innerDirectory.length > 0
        ? [self.innerDirectory stringByAppendingFormat:@"/%@", name] : name;
    NSString *archive = [self.archivePath copy];
    NSString *cacheRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"hykl-archive-%d", getpid()]];
    NSString *archiveCache = [cacheRoot stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%016llx", (unsigned long long)archive.hash]];
    NSString *cacheDirectory = [archiveCache stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
    __weak PaneViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *manager = [NSFileManager defaultManager];
        NSError *directoryError = nil;
        [manager createDirectoryAtPath:cacheDirectory withIntermediateDirectories:YES
                            attributes:nil error:&directoryError];
        char extracted[PATH_MAX * 2];
        int rc = directoryError == nil
            ? hykl_archive_extract_member(archive.fileSystemRepresentation,
                                             member.fileSystemRepresentation,
                                             cacheDirectory.fileSystemRepresentation,
                                             NULL, extracted, sizeof(extracted))
            : -EIO;
        NSString *extractedPath = rc == 0 ? [NSString stringWithUTF8String:extracted] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            PaneViewController *strong = weakSelf;
            if (strong == nil) {
                return;
            }
            if (rc != 0 || extractedPath.length == 0) {
                strong.transientStatus = @"Unable to extract archive member";
                [strong updateStatus];
                return;
            }
            [strong finishExtractedArchiveURL:[NSURL fileURLWithPath:extractedPath] preview:preview];
        });
    });
}

- (void)finishExtractedArchiveURL:(NSURL *)url preview:(BOOL)preview
{
    if (preview && [self.delegate respondsToSelector:@selector(pane:didRequestArchivePreviewURL:)]) {
        [self.delegate pane:self didRequestArchivePreviewURL:url];
    } else if (!preview) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

- (void)quickLookSelectedItem
{
    if (self.isBrowsingArchive) {
        [self extractSelectedArchiveMemberForPreview:YES];
    } else if ([self.delegate respondsToSelector:@selector(paneDidRequestQuickLook:)]) {
        [self.delegate paneDidRequestQuickLook:self];
    }
}

- (void)requestSearch
{
    if ([self.delegate respondsToSelector:@selector(paneDidRequestSearch:)]) {
        [self.delegate paneDidRequestSearch:self];
    }
}

- (void)requestBatchRename
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    if ([self.delegate respondsToSelector:@selector(paneDidRequestBatchRename:)]) {
        [self.delegate paneDidRequestBatchRename:self];
    }
}

- (void)requestTransferPickerForMove:(BOOL)move
{
    if (self.isBrowsingArchive && move) {
        [self archiveReadOnly];
        return;
    }
    if ([self.delegate respondsToSelector:@selector(pane:didRequestTransferPickerForMove:)]) {
        [self.delegate pane:self didRequestTransferPickerForMove:move];
    }
}

#pragma mark - Text fields

- (void)pathFieldAction:(id)sender
{
    (void)sender;
    NSString *typed = self.pathField.stringValue;
    if (typed.length == 0) {
        self.pathField.stringValue = self.currentPath;
        [self focusTable];
        return;
    }
    [self navigateToPath:typed];
    [self focusTable];
}

- (void)filterFieldAction:(id)sender
{
    (void)sender;
    [self focusTable];
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification
{
    if (notification.object == self.pathField || notification.object == self.filterField) {
        if ([self.delegate respondsToSelector:@selector(paneDidBecomeActive:)]) {
            [self.delegate paneDidBecomeActive:self];
        }
    }
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    if (notification.object == self.filterField) {
        [self reloadTablePreservingSelection];
    }
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    if (notification.object == self.pathField) {
        self.pathField.stringValue = self.currentPath;
    }
}

- (BOOL)control:(NSControl *)control
           textView:(NSTextView *)textView
 doCommandBySelector:(SEL)commandSelector
{
    (void)textView;
    if (control == self.filterField) {
        if (commandSelector == @selector(cancelOperation:)) {
            self.filterField.stringValue = @"";
            [self reloadTablePreservingSelection];
            [self hideFilterBar];
            [self focusTable];
            return YES;
        }
        if (commandSelector == @selector(insertNewline:)
            || commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
            [self focusTable];
            return YES;
        }
    }
    if (control == self.pathField) {
        if (commandSelector == @selector(insertNewline:)
            || commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
            [self pathFieldAction:self.pathField];
            return YES;
        }
        if (commandSelector == @selector(cancelOperation:)) {
            self.pathField.stringValue = self.currentPath;
            [self focusTable];
            return YES;
        }
    }
    return NO;
}

#pragma mark - Focus and table key events

- (void)focusPathField
{
    NSWindow *window = self.view.window;
    if (window == nil) {
        return;
    }
    [window makeFirstResponder:self.pathField];
    [self.pathField selectText:nil];
}

- (void)showFilterBar
{
    if (self.filterBar == nil || self.filterBarHeightConstraint == nil) {
        return;
    }
    BOOL changed = self.filterBar.hidden
        || self.filterBarHeightConstraint.constant != [ThemeManager filterbarH];
    self.filterBar.hidden = NO;
    self.filterBarHeightConstraint.constant = [ThemeManager filterbarH];
    if (changed) {
        [self.view layoutSubtreeIfNeeded];
    }
}

- (void)hideFilterBar
{
    if (self.filterBar == nil || self.filterBarHeightConstraint == nil) {
        return;
    }
    BOOL changed = !self.filterBar.hidden || self.filterBarHeightConstraint.constant != 0.0;
    self.filterBar.hidden = YES;
    self.filterBarHeightConstraint.constant = 0.0;
    if (changed) {
        [self.view layoutSubtreeIfNeeded];
    }
}

- (void)focusFilterField
{
    [self showFilterBar];
    NSWindow *window = self.view.window;
    if (window == nil) {
        return;
    }
    [window makeFirstResponder:self.filterField];
    [self.filterField selectText:nil];
}

- (void)focusTable
{
    NSWindow *window = self.view.window;
    if (window == nil) {
        return;
    }
    [window makeFirstResponder:self.tableView];
}

- (void)hyklTableViewBecameFirstResponder:(NSTableView *)tableView
{
    (void)tableView;
    if ([self.delegate respondsToSelector:@selector(paneDidBecomeActive:)]) {
        [self.delegate paneDidBecomeActive:self];
    }
    [self updateStatus];
}

- (void)hyklTableViewMouseDown:(NSTableView *)tableView
{
    (void)tableView;
    [self resetPendingPrefix];
    if ([self.delegate respondsToSelector:@selector(paneDidBecomeActive:)]) {
        [self.delegate paneDidBecomeActive:self];
    }
}

- (NSIndexSet *)rowsForAction
{
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSInteger rowCount = (NSInteger)_filteredCount;
    NSUInteger index = self.markedRows.firstIndex;
    while (index != NSNotFound) {
        if ((NSInteger)index < rowCount) {
            [rows addIndex:index];
        }
        index = [self.markedRows indexGreaterThanIndex:index];
    }
    NSInteger cursor = [self currentRowIndex];
    if (cursor >= 0 && cursor < rowCount) {
        [rows addIndex:(NSUInteger)cursor];
    }
    return rows;
}

- (NSArray<NSString *> *)actionPaths
{
    NSIndexSet *rows = [self rowsForAction];
    if (rows.count == 0) {
        return @[];
    }
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:rows.count];
    NSUInteger index = rows.firstIndex;
    while (index != NSNotFound) {
        const HyklEntry *entry = [self entryForRow:(NSInteger)index];
        NSString *name = [self nameForEntry:entry];
        if (name.length > 0) {
            [paths addObject:[self.currentPath stringByAppendingPathComponent:name]];
        }
        index = [rows indexGreaterThanIndex:index];
    }
    return paths;
}

- (BOOL)isTableFirstResponder
{
    return self.view.window.firstResponder == self.tableView;
}

- (BOOL)isEditingText
{
    NSResponder *responder = self.view.window.firstResponder;
    return [responder isKindOfClass:[NSTextView class]]
        || [responder isKindOfClass:[NSTextField class]];
}

- (BOOL)isValidItemName:(NSString *)name
{
    if (![name isKindOfClass:[NSString class]] || name.length == 0) {
        return NO;
    }
    if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) {
        return NO;
    }
    if ([name rangeOfString:@"/"].location != NSNotFound) {
        return NO;
    }
    const char *utf8 = name.UTF8String;
    NSUInteger byteLength = [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    return utf8 != NULL && strlen(utf8) == byteLength;
}

- (void)moveCursorBy:(NSInteger)delta clearMarks:(BOOL)clearMarks
{
    NSInteger rowCount = (NSInteger)_filteredCount;
    if (clearMarks) {
        [self.markedRows removeAllIndexes];
    }
    if (rowCount <= 0) {
        self.cursorRow = -1;
        [self syncTableSelection];
        return;
    }
    NSInteger row = [self currentRowIndex];
    if (row < 0 || row >= rowCount) {
        row = delta >= 0 ? 0 : rowCount - 1;
    } else {
        row += delta;
        if (row < 0) {
            row = 0;
        } else if (row >= rowCount) {
            row = rowCount - 1;
        }
    }
    self.cursorRow = row;
    [self syncTableSelection];
}

- (void)moveCursorToRow:(NSInteger)row clearMarks:(BOOL)clearMarks
{
    if (clearMarks) {
        [self.markedRows removeAllIndexes];
    }
    NSInteger rowCount = (NSInteger)_filteredCount;
    if (rowCount <= 0) {
        self.cursorRow = -1;
        [self syncTableSelection];
        return;
    }
    if (row < 0) {
        row = 0;
    } else if (row >= rowCount) {
        row = rowCount - 1;
    }
    self.cursorRow = row;
    [self syncTableSelection];
}

- (void)toggleMarkAndAdvance
{
    NSInteger rowCount = (NSInteger)_filteredCount;
    if (rowCount <= 0) {
        return;
    }
    NSInteger row = [self currentRowIndex];
    if (row < 0 || row >= rowCount) {
        row = 0;
    }
    if ([self.markedRows containsIndex:(NSUInteger)row]) {
        [self.markedRows removeIndex:(NSUInteger)row];
    } else {
        [self.markedRows addIndex:(NSUInteger)row];
    }
    if (row + 1 < rowCount) {
        self.cursorRow = row + 1;
    } else {
        self.cursorRow = row;
    }
    [self syncTableSelection];
}

- (void)toggleMultiSelectionOrSelectAll
{
    NSInteger rowCount = (NSInteger)_filteredCount;
    if (rowCount <= 0) {
        [self clearSelectionState];
        [self updateStatus];
        return;
    }
    NSIndexSet *selected = [self rowsForAction];
    if (selected.count <= 1) {
        self.cursorRow = 0;
        if (rowCount > 1) {
            self.markedRows = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(1, (NSUInteger)(rowCount - 1))];
        } else {
            [self.markedRows removeAllIndexes];
        }
    } else {
        NSInteger cursor = [self currentRowIndex];
        if (cursor < 0 || cursor >= rowCount) {
            cursor = 0;
        }
        self.cursorRow = cursor;
        [self.markedRows removeAllIndexes];
    }
    [self syncTableSelection];
}

- (NSInteger)halfPageRows
{
    CGFloat rowHeight = self.tableView.rowHeight + self.tableView.intercellSpacing.height;
    if (rowHeight <= 0.0) {
        rowHeight = 24.0;
    }
    NSInteger visibleRows = (NSInteger)(NSHeight(self.scrollView.contentView.bounds) / rowHeight);
    if (visibleRows < 1) {
        visibleRows = 1;
    }
    NSInteger half = visibleRows / 2;
    return half > 0 ? half : 1;
}

- (void)resetPendingPrefix
{
    if (self.pendingPrefix.length == 0) {
        return;
    }
    self.pendingPrefix = @"";
    [self updateStatus];
}

- (NSString *)promptForNameWithTitle:(NSString *)title
                             message:(NSString *)message
                        initialValue:(NSString *)initialValue
                       selectionLength:(NSUInteger)selectionLength
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = title;
    alert.informativeText = message;
    if ([title localizedCaseInsensitiveContainsString:@"folder"]) {
        [alert addButtonWithTitle:@"Create"];
    } else if ([title localizedCaseInsensitiveContainsString:@"rename"]) {
        [alert addButtonWithTitle:@"Rename"];
    } else {
        [alert addButtonWithTitle:@"OK"];
    }
    [alert addButtonWithTitle:@"Cancel"];

    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0.0, 0.0, 320.0, 24.0)];
    field.editable = YES;
    field.selectable = YES;
    field.bezeled = YES;
    field.drawsBackground = YES;
    field.usesSingleLineMode = YES;
    field.font = [NSFont systemFontOfSize:13.0];
    field.stringValue = initialValue ?: @"";
    alert.accessoryView = field;
    NSWindow *alertWindow = alert.window;
    [alertWindow layoutIfNeeded];
    alertWindow.initialFirstResponder = field;
    [alertWindow makeFirstResponder:field];
    [field selectText:nil];
    NSUInteger safeLength = MIN(selectionLength, field.stringValue.length);
    NSText *editor = field.currentEditor;
    if (editor != nil) {
        [editor setSelectedRange:NSMakeRange(0, safeLength)];
    } else {
        __weak NSTextField *weakField = field;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSText *lateEditor = weakField.currentEditor;
            if (lateEditor == nil) {
                [weakField selectText:nil];
                lateEditor = weakField.currentEditor;
            }
            if (lateEditor != nil) {
                NSUInteger length = MIN(safeLength, weakField.stringValue.length);
                [lateEditor setSelectedRange:NSMakeRange(0, length)];
            }
        });
    }

    NSModalResponse response = [alert runModal];
    [self focusTable];
    if (response != NSAlertFirstButtonReturn) {
        return nil;
    }
    return field.stringValue;
}

- (void)showInvalidNameAlert
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Invalid Name";
    alert.informativeText = @"A name cannot be empty, be “.” or “..”, or contain “/”.";
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
    [self focusTable];
}

#pragma mark - File operations

- (void)archiveReadOnly
{
    self.transientStatus = @"Archive is read-only";
    [self updateStatus];
}

- (void)showArchiveReadOnlyStatus
{
    [self archiveReadOnly];
}

- (void)showStatusMessage:(NSString *)message
{
    self.transientStatus = [message copy];
    [self updateStatus];
}

- (void)createFolder
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    if (self.currentPath.length == 0) {
        return;
    }
    NSString *initialName = @"untitled folder";
    NSString *name = [self promptForNameWithTitle:@"New Folder"
                                          message:@"Enter a name for the new folder:"
                                     initialValue:initialName
                                  selectionLength:initialName.length];
    if (name == nil) {
        return;
    }
    if (![self isValidItemName:name]) {
        [self showInvalidNameAlert];
        return;
    }
    NSString *path = [self.currentPath stringByAppendingPathComponent:name];
    [[FileOpsController sharedController] createDirectoryAtPath:path];
}

- (void)renameCurrentItem
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSInteger row = [self currentRowIndex];
    const HyklEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return;
    }
    NSString *name = [self nameForEntry:entry];
    if (name.length == 0) {
        return;
    }
    NSUInteger selectionLength = name.length;
    NSString *extension = name.pathExtension;
    if (extension.length > 0 && name.length > extension.length + 1) {
        selectionLength = name.length - extension.length - 1;
    }
    NSString *newName = [self promptForNameWithTitle:@"Rename"
                                             message:[NSString stringWithFormat:@"Rename “%@” to:", name]
                                        initialValue:name
                                     selectionLength:selectionLength];
    if (newName == nil) {
        return;
    }
    if (![self isValidItemName:newName]) {
        [self showInvalidNameAlert];
        return;
    }
    if ([newName isEqualToString:name]) {
        return;
    }
    NSString *source = [self.currentPath stringByAppendingPathComponent:name];
    NSString *destination = [self.currentPath stringByAppendingPathComponent:newName];
    [[FileOpsController sharedController] renamePath:source toPath:destination];
}

- (void)trashSelectedItems
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSArray<NSString *> *paths = [self actionPaths];
    if (paths.count == 0) {
        return;
    }
    [[FileOpsController sharedController] trashPaths:paths];
}

- (void)deleteSelectedItemsPermanently
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSArray<NSString *> *paths = [self actionPaths];
    if (paths.count == 0) {
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleCritical;
    if (paths.count == 1) {
        alert.messageText = [NSString stringWithFormat:@"Permanently delete “%@”?",
                                                       paths.firstObject.lastPathComponent];
    } else {
        alert.messageText = [NSString stringWithFormat:@"Permanently delete %lu items?",
                                                       (unsigned long)paths.count];
    }
    alert.informativeText = @"This action cannot be undone. The selected items will not be moved to the Trash.";
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    NSModalResponse response = [alert runModal];
    [self focusTable];
    if (response == NSAlertFirstButtonReturn) {
        [[FileOpsController sharedController] deletePathsPermanently:paths];
    }
}

- (void)copySelectedToClipboard
{
    NSArray<NSString *> *paths = [self actionPaths];
    if (paths.count == 0) {
        return;
    }
    [[FileOpsController sharedController] copyPathsToPasteboard:paths];
}

- (void)cutSelectedToClipboard
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    NSArray<NSString *> *paths = [self actionPaths];
    if (paths.count == 0) {
        return;
    }
    [[FileOpsController sharedController] cutPathsToPasteboard:paths];
}

- (void)pasteFromClipboard
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    if (self.currentPath.length == 0) {
        return;
    }
    [[FileOpsController sharedController] pasteIntoDirectory:self.currentPath];
}

- (void)copySelectedToOtherPane
{
    PaneViewController *other = self.otherPane;
    if (other.isBrowsingArchive) {
        [other archiveReadOnly];
        return;
    }
    if (other == nil || other.currentPath.length == 0) {
        return;
    }
    [self transferSelectionToDirectory:other.currentPath move:NO];
}

- (void)moveSelectedToOtherPane
{
    if (self.isBrowsingArchive) {
        [self archiveReadOnly];
        return;
    }
    PaneViewController *other = self.otherPane;
    if (other != nil && other.isBrowsingArchive) {
        [other archiveReadOnly];
        return;
    }
    if (other == nil || other.currentPath.length == 0) {
        return;
    }
    [self transferSelectionToDirectory:other.currentPath move:YES];
}

- (void)copy:(id)sender
{
    (void)sender;
    if ([self isEditingText]) {
        return;
    }
    [self copySelectedToClipboard];
}

- (void)cut:(id)sender
{
    (void)sender;
    if ([self isEditingText]) {
        return;
    }
    [self cutSelectedToClipboard];
}

- (void)paste:(id)sender
{
    (void)sender;
    if ([self isEditingText]) {
        return;
    }
    [self pasteFromClipboard];
}

- (void)handleFileOpsFinished:(NSNotification *)notification
{
    [self.folderSizeCache removeAllObjects];
    [self cancelSizeTask];
    NSArray<NSString *> *directories = notification.userInfo[HyklAffectedDirectoriesKey];
    if (![directories isKindOfClass:[NSArray class]]) {
        [self.tableView reloadData];
        [self updateCutAppearance];
        [self updateStatus];
        return;
    }
    NSString *current = [[self.currentPath stringByExpandingTildeInPath] stringByStandardizingPath];
    BOOL shouldReload = NO;
    for (id item in directories) {
        if (![item isKindOfClass:[NSString class]]) {
            continue;
        }
        NSString *directory = [[(NSString *)item stringByExpandingTildeInPath] stringByStandardizingPath];
        if ([current isEqualToString:directory]
            || [current hasPrefix:[directory stringByAppendingString:@"/"]]) {
            shouldReload = YES;
            break;
        }
    }
    if (shouldReload) {
        [self reload];
    } else {
        [self.tableView reloadData];
        [self updateCutAppearance];
        [self updateStatus];
    }
}

- (void)handleClipboardChanged:(NSNotification *)notification
{
    (void)notification;
    [self.tableView reloadData];
    [self updateCutAppearance];
}

- (void)resetPendingPrefixAndClearSelection
{
    self.pendingPrefix = @"";
    [self clearSelectionState];
    [[FileOpsController sharedController] clearCutState];
    [self.tableView reloadData];
    [self updateCutAppearance];
    [self updateStatus];
}

- (BOOL)hyklTableView:(NSTableView *)tableView handleKeyDown:(NSEvent *)event
{
    (void)tableView;
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((modifiers & NSEventModifierFlagOption) != 0) {
        return NO;
    }
    BOOL command = (modifiers & NSEventModifierFlagCommand) != 0;
    BOOL control = (modifiers & NSEventModifierFlagControl) != 0;
    BOOL shift = (modifiers & NSEventModifierFlagShift) != 0;
    unsigned short keyCode = event.keyCode;
    NSString *characters = event.charactersIgnoringModifiers;
    unichar raw = characters.length > 0 ? [characters characterAtIndex:0] : 0;
    unichar lower = raw;
    if (lower >= 'A' && lower <= 'Z') {
        lower = (unichar)(lower + ('a' - 'A'));
    }
    NSInteger rowCount = (NSInteger)_filteredCount;

    if (keyCode == 53 && !command && !control) {
        [self resetPendingPrefixAndClearSelection];
        return YES;
    }

    if (command && !control) {
        [self resetPendingPrefix];
        if (lower == 'w' && !shift) {
            if (self.tabCount > 1) {
                [self closeCurrentTab];
            } else if ([self.delegate respondsToSelector:@selector(paneDidRequestCloseWindow:)]) {
                [self.delegate paneDidRequestCloseWindow:self];
            }
            return YES;
        }
        if (lower == 't' && !shift) {
            [self newTab];
            return YES;
        }
        if (shift && (keyCode == 33 || keyCode == 30)) {
            if (keyCode == 33) {
                [self selectPreviousTab];
            } else {
                [self selectNextTab];
            }
            return YES;
        }
        if (keyCode == 126) {
            [self navigateToParent];
            return YES;
        }
        if (keyCode == 51) {
            if (shift) {
                [self deleteSelectedItemsPermanently];
            } else {
                [self trashSelectedItems];
            }
            return YES;
        }
        if (lower == 'c' && !shift) {
            [self copySelectedToClipboard];
            return YES;
        }
        if (lower == 'x' && !shift) {
            [self cutSelectedToClipboard];
            return YES;
        }
        if (lower == 'v' && !shift) {
            [self pasteFromClipboard];
            return YES;
        }
        if (lower == 'r' && !shift) {
            [self reload];
            return YES;
        }
        if (lower == 'l' && !shift) {
            [self focusPathField];
            return YES;
        }
        if (lower == 'f' && !shift) {
            [self focusFilterField];
            return YES;
        }
        if (lower == 'f' && shift) {
            [self requestSearch];
            return YES;
        }
        if (lower == 'b' && shift) {
            [self requestBatchRename];
            return YES;
        }
        if (lower == 'd' && shift) {
            [self toggleCompareWithOtherPane];
            return YES;
        }
        if (lower == 'p' && shift) {
            [self pinCurrentDirectory];
            return YES;
        }
        if (lower == 'm' && shift) {
            [self requestTransferPickerForMove:YES];
            return YES;
        }
        if (lower == 'y' && shift) {
            [self requestTransferPickerForMove:NO];
            return YES;
        }
        if ((keyCode == 36 || keyCode == 76) && !shift) {
            [self openInTerminal];
            return YES;
        }
        if (lower == 'n' && shift) {
            [self createFolder];
            return YES;
        }
        if (lower == '.' && shift) {
            [self toggleHiddenFiles];
            return YES;
        }
        return NO;
    }

    if (control && !command) {
        [self resetPendingPrefix];
        if (lower == 'd') {
            [self moveCursorBy:[self halfPageRows] clearMarks:NO];
            return YES;
        }
        if (lower == 'u') {
            [self moveCursorBy:-[self halfPageRows] clearMarks:NO];
            return YES;
        }
        if (lower == 'h') {
            if ([self.delegate respondsToSelector:@selector(paneDidRequestFocusLeftPane:)]) {
                [self.delegate paneDidRequestFocusLeftPane:self];
            }
            return YES;
        }
        if (lower == 'l') {
            if ([self.delegate respondsToSelector:@selector(paneDidRequestFocusRightPane:)]) {
                [self.delegate paneDidRequestFocusRightPane:self];
            }
            return YES;
        }
        return NO;
    }

    if (command && control) {
        return NO;
    }

    if (self.pendingPrefix.length > 0) {
        NSString *pending = self.pendingPrefix;
        if (([pending isEqualToString:@"m"] || [pending isEqualToString:@"y"])
            && !shift && lower >= '1' && lower <= '9') {
            BOOL move = [pending isEqualToString:@"m"];
            NSUInteger slot = (NSUInteger)(lower - '1');
            [self resetPendingPrefix];
            [self transferSelectionToPinnedSlot:slot move:move];
            return YES;
        }
        if ([pending isEqualToString:@"g"]) {
            if (!shift && lower >= '1' && lower <= '9') {
                [self resetPendingPrefix];
                [self navigateToPinnedSlot:(NSUInteger)(lower - '1')];
                return YES;
            }
            if (!shift && lower == 'p') {
                [self resetPendingPrefix];
                [self pinCurrentDirectory];
                return YES;
            }
            if (!shift && lower == 'm') {
                [self resetPendingPrefix];
                [self requestTransferPickerForMove:YES];
                return YES;
            }
            if (!shift && lower == 'y') {
                [self resetPendingPrefix];
                [self requestTransferPickerForMove:NO];
                return YES;
            }
            if (!shift && lower == 's') {
                [self resetPendingPrefix];
                [self calculateSelectedFolderSizes];
                return YES;
            }
            if (shift && lower == 's') {
                [self resetPendingPrefix];
                [self calculateAllFolderSizes];
                return YES;
            }
            if (!shift && lower == 'b') {
                [self resetPendingPrefix];
                [self requestBatchRename];
                return YES;
            }
            if (!shift && lower == 'c') {
                [self resetPendingPrefix];
                [self toggleCompareWithOtherPane];
                return YES;
            }
            if (!shift && lower == 't') {
                [self resetPendingPrefix];
                [self openInTerminal];
                return YES;
            }
            if (!shift && lower == 'n') {
                [self resetPendingPrefix];
                [self newTab];
                return YES;
            }
            if (!shift && lower == 'x') {
                [self resetPendingPrefix];
                [self closeCurrentTab];
                return YES;
            }
        }
        if (!shift && lower == 'g' && [pending isEqualToString:@"g"]) {
            [self resetPendingPrefix];
            [self moveCursorToRow:0 clearMarks:NO];
            return YES;
        }
        if (!shift && lower == 'y' && [pending isEqualToString:@"y"]) {
            [self resetPendingPrefix];
            [self copySelectedToClipboard];
            return YES;
        }
        if (!shift && lower == 'd' && [pending isEqualToString:@"d"]) {
            [self resetPendingPrefix];
            [self cutSelectedToClipboard];
            return YES;
        }
        if (!shift && lower == 'w' && [pending isEqualToString:@"c"]) {
            [self resetPendingPrefix];
            [self renameCurrentItem];
            return YES;
        }
        [self resetPendingPrefix];
    }

    /* Function keys and navigation keys. */
    if (keyCode == 96) {
        [self copySelectedToOtherPane];
        return YES;
    }
    if (keyCode == 97) {
        [self moveSelectedToOtherPane];
        return YES;
    }
    if (keyCode == 98) {
        [self createFolder];
        return YES;
    }
    if (keyCode == 100) {
        [self trashSelectedItems];
        return YES;
    }
    if (keyCode == 120) {
        [self renameCurrentItem];
        return YES;
    }
    if (keyCode == 48 || raw == '\t') {
        if ([self.delegate respondsToSelector:@selector(paneDidRequestSwitchPane:)]) {
            [self.delegate paneDidRequestSwitchPane:self];
        }
        return YES;
    }
    if (keyCode == 49 || raw == ' ') {
        [self quickLookSelectedItem];
        return YES;
    }
    if (keyCode == 36 || keyCode == 76 || raw == '\r' || raw == 3) {
        [self openSelectedItem];
        return YES;
    }
    if (keyCode == 51 || keyCode == 117 || raw == 0x7F) {
        [self navigateToParent];
        return YES;
    }
    if (keyCode == 126) {
        [self moveCursorBy:-1 clearMarks:NO];
        return YES;
    }
    if (keyCode == 125) {
        [self moveCursorBy:1 clearMarks:NO];
        return YES;
    }
    if (keyCode == 123) {
        [self navigateToParent];
        return YES;
    }
    if (keyCode == 124) {
        [self openSelectedItem];
        return YES;
    }
    if (!command && !control && raw == ']') {
        [self selectNextTab];
        return YES;
    }
    if (!command && !control && raw == '[') {
        [self selectPreviousTab];
        return YES;
    }

    if (shift) {
        if (lower == 'g') {
            [self moveCursorToRow:rowCount - 1 clearMarks:NO];
            return YES;
        }
        if (lower == 'v') {
            [self toggleMultiSelectionOrSelectAll];
            return YES;
        }
        if (lower == 'y') {
            [self copySelectedToOtherPane];
            return YES;
        }
        if (lower == 'm') {
            [self moveSelectedToOtherPane];
            return YES;
        }
        if (lower == 'r') {
            [self renameCurrentItem];
            return YES;
        }
        if (lower == 'd') {
            [self trashSelectedItems];
            return YES;
        }
        if (lower == 'x') {
            [self deleteSelectedItemsPermanently];
            return YES;
        }
    }

    if (raw == ':' || (keyCode == 41 && shift)) {
        [self focusPathField];
        return YES;
    }
    if (raw == '/') {
        [self focusFilterField];
        return YES;
    }

    if (!shift) {
        if (lower == 'g' || lower == 'y' || lower == 'd' || lower == 'c' || lower == 'm') {
            self.pendingPrefix = [NSString stringWithCharacters:&lower length:1];
            [self updateStatus];
            return YES;
        }
        if (lower == 'j') {
            [self moveCursorBy:1 clearMarks:NO];
            return YES;
        }
        if (lower == 'k') {
            [self moveCursorBy:-1 clearMarks:NO];
            return YES;
        }
        if (lower == 'h') {
            [self navigateToParent];
            return YES;
        }
        if (lower == 'l') {
            [self openSelectedItem];
            return YES;
        }
        if (lower == 'v') {
            [self toggleMarkAndAdvance];
            return YES;
        }
        if (lower == 'p') {
            [self pasteFromClipboard];
            return YES;
        }
        if (lower == 'a') {
            [self createFolder];
            return YES;
        }
        if (lower == 'r') {
            [self reload];
            return YES;
        }
        if (raw == '.') {
            [self toggleHiddenFiles];
            return YES;
        }
    }

    return NO;
}

#pragma mark - Watcher

- (void)stopWatcher
{
    self.watcherGeneration += 1;
    if (self.watcherSource != nil) {
        dispatch_source_t source = self.watcherSource;
        self.watcherSource = nil;
        dispatch_source_cancel(source);
    }
}

- (void)startWatcherForPath:(NSString *)path
{
    [self stopWatcher];
    int fd = open(path.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) {
        return;
    }
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,
                                                      (uintptr_t)fd,
                                                      DISPATCH_VNODE_WRITE
                                                          | DISPATCH_VNODE_DELETE
                                                          | DISPATCH_VNODE_RENAME
                                                          | DISPATCH_VNODE_ATTRIB,
                                                      self.watchQueue);
    if (source == NULL) {
        close(fd);
        return;
    }
    NSUInteger generation = self.watcherGeneration;
    __weak PaneViewController *weakSelf = self;
    dispatch_source_set_event_handler(source, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            PaneViewController *strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            if (strongSelf.watcherGeneration == generation) {
                [strongSelf reload];
            }
        });
    });
    dispatch_source_set_cancel_handler(source, ^{
        close(fd);
    });
    self.watcherSource = source;
    dispatch_resume(source);
}

#pragma mark - Selected URL

- (NSURL *)selectedURL
{
    if (self.isBrowsingArchive) {
        return nil;
    }
    NSInteger row = [self currentRowIndex];
    const HyklEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return nil;
    }
    NSString *name = [self nameForEntry:entry];
    if (name.length == 0) {
        return nil;
    }
    return [NSURL fileURLWithPath:[self.currentPath stringByAppendingPathComponent:name]];
}

@end
