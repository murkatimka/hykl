#import "PaneViewController.h"

#import <dispatch/dispatch.h>
#import <fcntl.h>
#import <stdlib.h>
#import <string.h>
#import <time.h>
#import <unistd.h>

#import "vfs.h"

@protocol FunclerTableViewEvents <NSObject>
- (BOOL)funclerTableView:(NSTableView *)tableView handleKeyDown:(NSEvent *)event;
- (void)funclerTableViewBecameFirstResponder:(NSTableView *)tableView;
- (void)funclerTableViewMouseDown:(NSTableView *)tableView;
@end

@interface FunclerTableView : NSTableView
@property (nonatomic, weak) id<FunclerTableViewEvents> paneOwner;
@end

@implementation FunclerTableView

- (BOOL)becomeFirstResponder
{
    BOOL became = [super becomeFirstResponder];
    if (became) {
        [self.paneOwner funclerTableViewBecameFirstResponder:self];
    }
    return became;
}

- (void)mouseDown:(NSEvent *)event
{
    [self.paneOwner funclerTableViewMouseDown:self];
    [super mouseDown:event];
}

- (void)keyDown:(NSEvent *)event
{
    if ([self.paneOwner funclerTableView:self handleKeyDown:event]) {
        return;
    }
    [super keyDown:event];
}

@end

@interface FunclerPaneView : NSView
@property (nonatomic, assign, getter=isActive) BOOL active;
@end

@implementation FunclerPaneView

- (void)setActive:(BOOL)active
{
    if (_active != active) {
        _active = active;
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect
{
    [super drawRect:dirtyRect];
    if (self.active) {
        [[NSColor controlAccentColor] setStroke];
        NSBezierPath *border = [NSBezierPath bezierPathWithRect:NSInsetRect(self.bounds, 1.5, 1.5)];
        border.lineWidth = 2.0;
        [border stroke];
    }
}

@end

static NSString *FunclerFormatSize(const FunclerEntry *entry)
{
    if (entry->type == FUNCLER_ENTRY_DIR) {
        return @"\u2014";
    }
    uint64_t bytes = entry->size;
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

static NSString *FunclerFormatDate(int64_t seconds)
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

@interface PaneViewController () <NSTableViewDataSource, NSTableViewDelegate,
                                 NSSearchFieldDelegate, FunclerTableViewEvents>
{
    FunclerDirList _dirList;
    uint32_t *_filteredIndices;
    size_t _filteredCapacity;
    size_t _filteredCount;
}

@property (nonatomic, assign) uint64_t loadGeneration;
@property (nonatomic, assign) int lastError;
@property (nonatomic, assign) FunclerSortKey sortKey;
@property (nonatomic, assign) BOOL sortAscending;
@property (nonatomic, assign) NSUInteger watcherGeneration;
@property (nonatomic, assign) BOOL updatingSortDescriptors;
@property (nonatomic, copy, readwrite) NSString *currentPath;
@property (nonatomic, strong) FunclerTableView *tableView;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSTextField *pathField;
@property (nonatomic, strong) NSSearchField *filterField;
@property (nonatomic, strong) NSTextField *statusField;
@property (nonatomic, strong) dispatch_queue_t loadQueue;
@property (nonatomic, strong) dispatch_queue_t watchQueue;
@property (nonatomic, strong, nullable) dispatch_source_t watcherSource;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *iconCache;

- (void)loadPath:(NSString *)path;
- (void)finishLoadingList:(FunclerDirList)list
                    error:(int)error
                     path:(NSString *)path
               generation:(uint64_t)generation
                  sortKey:(FunclerSortKey)key
                ascending:(BOOL)ascending;
- (void)recomputeFilter;
- (void)reloadTablePreservingSelection;
- (void)updateStatus;
- (void)updateActiveAppearance;
- (void)clearList;
- (const FunclerEntry *)entryForRow:(NSInteger)row;
- (NSString *)nameForEntry:(const FunclerEntry *)entry;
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
        _sortKey = FUNCLER_SORT_NAME;
        _sortAscending = YES;
        _lastError = 0;
        _filteredIndices = NULL;
        _filteredCapacity = 0;
        _filteredCount = 0;
        _loadGeneration = 0;
        _watcherGeneration = 0;
        _iconCache = [NSMutableDictionary dictionary];
        _loadQueue = dispatch_queue_create("com.funcler.pane.load", DISPATCH_QUEUE_SERIAL);
        _watchQueue = dispatch_queue_create("com.funcler.pane.watch", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc
{
    if (_watcherSource != nil) {
        dispatch_source_t source = _watcherSource;
        _watcherSource = nil;
        dispatch_source_cancel(source);
    }
    funcler_dir_free(&_dirList);
    free(_filteredIndices);
    _filteredIndices = NULL;
}

- (void)loadView
{
    FunclerPaneView *root = [[FunclerPaneView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 560.0, 700.0)];
    self.view = root;
}

- (void)viewDidLoad
{
    [super viewDidLoad];

    FunclerPaneView *root = (FunclerPaneView *)self.view;

    NSTextField *pathField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    pathField.translatesAutoresizingMaskIntoConstraints = NO;
    pathField.editable = YES;
    pathField.selectable = YES;
    pathField.bezeled = YES;
    pathField.drawsBackground = YES;
    pathField.usesSingleLineMode = YES;
    pathField.font = [NSFont systemFontOfSize:13.0];
    pathField.placeholderString = @"Path";
    pathField.delegate = self;
    pathField.target = self;
    pathField.action = @selector(pathFieldAction:);

    NSSearchField *filterField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    filterField.translatesAutoresizingMaskIntoConstraints = NO;
    filterField.placeholderString = @"Filter...";
    filterField.font = [NSFont systemFontOfSize:13.0];
    filterField.delegate = self;
    filterField.sendsSearchStringImmediately = YES;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSBezelBorder;

    FunclerTableView *tableView = [[FunclerTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 540.0, 500.0)];
    tableView.paneOwner = self;
    tableView.dataSource = self;
    tableView.delegate = self;
    tableView.allowsMultipleSelection = NO;
    tableView.allowsEmptySelection = YES;
    tableView.usesAlternatingRowBackgroundColors = YES;
    tableView.rowHeight = 22.0;
    tableView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    tableView.target = self;
    tableView.doubleAction = @selector(tableViewDoubleClick:);
    tableView.allowsColumnReordering = NO;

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
    scrollView.documentView = tableView;

    NSTextField *statusField = [NSTextField labelWithString:@""];
    statusField.translatesAutoresizingMaskIntoConstraints = NO;
    statusField.editable = NO;
    statusField.selectable = NO;
    statusField.bezeled = NO;
    statusField.drawsBackground = NO;
    statusField.usesSingleLineMode = YES;
    statusField.lineBreakMode = NSLineBreakByTruncatingTail;
    statusField.font = [NSFont systemFontOfSize:11.0];
    statusField.textColor = [NSColor secondaryLabelColor];

    [root addSubview:pathField];
    [root addSubview:filterField];
    [root addSubview:scrollView];
    [root addSubview:statusField];

    [NSLayoutConstraint activateConstraints:@[
        [pathField.topAnchor constraintEqualToAnchor:root.topAnchor constant:8.0],
        [pathField.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8.0],
        [pathField.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-8.0],
        [pathField.heightAnchor constraintEqualToConstant:24.0],

        [filterField.topAnchor constraintEqualToAnchor:pathField.bottomAnchor constant:6.0],
        [filterField.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8.0],
        [filterField.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-8.0],
        [filterField.heightAnchor constraintEqualToConstant:24.0],

        [scrollView.topAnchor constraintEqualToAnchor:filterField.bottomAnchor constant:6.0],
        [scrollView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8.0],
        [scrollView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-8.0],
        [scrollView.bottomAnchor constraintEqualToAnchor:statusField.topAnchor constant:-4.0],

        [statusField.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8.0],
        [statusField.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-8.0],
        [statusField.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-6.0],
    ]];

    self.pathField = pathField;
    self.filterField = filterField;
    self.scrollView = scrollView;
    self.tableView = tableView;
    self.statusField = statusField;

    self.updatingSortDescriptors = YES;
    self.tableView.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]];
    self.updatingSortDescriptors = NO;

    [self updateActiveAppearance];
    [self loadPath:self.currentPath];
}

- (void)setActive:(BOOL)active
{
    if (_active == active) {
        return;
    }
    _active = active;
    if ([self.view isKindOfClass:[FunclerPaneView class]]) {
        ((FunclerPaneView *)self.view).active = active;
    }
    [self updateActiveAppearance];
}

- (void)updateActiveAppearance
{
    if (self.pathField == nil) {
        return;
    }
    self.pathField.backgroundColor = self.isActive
        ? [[NSColor controlAccentColor] colorWithAlphaComponent:0.12]
        : [NSColor textBackgroundColor];
    self.statusField.textColor = self.isActive ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    if ([self.view isKindOfClass:[FunclerPaneView class]]) {
        ((FunclerPaneView *)self.view).active = self.isActive;
    }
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

- (void)navigateToParent
{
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
    if (pathChanged && self.tableView != nil) {
        [self clearList];
    }
    self.currentPath = [path copy];
    self.pathField.stringValue = self.currentPath;
    self.lastError = 0;
    self.loadGeneration += 1;
    uint64_t generation = self.loadGeneration;

    if (pathChanged || self.watcherSource == nil) {
        [self startWatcherForPath:self.currentPath];
    }

    FunclerSortKey key = self.sortKey;
    BOOL ascending = self.sortAscending;
    NSString *pathCopy = [self.currentPath copy];
    __weak PaneViewController *weakSelf = self;

    dispatch_async(self.loadQueue, ^{
        FunclerDirList list;
        memset(&list, 0, sizeof(list));
        int error = funcler_dir_read(pathCopy.fileSystemRepresentation, &list);
        if (error == 0) {
            funcler_dir_sort(&list, key, ascending ? true : false, true);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            FunclerDirList result = list;
            PaneViewController *strongSelf = weakSelf;
            if (strongSelf == nil) {
                funcler_dir_free(&result);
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

- (void)finishLoadingList:(FunclerDirList)list
                    error:(int)error
                     path:(NSString *)path
               generation:(uint64_t)generation
                  sortKey:(FunclerSortKey)key
                ascending:(BOOL)ascending
{
    if (generation != self.loadGeneration || ![self.currentPath isEqualToString:path]) {
        funcler_dir_free(&list);
        return;
    }
    if (error < 0) {
        funcler_dir_free(&list);
        [self clearList];
        self.lastError = error;
        [self stopWatcher];
        [self updateStatus];
        return;
    }
    if (key != self.sortKey || ascending != self.sortAscending) {
        funcler_dir_sort(&list, self.sortKey, self.sortAscending, true);
    }
    NSString *selectedName = [self selectedEntryName];
    funcler_dir_free(&_dirList);
    _dirList = list;
    self.lastError = 0;
    [self recomputeFilter];
    [self.tableView reloadData];
    if (selectedName != nil) {
        [self selectEntryNamed:selectedName];
    } else {
        [self.tableView deselectAll:nil];
    }
    [self updateStatus];
}

- (void)clearList
{
    funcler_dir_free(&_dirList);
    _filteredCount = 0;
    [self.tableView reloadData];
    [self.tableView deselectAll:nil];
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
    _filteredCount = funcler_dir_filter(&_dirList, query, self.showHidden != NO,
                                        _filteredIndices, _filteredCapacity);
}

- (void)reloadTablePreservingSelection
{
    NSString *selectedName = [self selectedEntryName];
    [self recomputeFilter];
    [self.tableView reloadData];
    if (selectedName != nil) {
        [self selectEntryNamed:selectedName];
    } else {
        [self.tableView deselectAll:nil];
    }
    [self updateStatus];
}

- (void)updateStatus
{
    if (self.lastError < 0) {
        self.statusField.stringValue = [self errorTextForCode:-self.lastError];
        return;
    }
    if (self.filterField.stringValue.length > 0) {
        size_t visibleTotal = 0;
        for (size_t i = 0; i < _dirList.count; i++) {
            if (self.showHidden || !_dirList.entries[i].is_hidden) {
                visibleTotal++;
            }
        }
        self.statusField.stringValue = [NSString stringWithFormat:@"%zu / %zu items",
                                        _filteredCount, visibleTotal];
    } else {
        self.statusField.stringValue = [NSString stringWithFormat:@"%zu items", _filteredCount];
    }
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

- (const FunclerEntry *)entryForRow:(NSInteger)row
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

- (NSString *)nameForEntry:(const FunclerEntry *)entry
{
    if (entry == NULL) {
        return @"";
    }
    const char *raw = funcler_entry_name(&_dirList, entry);
    if (raw == NULL) {
        return @"";
    }
    NSString *name = [NSString stringWithUTF8String:raw];
    return name != nil ? name : @"";
}

- (NSString *)selectedEntryName
{
    NSInteger row = self.tableView.selectedRow;
    const FunclerEntry *entry = [self entryForRow:row];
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
        const FunclerEntry *entry = [self entryForRow:(NSInteger)row];
        const char *candidate = entry != NULL ? funcler_entry_name(&_dirList, entry) : NULL;
        if (candidate != NULL && wanted != NULL && strcmp(candidate, wanted) == 0) {
            [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSInteger)row]
                        byExtendingSelection:NO];
            [self.tableView scrollRowToVisible:(NSInteger)row];
            return;
        }
    }
    [self.tableView deselectAll:nil];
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
    FunclerSortKey newKey = FUNCLER_SORT_NAME;
    if ([descriptor.key isEqualToString:@"size"]) {
        newKey = FUNCLER_SORT_SIZE;
    } else if ([descriptor.key isEqualToString:@"mtime"]) {
        newKey = FUNCLER_SORT_MTIME;
    } else {
        newKey = FUNCLER_SORT_NAME;
    }
    self.sortKey = newKey;
    self.sortAscending = descriptor.ascending;
    if (_dirList.count > 0) {
        funcler_dir_sort(&_dirList, self.sortKey, self.sortAscending, true);
    }
    [self reloadTablePreservingSelection];
}

#pragma mark - Table data source and views

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    (void)tableView;
    return (NSInteger)_filteredCount;
}

- (NSImage *)iconForEntry:(const FunclerEntry *)entry name:(NSString *)name
{
    NSString *key;
    if (entry->type == FUNCLER_ENTRY_DIR) {
        key = @"__dir__";
    } else {
        NSString *extension = name.pathExtension.lowercaseString;
        key = extension.length > 0 ? extension : @"__file__";
    }
    NSImage *icon = self.iconCache[key];
    if (icon != nil) {
        return icon;
    }
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    if ([key isEqualToString:@"__dir__"]) {
        icon = [workspace iconForFileType:NSFileTypeForHFSTypeCode((OSType)'fldr')];
    } else if ([key isEqualToString:@"__file__"]) {
        icon = [workspace iconForFileType:NSFileTypeForHFSTypeCode((OSType)'docu')];
    } else {
        icon = [workspace iconForFileType:key];
    }
    if (icon == nil) {
        icon = [workspace iconForFileType:NSFileTypeForHFSTypeCode((OSType)'docu')];
    }
    icon = [icon copy];
    icon.size = NSMakeSize(16.0, 16.0);
    if (icon != nil) {
        self.iconCache[key] = icon;
    }
    return icon;
}

- (NSTableCellView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(NSTableColumn *)tableColumn
                           row:(NSInteger)row
{
    const FunclerEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return nil;
    }
    NSString *identifier = tableColumn.identifier;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = identifier;

        NSTextField *textField = [NSTextField labelWithString:@""];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        textField.usesSingleLineMode = YES;
        textField.font = [NSFont systemFontOfSize:13.0];
        if ([identifier isEqualToString:@"name"]) {
            textField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        } else {
            textField.lineBreakMode = NSLineBreakByTruncatingTail;
            textField.textColor = [NSColor secondaryLabelColor];
            if ([identifier isEqualToString:@"size"]) {
                textField.alignment = NSTextAlignmentRight;
            }
        }
        [cell addSubview:textField];
        cell.textField = textField;

        if ([identifier isEqualToString:@"name"]) {
            NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
            imageView.translatesAutoresizingMaskIntoConstraints = NO;
            imageView.imageScaling = NSImageScaleProportionallyDown;
            [cell addSubview:imageView];
            cell.imageView = imageView;
            [NSLayoutConstraint activateConstraints:@[
                [imageView.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4.0],
                [imageView.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [imageView.widthAnchor constraintEqualToConstant:16.0],
                [imageView.heightAnchor constraintEqualToConstant:16.0],
                [textField.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:4.0],
                [textField.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4.0],
                [textField.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            ]];
        } else {
            [NSLayoutConstraint activateConstraints:@[
                [textField.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4.0],
                [textField.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4.0],
                [textField.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            ]];
        }
    }

    NSString *name = [self nameForEntry:entry];
    if ([identifier isEqualToString:@"name"]) {
        cell.textField.stringValue = name;
        cell.imageView.image = [self iconForEntry:entry name:name];
    } else if ([identifier isEqualToString:@"size"]) {
        cell.textField.stringValue = FunclerFormatSize(entry);
    } else if ([identifier isEqualToString:@"mtime"]) {
        cell.textField.stringValue = FunclerFormatDate(entry->mtime_sec);
    }
    return cell;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row
{
    (void)tableView;
    (void)row;
    return YES;
}

#pragma mark - Opening items

- (void)openSelectedItem
{
    NSInteger row = self.tableView.selectedRow;
    const FunclerEntry *entry = [self entryForRow:row];
    if (entry == NULL) {
        return;
    }
    NSString *name = [self nameForEntry:entry];
    NSString *fullPath = [self.currentPath stringByAppendingPathComponent:name];
    if (entry->type == FUNCLER_ENTRY_DIR) {
        [self navigateToPath:fullPath];
        return;
    }
    if (entry->type == FUNCLER_ENTRY_SYMLINK) {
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
    if (control == self.filterField && commandSelector == @selector(cancelOperation:)) {
        self.filterField.stringValue = @"";
        [self reloadTablePreservingSelection];
        [self focusTable];
        return YES;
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

- (void)focusFilterField
{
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

- (void)funclerTableViewBecameFirstResponder:(NSTableView *)tableView
{
    (void)tableView;
    if ([self.delegate respondsToSelector:@selector(paneDidBecomeActive:)]) {
        [self.delegate paneDidBecomeActive:self];
    }
}

- (void)funclerTableViewMouseDown:(NSTableView *)tableView
{
    (void)tableView;
    if ([self.delegate respondsToSelector:@selector(paneDidBecomeActive:)]) {
        [self.delegate paneDidBecomeActive:self];
    }
}

- (BOOL)funclerTableView:(NSTableView *)tableView handleKeyDown:(NSEvent *)event
{
    (void)tableView;
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    unichar character = event.charactersIgnoringModifiers.length > 0
        ? [event.charactersIgnoringModifiers characterAtIndex:0]
        : 0;

    if (event.keyCode == 48 || character == '\t') {
        if ([self.delegate respondsToSelector:@selector(paneDidRequestSwitchPane:)]) {
            [self.delegate paneDidRequestSwitchPane:self];
        }
        return YES;
    }
    if (event.keyCode == 49 || character == ' ') {
        if ([self.delegate respondsToSelector:@selector(paneDidRequestQuickLook:)]) {
            [self.delegate paneDidRequestQuickLook:self];
        }
        return YES;
    }
    if (event.keyCode == 36 || event.keyCode == 76 || character == '\r') {
        [self openSelectedItem];
        return YES;
    }
    if (event.keyCode == 51 || event.keyCode == 117 || character == 0x7F) {
        [self navigateToParent];
        return YES;
    }
    if ((modifiers & NSEventModifierFlagCommand) != 0 && event.keyCode == 126) {
        [self navigateToParent];
        return YES;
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
    NSInteger row = self.tableView.selectedRow;
    const FunclerEntry *entry = [self entryForRow:row];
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
