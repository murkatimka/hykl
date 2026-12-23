#import "SettingsController.h"

#import "KeybindingsManager.h"
#import "ThemeManager.h"

@interface HyklThemeOptionView : NSControl
@property (nonatomic, strong) HyklTheme *theme;
@property (nonatomic, assign) BOOL selected;
- (instancetype)initWithTheme:(HyklTheme *)theme target:(id)target action:(SEL)action;
@end

@implementation HyklThemeOptionView

- (instancetype)initWithTheme:(HyklTheme *)theme target:(id)target action:(SEL)action
{
    self = [super initWithFrame:NSZeroRect];
    if (self != nil) {
        _theme = theme;
        self.target = target;
        self.action = action;
        self.enabled = YES;
    }
    return self;
}

- (BOOL)isFlipped
{
    return YES;
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)setSelected:(BOOL)selected
{
    if (_selected != selected) {
        _selected = selected;
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    HyklTheme *theme = self.theme;
    HyklTheme *current = ThemeManager.sharedManager.currentTheme;
    NSRect bounds = NSInsetRect(self.bounds, 1.0, 1.0);
    NSBezierPath *background = [NSBezierPath bezierPathWithRoundedRect:bounds
                                                               xRadius:4.0
                                                               yRadius:4.0];
    [theme.paneActiveBg setFill];
    [background fill];
    [background setLineWidth:self.selected ? 2.0 : 1.0];
    [(self.selected ? current.accent : current.hairline) setStroke];
    [background stroke];

    NSString *kind = theme.isDark ? @"Dark" : @"Light";
    NSDictionary<NSAttributedStringKey, id> *kindAttributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10.0 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: theme.textMuted
    };
    NSSize kindSize = [kind sizeWithAttributes:kindAttributes];
    CGFloat width = NSWidth(self.bounds);
    [kind drawAtPoint:NSMakePoint(width - 12.0 - kindSize.width, 12.0)
       withAttributes:kindAttributes];

    NSDictionary<NSAttributedStringKey, id> *titleAttributes = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: theme.textPrimary
    };
    NSRect titleRect = NSMakeRect(12.0, 9.0, width - 24.0 - kindSize.width - 8.0, 17.0);
    [theme.displayName drawInRect:titleRect withAttributes:titleAttributes];

    NSArray<NSColor *> *swatches = @[
        theme.paneActiveBg, theme.accent, theme.folderIconActive, theme.textPrimary
    ];
    CGFloat x = 12.0;
    for (NSColor *color in swatches) {
        NSRect swatchRect = NSMakeRect(x, 36.0, 18.0, 18.0);
        NSBezierPath *swatch = [NSBezierPath bezierPathWithRoundedRect:swatchRect
                                                               xRadius:3.0
                                                               yRadius:3.0];
        [color setFill];
        [swatch fill];
        [theme.hairline setStroke];
        [swatch setLineWidth:1.0];
        [swatch stroke];
        x += 23.0;
    }
}

- (void)mouseDown:(NSEvent *)event
{
    (void)event;
    if (self.action != NULL && self.target != nil) {
        [self sendAction:self.action to:self.target];
    }
}

@end

@interface HyklSettingsFlippedView : NSView
@end

@implementation HyklSettingsFlippedView
- (BOOL)isFlipped
{
    return YES;
}
@end

@interface HyklSettingsBackdropView : NSView
@property (nonatomic, weak, nullable) NSView *cardView;
@property (nonatomic, assign) CGFloat tintAlpha;
@property (nonatomic, copy, nullable) void (^mouseMovedHandler)(NSPoint pointInBackdrop);
@property (nonatomic, copy, nullable) void (^mouseExitedHandler)(void);
@property (nonatomic, copy, nullable) void (^dismissHandler)(void);
@property (nonatomic, strong, nullable) NSTrackingArea *trackingArea;
@end

@implementation HyklSettingsBackdropView

- (instancetype)initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self != nil) {
        self.wantsLayer = YES;
        _tintAlpha = 0.35;
        self.layer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:_tintAlpha].CGColor;
    }
    return self;
}

- (void)setTintAlpha:(CGFloat)tintAlpha
{
    _tintAlpha = tintAlpha;
    self.layer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:tintAlpha].CGColor;
}

- (void)updateTrackingAreas
{
    [super updateTrackingAreas];
    if (self.trackingArea != nil) {
        [self removeTrackingArea:self.trackingArea];
    }
    NSTrackingAreaOptions options = NSTrackingMouseMoved
                                  | NSTrackingMouseEnteredAndExited
                                  | NSTrackingActiveInKeyWindow
                                  | NSTrackingInVisibleRect;
    self.trackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                     options:options
                                                       owner:self
                                                    userInfo:nil];
    [self addTrackingArea:self.trackingArea];
}

- (void)notifyMouseLocation:(NSEvent *)event
{
    if (self.mouseMovedHandler == nil) {
        return;
    }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    self.mouseMovedHandler(point);
}

- (void)mouseMoved:(NSEvent *)event
{
    [self notifyMouseLocation:event];
}

- (void)mouseEntered:(NSEvent *)event
{
    [self notifyMouseLocation:event];
}

- (void)mouseExited:(NSEvent *)event
{
    (void)event;
    if (self.mouseExitedHandler != nil) {
        self.mouseExitedHandler();
    }
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.cardView != nil && NSPointInRect(point, self.cardView.frame)) {
        return;
    }
    if (self.dismissHandler != nil) {
        self.dismissHandler();
    }
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

@end

@interface HyklSettingsCardView : NSView
@end

@implementation HyklSettingsCardView
- (void)mouseDown:(NSEvent *)event
{
    (void)event;
}
@end

@interface HyklKeycapButton : NSButton
@property (nonatomic, copy) NSString *actionID;
@end

@implementation HyklKeycapButton
@end

@interface SettingsController () <NSTextFieldDelegate>
@property (nonatomic, weak, nullable) NSView *hostView;
@property (nonatomic, strong, nullable) HyklSettingsBackdropView *backdropView;
@property (nonatomic, strong, nullable) HyklSettingsCardView *cardView;
@property (nonatomic, strong, nullable) NSView *contentView;
@property (nonatomic, assign, readwrite, getter=isPresented) BOOL presented;
@property (nonatomic, assign) BOOL hasEnteredCard;
@property (nonatomic, strong) NSSegmentedControl *sectionControl;
@property (nonatomic, strong) NSView *appearanceSection;
@property (nonatomic, strong) NSView *generalSection;
@property (nonatomic, strong) NSView *pinnedSection;
@property (nonatomic, strong) NSView *shortcutsSection;
@property (nonatomic, strong) NSMutableDictionary<NSString *, HyklKeycapButton *> *shortcutKeycapButtons;
@property (nonatomic, copy, nullable) NSString *recordingAction;
@property (nonatomic, strong, nullable) id keyEventMonitor;
@property (nonatomic, strong) NSMutableArray<HyklThemeOptionView *> *themeOptions;
@property (nonatomic, strong) NSMutableArray<NSTextField *> *primaryLabels;
@property (nonatomic, strong) NSMutableArray<NSTextField *> *secondaryLabels;
@property (nonatomic, strong) NSMutableArray<NSTextField *> *inputFields;
@property (nonatomic, strong) NSMutableArray<NSButton *> *flatButtons;
@property (nonatomic, strong) NSMutableArray<NSTextField *> *pinFields;
@property (nonatomic, strong) NSSegmentedControl *cornerSegments;
@property (nonatomic, strong) NSSegmentedControl *densitySegments;
@property (nonatomic, strong) NSSegmentedControl *iconStyleSegments;
@property (nonatomic, strong) NSSegmentedControl *typeSegments;
@property (nonatomic, strong) NSButton *borderlessCheckbox;
@property (nonatomic, strong) NSTextField *terminalField;
@property (nonatomic, assign) NSInteger activePinIndex;

- (void)buildOverlayIfNeeded;
- (void)buildAppearanceSection;
- (void)buildGeneralSection;
- (void)buildPinnedSection;
- (void)buildShortcutsSection;
- (void)refreshControls;
- (void)refreshShortcutKeycaps;
- (void)keycapClicked:(HyklKeycapButton *)sender;
- (void)resetKeybindingsAction:(id)sender;
- (void)stopRecording;
- (void)handleRecordingEvent:(NSEvent *)event;
- (void)keybindingsDidChange:(NSNotification *)notification;
- (void)applyTheme;
- (void)updatePreviewAtPoint:(NSPoint)pointInBackdrop;
- (NSTextField *)labelWithString:(NSString *)string font:(NSFont *)font primary:(BOOL)primary;
- (NSTextField *)inputFieldWithPlaceholder:(NSString *)placeholder;
- (NSStackView *)formRowWithLabel:(NSString *)title control:(NSView *)control;
- (NSButton *)flatButtonWithTitle:(NSString *)title action:(SEL)action;
- (void)themeOptionClicked:(HyklThemeOptionView *)sender;
- (void)sectionChanged:(NSSegmentedControl *)sender;
- (void)cornersChanged:(NSSegmentedControl *)sender;
- (void)densityChanged:(NSSegmentedControl *)sender;
- (void)iconStyleChanged:(NSSegmentedControl *)sender;
- (void)typographyChanged:(NSSegmentedControl *)sender;
- (void)borderlessChanged:(NSButton *)sender;
- (void)terminalFieldAction:(NSTextField *)sender;
- (void)pinFieldAction:(NSTextField *)sender;
- (void)addPinAction:(id)sender;
- (void)removePinAction:(id)sender;
- (void)resetAction:(id)sender;
@end

@implementation SettingsController

- (instancetype)initWithHostView:(NSView *)hostView
{
    self = [super init];
    if (self != nil) {
        _hostView = hostView;
        _presented = NO;
        _themeOptions = [NSMutableArray array];
        _primaryLabels = [NSMutableArray array];
        _secondaryLabels = [NSMutableArray array];
        _inputFields = [NSMutableArray array];
        _flatButtons = [NSMutableArray array];
        _pinFields = [NSMutableArray arrayWithCapacity:9];
        _shortcutKeycapButtons = [NSMutableDictionary dictionary];
        _activePinIndex = 0;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:HyklThemeDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(keybindingsDidChange:)
                                                     name:HyklKeybindingsDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc
{
    if (self.keyEventMonitor != nil) {
        [NSEvent removeMonitor:self.keyEventMonitor];
        self.keyEventMonitor = nil;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSTextField *)labelWithString:(NSString *)string font:(NSFont *)font primary:(BOOL)primary
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSTextField *label = [NSTextField labelWithString:string];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = font;
    label.textColor = primary ? theme.textPrimary : theme.textSecondary;
    [(primary ? self.primaryLabels : self.secondaryLabels) addObject:label];
    return label;
}

- (NSTextField *)inputFieldWithPlaceholder:(NSString *)placeholder
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.placeholderString = placeholder;
    field.delegate = self;
    field.bezeled = NO;
    field.drawsBackground = YES;
    field.focusRingType = NSFocusRingTypeNone;
    field.font = [ThemeManager uiSmallFont];
    field.textColor = theme.textPrimary;
    field.backgroundColor = theme.filterInputBg;
    field.wantsLayer = YES;
    field.layer.borderColor = theme.hairline.CGColor;
    field.layer.borderWidth = 1.0;
    field.layer.cornerRadius = 3.0;
    [self.inputFields addObject:field];
    return field;
}

- (NSStackView *)formRowWithLabel:(NSString *)title control:(NSView *)control
{
    NSTextField *label = [self labelWithString:title font:[ThemeManager uiFont] primary:YES];
    [label.widthAnchor constraintEqualToConstant:120.0].active = YES;
    control.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *row = [[NSStackView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 12.0;
    [row addArrangedSubview:label];
    [row addArrangedSubview:control];
    return row;
}

- (NSButton *)flatButtonWithTitle:(NSString *)title action:(SEL)action
{
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bordered = NO;
    button.wantsLayer = YES;
    button.font = [ThemeManager uiSmallFont];
    [self.flatButtons addObject:button];
    return button;
}

- (void)buildOverlayIfNeeded
{
    if (self.backdropView != nil) {
        return;
    }
    NSView *host = self.hostView;
    if (host == nil) {
        return;
    }
    HyklSettingsBackdropView *backdrop =
        [[HyklSettingsBackdropView alloc] initWithFrame:NSZeroRect];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    backdrop.hidden = YES;
    self.backdropView = backdrop;
    __weak SettingsController *weakSelf = self;
    backdrop.mouseMovedHandler = ^(NSPoint pointInBackdrop) {
        [weakSelf updatePreviewAtPoint:pointInBackdrop];
    };
    backdrop.mouseExitedHandler = ^{
        [weakSelf updatePreviewAtPoint:NSMakePoint(-10000.0, -10000.0)];
    };
    backdrop.dismissHandler = ^{
        [weakSelf dismissSettings];
    };
    [host addSubview:backdrop positioned:NSWindowAbove relativeTo:nil];
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:host.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
    ]];

    HyklSettingsCardView *card = [[HyklSettingsCardView alloc] initWithFrame:NSZeroRect];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.wantsLayer = YES;
    [backdrop addSubview:card];
    self.cardView = card;
    self.contentView = card;
    backdrop.cardView = card;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:backdrop.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:backdrop.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:520.0],
        [card.heightAnchor constraintEqualToConstant:440.0],
    ]];

    NSSegmentedControl *sections = [NSSegmentedControl
        segmentedControlWithLabels:@[@"Appearance", @"General", @"Pinned Folders", @"Shortcuts"]
                      trackingMode:NSSegmentSwitchTrackingSelectOne
                            target:self
                            action:@selector(sectionChanged:)];
    sections.translatesAutoresizingMaskIntoConstraints = NO;
    sections.selectedSegment = 0;
    sections.font = [ThemeManager uiSmallFont];
    [card addSubview:sections];
    self.sectionControl = sections;

    NSView *container = [[NSView alloc] initWithFrame:NSZeroRect];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:container];

    [NSLayoutConstraint activateConstraints:@[
        [sections.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [sections.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [sections.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [sections.heightAnchor constraintEqualToConstant:26.0],
        [container.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [container.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [container.topAnchor constraintEqualToAnchor:sections.bottomAnchor constant:12.0],
        [container.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16.0],
    ]];

    self.appearanceSection = [[NSView alloc] initWithFrame:NSZeroRect];
    self.generalSection = [[NSView alloc] initWithFrame:NSZeroRect];
    self.pinnedSection = [[NSView alloc] initWithFrame:NSZeroRect];
    self.shortcutsSection = [[NSView alloc] initWithFrame:NSZeroRect];
    NSArray<NSView *> *sectionsViews = @[
        self.appearanceSection, self.generalSection, self.pinnedSection, self.shortcutsSection
    ];
    for (NSView *section in sectionsViews) {
        section.translatesAutoresizingMaskIntoConstraints = NO;
        [container addSubview:section];
        [NSLayoutConstraint activateConstraints:@[
            [section.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
            [section.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
            [section.topAnchor constraintEqualToAnchor:container.topAnchor],
            [section.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        ]];
    }

    [self buildAppearanceSection];
    [self buildGeneralSection];
    [self buildPinnedSection];
    [self buildShortcutsSection];
    [self sectionChanged:sections];
    [self applyTheme];
    [self refreshControls];
}

- (void)buildAppearanceSection
{
    NSView *section = self.appearanceSection;
    NSTextField *title = [self labelWithString:@"Appearance"
                                          font:[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold]
                                       primary:YES];
    NSTextField *subtitle = [self labelWithString:@"Choose a theme. Changes preview live across Hykl."
                                             font:[ThemeManager uiSmallFont]
                                          primary:NO];
    [section addSubview:title];
    [section addSubview:subtitle];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    [section addSubview:scroll];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [title.topAnchor constraintEqualToAnchor:section.topAnchor],
        [subtitle.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [subtitle.trailingAnchor constraintLessThanOrEqualToAnchor:section.trailingAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4.0],
        [scroll.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:section.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:10.0],
        [scroll.bottomAnchor constraintEqualToAnchor:section.bottomAnchor],
    ]];

    NSArray<HyklTheme *> *themes = ThemeManager.sharedManager.allThemes;
    const CGFloat documentWidth = 488.0;
    const CGFloat cardWidth = 239.0;
    const CGFloat cardHeight = 72.0;
    const CGFloat gap = 10.0;
    NSUInteger rows = (themes.count + 1) / 2;
    CGFloat documentHeight = rows > 0 ? (CGFloat)rows * (cardHeight + gap) - gap : 0.0;
    HyklSettingsFlippedView *document =
        [[HyklSettingsFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, documentWidth, documentHeight)];
    for (NSUInteger index = 0; index < themes.count; index++) {
        HyklTheme *theme = themes[index];
        HyklThemeOptionView *option = [[HyklThemeOptionView alloc] initWithTheme:theme
                                                                          target:self
                                                                          action:@selector(themeOptionClicked:)];
        NSUInteger column = index % 2;
        NSUInteger row = index / 2;
        option.frame = NSMakeRect((CGFloat)column * (cardWidth + gap),
                                  (CGFloat)row * (cardHeight + gap),
                                  cardWidth,
                                  cardHeight);
        [document addSubview:option];
        [self.themeOptions addObject:option];
    }
    scroll.documentView = document;
}

- (void)buildGeneralSection
{
    NSView *section = self.generalSection;
    NSTextField *title = [self labelWithString:@"General"
                                          font:[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold]
                                       primary:YES];
    [section addSubview:title];

    NSSegmentedControl *corners = [NSSegmentedControl
        segmentedControlWithLabels:@[@"Sharp", @"Subtle", @"Rounded"]
                      trackingMode:NSSegmentSwitchTrackingSelectOne
                            target:self
                            action:@selector(cornersChanged:)];
    corners.font = [ThemeManager uiSmallFont];
    [corners.heightAnchor constraintEqualToConstant:24.0].active = YES;
    [corners.widthAnchor constraintEqualToConstant:340.0].active = YES;
    self.cornerSegments = corners;

    NSSegmentedControl *density = [NSSegmentedControl
        segmentedControlWithLabels:@[@"Compact", @"Balanced", @"Comfortable"]
                      trackingMode:NSSegmentSwitchTrackingSelectOne
                            target:self
                            action:@selector(densityChanged:)];
    density.font = [ThemeManager uiSmallFont];
    [density.heightAnchor constraintEqualToConstant:24.0].active = YES;
    [density.widthAnchor constraintEqualToConstant:340.0].active = YES;
    self.densitySegments = density;

    NSSegmentedControl *iconStyle = [NSSegmentedControl
        segmentedControlWithLabels:@[@"System", @"Minimal"]
                      trackingMode:NSSegmentSwitchTrackingSelectOne
                            target:self
                            action:@selector(iconStyleChanged:)];
    iconStyle.font = [ThemeManager uiSmallFont];
    [iconStyle.heightAnchor constraintEqualToConstant:24.0].active = YES;
    [iconStyle.widthAnchor constraintEqualToConstant:340.0].active = YES;
    self.iconStyleSegments = iconStyle;

    NSSegmentedControl *type = [NSSegmentedControl
        segmentedControlWithLabels:@[@"System", @"Mono", @"Rounded"]
                      trackingMode:NSSegmentSwitchTrackingSelectOne
                            target:self
                            action:@selector(typographyChanged:)];
    type.font = [ThemeManager uiSmallFont];
    [type.heightAnchor constraintEqualToConstant:24.0].active = YES;
    [type.widthAnchor constraintEqualToConstant:340.0].active = YES;
    self.typeSegments = type;

    NSTextField *terminal = [self inputFieldWithPlaceholder:@"Automatic (Terminal / Alacritty)"];
    terminal.identifier = @"terminal";
    terminal.target = self;
    terminal.action = @selector(terminalFieldAction:);
    [terminal.heightAnchor constraintEqualToConstant:24.0].active = YES;
    [terminal.widthAnchor constraintEqualToConstant:356.0].active = YES;
    self.terminalField = terminal;

    NSButton *borderless = [NSButton checkboxWithTitle:@"Borderless outer window (0px frame)"
                                                  target:self
                                                  action:@selector(borderlessChanged:)];
    borderless.translatesAutoresizingMaskIntoConstraints = NO;
    self.borderlessCheckbox = borderless;

    NSStackView *form = [[NSStackView alloc] initWithFrame:NSZeroRect];
    form.translatesAutoresizingMaskIntoConstraints = NO;
    form.orientation = NSUserInterfaceLayoutOrientationVertical;
    form.alignment = NSLayoutAttributeLeading;
    form.distribution = NSStackViewDistributionFill;
    form.spacing = 12.0;
    NSArray<NSStackView *> *rows = @[
        [self formRowWithLabel:@"Corners" control:corners],
        [self formRowWithLabel:@"Row Density" control:density],
        [self formRowWithLabel:@"Icon Style" control:iconStyle],
        [self formRowWithLabel:@"Typography" control:type],
        [self formRowWithLabel:@"Terminal App" control:terminal],
        [self formRowWithLabel:@"Window Frame" control:borderless],
    ];
    for (NSStackView *row in rows) {
        [form addArrangedSubview:row];
        [row.widthAnchor constraintEqualToAnchor:form.widthAnchor].active = YES;
    }
    [section addSubview:form];

    NSTextField *note = [self labelWithString:@"Terminal App accepts an app name such as Alacritty; leave empty for automatic detection."
                                         font:[ThemeManager uiSmallFont]
                                      primary:NO];
    note.lineBreakMode = NSLineBreakByWordWrapping;
    note.maximumNumberOfLines = 2;
    note.preferredMaxLayoutWidth = 488.0;
    [section addSubview:note];

    NSButton *reset = [self flatButtonWithTitle:@"Reset Defaults" action:@selector(resetAction:)];
    [reset.heightAnchor constraintEqualToConstant:26.0].active = YES;
    [reset.widthAnchor constraintEqualToConstant:130.0].active = YES;
    [section addSubview:reset];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [title.topAnchor constraintEqualToAnchor:section.topAnchor],
        [form.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [form.trailingAnchor constraintEqualToAnchor:section.trailingAnchor],
        [form.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:16.0],
        [note.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [note.trailingAnchor constraintEqualToAnchor:section.trailingAnchor],
        [note.topAnchor constraintEqualToAnchor:form.bottomAnchor constant:12.0],
        [reset.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [reset.topAnchor constraintEqualToAnchor:note.bottomAnchor constant:16.0],
    ]];
}

- (void)buildPinnedSection
{
    NSView *section = self.pinnedSection;
    NSTextField *title = [self labelWithString:@"Pinned Folders"
                                          font:[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold]
                                       primary:YES];
    NSTextField *subtitle = [self labelWithString:@"Slots 1–9 appear in the bar at the top of the window."
                                             font:[ThemeManager uiSmallFont]
                                          primary:NO];
    [section addSubview:title];
    [section addSubview:subtitle];

    NSStackView *list = [[NSStackView alloc] initWithFrame:NSZeroRect];
    list.translatesAutoresizingMaskIntoConstraints = NO;
    list.orientation = NSUserInterfaceLayoutOrientationVertical;
    list.alignment = NSLayoutAttributeLeading;
    list.distribution = NSStackViewDistributionFill;
    list.spacing = 6.0;
    for (NSUInteger slot = 0; slot < 9; slot++) {
        NSTextField *number = [self labelWithString:[NSString stringWithFormat:@"%lu",
                                                     (unsigned long)(slot + 1)]
                                               font:[ThemeManager uiSmallFont]
                                            primary:NO];
        [number.widthAnchor constraintEqualToConstant:18.0].active = YES;
        NSTextField *field = [self inputFieldWithPlaceholder:@"(empty)"];
        field.identifier = @"pin";
        field.tag = (NSInteger)slot;
        field.target = self;
        field.action = @selector(pinFieldAction:);
        [field.heightAnchor constraintEqualToConstant:24.0].active = YES;
        [field.widthAnchor constraintEqualToConstant:464.0].active = YES;
        [self.pinFields addObject:field];
        NSStackView *row = [[NSStackView alloc] initWithFrame:NSZeroRect];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.alignment = NSLayoutAttributeCenterY;
        row.spacing = 6.0;
        [row addArrangedSubview:number];
        [row addArrangedSubview:field];
        [list addArrangedSubview:row];
        [row.widthAnchor constraintEqualToAnchor:list.widthAnchor].active = YES;
    }
    [section addSubview:list];

    NSButton *add = [self flatButtonWithTitle:@"Add Folder…" action:@selector(addPinAction:)];
    [add.heightAnchor constraintEqualToConstant:26.0].active = YES;
    [add.widthAnchor constraintEqualToConstant:120.0].active = YES;
    NSButton *remove = [self flatButtonWithTitle:@"Remove" action:@selector(removePinAction:)];
    [remove.heightAnchor constraintEqualToConstant:26.0].active = YES;
    [remove.widthAnchor constraintEqualToConstant:90.0].active = YES;
    NSStackView *buttons = [[NSStackView alloc] initWithFrame:NSZeroRect];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.alignment = NSLayoutAttributeCenterY;
    buttons.spacing = 8.0;
    [buttons addArrangedSubview:add];
    [buttons addArrangedSubview:remove];
    [section addSubview:buttons];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [title.topAnchor constraintEqualToAnchor:section.topAnchor],
        [subtitle.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [subtitle.trailingAnchor constraintLessThanOrEqualToAnchor:section.trailingAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4.0],
        [list.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [list.trailingAnchor constraintEqualToAnchor:section.trailingAnchor],
        [list.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:12.0],
        [buttons.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [buttons.topAnchor constraintEqualToAnchor:list.bottomAnchor constant:12.0],
    ]];
}

- (void)buildShortcutsSection
{
    NSView *section = self.shortcutsSection;
    NSTextField *title = [self labelWithString:@"Shortcuts"
                                          font:[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold]
                                       primary:YES];
    NSTextField *subtitle = [self labelWithString:@"Click a keycap to record a new shortcut."
                                             font:[ThemeManager uiSmallFont]
                                          primary:NO];
    [section addSubview:title];
    [section addSubview:subtitle];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    [section addSubview:scroll];

    NSButton *reset = [self flatButtonWithTitle:@"Reset Defaults"
                                         action:@selector(resetKeybindingsAction:)];
    [reset.heightAnchor constraintEqualToConstant:26.0].active = YES;
    [reset.widthAnchor constraintEqualToConstant:130.0].active = YES;
    [section addSubview:reset];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [title.topAnchor constraintEqualToAnchor:section.topAnchor],
        [subtitle.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [subtitle.trailingAnchor constraintLessThanOrEqualToAnchor:section.trailingAnchor],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4.0],
        [scroll.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:section.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:10.0],
        [scroll.bottomAnchor constraintEqualToAnchor:reset.topAnchor constant:-12.0],
        [reset.leadingAnchor constraintEqualToAnchor:section.leadingAnchor],
        [reset.bottomAnchor constraintEqualToAnchor:section.bottomAnchor],
    ]];

    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    KeybindingsManager *manager = KeybindingsManager.sharedManager;
    const CGFloat documentWidth = 488.0;
    const CGFloat keycapWidth = 118.0;
    HyklSettingsFlippedView *document =
        [[HyklSettingsFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, documentWidth, 1.0)];
    CGFloat y = 0.0;
    for (NSUInteger categoryIndex = 0; categoryIndex < 4; categoryIndex++) {
        HyklKeybindingCategory category = (HyklKeybindingCategory)categoryIndex;
        NSTextField *heading = [NSTextField labelWithString:
            [KeybindingsManager titleForCategory:category]];
        heading.frame = NSMakeRect(0.0, y, documentWidth, 16.0);
        heading.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
        heading.textColor = theme.textSecondary;
        [document addSubview:heading];
        y += 20.0;

        for (HyklKeyBinding *binding in [manager actionsForCategory:category]) {
            NSTextField *label = [NSTextField labelWithString:binding.label];
            label.frame = NSMakeRect(0.0, y, documentWidth - keycapWidth - 8.0, 17.0);
            label.font = [ThemeManager uiSmallFont];
            label.textColor = theme.textPrimary;
            label.lineBreakMode = NSLineBreakByTruncatingTail;
            [document addSubview:label];
            [self.primaryLabels addObject:label];

            HyklKeycapButton *button = [[HyklKeycapButton alloc] initWithFrame:
                NSMakeRect(documentWidth - keycapWidth, y, keycapWidth, 18.0)];
            button.actionID = binding.action;
            button.translatesAutoresizingMaskIntoConstraints = YES;
            button.bordered = NO;
            button.wantsLayer = YES;
            button.target = self;
            button.action = @selector(keycapClicked:);
            [document addSubview:button];
            self.shortcutKeycapButtons[binding.action] = button;
            y += 21.0;
        }
        y += 8.0;
    }
    if (y < 1.0) {
        y = 1.0;
    }
    document.frame = NSMakeRect(0.0, 0.0, documentWidth, y);
    scroll.documentView = document;
    [self refreshShortcutKeycaps];
}

- (void)refreshShortcutKeycaps
{
    if (self.shortcutKeycapButtons.count == 0) {
        return;
    }
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    KeybindingsManager *manager = KeybindingsManager.sharedManager;
    for (NSString *action in self.shortcutKeycapButtons) {
        HyklKeycapButton *button = self.shortcutKeycapButtons[action];
        BOOL recording = [self.recordingAction isEqualToString:action];
        NSString *title = recording ? @"Press keys..." : [manager displayStringForAction:action];
        if (title.length == 0) {
            title = @"—";
        }
        button.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
            NSFontAttributeName: [ThemeManager uiSmallFont],
            NSForegroundColorAttributeName: recording ? theme.accent : theme.textPrimary
        }];
        button.contentTintColor = recording ? theme.accent : theme.textSecondary;
        button.wantsLayer = YES;
        button.layer.backgroundColor = theme.paneActiveBg.CGColor;
        button.layer.borderColor = (recording ? theme.accent : theme.hairline).CGColor;
        button.layer.borderWidth = 1.0;
        button.layer.cornerRadius = radius;
    }
}

- (BOOL)isRecordingShortcut
{
    return self.recordingAction.length > 0;
}

- (void)stopRecording
{
    if (self.keyEventMonitor != nil) {
        [NSEvent removeMonitor:self.keyEventMonitor];
        self.keyEventMonitor = nil;
    }
    if (self.recordingAction.length > 0) {
        self.recordingAction = nil;
        [self refreshShortcutKeycaps];
    }
}

- (void)keycapClicked:(HyklKeycapButton *)sender
{
    if (sender.actionID.length == 0) {
        return;
    }
    [self stopRecording];
    self.recordingAction = sender.actionID;
    [self refreshShortcutKeycaps];
    __weak SettingsController *weakSelf = self;
    self.keyEventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        SettingsController *strong = weakSelf;
        if (strong == nil) {
            return event;
        }
        [strong handleRecordingEvent:event];
        return nil;
    }];
}

- (void)handleRecordingEvent:(NSEvent *)event
{
    if (self.recordingAction.length == 0) {
        return;
    }
    NSEventModifierFlags rawModifiers =
        event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((rawModifiers & NSEventModifierFlagOption) != 0) {
        NSBeep();
        return;
    }
    if (event.keyCode == 53) {
        [self stopRecording];
        return;
    }
    KeybindingsManager *manager = KeybindingsManager.sharedManager;
    HyklKeyBinding *template = [manager bindingForAction:self.recordingAction];
    if (template == nil) {
        [self stopRecording];
        return;
    }
    NSEventModifierFlags modifiers = [KeybindingsManager normalizedModifiers:rawModifiers];
    HyklKeyBinding *candidate = [[HyklKeyBinding alloc]
        initWithAction:template.action
                 label:template.label
              category:template.category
               keyCode:event.keyCode
             modifiers:modifiers
           chordPrefix:nil];
    HyklKeyBinding *conflict = [manager conflictingBindingForBinding:candidate
                                                     excludingAction:template.action];
    if (conflict != nil) {
        NSString *display = [KeybindingsManager displayStringForKeyCode:candidate.keyCode
                                                             modifiers:candidate.modifiers
                                                           chordPrefix:candidate.chordPrefix];
        NSString *message = [NSString stringWithFormat:
            @"%@ is already assigned to “%@”. Choose another shortcut.",
            display, conflict.label];
        [self stopRecording];
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @"Shortcut Already In Use";
        alert.informativeText = message;
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
        return;
    }
    NSString *action = template.action;
    [self stopRecording];
    [manager setBinding:candidate forAction:action];
    [self refreshShortcutKeycaps];
}

- (void)resetKeybindingsAction:(id)sender
{
    (void)sender;
    [self stopRecording];
    [KeybindingsManager.sharedManager resetToDefaults];
    [self refreshShortcutKeycaps];
}

- (void)keybindingsDidChange:(NSNotification *)notification
{
    (void)notification;
    [self refreshShortcutKeycaps];
}

- (void)showSettings
{
    if (self.hostView == nil) {
        return;
    }
    [self buildOverlayIfNeeded];
    [self stopRecording];
    _hasEnteredCard = NO;
    self.cardView.alphaValue = 1.0;
    self.backdropView.tintAlpha = 0.35;
    self.backdropView.hidden = NO;
    self.presented = YES;
    [self applyTheme];
    [self refreshControls];
    [self.hostView layoutSubtreeIfNeeded];
    self.cardView.alphaValue = 1.0;
    self.backdropView.tintAlpha = 0.35;
    self.hostView.window.acceptsMouseMovedEvents = YES;
    [self.hostView.window makeFirstResponder:self.backdropView];
}

- (void)toggleSettings
{
    if (self.isPresented) {
        [self dismissSettings];
    } else {
        [self showSettings];
    }
}

- (void)dismissSettings
{
    if (self.backdropView == nil || self.backdropView.hidden) {
        return;
    }
    [self stopRecording];
    _hasEnteredCard = NO;
    self.backdropView.hidden = YES;
    self.presented = NO;
    self.cardView.alphaValue = 1.0;
    self.backdropView.tintAlpha = 0.35;
    if (self.onDismiss != nil) {
        self.onDismiss();
    }
}

- (void)updatePreviewAtPoint:(NSPoint)pointInBackdrop
{
    if (self.cardView == nil || self.backdropView == nil) {
        return;
    }
    BOOL inside = NSPointInRect(pointInBackdrop, self.cardView.frame);
    if (inside) {
        _hasEnteredCard = YES;
        self.cardView.alphaValue = 1.0;
        self.backdropView.tintAlpha = 0.35;
        return;
    }
    if (!_hasEnteredCard) {
        self.cardView.alphaValue = 1.0;
        self.backdropView.tintAlpha = 0.35;
        return;
    }
    self.cardView.alphaValue = 0.20;
    self.backdropView.tintAlpha = 0.0;
}

- (void)refreshControls
{
    HyklTheme *current = ThemeManager.sharedManager.currentTheme;
    for (HyklThemeOptionView *option in self.themeOptions) {
        option.selected = [option.theme.identifier isEqualToString:current.identifier];
        [option setNeedsDisplay:YES];
    }

    ThemeManager *manager = ThemeManager.sharedManager;
    self.cornerSegments.selectedSegment = manager.cornerRadius <= 1.0 ? 0
        : (manager.cornerRadius <= 5.0 ? 1 : 2);
    self.densitySegments.selectedSegment = (NSInteger)manager.rowDensity;
    self.iconStyleSegments.selectedSegment = manager.iconStyle == HyklIconStyleMinimal ? 1 : 0;
    self.typeSegments.selectedSegment = (NSInteger)manager.typography;
    self.borderlessCheckbox.state = manager.borderlessWindow ? NSControlStateValueOn : NSControlStateValueOff;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    self.terminalField.stringValue = [defaults stringForKey:@"HyklTerminalApp"] ?: @"";
    for (NSUInteger i = 0; i < self.pinFields.count; i++) {
        self.pinFields[i].stringValue = [manager pinnedPathAtIndex:i];
    }
}

- (void)applyTheme
{
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    if (self.cardView != nil) {
        self.cardView.appearance = [NSAppearance appearanceNamed:theme.isDark
            ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        self.cardView.layer.backgroundColor = theme.windowBg.CGColor;
        self.cardView.layer.borderColor = theme.hairline.CGColor;
        self.cardView.layer.borderWidth = 1.0;
        self.cardView.layer.cornerRadius = radius;
        self.cardView.layer.masksToBounds = YES;
    }
    NSFont *smallFont = [ThemeManager uiSmallFont];
    self.sectionControl.font = smallFont;
    self.cornerSegments.font = smallFont;
    self.densitySegments.font = smallFont;
    self.iconStyleSegments.font = smallFont;
    self.typeSegments.font = smallFont;
    for (NSTextField *label in self.primaryLabels) {
        label.textColor = theme.textPrimary;
    }
    for (NSTextField *label in self.secondaryLabels) {
        label.textColor = theme.textSecondary;
    }
    for (NSTextField *field in self.inputFields) {
        field.font = [ThemeManager uiSmallFont];
        field.textColor = theme.textPrimary;
        field.backgroundColor = theme.filterInputBg;
        field.bezeled = NO;
        field.drawsBackground = YES;
        field.focusRingType = NSFocusRingTypeNone;
        field.wantsLayer = YES;
        field.layer.borderColor = theme.hairline.CGColor;
        field.layer.borderWidth = 1.0;
        field.layer.cornerRadius = 3.0;
    }
    NSFont *font = [ThemeManager uiSmallFont];
    for (NSButton *button in self.flatButtons) {
        NSAttributedString *existing = button.attributedTitle;
        NSString *title = existing.length > 0 ? existing.string : button.title;
        button.attributedTitle = [[NSAttributedString alloc] initWithString:title ?: @"" attributes:@{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: theme.textPrimary
        }];
        button.contentTintColor = theme.accent;
        button.wantsLayer = YES;
        button.layer.backgroundColor = theme.paneActiveBg.CGColor;
        button.layer.borderColor = theme.hairline.CGColor;
        button.layer.borderWidth = 1.0;
        button.layer.cornerRadius = 3.0;
    }
    if (self.borderlessCheckbox != nil) {
        NSAttributedString *existing = self.borderlessCheckbox.attributedTitle;
        NSString *title = existing.length > 0 ? existing.string : self.borderlessCheckbox.title;
        self.borderlessCheckbox.attributedTitle = [[NSAttributedString alloc]
            initWithString:title ?: @""
               attributes:@{
                   NSFontAttributeName: font,
                   NSForegroundColorAttributeName: theme.textPrimary
               }];
        self.borderlessCheckbox.contentTintColor = theme.accent;
    }
    for (HyklThemeOptionView *option in self.themeOptions) {
        option.selected = [option.theme.identifier isEqualToString:theme.identifier];
        [option setNeedsDisplay:YES];
    }
    [self refreshShortcutKeycaps];
}

- (void)sectionChanged:(NSSegmentedControl *)sender
{
    NSInteger index = sender.selectedSegment;
    self.appearanceSection.hidden = index != 0;
    self.generalSection.hidden = index != 1;
    self.pinnedSection.hidden = index != 2;
    self.shortcutsSection.hidden = index != 3;
}

- (void)themeOptionClicked:(HyklThemeOptionView *)sender
{
    [ThemeManager.sharedManager selectThemeWithIdentifier:sender.theme.identifier];
}

- (void)cornersChanged:(NSSegmentedControl *)sender
{
    CGFloat radius = sender.selectedSegment == 0 ? 0.0 : (sender.selectedSegment == 1 ? 4.0 : 8.0);
    [ThemeManager.sharedManager setCornerRadius:radius];
}

- (void)densityChanged:(NSSegmentedControl *)sender
{
    HyklRowDensity density = HyklRowDensityCompact;
    if (sender.selectedSegment == (NSInteger)HyklRowDensityComfortable) {
        density = HyklRowDensityComfortable;
    } else if (sender.selectedSegment == (NSInteger)HyklRowDensityBalanced) {
        density = HyklRowDensityBalanced;
    }
    [ThemeManager.sharedManager setRowDensity:density];
}

- (void)iconStyleChanged:(NSSegmentedControl *)sender
{
    HyklIconStyle style = sender.selectedSegment == 1
        ? HyklIconStyleMinimal : HyklIconStyleSystem;
    [ThemeManager.sharedManager setIconStyle:style];
}

- (void)typographyChanged:(NSSegmentedControl *)sender
{
    HyklTypography typography = HyklTypographySystem;
    if (sender.selectedSegment == (NSInteger)HyklTypographyRounded) {
        typography = HyklTypographyRounded;
    } else if (sender.selectedSegment == (NSInteger)HyklTypographyMono) {
        typography = HyklTypographyMono;
    }
    [ThemeManager.sharedManager setTypography:typography];
}

- (void)borderlessChanged:(NSButton *)sender
{
    [ThemeManager.sharedManager setBorderlessWindow:(sender.state == NSControlStateValueOn)];
}

- (void)terminalFieldAction:(NSTextField *)sender
{
    NSString *value = [sender.stringValue stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    sender.stringValue = value;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (value.length > 0) {
        [defaults setObject:value forKey:@"HyklTerminalApp"];
    } else {
        [defaults removeObjectForKey:@"HyklTerminalApp"];
    }
}

- (void)pinFieldAction:(NSTextField *)sender
{
    if (sender.tag >= 0 && (NSUInteger)sender.tag < 9) {
        self.activePinIndex = sender.tag;
        [ThemeManager.sharedManager setPinnedPath:sender.stringValue atIndex:(NSUInteger)sender.tag];
    }
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification
{
    if ([notification.object isKindOfClass:[NSTextField class]]) {
        NSTextField *field = notification.object;
        if ([field.identifier isEqualToString:@"pin"] && field.tag >= 0 && field.tag < 9) {
            self.activePinIndex = field.tag;
        }
    }
}

- (void)controlTextDidEndEditing:(NSNotification *)notification
{
    if ([notification.object isKindOfClass:[NSTextField class]]) {
        NSTextField *field = notification.object;
        if ([field.identifier isEqualToString:@"terminal"]) {
            [self terminalFieldAction:field];
        } else if ([field.identifier isEqualToString:@"pin"]) {
            [self pinFieldAction:field];
        }
    }
}

- (void)addPinAction:(id)sender
{
    (void)sender;
    NSWindow *window = self.hostView.window;
    if (window == nil) {
        return;
    }
    NSOpenPanel *openPanel = [NSOpenPanel openPanel];
    openPanel.canChooseDirectories = YES;
    openPanel.canChooseFiles = NO;
    openPanel.allowsMultipleSelection = NO;
    openPanel.canCreateDirectories = YES;
    openPanel.prompt = @"Add";
    openPanel.appearance = window.appearance;
    [openPanel beginSheetModalForWindow:window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || openPanel.URL == nil) {
            return;
        }
        ThemeManager *manager = ThemeManager.sharedManager;
        NSInteger slot = -1;
        for (NSUInteger i = 0; i < 9; i++) {
            if ([manager pinnedPathAtIndex:i].length == 0) {
                slot = (NSInteger)i;
                break;
            }
        }
        if (slot < 0) {
            NSBeep();
            return;
        }
        [manager setPinnedPath:openPanel.URL.path atIndex:(NSUInteger)slot];
        self.activePinIndex = slot;
        [self refreshControls];
    }];
}

- (void)removePinAction:(id)sender
{
    (void)sender;
    NSInteger index = self.activePinIndex;
    if (index < 0 || index >= 9) {
        return;
    }
    [ThemeManager.sharedManager setPinnedPath:@"" atIndex:(NSUInteger)index];
    [self refreshControls];
}

- (void)resetAction:(id)sender
{
    (void)sender;
    [ThemeManager.sharedManager resetDefaults];
    [self applyTheme];
    [self refreshControls];
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    [self applyTheme];
    [self refreshControls];
}

@end
