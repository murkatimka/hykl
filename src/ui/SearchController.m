#import "SearchController.h"

#import <CoreServices/CoreServices.h>
#import <dispatch/dispatch.h>
#import <string.h>
#import <sys/stat.h>
#import <time.h>

#import "ThemeManager.h"
#import "power.h"

static const uint64_t kSearchBatchIntervalNs = 50000000ULL;

static uint64_t SearchMonotonicNs(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0;
    }
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static NSString *SearchFormatBytes(uint64_t bytes)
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

static NSString *SearchFormatDate(int64_t seconds)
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

@interface SearchResultItem : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *relativePath;
@property (nonatomic, assign) uint64_t size;
@property (nonatomic, assign) int64_t mtime;
@property (nonatomic, assign) BOOL isDirectory;
@end

@implementation SearchResultItem
@end

@class SearchController;

@protocol SearchTableViewEvents <NSObject>
- (BOOL)searchTableView:(NSTableView *)tableView handleKeyDown:(NSEvent *)event;
@end

@interface SearchTableView : NSTableView
@property (nonatomic, weak) id<SearchTableViewEvents> owner;
@end

@implementation SearchTableView
- (void)keyDown:(NSEvent *)event
{
    if ([self.owner searchTableView:self handleKeyDown:event]) {
        return;
    }
    [super keyDown:event];
}
@end

@interface SearchWalkState : NSObject
@property (nonatomic, strong) NSMutableArray<SearchResultItem *> *pending;
@property (nonatomic, assign) HyklOpControl *ctrl;
@property (nonatomic, assign) BOOL ctrlInitialized;
@property (nonatomic, assign) uint64_t generation;
@property (nonatomic, assign) uint64_t lastEmitNs;
@property (nonatomic, assign) BOOL updateScheduled;
@property (nonatomic, weak) SearchController *controller;
@end

@implementation SearchWalkState
@end

@interface SearchController () <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                                NSSearchFieldDelegate, SearchTableViewEvents>
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, strong) NSTextField *rootLabel;
@property (nonatomic, strong) NSPopUpButton *modePopup;
@property (nonatomic, strong) NSButton *includeHiddenButton;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) SearchTableView *tableView;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSMutableArray<SearchResultItem *> *results;
@property (nonatomic, copy) NSString *rootPath;
@property (nonatomic, assign) MDQueryRef query;
@property (nonatomic, strong, nullable) SearchWalkState *walkState;
@property (nonatomic, assign) uint64_t generation;
@property (nonatomic, assign) BOOL searching;
@property (nonatomic, assign) BOOL updatingUI;
- (void)buildPanel;
- (void)startSearch;
- (void)stopActiveSearch;
- (void)drainWalkState:(SearchWalkState *)state final:(BOOL)final error:(int)error;
- (void)rebuildSpotlightResults;
- (void)reloadResultsPreservingSelection;
- (void)updateStopButton;
- (void)applyTheme;
- (void)themeDidChange:(NSNotification *)notification;
@end

static void SearchWalkCallback(const HyklSearchItem *item, void *ctx)
{
    SearchWalkState *state = (__bridge SearchWalkState *)ctx;
    if (item == NULL || item->full_path == NULL || item->name == NULL) {
        return;
    }
    NSString *path = [NSString stringWithUTF8String:item->full_path];
    if (path.length == 0) {
        return;
    }
    SearchResultItem *result = [[SearchResultItem alloc] init];
    result.path = path;
    result.name = [NSString stringWithUTF8String:item->name] ?: path.lastPathComponent;
    result.relativePath = item->relative_path != NULL
        ? ([NSString stringWithUTF8String:item->relative_path] ?: result.name)
        : result.name;
    result.size = item->size;
    result.mtime = item->mtime_sec;
    result.isDirectory = item->is_dir;

    BOOL schedule = NO;
    @synchronized (state) {
        [state.pending addObject:result];
        uint64_t now = SearchMonotonicNs();
        if (!state.updateScheduled && (state.lastEmitNs == 0
                                       || now - state.lastEmitNs >= kSearchBatchIntervalNs)) {
            state.lastEmitNs = now;
            state.updateScheduled = YES;
            schedule = YES;
        }
    }
    if (schedule) {
        __weak SearchController *weakController = state.controller;
        dispatch_async(dispatch_get_main_queue(), ^{
            SearchController *strong = weakController;
            if (strong == nil) {
                return;
            }
            [strong drainWalkState:state final:NO error:0];
        });
    }
}

@implementation SearchController

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _results = [NSMutableArray array];
        _rootPath = NSHomeDirectory();
        _query = NULL;
        _generation = 0;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:HyklThemeDidChangeNotification
                                                   object:nil];
        [self buildPanel];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopActiveSearch];
}

- (void)buildPanel
{
    NSRect frame = NSMakeRect(0.0, 0.0, 780.0, 520.0);
    NSWindowStyleMask style = NSWindowStyleMaskTitled
                            | NSWindowStyleMaskClosable
                            | NSWindowStyleMaskUtilityWindow
                            | NSWindowStyleMaskResizable;
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.title = @"Search";
    panel.floatingPanel = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.minSize = NSMakeSize(520.0, 320.0);
    panel.delegate = self;
    [panel center];

    NSView *content = panel.contentView;

    NSSearchField *searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    searchField.translatesAutoresizingMaskIntoConstraints = NO;
    searchField.placeholderString = @"Search by name...";
    searchField.font = [NSFont systemFontOfSize:13.0];
    searchField.delegate = self;
    searchField.target = self;
    searchField.action = @selector(searchFieldAction:);
    searchField.sendsSearchStringImmediately = YES;

    NSTextField *rootLabel = [NSTextField labelWithString:@""];
    rootLabel.translatesAutoresizingMaskIntoConstraints = NO;
    rootLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    rootLabel.font = [NSFont systemFontOfSize:11.0];
    rootLabel.textColor = [NSColor secondaryLabelColor];

    NSPopUpButton *modePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    modePopup.translatesAutoresizingMaskIntoConstraints = NO;
    [modePopup addItemsWithTitles:@[@"Spotlight (MDQuery)", @"Recursive walk"]];
    modePopup.target = self;
    modePopup.action = @selector(modeChanged:);

    NSButton *includeHiddenButton = [NSButton checkboxWithTitle:@"Include hidden"
                                                        target:self
                                                        action:@selector(includeHiddenChanged:)];
    includeHiddenButton.translatesAutoresizingMaskIntoConstraints = NO;

    NSButton *stopButton = [NSButton buttonWithTitle:@"Stop"
                                              target:self
                                              action:@selector(stopAction:)];
    stopButton.translatesAutoresizingMaskIntoConstraints = NO;
    stopButton.bezelStyle = NSBezelStyleRounded;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSBezelBorder;

    SearchTableView *tableView = [[SearchTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 740.0, 360.0)];
    tableView.owner = self;
    tableView.dataSource = self;
    tableView.delegate = self;
    tableView.allowsMultipleSelection = NO;
    tableView.allowsEmptySelection = YES;
    tableView.usesAlternatingRowBackgroundColors = YES;
    tableView.rowHeight = 22.0;
    tableView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    tableView.target = self;
    tableView.doubleAction = @selector(tableDoubleClick:);

    NSTableColumn *nameColumn = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    nameColumn.title = @"Name";
    nameColumn.width = 230.0;
    nameColumn.minWidth = 120.0;
    nameColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;

    NSTableColumn *relativeColumn = [[NSTableColumn alloc] initWithIdentifier:@"relative"];
    relativeColumn.title = @"Relative Path";
    relativeColumn.width = 300.0;
    relativeColumn.minWidth = 140.0;
    relativeColumn.resizingMask = NSTableColumnUserResizingMask;

    NSTableColumn *sizeColumn = [[NSTableColumn alloc] initWithIdentifier:@"size"];
    sizeColumn.title = @"Size";
    sizeColumn.width = 90.0;
    sizeColumn.minWidth = 70.0;
    sizeColumn.resizingMask = NSTableColumnUserResizingMask;

    NSTableColumn *modifiedColumn = [[NSTableColumn alloc] initWithIdentifier:@"modified"];
    modifiedColumn.title = @"Modified";
    modifiedColumn.width = 130.0;
    modifiedColumn.minWidth = 110.0;
    modifiedColumn.resizingMask = NSTableColumnUserResizingMask;

    [tableView addTableColumn:nameColumn];
    [tableView addTableColumn:relativeColumn];
    [tableView addTableColumn:sizeColumn];
    [tableView addTableColumn:modifiedColumn];
    scrollView.documentView = tableView;

    NSTextField *statusLabel = [NSTextField labelWithString:@"Type to search"];
    statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    statusLabel.font = [NSFont systemFontOfSize:11.0];
    statusLabel.textColor = [NSColor secondaryLabelColor];

    [content addSubview:searchField];
    [content addSubview:rootLabel];
    [content addSubview:modePopup];
    [content addSubview:includeHiddenButton];
    [content addSubview:stopButton];
    [content addSubview:scrollView];
    [content addSubview:statusLabel];

    [NSLayoutConstraint activateConstraints:@[
        [searchField.topAnchor constraintEqualToAnchor:content.topAnchor constant:12.0],
        [searchField.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [searchField.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [searchField.heightAnchor constraintEqualToConstant:24.0],

        [rootLabel.topAnchor constraintEqualToAnchor:searchField.bottomAnchor constant:6.0],
        [rootLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [rootLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],

        [modePopup.topAnchor constraintEqualToAnchor:rootLabel.bottomAnchor constant:8.0],
        [modePopup.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [modePopup.widthAnchor constraintEqualToConstant:190.0],

        [includeHiddenButton.centerYAnchor constraintEqualToAnchor:modePopup.centerYAnchor],
        [includeHiddenButton.leadingAnchor constraintEqualToAnchor:modePopup.trailingAnchor constant:12.0],

        [stopButton.centerYAnchor constraintEqualToAnchor:modePopup.centerYAnchor],
        [stopButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [stopButton.widthAnchor constraintGreaterThanOrEqualToConstant:64.0],

        [scrollView.topAnchor constraintEqualToAnchor:modePopup.bottomAnchor constant:8.0],
        [scrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [scrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [scrollView.bottomAnchor constraintEqualToAnchor:statusLabel.topAnchor constant:-6.0],

        [statusLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [statusLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [statusLabel.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-10.0],
        [statusLabel.heightAnchor constraintEqualToConstant:16.0],
    ]];

    self.panel = panel;
    self.searchField = searchField;
    self.rootLabel = rootLabel;
    self.modePopup = modePopup;
    self.includeHiddenButton = includeHiddenButton;
    self.stopButton = stopButton;
    self.scrollView = scrollView;
    self.tableView = tableView;
    self.statusLabel = statusLabel;

    [self applyTheme];
    [self updateStopButton];
}

- (void)applyTheme
{
    if (self.panel == nil) {
        return;
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSFont *smallFont = [ThemeManager uiSmallFont];
    NSFont *uiFont = [ThemeManager uiFont];
    self.panel.appearance = [NSAppearance appearanceNamed:theme.isDark
        ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    self.panel.backgroundColor = theme.windowBg;
    NSView *content = self.panel.contentView;
    content.wantsLayer = YES;
    content.layer.backgroundColor = theme.windowBg.CGColor;

    self.searchField.font = uiFont;
    self.searchField.textColor = theme.textPrimary;
    self.searchField.backgroundColor = theme.filterInputBg;
    self.searchField.drawsBackground = YES;
    self.searchField.focusRingType = NSFocusRingTypeNone;

    self.rootLabel.font = smallFont;
    self.rootLabel.textColor = theme.textSecondary;
    self.modePopup.font = smallFont;
    self.modePopup.contentTintColor = theme.textPrimary;
    self.includeHiddenButton.font = smallFont;
    self.includeHiddenButton.attributedTitle = [[NSAttributedString alloc]
        initWithString:self.includeHiddenButton.title
           attributes:@{
               NSFontAttributeName: smallFont,
               NSForegroundColorAttributeName: theme.textPrimary
           }];
    self.includeHiddenButton.contentTintColor = theme.accent;

    NSAttributedString *stopExisting = self.stopButton.attributedTitle;
    NSString *stopTitle = stopExisting.length > 0 ? stopExisting.string : self.stopButton.title;
    self.stopButton.bordered = NO;
    self.stopButton.wantsLayer = YES;
    self.stopButton.font = smallFont;
    self.stopButton.attributedTitle = [[NSAttributedString alloc]
        initWithString:stopTitle ?: @""
           attributes:@{
               NSFontAttributeName: smallFont,
               NSForegroundColorAttributeName: theme.textPrimary
           }];
    self.stopButton.contentTintColor = theme.accent;
    self.stopButton.layer.backgroundColor = theme.paneActiveBg.CGColor;
    self.stopButton.layer.borderColor = theme.hairline.CGColor;
    self.stopButton.layer.borderWidth = 1.0;
    self.stopButton.layer.cornerRadius = 3.0;

    self.scrollView.borderType = NSNoBorder;
    self.scrollView.drawsBackground = YES;
    self.scrollView.backgroundColor = theme.paneActiveBg;
    self.scrollView.contentView.drawsBackground = YES;
    self.scrollView.contentView.backgroundColor = theme.paneActiveBg;
    self.scrollView.wantsLayer = YES;
    self.scrollView.layer.borderColor = theme.hairline.CGColor;
    self.scrollView.layer.borderWidth = 1.0;
    self.tableView.backgroundColor = theme.paneActiveBg;
    self.tableView.usesAlternatingRowBackgroundColors = NO;
    self.tableView.gridColor = theme.hairlineSubtle;
    self.statusLabel.font = smallFont;
    self.statusLabel.textColor = theme.textSecondary;
    [self.tableView reloadData];
    [content setNeedsDisplay:YES];
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    [self applyTheme];
}

- (void)showForDirectory:(NSString *)directory
{
    NSString *root = directory.length > 0
        ? [[directory stringByExpandingTildeInPath] stringByStandardizingPath]
        : NSHomeDirectory();
    [self stopActiveSearch];
    self.rootPath = root;
    self.rootLabel.stringValue = [NSString stringWithFormat:@"Search in: %@", root];
    self.searchField.stringValue = @"";
    [self.results removeAllObjects];
    [self.tableView reloadData];
    self.statusLabel.stringValue = @"Type to search";
    self.searching = NO;
    [self updateStopButton];
    [self.panel makeKeyAndOrderFront:nil];
    [self.panel makeFirstResponder:self.searchField];
    [self.searchField selectText:nil];
}

- (void)closePanel
{
    if (self.panel.isVisible) {
        [self.panel performClose:nil];
    } else {
        [self stopActiveSearch];
    }
}

- (void)focusTable
{
    [self.panel makeKeyAndOrderFront:nil];
    [self.panel makeFirstResponder:self.tableView];
}

- (void)windowWillClose:(NSNotification *)notification
{
    (void)notification;
    [self stopActiveSearch];
}

#pragma mark - Search control

- (void)searchFieldAction:(id)sender
{
    (void)sender;
    if (self.searchField.stringValue.length > 0 && !self.searching) {
        [self startSearch];
    }
}

- (void)modeChanged:(id)sender
{
    (void)sender;
    if (self.searchField.stringValue.length > 0) {
        [self startSearch];
    }
}

- (void)includeHiddenChanged:(id)sender
{
    (void)sender;
    if (self.searchField.stringValue.length > 0) {
        [self startSearch];
    }
}

- (void)stopAction:(id)sender
{
    (void)sender;
    if (!self.searching) {
        return;
    }
    [self stopActiveSearch];
    self.statusLabel.stringValue = [NSString stringWithFormat:@"Stopped \u2014 %lu results",
                                                              (unsigned long)self.results.count];
    [self updateStopButton];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    if (notification.object == self.searchField) {
        if (self.searchField.stringValue.length == 0) {
            [self stopActiveSearch];
            [self.results removeAllObjects];
            [self.tableView reloadData];
            self.statusLabel.stringValue = @"Type to search";
            [self updateStopButton];
        } else {
            [self startSearch];
        }
    }
}

- (BOOL)control:(NSControl *)control
           textView:(NSTextView *)textView
 doCommandBySelector:(SEL)commandSelector
{
    (void)control;
    (void)textView;
    if (commandSelector == @selector(cancelOperation:)) {
        [self closePanel];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:)
        || commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        if (self.searchField.stringValue.length > 0 && !self.searching) {
            [self startSearch];
        }
        [self.panel makeFirstResponder:self.tableView];
        return YES;
    }
    if (commandSelector == @selector(moveDown:)) {
        [self.panel makeFirstResponder:self.tableView];
        return YES;
    }
    return NO;
}

- (void)updateStopButton
{
    self.stopButton.enabled = self.searching;
}

- (void)stopActiveSearch
{
    self.generation += 1;
    if (self.query != NULL) {
        MDQueryRef query = self.query;
        self.query = NULL;
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:(__bridge NSString *)kMDQueryDidUpdateNotification
                                                      object:(__bridge id)query];
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:(__bridge NSString *)kMDQueryDidFinishNotification
                                                      object:(__bridge id)query];
        MDQueryStop(query);
        CFRelease(query);
    }
    if (self.walkState != nil) {
        SearchWalkState *state = self.walkState;
        self.walkState = nil;
        if (state.ctrlInitialized && state.ctrl != NULL) {
            hykl_op_control_cancel(state.ctrl);
        }
    }
    self.searching = NO;
    [self updateStopButton];
}

- (void)startSearch
{
    NSString *queryText = self.searchField.stringValue;
    [self stopActiveSearch];
    [self.results removeAllObjects];
    [self.tableView reloadData];
    if (queryText.length == 0) {
        self.statusLabel.stringValue = @"Type to search";
        [self updateStopButton];
        return;
    }
    uint64_t generation = self.generation;
    self.searching = YES;
    [self updateStopButton];
    self.statusLabel.stringValue = @"Searching\u2026";

    if (self.modePopup.indexOfSelectedItem == 0) {
        [self startSpotlightWithQuery:queryText generation:generation];
    } else {
        [self startWalkWithQuery:queryText generation:generation];
    }
}

- (void)startSpotlightWithQuery:(NSString *)queryText generation:(uint64_t)generation
{
    if (self.rootPath.length == 0) {
        self.searching = NO;
        [self updateStopButton];
        return;
    }
    NSMutableString *escaped = [queryText mutableCopy];
    [escaped replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, escaped.length)];
    NSString *queryString = [NSString stringWithFormat:@"kMDItemFSName == \"*%@*\"cd", escaped];
    NSArray *attributes = @[(__bridge NSString *)kMDItemPath];
    MDQueryRef query = MDQueryCreate(kCFAllocatorDefault,
                                     (__bridge CFStringRef)queryString,
                                     (__bridge CFArrayRef)attributes,
                                     NULL);
    if (query == NULL) {
        self.searching = NO;
        self.statusLabel.stringValue = @"Unable to create Spotlight query";
        [self updateStopButton];
        return;
    }
    MDQuerySetSearchScope(query, (__bridge CFArrayRef)@[self.rootPath], 0);
    NSString *updateName = (__bridge NSString *)kMDQueryDidUpdateNotification;
    NSString *finishName = (__bridge NSString *)kMDQueryDidFinishNotification;
    id queryObject = (__bridge id)query;
    self.query = query;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mdQueryDidUpdate:)
                                                 name:updateName
                                               object:queryObject];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mdQueryDidFinish:)
                                                 name:finishName
                                               object:queryObject];
    if (!MDQueryExecute(query, kMDQueryWantsUpdates)) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:updateName object:queryObject];
        [[NSNotificationCenter defaultCenter] removeObserver:self name:finishName object:queryObject];
        self.query = NULL;
        MDQueryStop(query);
        CFRelease(query);
        self.searching = NO;
        self.statusLabel.stringValue = @"Spotlight query failed";
        [self updateStopButton];
        return;
    }
    if (generation != self.generation) {
        return;
    }
}

- (BOOL)relativePathHasHiddenComponent:(NSString *)relativePath
{
    for (NSString *component in [relativePath componentsSeparatedByString:@"/"]) {
        if ([component hasPrefix:@"."] && ![component isEqualToString:@"."] && ![component isEqualToString:@".."]) {
            return YES;
        }
    }
    return NO;
}

- (void)rebuildSpotlightResults
{
    MDQueryRef query = self.query;
    if (query == NULL) {
        return;
    }
    NSString *root = self.rootPath;
    NSString *prefix = [root hasSuffix:@"/"] ? root : [root stringByAppendingString:@"/"];
    BOOL includeHidden = self.includeHiddenButton.state == NSControlStateValueOn;
    NSMutableArray<SearchResultItem *> *fresh = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    MDQueryDisableUpdates(query);
    CFIndex count = MDQueryGetResultCount(query);
    for (CFIndex i = 0; i < count; i++) {
        const void *raw = MDQueryGetResultAtIndex(query, i);
        if (raw == NULL) {
            continue;
        }
        MDItemRef item = (MDItemRef)raw;
        CFTypeRef attribute = MDItemCopyAttribute(item, kMDItemPath);
        if (attribute == NULL) {
            continue;
        }
        NSString *path = nil;
        if (CFGetTypeID(attribute) == CFStringGetTypeID()) {
            path = [(__bridge NSString *)attribute copy];
        }
        CFRelease(attribute);
        if (path.length == 0 || [seen containsObject:path]) {
            continue;
        }
        if (![path hasPrefix:prefix] && ![root isEqualToString:@"/"]) {
            continue;
        }
        if ([path isEqualToString:root]) {
            continue;
        }
        NSString *relative = [path hasPrefix:prefix]
            ? [path substringFromIndex:prefix.length]
            : [path substringFromIndex:1];
        if (relative.length == 0) {
            continue;
        }
        if (!includeHidden && [self relativePathHasHiddenComponent:relative]) {
            continue;
        }
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0) {
            continue;
        }
        [seen addObject:path];
        SearchResultItem *result = [[SearchResultItem alloc] init];
        result.path = path;
        result.name = path.lastPathComponent;
        result.relativePath = relative;
        result.size = S_ISREG(st.st_mode) ? (uint64_t)st.st_size : 0;
        result.mtime = (int64_t)st.st_mtime;
        result.isDirectory = S_ISDIR(st.st_mode) ? YES : NO;
        [fresh addObject:result];
    }
    MDQueryEnableUpdates(query);

    [fresh sortUsingComparator:^NSComparisonResult(SearchResultItem *a, SearchResultItem *b) {
        return [a.relativePath localizedCaseInsensitiveCompare:b.relativePath];
    }];
    if (self.generation == 0 || query != self.query) {
        return;
    }
    [self.results setArray:fresh];
    [self reloadResultsPreservingSelection];
}

- (void)mdQueryDidUpdate:(NSNotification *)notification
{
    (void)notification;
    if (self.query == NULL) {
        return;
    }
    [self rebuildSpotlightResults];
    if (self.searching) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"%lu results\u2026",
                                                                  (unsigned long)self.results.count];
    }
}

- (void)mdQueryDidFinish:(NSNotification *)notification
{
    (void)notification;
    if (self.query == NULL) {
        return;
    }
    [self rebuildSpotlightResults];
    self.searching = NO;
    self.statusLabel.stringValue = [NSString stringWithFormat:@"%lu results",
                                                              (unsigned long)self.results.count];
    [self updateStopButton];
}

- (void)startWalkWithQuery:(NSString *)queryText generation:(uint64_t)generation
{
    HyklOpControl *ctrl = malloc(sizeof(HyklOpControl));
    if (ctrl == NULL) {
        self.searching = NO;
        self.statusLabel.stringValue = @"Out of memory";
        [self updateStopButton];
        return;
    }
    if (hykl_op_control_init(ctrl) != 0) {
        free(ctrl);
        self.searching = NO;
        self.statusLabel.stringValue = @"Unable to start search";
        [self updateStopButton];
        return;
    }
    SearchWalkState *state = [[SearchWalkState alloc] init];
    state.pending = [NSMutableArray array];
    state.ctrl = ctrl;
    state.ctrlInitialized = YES;
    state.generation = generation;
    state.controller = self;
    self.walkState = state;

    NSString *root = self.rootPath;
    NSString *queryCopy = [queryText copy];
    BOOL includeHidden = self.includeHiddenButton.state == NSControlStateValueOn;
    __weak SearchController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int rc = hykl_search_walk(root.fileSystemRepresentation,
                                     queryCopy.UTF8String,
                                     false,
                                     includeHidden ? true : false,
                                     ctrl,
                                     SearchWalkCallback,
                                     (__bridge void *)state);
        dispatch_async(dispatch_get_main_queue(), ^{
            SearchController *strong = weakSelf;
            if (strong != nil) {
                [strong drainWalkState:state final:YES error:rc];
            } else if (state.ctrlInitialized && state.ctrl != NULL) {
                hykl_op_control_destroy(state.ctrl);
                state.ctrlInitialized = NO;
                state.ctrl = NULL;
            }
        });
    });
}

- (void)drainWalkState:(SearchWalkState *)state final:(BOOL)final error:(int)error
{
    BOOL current = (state.generation == self.generation);
    NSArray<SearchResultItem *> *batch = nil;
    @synchronized (state) {
        batch = [state.pending copy];
        [state.pending removeAllObjects];
        state.updateScheduled = NO;
    }
    if (current && batch.count > 0) {
        [self.results addObjectsFromArray:batch];
    }
    if (final) {
        if (state.ctrlInitialized && state.ctrl != NULL) {
            hykl_op_control_destroy(state.ctrl);
            state.ctrlInitialized = NO;
            state.ctrl = NULL;
        }
        if (self.walkState == state) {
            self.walkState = nil;
        }
        if (current) {
            self.searching = NO;
            if (error == -ECANCELED) {
                self.statusLabel.stringValue = [NSString stringWithFormat:@"Stopped \u2014 %lu results",
                                                                          (unsigned long)self.results.count];
            } else if (error != 0) {
                self.statusLabel.stringValue = [NSString stringWithFormat:@"Search failed (%d): %s",
                                                                          -error, strerror(-error)];
            } else {
                self.statusLabel.stringValue = [NSString stringWithFormat:@"%lu results",
                                                                          (unsigned long)self.results.count];
            }
            [self updateStopButton];
        }
    } else if (current) {
        self.statusLabel.stringValue = [NSString stringWithFormat:@"%lu results\u2026",
                                                                  (unsigned long)self.results.count];
    }
    if (current) {
        [self reloadResultsPreservingSelection];
    }
}

- (void)reloadResultsPreservingSelection
{
    NSString *selectedPath = nil;
    NSInteger selected = self.tableView.selectedRow;
    if (selected >= 0 && (NSUInteger)selected < self.results.count) {
        selectedPath = self.results[(NSUInteger)selected].path;
    }
    self.updatingUI = YES;
    [self.tableView reloadData];
    self.updatingUI = NO;
    if (selectedPath != nil) {
        for (NSUInteger i = 0; i < self.results.count; i++) {
            if ([self.results[i].path isEqualToString:selectedPath]) {
                [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:i]
                            byExtendingSelection:NO];
                [self.tableView scrollRowToVisible:(NSInteger)i];
                break;
            }
        }
    }
}


#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    (void)tableView;
    return (NSInteger)self.results.count;
}

- (NSTableCellView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(NSTableColumn *)tableColumn
                           row:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.results.count) {
        return nil;
    }
    SearchResultItem *item = self.results[(NSUInteger)row];
    NSString *identifier = tableColumn.identifier;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = identifier;
        NSTextField *field = [NSTextField labelWithString:@""];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.usesSingleLineMode = YES;
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
        field.font = [NSFont systemFontOfSize:12.0];
        if ([identifier isEqualToString:@"size"] || [identifier isEqualToString:@"modified"]) {
            field.textColor = [NSColor secondaryLabelColor];
        }
        if ([identifier isEqualToString:@"size"]) {
            field.alignment = NSTextAlignmentRight;
        }
        [cell addSubview:field];
        cell.textField = field;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4.0],
            [field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4.0],
            [field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    if ([identifier isEqualToString:@"name"]) {
        cell.textField.stringValue = item.name;
    } else if ([identifier isEqualToString:@"relative"]) {
        cell.textField.stringValue = item.relativePath;
    } else if ([identifier isEqualToString:@"size"]) {
        cell.textField.stringValue = item.isDirectory ? @"\u2014" : SearchFormatBytes(item.size);
    } else if ([identifier isEqualToString:@"modified"]) {
        cell.textField.stringValue = SearchFormatDate(item.mtime);
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    cell.textField.font = [ThemeManager uiFont];
    cell.textField.textColor = ([identifier isEqualToString:@"size"]
        || [identifier isEqualToString:@"modified"]) ? theme.textSecondary : theme.textPrimary;
    return cell;
}

- (void)tableDoubleClick:(id)sender
{
    (void)sender;
    [self revealSelectedResult];
}

- (SearchResultItem *)selectedResult
{
    NSInteger row = self.tableView.selectedRow;
    if (row < 0 || (NSUInteger)row >= self.results.count) {
        return nil;
    }
    return self.results[(NSUInteger)row];
}

- (void)moveSelectionBy:(NSInteger)delta
{
    if (self.results.count == 0) {
        return;
    }
    NSInteger row = self.tableView.selectedRow;
    if (row < 0) {
        row = delta >= 0 ? 0 : (NSInteger)self.results.count - 1;
    } else {
        row += delta;
        if (row < 0) {
            row = 0;
        }
        if ((NSUInteger)row >= self.results.count) {
            row = (NSInteger)self.results.count - 1;
        }
    }
    [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row]
               byExtendingSelection:NO];
    [self.tableView scrollRowToVisible:row];
}

- (void)revealSelectedResult
{
    SearchResultItem *item = [self selectedResult];
    if (item == nil) {
        return;
    }
    id<SearchControllerDelegate> delegate = self.delegate;
    NSString *path = item.path;
    [self closePanel];
    if ([delegate respondsToSelector:@selector(searchController:revealPath:)]) {
        [delegate searchController:self revealPath:path];
    }
}

- (void)previewSelectedResult
{
    SearchResultItem *item = [self selectedResult];
    if (item == nil) {
        return;
    }
    if ([self.delegate respondsToSelector:@selector(searchController:previewURL:)]) {
        [self.delegate searchController:self previewURL:[NSURL fileURLWithPath:item.path]];
    }
}

- (BOOL)searchTableView:(NSTableView *)tableView handleKeyDown:(NSEvent *)event
{
    (void)tableView;
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((modifiers & NSEventModifierFlagOption) != 0) {
        return NO;
    }
    if ((modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0) {
        return NO;
    }
    unsigned short keyCode = event.keyCode;
    NSString *characters = event.charactersIgnoringModifiers;
    unichar raw = characters.length > 0 ? [characters characterAtIndex:0] : 0;
    unichar lower = raw;
    if (lower >= 'A' && lower <= 'Z') {
        lower = (unichar)(lower + ('a' - 'A'));
    }
    if (keyCode == 53) {
        [self closePanel];
        return YES;
    }
    if (keyCode == 49 || raw == ' ') {
        [self previewSelectedResult];
        return YES;
    }
    if (keyCode == 36 || keyCode == 76 || raw == '\r' || raw == 3) {
        [self revealSelectedResult];
        return YES;
    }
    if (keyCode == 126 || lower == 'k') {
        [self moveSelectionBy:-1];
        return YES;
    }
    if (keyCode == 125 || lower == 'j') {
        [self moveSelectionBy:1];
        return YES;
    }
    return NO;
}

@end
