#import "PinnedBarView.h"

#import "ThemeManager.h"

@interface PinnedBarView ()
@property (nonatomic, strong) HyklThemeManager *themeManager;
@property (nonatomic, strong) NSStackView *stackView;
@property (nonatomic, copy) NSArray<NSButton *> *slotButtons;
@end

@implementation PinnedBarView

- (instancetype)initWithFrame:(NSRect)frame themeManager:(HyklThemeManager *)themeManager
{
    self = [super initWithFrame:frame];
    if (self != nil) {
        _themeManager = themeManager;
        _activePath = @"";
        _slotButtons = @[];
        self.wantsLayer = YES;
        NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        stack.alignment = NSLayoutAttributeCenterY;
        stack.spacing = 5.0;
        stack.edgeInsets = NSEdgeInsetsMake(2.0, 10.0, 2.0, 10.0);
        [self addSubview:stack];
        self.stackView = stack;
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor],
            [stack.topAnchor constraintEqualToAnchor:self.topAnchor],
            [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        ]];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(themeDidChange:)
                                                     name:HyklThemeDidChangeNotification
                                                   object:themeManager];
        [self reloadPinnedPaths];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setActivePath:(NSString *)activePath
{
    _activePath = [activePath copy] ?: @"";
    [self updateSlotAppearance];
}

- (NSString *)displayNameForPath:(NSString *)path
{
    NSString *expanded = [path stringByExpandingTildeInPath];
    NSString *name = expanded.lastPathComponent;
    if (name.length == 0) {
        name = @"/";
    } else if ([expanded isEqualToString:NSHomeDirectory()]) {
        name = @"Home";
    }
    return name;
}

- (BOOL)path:(NSString *)left matchesPath:(NSString *)right
{
    NSString *a = [[left stringByExpandingTildeInPath] stringByStandardizingPath];
    NSString *b = [[right stringByExpandingTildeInPath] stringByStandardizingPath];
    return a.length > 0 && b.length > 0 && [a isEqualToString:b];
}

- (void)reloadPinnedPaths
{
    for (NSView *view in self.stackView.arrangedSubviews.copy) {
        [self.stackView removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSMutableArray<NSButton *> *buttons = [NSMutableArray arrayWithCapacity:9];
    for (NSUInteger slot = 0; slot < 9; slot++) {
        NSString *path = [self.themeManager pinnedPathAtIndex:slot];
        if (path.length == 0) {
            continue;
        }
        NSString *title = [NSString stringWithFormat:@"[%lu] %@", (unsigned long)(slot + 1),
                           [self displayNameForPath:path]];
        NSButton *button = [NSButton buttonWithTitle:title target:self action:@selector(slotAction:)];
        button.tag = (NSInteger)slot;
        button.bordered = NO;
        button.wantsLayer = YES;
        button.font = [self.themeManager fontOfSize:11.0 weight:NSFontWeightRegular];
        button.toolTip = [path stringByExpandingTildeInPath];
        button.accessibilityLabel = [NSString stringWithFormat:@"Pinned slot %lu, %@",
                                     (unsigned long)(slot + 1), path];
        [self.stackView addArrangedSubview:button];
        [buttons addObject:button];
    }
    self.slotButtons = buttons;
    [self updateSlotAppearance];
    [self applyColors];
}

- (void)slotAction:(NSButton *)sender
{
    if (sender.tag >= 0 && (NSUInteger)sender.tag < 9
        && [self.delegate respondsToSelector:@selector(pinnedBarView:didSelectSlot:)]) {
        [self.delegate pinnedBarView:self didSelectSlot:(NSUInteger)sender.tag];
    }
}

- (void)updateSlotAppearance
{
    for (NSButton *button in self.slotButtons) {
        NSString *path = [self.themeManager pinnedPathAtIndex:(NSUInteger)button.tag];
        BOOL active = [self path:path matchesPath:self.activePath];
        button.contentTintColor = active ? self.themeManager.palette.accent
                                         : self.themeManager.palette.textMuted;
        if (button.layer != nil) {
            button.layer.backgroundColor = active
                ? [self.themeManager.palette.bgActivePane CGColor] : nil;
            button.layer.cornerRadius = self.themeManager.cornerRadius;
        }
    }
}

- (void)applyColors
{
    self.layer.backgroundColor = self.themeManager.palette.bgSecondary.CGColor;
    [self updateSlotAppearance];
}

- (void)themeDidChange:(NSNotification *)notification
{
    (void)notification;
    [self reloadPinnedPaths];
}

@end
