#import "SettingsController.h"

#import "ThemeManager.h"

#import <math.h>

static NSString *HexFromColorForSettings(NSColor *color);

static NSArray<NSString *> *SettingsTokens(void)
{
    return @[@"bg_primary", @"bg_secondary", @"bg_active_pane", @"text_primary",
             @"text_muted", @"accent", @"selection_bg", @"separator"];
}

static NSArray<NSString *> *SettingsLabels(void)
{
    return @[@"Background", @"Surface", @"Active Pane", @"Text", @"Muted",
             @"Accent", @"Selection", @"Separator"];
}

@interface SettingsController () <NSWindowDelegate, NSTextFieldDelegate>
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSColorWell *> *colorWells;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSTextField *> *hexFields;
@property (nonatomic, strong) NSMutableArray<NSTextField *> *pinFields;
@property (nonatomic, strong) NSPopUpButton *presetPopup;
@property (nonatomic, strong) NSSegmentedControl *cornerSegments;
@property (nonatomic, strong) NSSegmentedControl *densitySegments;
@property (nonatomic, strong) NSSegmentedControl *typeSegments;
@property (nonatomic, strong) NSButton *borderlessCheckbox;
@end

@implementation SettingsController

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _colorWells = [NSMutableDictionary dictionary];
        _hexFields = [NSMutableDictionary dictionary];
        _pinFields = [NSMutableArray arrayWithCapacity:9];
    }
    return self;
}

- (void)buildPanelIfNeeded
{
    if (self.panel != nil) {
        return;
    }
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 660.0, 670.0)
                                                styleMask:NSWindowStyleMaskTitled
                                                          | NSWindowStyleMaskClosable
                                                          | NSWindowStyleMaskUtilityWindow
                                                          | NSWindowStyleMaskResizable
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.title = @"Hykl Settings";
    panel.releasedWhenClosed = NO;
    panel.delegate = self;
    panel.minSize = NSMakeSize(600.0, 540.0);

    NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
    panel.contentView = content;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    NSView *document = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 610, 900)];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = document;
    [content addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10.0],
        [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-10.0],
        [scroll.topAnchor constraintEqualToAnchor:content.topAnchor constant:10.0],
        [scroll.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-10.0],
        [document.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor],
        [document.heightAnchor constraintGreaterThanOrEqualToConstant:900.0],
    ]];

    NSTextField *presetLabel = [NSTextField labelWithString:@"Theme Preset"];
    presetLabel.frame = NSMakeRect(12, 852, 130, 24);
    presetLabel.font = [NSFont boldSystemFontOfSize:12.0];
    [document addSubview:presetLabel];
    NSPopUpButton *preset = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 849, 240, 28)
                                                       pullsDown:NO];
    NSArray<NSString *> *titles = @[@"System", @"Carbon", @"Nord", @"Gruvbox", @"Paper", @"Custom"];
    NSArray<NSString *> *keys = @[@"system", @"carbon", @"nord", @"gruvbox", @"paper", @"custom"];
    for (NSUInteger i = 0; i < titles.count; i++) {
        [preset addItemWithTitle:titles[i]];
        preset.lastItem.representedObject = keys[i];
    }
    preset.target = self;
    preset.action = @selector(presetChanged:);
    [document addSubview:preset];
    self.presetPopup = preset;

    NSTextField *colorsHeader = [NSTextField labelWithString:@"Palette"];
    colorsHeader.frame = NSMakeRect(12, 813, 130, 24);
    colorsHeader.font = [NSFont boldSystemFontOfSize:12.0];
    [document addSubview:colorsHeader];
    NSArray<NSString *> *tokens = SettingsTokens();
    NSArray<NSString *> *labels = SettingsLabels();
    for (NSUInteger i = 0; i < tokens.count; i++) {
        CGFloat y = 779.0 - (CGFloat)i * 36.0;
        NSTextField *label = [NSTextField labelWithString:labels[i]];
        label.frame = NSMakeRect(12, y, 132, 25);
        [document addSubview:label];
        NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(150, y - 1, 42, 27)];
        well.tag = (NSInteger)i;
        well.target = self;
        well.action = @selector(colorWellChanged:);
        [document addSubview:well];
        self.colorWells[tokens[i]] = well;
        NSTextField *hex = [[NSTextField alloc] initWithFrame:NSMakeRect(204, y, 110, 24)];
        hex.font = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightRegular];
        hex.delegate = self;
        hex.identifier = tokens[i];
        hex.target = self;
        hex.action = @selector(hexFieldAction:);
        [document addSubview:hex];
        self.hexFields[tokens[i]] = hex;
    }

    NSTextField *geometryHeader = [NSTextField labelWithString:@"Geometry & Typography"];
    geometryHeader.frame = NSMakeRect(340, 813, 240, 24);
    geometryHeader.font = [NSFont boldSystemFontOfSize:12.0];
    [document addSubview:geometryHeader];

    NSTextField *cornerLabel = [NSTextField labelWithString:@"Corners"];
    cornerLabel.frame = NSMakeRect(340, 779, 86, 24);
    [document addSubview:cornerLabel];
    NSSegmentedControl *corners = [NSSegmentedControl segmentedControlWithLabels:@[@"Square 0px", @"Subtle 4px", @"macOS 8px"]
                                                                           trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                                 target:self
                                                                                 action:@selector(cornersChanged:)];
    corners.frame = NSMakeRect(430, 776, 200, 28);
    [document addSubview:corners];
    self.cornerSegments = corners;

    NSTextField *densityLabel = [NSTextField labelWithString:@"Density"];
    densityLabel.frame = NSMakeRect(340, 737, 86, 24);
    [document addSubview:densityLabel];
    NSSegmentedControl *density = [NSSegmentedControl segmentedControlWithLabels:@[@"Compact", @"Balanced", @"Comfortable"]
                                                                           trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                                 target:self
                                                                                 action:@selector(densityChanged:)];
    density.frame = NSMakeRect(430, 734, 200, 28);
    [document addSubview:density];
    self.densitySegments = density;

    NSTextField *typeLabel = [NSTextField labelWithString:@"Typography"];
    typeLabel.frame = NSMakeRect(340, 695, 86, 24);
    [document addSubview:typeLabel];
    NSSegmentedControl *type = [NSSegmentedControl segmentedControlWithLabels:@[@"System", @"Mono"]
                                                                         trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                               target:self
                                                                               action:@selector(typographyChanged:)];
    type.frame = NSMakeRect(430, 692, 200, 28);
    [document addSubview:type];
    self.typeSegments = type;

    NSButton *borderless = [NSButton checkboxWithTitle:@"Borderless outer window (0px frame)"
                                                  target:self
                                                  action:@selector(borderlessChanged:)];
    borderless.frame = NSMakeRect(340, 646, 290, 24);
    [document addSubview:borderless];
    self.borderlessCheckbox = borderless;
    NSTextField *borderlessNote = [NSTextField labelWithString:@"Uses NSWindowStyleMaskBorderless; tiling WMs may need a rule."];
    borderlessNote.frame = NSMakeRect(340, 621, 300, 32);
    borderlessNote.font = [NSFont systemFontOfSize:10.0];
    borderlessNote.textColor = [NSColor secondaryLabelColor];
    borderlessNote.lineBreakMode = NSLineBreakByWordWrapping;
    [document addSubview:borderlessNote];

    NSTextField *pinsHeader = [NSTextField labelWithString:@"Pinned Directories 1–9"];
    pinsHeader.frame = NSMakeRect(12, 466, 240, 24);
    pinsHeader.font = [NSFont boldSystemFontOfSize:12.0];
    [document addSubview:pinsHeader];
    for (NSUInteger i = 0; i < 9; i++) {
        NSUInteger column = i < 5 ? 0 : 1;
        NSUInteger row = i < 5 ? i : i - 5;
        CGFloat x = column == 0 ? 12.0 : 330.0;
        CGFloat y = 428.0 - (CGFloat)row * 38.0;
        NSTextField *number = [NSTextField labelWithString:[NSString stringWithFormat:@"%lu", (unsigned long)(i + 1)]];
        number.frame = NSMakeRect(x, y, 22, 24);
        [document addSubview:number];
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(x + 28, y, 270, 24)];
        field.tag = (NSInteger)i;
        field.target = self;
        field.action = @selector(pinFieldAction:);
        field.delegate = self;
        field.placeholderString = @"(empty)";
        [document addSubview:field];
        [self.pinFields addObject:field];
    }

    NSButton *reset = [NSButton buttonWithTitle:@"Reset Defaults" target:self action:@selector(resetAction:)];
    reset.frame = NSMakeRect(12, 22, 140, 30);
    reset.bezelStyle = NSBezelStyleRounded;
    [document addSubview:reset];

    self.panel = panel;
    [self refreshControls];
}

- (void)showSettings
{
    [self buildPanelIfNeeded];
    [self refreshControls];
    [self.panel center];
    [self.panel makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)refreshControls
{
    HyklThemeManager *theme = [HyklThemeManager shared];
    for (NSMenuItem *item in self.presetPopup.itemArray) {
        if ([item.representedObject isEqualToString:theme.presetName]) {
            [self.presetPopup selectItem:item];
            break;
        }
    }
    for (NSString *token in SettingsTokens()) {
        NSColor *color = [theme colorForToken:token];
        self.colorWells[token].color = color;
        self.hexFields[token].stringValue = [theme hexForColorToken:token] ?: @"#000000";
    }
    self.cornerSegments.selectedSegment = theme.cornerRadius <= 1.0 ? 0
        : (theme.cornerRadius <= 5.0 ? 1 : 2);
    self.densitySegments.selectedSegment = theme.rowHeight < 24.0 ? 0
        : (theme.rowHeight < 28.0 ? 1 : 2);
    self.typeSegments.selectedSegment = theme.monoUI ? 1 : 0;
    self.borderlessCheckbox.state = theme.borderlessWindow ? NSControlStateValueOn : NSControlStateValueOff;
    for (NSUInteger i = 0; i < self.pinFields.count; i++) {
        self.pinFields[i].stringValue = [theme pinnedPathAtIndex:i];
    }
}

- (void)presetChanged:(NSPopUpButton *)sender
{
    NSString *preset = sender.selectedItem.representedObject;
    if (preset.length > 0) {
        [[HyklThemeManager shared] applyPreset:preset];
        [self refreshControls];
    }
}

- (void)colorWellChanged:(NSColorWell *)sender
{
    NSInteger index = sender.tag;
    if (index < 0 || (NSUInteger)index >= SettingsTokens().count) {
        return;
    }
    NSString *token = SettingsTokens()[(NSUInteger)index];
    [[HyklThemeManager shared] setColorHex:HexFromColorForSettings(sender.color) forToken:token];
    [self refreshControls];
}

- (void)hexFieldAction:(NSTextField *)sender
{
    NSString *token = sender.identifier;
    [[HyklThemeManager shared] setColorHex:sender.stringValue forToken:token];
    [self refreshControls];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    if ([notification.object isKindOfClass:[NSTextField class]]) {
        NSTextField *field = notification.object;
        if (field.identifier.length > 0) {
            [self hexFieldAction:field];
        } else if (field.tag >= 0 && (NSUInteger)field.tag < self.pinFields.count) {
            [self pinFieldAction:field];
        }
    }
}

- (void)cornersChanged:(NSSegmentedControl *)sender
{
    CGFloat radius = sender.selectedSegment == 0 ? 0.0 : (sender.selectedSegment == 1 ? 4.0 : 8.0);
    [HyklThemeManager.shared setCornerRadius:radius];
}

- (void)densityChanged:(NSSegmentedControl *)sender
{
    CGFloat height = sender.selectedSegment == 0 ? 22.0 : (sender.selectedSegment == 1 ? 26.0 : 30.0);
    [HyklThemeManager.shared setRowHeight:height];
}

- (void)typographyChanged:(NSSegmentedControl *)sender
{
    [HyklThemeManager.shared setMonoUI:(sender.selectedSegment == 1)];
}

- (void)borderlessChanged:(NSButton *)sender
{
    [HyklThemeManager.shared setBorderlessWindow:(sender.state == NSControlStateValueOn)];
}

- (void)pinFieldAction:(NSTextField *)sender
{
    if (sender.tag >= 0 && (NSUInteger)sender.tag < 9) {
        [HyklThemeManager.shared setPinnedPath:sender.stringValue atIndex:(NSUInteger)sender.tag];
    }
}

- (void)resetAction:(id)sender
{
    (void)sender;
    [HyklThemeManager.shared resetDefaults];
    [self refreshControls];
}

- (void)windowWillClose:(NSNotification *)notification
{
    (void)notification;
}

@end

static NSString *HexFromColorForSettings(NSColor *color)
{
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (rgb == nil) {
        return @"#000000";
    }
    unsigned red = (unsigned)lrint(rgb.redComponent * 255.0);
    unsigned green = (unsigned)lrint(rgb.greenComponent * 255.0);
    unsigned blue = (unsigned)lrint(rgb.blueComponent * 255.0);
    return [NSString stringWithFormat:@"#%02X%02X%02X", red, green, blue];
}
