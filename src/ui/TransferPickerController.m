#import "TransferPickerController.h"

@protocol TransferPickerSearchFieldEvents <NSObject>
- (BOOL)transferPickerSearchField:(NSSearchField *)field handleKeyDown:(NSEvent *)event;
@end

@interface TransferPickerController () <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                                         NSSearchFieldDelegate, NSControlTextEditingDelegate,
                                         TransferPickerSearchFieldEvents>
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong) NSSearchField *filterField;
@property (nonatomic, strong) NSTableView *tableView;
@property (nonatomic, copy) NSArray<NSString *> *paths;
@property (nonatomic, copy) NSArray<HyklTransferTarget *> *targets;
@property (nonatomic, copy) NSArray<HyklTransferTarget *> *filteredTargets;
@property (nonatomic, assign) HyklTransferMode mode;
- (BOOL)pickerTable:(NSTableView *)table handleKeyDown:(NSEvent *)event;
- (void)cancelPicker;
@end

@interface TransferPickerTableView : NSTableView
@property (nonatomic, weak) TransferPickerController *pickerOwner;
@end

@implementation TransferPickerTableView
- (void)keyDown:(NSEvent *)event
{
    if (![self.pickerOwner pickerTable:self handleKeyDown:event]) {
        [super keyDown:event];
    }
}
@end

@interface TransferPickerSearchField : NSSearchField
@property (nonatomic, weak) id<TransferPickerSearchFieldEvents> eventOwner;
@end
@implementation TransferPickerSearchField
- (void)keyDown:(NSEvent *)event
{
    if ([self.eventOwner transferPickerSearchField:self handleKeyDown:event]) {
        return;
    }
    [super keyDown:event];
}
@end

@interface TransferPickerPanel : NSPanel
@property (nonatomic, weak) TransferPickerController *pickerOwner;
@end

@interface TransferTargetCell : NSTableCellView
@property (nonatomic, strong) NSTextField *pathField;
@end
@implementation TransferTargetCell
@end

@implementation TransferPickerPanel
- (void)cancelOperation:(id)sender
{
    (void)sender;
    [self.pickerOwner closePanel];
}
@end

@implementation HyklTransferTarget
- (instancetype)initWithTitle:(NSString *)title path:(NSString *)path readOnly:(BOOL)readOnly
{
    self = [super init];
    if (self != nil) {
        _title = [title copy];
        _path = [[path stringByExpandingTildeInPath] stringByStandardizingPath];
        _readOnly = readOnly;
    }
    return self;
}
@end

@implementation TransferPickerController

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _paths = @[];
        _targets = @[];
        _filteredTargets = @[];
    }
    return self;
}

- (void)buildPanelIfNeeded
{
    if (self.panel != nil) {
        return;
    }
    TransferPickerPanel *panel = [[TransferPickerPanel alloc] initWithContentRect:NSMakeRect(0, 0, 560, 420)
                                                                         styleMask:NSWindowStyleMaskTitled
                                                                                   | NSWindowStyleMaskClosable
                                                                                   | NSWindowStyleMaskUtilityWindow
                                                                         backing:NSBackingStoreBuffered
                                                                           defer:NO];
    panel.title = @"Choose Destination";
    panel.releasedWhenClosed = NO;
    panel.minSize = NSMakeSize(460, 320);
    panel.delegate = self;
    panel.pickerOwner = self;

    NSView *content = panel.contentView;
    TransferPickerSearchField *filter = [[TransferPickerSearchField alloc] initWithFrame:NSZeroRect];
    filter.eventOwner = self;
    filter.translatesAutoresizingMaskIntoConstraints = NO;
    filter.placeholderString = @"Filter destinations…";
    filter.delegate = self;
    filter.target = self;
    filter.action = @selector(filterChanged:);

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    TransferPickerTableView *table = [[TransferPickerTableView alloc] initWithFrame:NSZeroRect];
    table.pickerOwner = self;
    table.dataSource = self;
    table.delegate = self;
    table.target = self;
    table.doubleAction = @selector(tableViewDoubleClick:);
    table.allowsMultipleSelection = NO;
    table.allowsEmptySelection = NO;
    table.rowHeight = 34.0;
    table.usesAlternatingRowBackgroundColors = YES;
    NSTableColumn *targetColumn = [[NSTableColumn alloc] initWithIdentifier:@"target"];
    targetColumn.title = @"Destination";
    targetColumn.width = 530.0;
    targetColumn.resizingMask = NSTableColumnAutoresizingMask;
    [table addTableColumn:targetColumn];
    scroll.documentView = table;
    [content addSubview:filter];
    [content addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [filter.topAnchor constraintEqualToAnchor:content.topAnchor constant:12.0],
        [filter.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [filter.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [filter.heightAnchor constraintEqualToConstant:26.0],
        [scroll.topAnchor constraintEqualToAnchor:filter.bottomAnchor constant:8.0],
        [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [scroll.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12.0],
    ]];
    self.panel = panel;
    self.filterField = filter;
    self.tableView = table;
}

- (void)showWithPaths:(NSArray<NSString *> *)paths
              targets:(NSArray<HyklTransferTarget *> *)targets
                 mode:(HyklTransferMode)mode
{
    [self buildPanelIfNeeded];
    self.paths = [paths copy];
    self.mode = mode;
    self.targets = [self uniqueTargets:targets];
    self.filterField.stringValue = @"";
    self.panel.title = mode == HyklTransferModeMove ? @"Move to…" : @"Copy to…";
    [self recomputeTargets];
    if (self.filteredTargets.count > 0) {
        [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    }
    [self.panel center];
    [self.panel makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self.panel makeFirstResponder:self.filterField];
}

- (NSArray<HyklTransferTarget *> *)uniqueTargets:(NSArray<HyklTransferTarget *> *)targets
{
    NSMutableArray<HyklTransferTarget *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (HyklTransferTarget *target in targets) {
        if (![target isKindOfClass:[HyklTransferTarget class]] || target.path.length == 0) {
            continue;
        }
        NSString *key = target.path;
        if (![seen containsObject:key]) {
            [seen addObject:key];
            [result addObject:target];
        }
    }
    return result;
}

- (void)recomputeTargets
{
    NSString *query = self.filterField.stringValue ?: @"";
    if (query.length == 0) {
        self.filteredTargets = self.targets;
    } else {
        NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(HyklTransferTarget *target,
                                                                        NSDictionary *bindings) {
            (void)bindings;
            return [target.title localizedCaseInsensitiveContainsString:query]
                || [target.path localizedCaseInsensitiveContainsString:query];
        }];
        self.filteredTargets = [self.targets filteredArrayUsingPredicate:predicate];
    }
    [self.tableView reloadData];
    if (self.filteredTargets.count > 0) {
        [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    }
}

- (void)filterChanged:(id)sender
{
    (void)sender;
    [self recomputeTargets];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    if (notification.object == self.filterField) {
        [self recomputeTargets];
    }
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector
{
    (void)textView;
    if (control == self.filterField) {
        if (commandSelector == @selector(insertNewline:) || commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
            [self chooseSelection];
            return YES;
        }
        if (commandSelector == @selector(cancelOperation:)) {
            [self closePanel];
            return YES;
        }
    }
    return NO;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    (void)tableView;
    return (NSInteger)self.filteredTargets.count;
}

- (NSTableCellView *)tableView:(NSTableView *)tableView
             viewForTableColumn:(NSTableColumn *)tableColumn
                            row:(NSInteger)row
{
    (void)tableColumn;
    TransferTargetCell *cell = (TransferTargetCell *)[tableView makeViewWithIdentifier:@"destination" owner:self];
    if (cell == nil) {
        cell = [[TransferTargetCell alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"destination";
        NSTextField *title = [NSTextField labelWithString:@""];
        title.translatesAutoresizingMaskIntoConstraints = NO;
        title.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
        [cell addSubview:title];
        NSTextField *path = [NSTextField labelWithString:@""];
        path.translatesAutoresizingMaskIntoConstraints = NO;
        path.font = [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightRegular];
        path.textColor = [NSColor secondaryLabelColor];
        [cell addSubview:path];
        [NSLayoutConstraint activateConstraints:@[
            [title.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8.0],
            [title.topAnchor constraintEqualToAnchor:cell.topAnchor constant:2.0],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-8.0],
            [path.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
            [path.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:1.0],
            [path.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-8.0],
        ]];
        cell.textField = title;
        cell.pathField = path;
    }
    HyklTransferTarget *target = self.filteredTargets[(NSUInteger)row];
    cell.textField.stringValue = target.isReadOnly ? [target.title stringByAppendingString:@"  (read-only)"] : target.title;
    cell.pathField.stringValue = target.path;
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification
{
    (void)notification;
}

- (void)tableViewDoubleClick:(id)sender
{
    (void)sender;
    [self chooseSelection];
}

- (BOOL)transferPickerSearchField:(NSSearchField *)field handleKeyDown:(NSEvent *)event
{
    (void)field;
    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *characters = event.charactersIgnoringModifiers ?: @"";
    unichar key = characters.length > 0 ? [characters characterAtIndex:0] : 0;
    if (event.keyCode == 53) {
        [self closePanel];
        return YES;
    }
    if (event.keyCode == 36 || event.keyCode == 76 || key == '\r') {
        [self chooseSelection];
        return YES;
    }
    if (event.keyCode == 125 || ((flags & NSEventModifierFlagControl) != 0 && key == 'j')) {
        [self moveSelectionBy:1];
        return YES;
    }
    if (event.keyCode == 126 || ((flags & NSEventModifierFlagControl) != 0 && key == 'k')) {
        [self moveSelectionBy:-1];
        return YES;
    }
    return NO;
}

- (BOOL)pickerTable:(NSTableView *)table handleKeyDown:(NSEvent *)event
{
    (void)table;
    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *characters = event.charactersIgnoringModifiers ?: @"";
    unichar key = characters.length > 0 ? [characters characterAtIndex:0] : 0;
    if (event.keyCode == 53) {
        [self closePanel];
        return YES;
    }
    if (event.keyCode == 36 || event.keyCode == 76 || key == '\r') {
        [self chooseSelection];
        return YES;
    }
    if ((flags & NSEventModifierFlagControl) != 0 && (key == 'j' || key == 'k')) {
        [self moveSelectionBy:key == 'j' ? 1 : -1];
        return YES;
    }
    if (event.keyCode == 125) {
        [self moveSelectionBy:1];
        return YES;
    }
    if (event.keyCode == 126) {
        [self moveSelectionBy:-1];
        return YES;
    }
    return NO;
}

- (void)moveSelectionBy:(NSInteger)delta
{
    if (self.filteredTargets.count == 0) {
        return;
    }
    NSInteger row = self.tableView.selectedRow;
    row = MAX(0, MIN((NSInteger)self.filteredTargets.count - 1, row + delta));
    [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    [self.tableView scrollRowToVisible:row];
}

- (void)chooseSelection
{
    NSInteger row = self.tableView.selectedRow;
    if (row < 0 || (NSUInteger)row >= self.filteredTargets.count) {
        if (self.filteredTargets.count == 0) {
            NSBeep();
            return;
        }
        row = 0;
    }
    HyklTransferTarget *target = self.filteredTargets[(NSUInteger)row];
    [self closePanel];
    if ([self.delegate respondsToSelector:@selector(transferPicker:didChooseTarget:)]) {
        [self.delegate transferPicker:self didChooseTarget:target];
    }
}

- (void)cancelPicker
{
    [self closePanel];
}

- (void)closePanel
{
    [self.panel orderOut:nil];
}

- (void)windowWillClose:(NSNotification *)notification
{
    (void)notification;
}

@end
