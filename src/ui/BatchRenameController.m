#import "BatchRenameController.h"

#import <dispatch/dispatch.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>

#import "FileOpsController.h"
#import "ThemeManager.h"
#import "power.h"

@interface BatchRenameController () <NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) NSPopUpButton *modePopup;
@property (nonatomic, strong) NSTextField *findLabel;
@property (nonatomic, strong) NSTextField *findField;
@property (nonatomic, strong) NSTextField *replaceLabel;
@property (nonatomic, strong) NSTextField *replaceField;
@property (nonatomic, strong) NSView *replaceContainer;
@property (nonatomic, strong) NSMutableArray<NSView *> *inputContainers;
@property (nonatomic, strong) NSTextField *startLabel;
@property (nonatomic, strong) NSTextField *startField;
@property (nonatomic, strong) NSTextField *padLabel;
@property (nonatomic, strong) NSTextField *padField;
@property (nonatomic, strong) NSTextField *caseLabel;
@property (nonatomic, strong) NSPopUpButton *casePopup;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSTableView *tableView;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSButton *applyButton;
@property (nonatomic, strong) NSButton *closeButton;
@property (nonatomic, copy) NSString *directory;
@property (nonatomic, copy) NSArray<NSString *> *oldNames;
@property (nonatomic, strong) NSMutableArray<NSString *> *renamedNames;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *statuses;
@property (nonatomic, copy, nullable) NSString *planError;
@property (nonatomic, assign) BOOL planValid;
@property (nonatomic, assign) BOOL applying;
@property (nonatomic, assign) HyklOpControl *applyControl;
@property (nonatomic, assign) BOOL applyControlInitialized;
@property (nonatomic, strong) dispatch_queue_t applyQueue;
- (NSView *)inputContainerForField:(NSTextField *)field;
- (void)buildPanel;
- (void)updateFieldAppearance;
- (void)updateControlsEnabled;
- (void)recomputePlan;
- (void)finishApplyWithResult:(int)rc;
- (void)showErrorAlertWithMessage:(NSString *)message;
- (void)applyTheme;
- (void)themeDidChange:(NSNotification *)notification;
@end

@implementation BatchRenameController

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _oldNames = @[];
        _renamedNames = [NSMutableArray array];
        _statuses = [NSMutableArray array];
        _inputContainers = [NSMutableArray array];
        _directory = @"";
        _applyQueue = dispatch_queue_create("com.hykl.batchrename.apply", DISPATCH_QUEUE_SERIAL);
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
    if (self.applyControlInitialized && self.applyControl != NULL) {
        hykl_op_control_cancel(self.applyControl);
    }
}

- (NSView *)inputContainerForField:(NSTextField *)field
{
    NSView *container = [[NSView alloc] initWithFrame:NSZeroRect];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.wantsLayer = YES;
    [container addSubview:field];
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:8.0],
        [field.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-8.0],
        [field.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
    ]];
    [self.inputContainers addObject:container];
    return container;
}

- (void)buildPanel
{
    NSRect frame = NSMakeRect(0.0, 0.0, 760.0, 560.0);
    NSWindowStyleMask style = NSWindowStyleMaskTitled
                            | NSWindowStyleMaskClosable
                            | NSWindowStyleMaskUtilityWindow
                            | NSWindowStyleMaskResizable;
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
                                                styleMask:style
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.title = @"Batch Rename";
    panel.floatingPanel = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.minSize = NSMakeSize(560.0, 400.0);
    panel.delegate = self;
    [panel center];

    NSView *content = panel.contentView;

    NSPopUpButton *modePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    modePopup.translatesAutoresizingMaskIntoConstraints = NO;
    [modePopup addItemsWithTitles:@[@"Find & Replace", @"Regex", @"Template"]];
    modePopup.target = self;
    modePopup.action = @selector(modeChanged:);

    NSPopUpButton *casePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    casePopup.translatesAutoresizingMaskIntoConstraints = NO;
    [casePopup addItemsWithTitles:@[@"Keep case", @"lowercase", @"UPPERCASE"]];
    casePopup.target = self;
    casePopup.action = @selector(caseChanged:);

    NSTextField *findLabel = [NSTextField labelWithString:@"Find:"];
    findLabel.translatesAutoresizingMaskIntoConstraints = NO;
    findLabel.alignment = NSTextAlignmentRight;

    NSTextField *findField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    findField.translatesAutoresizingMaskIntoConstraints = NO;
    findField.editable = YES;
    findField.selectable = YES;
    findField.bordered = NO;
    findField.bezeled = NO;
    findField.drawsBackground = NO;
    findField.backgroundColor = NSColor.clearColor;
    findField.focusRingType = NSFocusRingTypeNone;
    findField.usesSingleLineMode = YES;
    findField.cell.wraps = NO;
    findField.cell.scrollable = YES;
    findField.lineBreakMode = NSLineBreakByTruncatingTail;
    findField.font = [ThemeManager uiFont];
    findField.alignment = NSTextAlignmentLeft;
    findField.delegate = self;
    findField.placeholderString = @"Text to find";

    NSTextField *replaceLabel = [NSTextField labelWithString:@"Replace:"];
    replaceLabel.translatesAutoresizingMaskIntoConstraints = NO;
    replaceLabel.alignment = NSTextAlignmentRight;

    NSTextField *replaceField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    replaceField.translatesAutoresizingMaskIntoConstraints = NO;
    replaceField.editable = YES;
    replaceField.selectable = YES;
    replaceField.bordered = NO;
    replaceField.bezeled = NO;
    replaceField.drawsBackground = NO;
    replaceField.backgroundColor = NSColor.clearColor;
    replaceField.focusRingType = NSFocusRingTypeNone;
    replaceField.usesSingleLineMode = YES;
    replaceField.cell.wraps = NO;
    replaceField.cell.scrollable = YES;
    replaceField.lineBreakMode = NSLineBreakByTruncatingTail;
    replaceField.font = [ThemeManager uiFont];
    replaceField.alignment = NSTextAlignmentLeft;
    replaceField.delegate = self;
    replaceField.placeholderString = @"Replacement";

    NSTextField *startLabel = [NSTextField labelWithString:@"Start:"];
    startLabel.translatesAutoresizingMaskIntoConstraints = NO;
    startLabel.alignment = NSTextAlignmentRight;

    NSTextField *startField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    startField.translatesAutoresizingMaskIntoConstraints = NO;
    startField.editable = YES;
    startField.selectable = YES;
    startField.bordered = NO;
    startField.bezeled = NO;
    startField.drawsBackground = NO;
    startField.backgroundColor = NSColor.clearColor;
    startField.focusRingType = NSFocusRingTypeNone;
    startField.usesSingleLineMode = YES;
    startField.cell.wraps = NO;
    startField.cell.scrollable = YES;
    startField.lineBreakMode = NSLineBreakByTruncatingTail;
    startField.font = [ThemeManager uiFont];
    startField.delegate = self;
    startField.stringValue = @"1";
    startField.alignment = NSTextAlignmentCenter;

    NSTextField *padLabel = [NSTextField labelWithString:@"Pad:"];
    padLabel.translatesAutoresizingMaskIntoConstraints = NO;
    padLabel.alignment = NSTextAlignmentRight;

    NSTextField *padField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    padField.translatesAutoresizingMaskIntoConstraints = NO;
    padField.editable = YES;
    padField.selectable = YES;
    padField.bordered = NO;
    padField.bezeled = NO;
    padField.drawsBackground = NO;
    padField.backgroundColor = NSColor.clearColor;
    padField.focusRingType = NSFocusRingTypeNone;
    padField.usesSingleLineMode = YES;
    padField.cell.wraps = NO;
    padField.cell.scrollable = YES;
    padField.lineBreakMode = NSLineBreakByTruncatingTail;
    padField.font = [ThemeManager uiFont];
    padField.delegate = self;
    padField.stringValue = @"0";
    padField.alignment = NSTextAlignmentCenter;

    NSTextField *caseLabel = [NSTextField labelWithString:@"Case:"];
    caseLabel.translatesAutoresizingMaskIntoConstraints = NO;
    caseLabel.alignment = NSTextAlignmentRight;

    NSTextField *hintLabel = [NSTextField labelWithString:@"Template: {name} {ext} {n} {n:03d}"];
    hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    hintLabel.font = [NSFont systemFontOfSize:11.0];
    hintLabel.textColor = [NSColor secondaryLabelColor];

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSBezelBorder;

    NSTableView *tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 720.0, 320.0)];
    tableView.dataSource = self;
    tableView.delegate = self;
    tableView.allowsMultipleSelection = NO;
    tableView.allowsEmptySelection = YES;
    tableView.usesAlternatingRowBackgroundColors = YES;
    tableView.rowHeight = 22.0;
    tableView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;

    NSTableColumn *oldColumn = [[NSTableColumn alloc] initWithIdentifier:@"old"];
    oldColumn.title = @"Old Name";
    oldColumn.width = 230.0;
    oldColumn.minWidth = 120.0;
    oldColumn.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;

    NSTableColumn *newColumn = [[NSTableColumn alloc] initWithIdentifier:@"new"];
    newColumn.title = @"New Name";
    newColumn.width = 300.0;
    newColumn.minWidth = 140.0;
    newColumn.resizingMask = NSTableColumnUserResizingMask;

    NSTableColumn *statusColumn = [[NSTableColumn alloc] initWithIdentifier:@"status"];
    statusColumn.title = @"Status";
    statusColumn.width = 110.0;
    statusColumn.minWidth = 90.0;
    statusColumn.resizingMask = NSTableColumnUserResizingMask;

    [tableView addTableColumn:oldColumn];
    [tableView addTableColumn:newColumn];
    [tableView addTableColumn:statusColumn];
    scrollView.documentView = tableView;

    NSTextField *statusLabel = [NSTextField labelWithString:@""];
    statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    statusLabel.font = [NSFont systemFontOfSize:11.0];
    statusLabel.textColor = [NSColor secondaryLabelColor];

    NSButton *applyButton = [NSButton buttonWithTitle:@"Apply"
                                               target:self
                                               action:@selector(applyAction:)];
    applyButton.translatesAutoresizingMaskIntoConstraints = NO;
    applyButton.bezelStyle = NSBezelStyleRounded;

    NSButton *closeButton = [NSButton buttonWithTitle:@"Close"
                                               target:self
                                               action:@selector(closeAction:)];
    closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    closeButton.bezelStyle = NSBezelStyleRounded;
    closeButton.keyEquivalent = @"\033";

    NSView *findContainer = [self inputContainerForField:findField];
    NSView *replaceContainer = [self inputContainerForField:replaceField];
    NSView *startContainer = [self inputContainerForField:startField];
    NSView *padContainer = [self inputContainerForField:padField];

    [content addSubview:modePopup];
    [content addSubview:caseLabel];
    [content addSubview:casePopup];
    [content addSubview:findLabel];
    [content addSubview:findContainer];
    [content addSubview:replaceLabel];
    [content addSubview:replaceContainer];
    [content addSubview:startLabel];
    [content addSubview:startContainer];
    [content addSubview:padLabel];
    [content addSubview:padContainer];
    [content addSubview:hintLabel];
    [content addSubview:scrollView];
    [content addSubview:statusLabel];
    [content addSubview:applyButton];
    [content addSubview:closeButton];

    [NSLayoutConstraint activateConstraints:@[
        [modePopup.topAnchor constraintEqualToAnchor:content.topAnchor constant:12.0],
        [modePopup.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [modePopup.widthAnchor constraintEqualToConstant:180.0],

        [casePopup.centerYAnchor constraintEqualToAnchor:modePopup.centerYAnchor],
        [casePopup.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [casePopup.widthAnchor constraintEqualToConstant:150.0],

        [caseLabel.centerYAnchor constraintEqualToAnchor:casePopup.centerYAnchor],
        [caseLabel.trailingAnchor constraintEqualToAnchor:casePopup.leadingAnchor constant:-6.0],
        [caseLabel.widthAnchor constraintEqualToConstant:44.0],

        [findContainer.topAnchor constraintEqualToAnchor:modePopup.bottomAnchor constant:12.0],
        [findContainer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:88.0],
        [findContainer.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [findContainer.heightAnchor constraintEqualToConstant:26.0],
        [findLabel.centerYAnchor constraintEqualToAnchor:findContainer.centerYAnchor],
        [findLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [findLabel.widthAnchor constraintEqualToConstant:70.0],

        [replaceContainer.topAnchor constraintEqualToAnchor:findContainer.bottomAnchor constant:10.0],
        [replaceContainer.leadingAnchor constraintEqualToAnchor:findContainer.leadingAnchor],
        [replaceContainer.trailingAnchor constraintEqualToAnchor:findContainer.trailingAnchor],
        [replaceContainer.heightAnchor constraintEqualToConstant:26.0],
        [replaceLabel.centerYAnchor constraintEqualToAnchor:replaceContainer.centerYAnchor],
        [replaceLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [replaceLabel.widthAnchor constraintEqualToConstant:70.0],

        [startContainer.topAnchor constraintEqualToAnchor:replaceContainer.bottomAnchor constant:12.0],
        [startContainer.leadingAnchor constraintEqualToAnchor:findContainer.leadingAnchor],
        [startContainer.widthAnchor constraintEqualToConstant:54.0],
        [startContainer.heightAnchor constraintEqualToConstant:26.0],
        [startLabel.centerYAnchor constraintEqualToAnchor:startContainer.centerYAnchor],
        [startLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [startLabel.widthAnchor constraintEqualToConstant:70.0],

        [padLabel.centerYAnchor constraintEqualToAnchor:startContainer.centerYAnchor],
        [padLabel.leadingAnchor constraintEqualToAnchor:startContainer.trailingAnchor constant:16.0],
        [padLabel.widthAnchor constraintEqualToConstant:36.0],
        [padContainer.centerYAnchor constraintEqualToAnchor:startContainer.centerYAnchor],
        [padContainer.leadingAnchor constraintEqualToAnchor:padLabel.trailingAnchor constant:6.0],
        [padContainer.widthAnchor constraintEqualToConstant:54.0],
        [padContainer.heightAnchor constraintEqualToConstant:26.0],

        [hintLabel.centerYAnchor constraintEqualToAnchor:startContainer.centerYAnchor],
        [hintLabel.leadingAnchor constraintEqualToAnchor:padContainer.trailingAnchor constant:16.0],
        [hintLabel.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-12.0],

        [scrollView.topAnchor constraintEqualToAnchor:startContainer.bottomAnchor constant:12.0],
        [scrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [scrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [scrollView.bottomAnchor constraintEqualToAnchor:statusLabel.topAnchor constant:-8.0],

        [statusLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [statusLabel.centerYAnchor constraintEqualToAnchor:applyButton.centerYAnchor],
        [statusLabel.trailingAnchor constraintEqualToAnchor:applyButton.leadingAnchor constant:-8.0],

        [closeButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [closeButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12.0],
        [closeButton.widthAnchor constraintGreaterThanOrEqualToConstant:80.0],

        [applyButton.trailingAnchor constraintEqualToAnchor:closeButton.leadingAnchor constant:-8.0],
        [applyButton.centerYAnchor constraintEqualToAnchor:closeButton.centerYAnchor],
        [applyButton.widthAnchor constraintGreaterThanOrEqualToConstant:80.0],
    ]];

    self.panel = panel;
    self.modePopup = modePopup;
    self.casePopup = casePopup;
    self.findLabel = findLabel;
    self.findField = findField;
    self.replaceLabel = replaceLabel;
    self.replaceField = replaceField;
    self.replaceContainer = replaceContainer;
    self.startLabel = startLabel;
    self.startField = startField;
    self.padLabel = padLabel;
    self.padField = padField;
    self.caseLabel = caseLabel;
    self.hintLabel = hintLabel;
    self.scrollView = scrollView;
    self.tableView = tableView;
    self.statusLabel = statusLabel;
    self.applyButton = applyButton;
    self.closeButton = closeButton;

    [self updateFieldAppearance];
    [self updateControlsEnabled];
    [self applyTheme];
}

- (void)applyTheme
{
    if (self.panel == nil) {
        return;
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSFont *uiFont = [ThemeManager uiFont];
    NSFont *smallFont = [ThemeManager uiSmallFont];
    self.panel.appearance = [NSAppearance appearanceNamed:theme.isDark
        ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    self.panel.backgroundColor = theme.windowBg;
    NSView *content = self.panel.contentView;
    content.wantsLayer = YES;
    content.layer.backgroundColor = theme.windowBg.CGColor;

    NSArray<NSTextField *> *labels = @[
        self.findLabel, self.replaceLabel, self.startLabel, self.padLabel, self.caseLabel
    ];
    for (NSTextField *label in labels) {
        label.font = uiFont;
        label.textColor = theme.textPrimary;
    }
    NSArray<NSTextField *> *fields = @[
        self.findField, self.replaceField, self.startField, self.padField
    ];
    for (NSTextField *field in fields) {
        field.font = uiFont;
        field.bordered = NO;
        field.bezeled = NO;
        field.drawsBackground = NO;
        field.backgroundColor = NSColor.clearColor;
        field.textColor = theme.textPrimary;
        field.focusRingType = NSFocusRingTypeNone;
    }
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    for (NSView *container in self.inputContainers) {
        container.wantsLayer = YES;
        container.layer.backgroundColor = theme.filterInputBg.CGColor;
        container.layer.borderColor = theme.hairline.CGColor;
        container.layer.borderWidth = 1.0;
        container.layer.cornerRadius = radius;
    }
    self.modePopup.font = smallFont;
    self.modePopup.contentTintColor = theme.textPrimary;
    self.casePopup.font = smallFont;
    self.casePopup.contentTintColor = theme.textPrimary;
    self.hintLabel.font = smallFont;
    self.hintLabel.textColor = theme.textSecondary;
    self.statusLabel.font = smallFont;
    self.statusLabel.textColor = theme.textSecondary;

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

    NSArray<NSButton *> *buttons = @[self.applyButton, self.closeButton];
    for (NSButton *button in buttons) {
        NSAttributedString *existing = button.attributedTitle;
        NSString *title = existing.length > 0 ? existing.string : button.title;
        button.bordered = NO;
        button.wantsLayer = YES;
        button.font = smallFont;
        button.attributedTitle = [[NSAttributedString alloc] initWithString:title ?: @"" attributes:@{
            NSFontAttributeName: smallFont,
            NSForegroundColorAttributeName: theme.textPrimary
        }];
        button.contentTintColor = theme.accent;
        button.layer.backgroundColor = theme.paneActiveBg.CGColor;
        button.layer.borderColor = theme.hairline.CGColor;
        button.layer.borderWidth = 1.0;
        button.layer.cornerRadius = 3.0;
    }
    [self.tableView reloadData];
    [content setNeedsDisplay:YES];
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    [self applyTheme];
}

- (void)showForDirectory:(NSString *)directory names:(NSArray<NSString *> *)names
{
    if (self.applying) {
        [self.panel makeKeyAndOrderFront:nil];
        return;
    }
    self.directory = [[directory stringByExpandingTildeInPath] stringByStandardizingPath];
    self.oldNames = [names copy];
    self.renamedNames = [NSMutableArray arrayWithCapacity:self.oldNames.count];
    self.statuses = [NSMutableArray arrayWithCapacity:self.oldNames.count];
    for (NSString *name in self.oldNames) {
        [self.renamedNames addObject:name];
        [self.statuses addObject:@(HYKL_BATCH_STATUS_UNCHANGED)];
    }
    self.planError = nil;
    self.planValid = NO;
    self.applying = NO;
    [self.modePopup selectItemAtIndex:0];
    [self.casePopup selectItemAtIndex:0];
    self.findField.stringValue = @"";
    self.replaceField.stringValue = @"";
    self.startField.stringValue = @"1";
    self.padField.stringValue = @"0";
    self.panel.title = [NSString stringWithFormat:@"Batch Rename \u2014 %lu items",
                                                  (unsigned long)self.oldNames.count];
    [self updateFieldAppearance];
    [self updateControlsEnabled];
    [self recomputePlan];
    [self.panel makeKeyAndOrderFront:nil];
    [self.panel makeFirstResponder:self.findField];
    [self.findField selectText:nil];
}

- (void)closePanel
{
    if (self.panel.isVisible) {
        [self.panel performClose:nil];
    }
}

- (void)windowWillClose:(NSNotification *)notification
{
    (void)notification;
    if (self.applying && self.applyControlInitialized && self.applyControl != NULL) {
        hykl_op_control_cancel(self.applyControl);
    }
    if ([self.delegate respondsToSelector:@selector(batchRenameControllerDidClose:)]) {
        [self.delegate batchRenameControllerDidClose:self];
    }
}

- (void)modeChanged:(id)sender
{
    (void)sender;
    [self updateFieldAppearance];
    [self recomputePlan];
}

- (void)caseChanged:(id)sender
{
    (void)sender;
    [self recomputePlan];
}

- (void)controlTextDidChange:(NSNotification *)notification
{
    if (notification.object == self.findField || notification.object == self.replaceField
        || notification.object == self.startField || notification.object == self.padField) {
        [self recomputePlan];
    }
}

- (void)updateFieldAppearance
{
    NSInteger mode = self.modePopup.indexOfSelectedItem;
    if (mode == HYKL_BATCH_MODE_FIND_REPLACE) {
        self.findLabel.stringValue = @"Find:";
        self.findField.placeholderString = @"Text to find";
        self.replaceLabel.stringValue = @"Replace:";
        self.replaceField.placeholderString = @"Replacement";
        self.replaceLabel.hidden = NO;
        self.replaceField.hidden = NO;
        self.replaceContainer.hidden = NO;
    } else if (mode == HYKL_BATCH_MODE_REGEX) {
        self.findLabel.stringValue = @"Pattern:";
        self.findField.placeholderString = @"POSIX ERE pattern";
        self.replaceLabel.stringValue = @"Replace:";
        self.replaceField.placeholderString = @"Replacement (&, \\1)";
        self.replaceLabel.hidden = NO;
        self.replaceField.hidden = NO;
        self.replaceContainer.hidden = NO;
    } else {
        self.findLabel.stringValue = @"Template:";
        self.findField.placeholderString = @"{name}_{n:03d}.{ext}";
        self.replaceLabel.hidden = YES;
        self.replaceField.hidden = YES;
        self.replaceContainer.hidden = YES;
    }
}

- (void)updateControlsEnabled
{
    BOOL editing = !self.applying;
    self.modePopup.enabled = editing;
    self.casePopup.enabled = editing;
    self.findField.enabled = editing;
    self.replaceField.enabled = editing;
    self.startField.enabled = editing;
    self.padField.enabled = editing;
    self.applyButton.enabled = editing && self.planValid;
}

- (NSString *)statusTextForStatus:(HyklBatchRenameStatus)status
{
    switch (status) {
        case HYKL_BATCH_STATUS_OK:
            return @"OK";
        case HYKL_BATCH_STATUS_UNCHANGED:
            return @"Unchanged";
        case HYKL_BATCH_STATUS_INVALID:
            return @"Invalid";
        case HYKL_BATCH_STATUS_COLLISION:
            return @"Collision";
    }
    return @"Unknown";
}

- (void)recomputePlan
{
    NSUInteger count = self.oldNames.count;
    self.planError = nil;
    [self.renamedNames removeAllObjects];
    [self.statuses removeAllObjects];
    for (NSString *name in self.oldNames) {
        [self.renamedNames addObject:name];
        [self.statuses addObject:@(HYKL_BATCH_STATUS_UNCHANGED)];
    }
    self.planValid = NO;
    if (count == 0 || self.directory.length == 0) {
        self.statusLabel.stringValue = count == 0 ? @"No items selected" : @"No directory";
        [self.tableView reloadData];
        [self updateControlsEnabled];
        return;
    }

    HyklBatchRenameOptions options;
    memset(&options, 0, sizeof(options));
    NSInteger mode = self.modePopup.indexOfSelectedItem;
    options.mode = mode == 1 ? HYKL_BATCH_MODE_REGEX
                             : (mode == 2 ? HYKL_BATCH_MODE_TEMPLATE
                                          : HYKL_BATCH_MODE_FIND_REPLACE);
    NSInteger caseIndex = self.casePopup.indexOfSelectedItem;
    options.case_mode = caseIndex == 1 ? HYKL_CASE_LOWER
                                       : (caseIndex == 2 ? HYKL_CASE_UPPER
                                                         : HYKL_CASE_KEEP);
    options.start_index = self.startField.integerValue > 0
        ? (unsigned int)self.startField.integerValue
        : 1u;
    NSInteger pad = self.padField.integerValue;
    options.pad = pad > 0 ? (unsigned int)MIN(pad, 9) : 0u;

    NSString *primary = self.findField.stringValue ?: @"";
    NSString *replacement = self.replaceField.stringValue ?: @"";
    if (options.mode == HYKL_BATCH_MODE_TEMPLATE) {
        options.template_str = primary.UTF8String;
    } else {
        options.find = primary.UTF8String;
        options.replace = replacement.UTF8String;
    }

    const char **oldC = calloc(count, sizeof(char *));
    char **newC = calloc(count, sizeof(char *));
    HyklBatchRenameStatus *statusC = calloc(count, sizeof(HyklBatchRenameStatus));
    if (oldC == NULL || newC == NULL || statusC == NULL) {
        free(oldC);
        free(newC);
        free(statusC);
        self.planError = @"Out of memory";
        self.statusLabel.stringValue = self.planError;
        [self.tableView reloadData];
        [self updateControlsEnabled];
        return;
    }
    for (NSUInteger i = 0; i < count; i++) {
        oldC[i] = self.oldNames[i].UTF8String;
    }
    int rc = hykl_batch_rename_plan(self.directory.fileSystemRepresentation,
                                       oldC, count, &options, newC, statusC);
    NSUInteger okCount = 0;
    NSUInteger invalidCount = 0;
    NSUInteger collisionCount = 0;
    for (NSUInteger i = 0; i < count; i++) {
        if (rc == 0 && newC[i] != NULL) {
            NSString *converted = [NSString stringWithUTF8String:newC[i]];
            self.renamedNames[i] = converted != nil ? converted : self.oldNames[i];
            self.statuses[i] = @(statusC[i]);
            if (statusC[i] == HYKL_BATCH_STATUS_OK) {
                okCount++;
            } else if (statusC[i] == HYKL_BATCH_STATUS_INVALID) {
                invalidCount++;
            } else if (statusC[i] == HYKL_BATCH_STATUS_COLLISION) {
                collisionCount++;
            }
        } else {
            self.statuses[i] = @(HYKL_BATCH_STATUS_INVALID);
            invalidCount++;
        }
    }
    if (rc == 0) {
        hykl_batch_rename_plan_free(newC, count);
    }
    free(oldC);
    free(newC);
    free(statusC);

    if (rc != 0) {
        self.planError = rc == -EINVAL ? @"Invalid pattern" : @"Unable to build rename plan";
        self.planValid = NO;
        self.statusLabel.stringValue = self.planError;
    } else if (okCount == 0) {
        self.planValid = NO;
        if (invalidCount > 0 || collisionCount > 0) {
            self.statusLabel.stringValue = [NSString stringWithFormat:@"%lu invalid, %lu collisions \u2014 apply disabled",
                                                                      (unsigned long)invalidCount,
                                                                      (unsigned long)collisionCount];
        } else {
            self.statusLabel.stringValue = @"No changes";
        }
    } else {
        self.planValid = invalidCount == 0 && collisionCount == 0;
        self.statusLabel.stringValue = [NSString stringWithFormat:@"%lu changes, %lu invalid, %lu collisions",
                                                                  (unsigned long)okCount,
                                                                  (unsigned long)invalidCount,
                                                                  (unsigned long)collisionCount];
    }
    [self.tableView reloadData];
    [self updateControlsEnabled];
}

#pragma mark - Apply

- (void)applyAction:(id)sender
{
    (void)sender;
    if (self.applying || !self.planValid) {
        return;
    }
    HyklOpControl *ctrl = malloc(sizeof(HyklOpControl));
    if (ctrl == NULL) {
        [self showErrorAlertWithMessage:@"Out of memory"];
        return;
    }
    if (hykl_op_control_init(ctrl) != 0) {
        free(ctrl);
        [self showErrorAlertWithMessage:@"Unable to start rename"];
        return;
    }
    self.applyControl = ctrl;
    self.applyControlInitialized = YES;
    self.applying = YES;
    self.statusLabel.stringValue = @"Applying\u2026";
    [self updateControlsEnabled];

    NSString *directory = self.directory;
    NSArray<NSString *> *oldNames = [self.oldNames copy];
    NSArray<NSString *> *renamedNames = [self.renamedNames copy];
    __weak BatchRenameController *weakSelf = self;
    dispatch_async(self.applyQueue, ^{
        size_t count = oldNames.count;
        const char **oldC = calloc(count, sizeof(char *));
        const char **newC = calloc(count, sizeof(char *));
        int rc = -ENOMEM;
        if (oldC != NULL && newC != NULL) {
            for (size_t i = 0; i < count; i++) {
                oldC[i] = oldNames[i].UTF8String;
                newC[i] = renamedNames[i].UTF8String;
            }
            rc = hykl_batch_rename_apply(directory.fileSystemRepresentation,
                                            oldC, newC, count, ctrl, NULL, NULL);
        }
        free(oldC);
        free(newC);
        dispatch_async(dispatch_get_main_queue(), ^{
            BatchRenameController *strong = weakSelf;
            if (strong == nil) {
                if (ctrl != NULL) {
                    hykl_op_control_destroy(ctrl);
                    free(ctrl);
                }
                return;
            }
            [strong finishApplyWithResult:rc];
        });
    });
}

- (void)finishApplyWithResult:(int)rc
{
    if (self.applyControlInitialized && self.applyControl != NULL) {
        hykl_op_control_destroy(self.applyControl);
        free(self.applyControl);
    }
    self.applyControl = NULL;
    self.applyControlInitialized = NO;
    self.applying = NO;
    [self updateControlsEnabled];

    if (rc == 0) {
        NSDictionary *userInfo = @{ HyklAffectedDirectoriesKey: @[self.directory] };
        [[NSNotificationCenter defaultCenter] postNotificationName:HyklFileOperationsDidFinishNotification
                                                            object:nil
                                                          userInfo:userInfo];
        self.statusLabel.stringValue = @"Renamed";
        [self closePanel];
        return;
    }
    if (rc == -ECANCELED) {
        self.statusLabel.stringValue = @"Cancelled";
        [self recomputePlan];
        return;
    }
    NSString *message = [NSString stringWithFormat:@"Batch rename failed: %s", strerror(-rc)];
    self.statusLabel.stringValue = message;
    [self showErrorAlertWithMessage:message];
    [self recomputePlan];
}

- (void)showErrorAlertWithMessage:(NSString *)message
{
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Batch Rename Failed";
    alert.informativeText = message ?: @"";
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
    [self.panel makeKeyAndOrderFront:nil];
}

#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    (void)tableView;
    return (NSInteger)self.oldNames.count;
}

- (NSTableCellView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(NSTableColumn *)tableColumn
                           row:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.oldNames.count) {
        return nil;
    }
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
        [cell addSubview:field];
        cell.textField = field;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4.0],
            [field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4.0],
            [field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    HyklBatchRenameStatus status = (HyklBatchRenameStatus)self.statuses[(NSUInteger)row].integerValue;
    NSString *oldName = self.oldNames[(NSUInteger)row];
    NSString *newName = self.renamedNames[(NSUInteger)row];
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    cell.textField.font = [ThemeManager uiFont];
    if ([identifier isEqualToString:@"old"]) {
        cell.textField.stringValue = oldName;
        cell.textField.textColor = theme.textPrimary;
    } else if ([identifier isEqualToString:@"new"]) {
        cell.textField.stringValue = newName;
        cell.textField.textColor = (status == HYKL_BATCH_STATUS_INVALID
                                    || status == HYKL_BATCH_STATUS_COLLISION)
            ? theme.diffOldFg
            : (status == HYKL_BATCH_STATUS_OK ? theme.diffNewFg : theme.textSecondary);
    } else if ([identifier isEqualToString:@"status"]) {
        cell.textField.stringValue = [self statusTextForStatus:status];
        cell.textField.textColor = (status == HYKL_BATCH_STATUS_INVALID
                                    || status == HYKL_BATCH_STATUS_COLLISION)
            ? theme.diffOldFg
            : (status == HYKL_BATCH_STATUS_OK ? theme.diffNewFg : theme.textSecondary);
    }
    return cell;
}

- (void)closeAction:(id)sender
{
    (void)sender;
    [self closePanel];
}

@end
