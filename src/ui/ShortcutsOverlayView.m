#import "ShortcutsOverlayView.h"

#import "KeybindingsManager.h"
#import "ThemeManager.h"

#import <math.h>

@interface HyklShortcutsFlippedView : NSView
@end

@implementation HyklShortcutsFlippedView
- (BOOL)isFlipped
{
    return YES;
}
@end

@interface HyklShortcutPillView : NSView
@property (nonatomic, copy) NSString *displayText;
- (instancetype)initWithText:(NSString *)text;
@end

@implementation HyklShortcutPillView

- (instancetype)initWithText:(NSString *)text
{
    self = [super initWithFrame:NSZeroRect];
    if (self != nil) {
        _displayText = [text copy];
    }
    return self;
}

- (void)drawRect:(NSRect)dirtyRect
{
    (void)dirtyRect;
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    NSRect bounds = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:bounds
                                                          xRadius:radius
                                                          yRadius:radius];
    [theme.paneActiveBg setFill];
    [path fill];
    [theme.hairline setStroke];
    [path setLineWidth:1.0];
    [path stroke];

    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary<NSAttributedStringKey, id> *attributes = @{
        NSFontAttributeName: [ThemeManager uiSmallFont],
        NSForegroundColorAttributeName: theme.textPrimary,
        NSParagraphStyleAttributeName: style
    };
    NSSize size = [self.displayText sizeWithAttributes:attributes];
    NSRect textRect = NSMakeRect(2.0, (NSHeight(self.bounds) - size.height) / 2.0,
                                 NSWidth(self.bounds) - 4.0, size.height);
    [self.displayText drawInRect:textRect withAttributes:attributes];
}

@end

@interface ShortcutsOverlayView ()
@property (nonatomic, weak, nullable) NSView *hostView;
@property (nonatomic, strong, nullable) NSView *cardView;
@property (nonatomic, strong, nullable) NSLayoutConstraint *cardWidthConstraint;
@property (nonatomic, strong, nullable) NSLayoutConstraint *cardHeightConstraint;
@property (nonatomic, assign, readwrite, getter=isPresented) BOOL presented;
- (void)buildCardIfNeeded;
- (void)rebuildCheatsheet;
- (void)keybindingsDidChange:(NSNotification *)notification;
- (void)themeDidChange:(NSNotification *)notification;
@end

@implementation ShortcutsOverlayView

- (instancetype)initWithHostView:(NSView *)hostView
{
    self = [super initWithFrame:NSZeroRect];
    if (self != nil) {
        _hostView = hostView;
        _presented = NO;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;
        self.layer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.35].CGColor;
        self.hidden = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(keybindingsDidChange:)
                                                     name:HyklKeybindingsDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:HyklThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)acceptsFirstResponder
{
    return YES;
}

- (void)mouseDown:(NSEvent *)event
{
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.cardView != nil && NSPointInRect(point, self.cardView.frame)) {
        return;
    }
    [self dismissOverlay];
}

- (void)keyDown:(NSEvent *)event
{
    NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((modifiers & NSEventModifierFlagOption) == 0) {
        if (event.keyCode == 53
            && (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) == 0) {
            [self dismissOverlay];
            return;
        }
        if (event.keyCode == 44
            && (modifiers & NSEventModifierFlagShift) != 0
            && (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) == 0) {
            [self dismissOverlay];
            return;
        }
    }
    [super keyDown:event];
}

- (void)showOverlay
{
    NSView *host = self.hostView;
    if (host == nil) {
        return;
    }
    if (self.superview != host) {
        [host addSubview:self positioned:NSWindowAbove relativeTo:nil];
        [NSLayoutConstraint activateConstraints:@[
            [self.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
            [self.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
            [self.topAnchor constraintEqualToAnchor:host.topAnchor],
            [self.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
        ]];
    }
    self.hidden = NO;
    self.presented = YES;
    [host layoutSubtreeIfNeeded];
    [self rebuildCheatsheet];
    [host layoutSubtreeIfNeeded];
    [host.window makeFirstResponder:self];
}

- (void)dismissOverlay
{
    if (!self.isPresented) {
        return;
    }
    self.hidden = YES;
    self.presented = NO;
    if (self.onDismiss != nil) {
        self.onDismiss();
    }
}

- (void)toggleOverlay
{
    if (self.isPresented) {
        [self dismissOverlay];
    } else {
        [self showOverlay];
    }
}

- (void)buildCardIfNeeded
{
    if (self.cardView != nil) {
        return;
    }
    NSView *card = [[NSView alloc] initWithFrame:NSZeroRect];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.wantsLayer = YES;
    [self addSubview:card];
    self.cardView = card;
    self.cardWidthConstraint = [card.widthAnchor constraintEqualToConstant:760.0];
    self.cardHeightConstraint = [card.heightAnchor constraintEqualToConstant:520.0];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        self.cardWidthConstraint,
        self.cardHeightConstraint,
    ]];
}

- (void)rebuildCheatsheet
{
    [self buildCardIfNeeded];
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    self.layer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.35].CGColor;
    self.cardView.appearance = [NSAppearance appearanceNamed:theme.isDark
        ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    self.cardView.layer.backgroundColor = theme.windowBg.CGColor;
    self.cardView.layer.borderColor = theme.hairline.CGColor;
    self.cardView.layer.borderWidth = 1.0;
    self.cardView.layer.cornerRadius = radius;
    self.cardView.layer.masksToBounds = YES;

    for (NSView *subview in self.cardView.subviews.copy) {
        [subview removeFromSuperview];
    }

    NSView *host = self.superview ?: self.hostView;
    NSSize available = host != nil ? host.bounds.size : NSMakeSize(1200.0, 750.0);
    CGFloat maxCardWidth = MAX(320.0, available.width - 48.0);
    CGFloat maxCardHeight = MAX(220.0, available.height - 48.0);
    CGFloat cardWidth = MIN(760.0, maxCardWidth);
    const CGFloat horizontalPadding = 16.0;
    const CGFloat contentWidth = MAX(240.0, cardWidth - horizontalPadding * 2.0);
    const CGFloat columnGap = 14.0;
    NSUInteger columnCount = cardWidth >= 680.0 ? 3 : 2;
    const CGFloat columnWidth = floor((contentWidth - columnGap * (CGFloat)(columnCount - 1))
                                      / (CGFloat)columnCount);
    const CGFloat rowHeight = 22.0;
    const CGFloat rowTextHeight = 18.0;
    const CGFloat pillHeight = 18.0;
    const CGFloat headingHeight = 22.0;
    const CGFloat categoryGap = 6.0;

    KeybindingsManager *manager = KeybindingsManager.sharedManager;
    NSFont *rowFont = [ThemeManager uiSmallFont];
    NSDictionary<NSAttributedStringKey, id> *measureAttributes = @{
        NSFontAttributeName: rowFont
    };
    HyklShortcutsFlippedView *document =
        [[HyklShortcutsFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, contentWidth, 1.0)];

    CGFloat columnY[3] = { 0.0, 0.0, 0.0 };
    for (NSUInteger categoryIndex = 0; categoryIndex < 4; categoryIndex++) {
        NSUInteger column = 0;
        for (NSUInteger candidate = 1; candidate < columnCount; candidate++) {
            if (columnY[candidate] < columnY[column]) {
                column = candidate;
            }
        }
        CGFloat x = (CGFloat)column * (columnWidth + columnGap);
        HyklKeybindingCategory category = (HyklKeybindingCategory)categoryIndex;
        NSTextField *heading = [NSTextField labelWithString:
            [KeybindingsManager titleForCategory:category]];
        heading.frame = NSMakeRect(x, columnY[column], columnWidth, rowTextHeight);
        heading.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
        heading.textColor = theme.textSecondary;
        [document addSubview:heading];
        columnY[column] += headingHeight;

        for (HyklKeyBinding *binding in [manager actionsForCategory:category]) {
            NSString *display = [manager displayStringForAction:binding.action];
            NSSize displaySize = [display sizeWithAttributes:measureAttributes];
            CGFloat pillWidth = MIN(columnWidth, MAX(24.0, ceil(displaySize.width) + 10.0));
            CGFloat rowY = columnY[column];

            NSTextField *label = [NSTextField labelWithString:binding.label];
            label.frame = NSMakeRect(x, rowY, MAX(20.0, columnWidth - pillWidth - 8.0), rowTextHeight);
            label.font = rowFont;
            label.textColor = theme.textPrimary;
            label.lineBreakMode = NSLineBreakByTruncatingTail;
            [document addSubview:label];

            HyklShortcutPillView *pill =
                [[HyklShortcutPillView alloc] initWithText:display];
            pill.frame = NSMakeRect(x + columnWidth - pillWidth, rowY, pillWidth, pillHeight);
            [document addSubview:pill];
            columnY[column] += rowHeight;
        }
        columnY[column] += categoryGap;
    }

    CGFloat documentHeight = 0.0;
    for (NSUInteger column = 0; column < columnCount; column++) {
        documentHeight = MAX(documentHeight, columnY[column]);
    }
    if (documentHeight < 1.0) {
        documentHeight = 1.0;
    }

    const CGFloat headerHeight = 18.0;
    const CGFloat contentTopGap = 12.0;
    const CGFloat bottomPadding = 16.0;
    const CGFloat verticalPadding = 16.0 + headerHeight + contentTopGap + bottomPadding;
    CGFloat idealCardHeight = documentHeight + verticalPadding;
    CGFloat cardHeight = MIN(maxCardHeight, MAX(180.0, idealCardHeight));
    self.cardWidthConstraint.constant = cardWidth;
    self.cardHeightConstraint.constant = cardHeight;
    CGFloat scrollHeight = MAX(1.0, cardHeight - verticalPadding);
    BOOL needsScroll = documentHeight > scrollHeight + 0.5;

    NSTextField *title = [NSTextField labelWithString:@"Keyboard Shortcuts"];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    title.textColor = theme.textPrimary;
    [self.cardView addSubview:title];

    NSTextField *subtitle = [NSTextField labelWithString:@"Press ? or Esc to close"];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    subtitle.font = [ThemeManager uiSmallFont];
    subtitle.textColor = theme.textSecondary;
    [self.cardView addSubview:subtitle];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = needsScroll;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    [self.cardView addSubview:scroll];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:horizontalPadding],
        [title.topAnchor constraintEqualToAnchor:self.cardView.topAnchor constant:16.0],
        [subtitle.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-horizontalPadding],
        [subtitle.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:horizontalPadding],
        [scroll.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-horizontalPadding],
        [scroll.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:contentTopGap],
        [scroll.bottomAnchor constraintEqualToAnchor:self.cardView.bottomAnchor constant:-bottomPadding],
    ]];

    document.frame = NSMakeRect(0.0, 0.0, contentWidth, documentHeight);
    scroll.documentView = document;
    [self.superview layoutSubtreeIfNeeded];
}

- (void)keybindingsDidChange:(NSNotification *)notification
{
    (void)notification;
    if (self.isPresented) {
        [self rebuildCheatsheet];
    }
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    if (self.isPresented) {
        [self rebuildCheatsheet];
    }
}

@end
