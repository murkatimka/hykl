#import "ThemeManager.h"

#import <math.h>
#import <sys/stat.h>

NSNotificationName const HyklThemeDidChangeNotification = @"HyklThemeDidChangeNotification";

static NSString *const kPaletteTokens[] = {
    @"bg_primary", @"bg_secondary", @"bg_active_pane", @"text_primary",
    @"text_muted", @"accent", @"selection_bg", @"separator"
};

static NSString *const kDefaultPins[] = {
    @"~", @"~/Desktop", @"~/Documents", @"~/Downloads", @"/tmp", @"", @"", @"", @""
};

static NSColor *ColorFromHex(NSString *hex)
{
    if (![hex isKindOfClass:[NSString class]] || hex.length != 7
        || [hex characterAtIndex:0] != '#') {
        return nil;
    }
    unsigned values[3] = { 0, 0, 0 };
    for (NSUInteger component = 0; component < 3; component++) {
        unsigned value = 0;
        for (NSUInteger digitIndex = 0; digitIndex < 2; digitIndex++) {
            unichar digit = [hex characterAtIndex:1 + component * 2 + digitIndex];
            unsigned nibble;
            if (digit >= '0' && digit <= '9') {
                nibble = (unsigned)(digit - '0');
            } else if (digit >= 'a' && digit <= 'f') {
                nibble = (unsigned)(digit - 'a' + 10);
            } else if (digit >= 'A' && digit <= 'F') {
                nibble = (unsigned)(digit - 'A' + 10);
            } else {
                return nil;
            }
            value = (value << 4u) | nibble;
        }
        values[component] = value;
    }
    return [NSColor colorWithSRGBRed:(CGFloat)values[0] / 255.0
                               green:(CGFloat)values[1] / 255.0
                                blue:(CGFloat)values[2] / 255.0
                               alpha:1.0];
}

static NSString *HexFromColor(NSColor *color)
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

static HyklThemePalette PaletteWithColors(NSColor *bgPrimary, NSColor *bgSecondary,
                                              NSColor *bgActive, NSColor *textPrimary,
                                              NSColor *textMuted, NSColor *accent,
                                              NSColor *selection, NSColor *separator)
{
    HyklThemePalette palette;
    palette.bgPrimary = bgPrimary;
    palette.bgSecondary = bgSecondary;
    palette.bgActivePane = bgActive;
    palette.textPrimary = textPrimary;
    palette.textMuted = textMuted;
    palette.accent = accent;
    palette.selectionBackground = selection;
    palette.separator = separator;
    return palette;
}

static HyklThemePalette PaletteForPreset(NSString *preset)
{
    if ([preset isEqualToString:@"system"]) {
        NSColor *accent = [NSColor controlAccentColor];
        return PaletteWithColors([NSColor windowBackgroundColor],
                                 [NSColor controlBackgroundColor],
                                 [accent colorWithAlphaComponent:0.09],
                                 [NSColor labelColor],
                                 [NSColor secondaryLabelColor],
                                 accent,
                                 [NSColor selectedContentBackgroundColor],
                                 [NSColor separatorColor]);
    }
    if ([preset isEqualToString:@"nord"]) {
        return PaletteWithColors(ColorFromHex(@"#2E3440"), ColorFromHex(@"#3B4252"),
                                 ColorFromHex(@"#343C49"), ColorFromHex(@"#ECEFF4"),
                                 ColorFromHex(@"#A7B0C0"), ColorFromHex(@"#88C0D0"),
                                 ColorFromHex(@"#434C5E"), ColorFromHex(@"#4C566A"));
    }
    if ([preset isEqualToString:@"gruvbox"]) {
        return PaletteWithColors(ColorFromHex(@"#282828"), ColorFromHex(@"#32302F"),
                                 ColorFromHex(@"#3C3836"), ColorFromHex(@"#EBDBB2"),
                                 ColorFromHex(@"#A89984"), ColorFromHex(@"#FABD2F"),
                                 ColorFromHex(@"#504945"), ColorFromHex(@"#665C54"));
    }
    if ([preset isEqualToString:@"paper"]) {
        return PaletteWithColors(ColorFromHex(@"#FAF7F0"), ColorFromHex(@"#F0EDE5"),
                                 ColorFromHex(@"#E8E3D8"), ColorFromHex(@"#27251F"),
                                 ColorFromHex(@"#77736B"), ColorFromHex(@"#366D8A"),
                                 ColorFromHex(@"#D9E7ED"), ColorFromHex(@"#D8D2C7"));
    }
    /* Carbon is also the safe base for custom settings. */
    return PaletteWithColors(ColorFromHex(@"#111315"), ColorFromHex(@"#191C1F"),
                             ColorFromHex(@"#202529"), ColorFromHex(@"#E8EAED"),
                             ColorFromHex(@"#929AA3"), ColorFromHex(@"#65D1B5"),
                             ColorFromHex(@"#29433D"), ColorFromHex(@"#343A3F"));
}

static BOOL ParseBool(NSString *value, BOOL fallback)
{
    if ([value caseInsensitiveCompare:@"true"] == NSOrderedSame
        || [value caseInsensitiveCompare:@"yes"] == NSOrderedSame || [value isEqualToString:@"1"]) {
        return YES;
    }
    if ([value caseInsensitiveCompare:@"false"] == NSOrderedSame
        || [value caseInsensitiveCompare:@"no"] == NSOrderedSame || [value isEqualToString:@"0"]) {
        return NO;
    }
    return fallback;
}

@interface HyklThemeManager ()
@property (nonatomic, copy, readwrite) NSString *presetName;
@property (nonatomic, assign, readwrite) HyklThemePalette palette;
@property (nonatomic, assign, readwrite) CGFloat cornerRadius;
@property (nonatomic, assign, readwrite) CGFloat rowHeight;
@property (nonatomic, assign, readwrite) BOOL monoUI;
@property (nonatomic, assign, readwrite) BOOL borderlessWindow;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *pinnedPaths;
@property (nonatomic, copy, readwrite) NSString *configurationPath;
@end

@implementation HyklThemeManager

+ (instancetype)shared
{
    static HyklThemeManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[HyklThemeManager alloc] init];
    });
    return manager;
}

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        NSString *directory = [NSHomeDirectory() stringByAppendingPathComponent:@".config/hykl"];
        _configurationPath = [directory stringByAppendingPathComponent:@"config.conf"];
        _presetName = @"system";
        _palette = PaletteForPreset(_presetName);
        _cornerRadius = 4.0;
        _rowHeight = 26.0;
        _monoUI = NO;
        _borderlessWindow = NO;
        _pinnedPaths = @[@"~", @"~/Desktop", @"~/Documents", @"~/Downloads", @"/tmp", @"", @"", @"", @""];
        [self loadConfiguration];
        [NSApp addObserver:self forKeyPath:@"effectiveAppearance"
                   options:NSKeyValueObservingOptionNew context:NULL];
    }
    return self;
}

- (void)dealloc
{
    @try {
        [NSApp removeObserver:self forKeyPath:@"effectiveAppearance"];
    } @catch (__unused NSException *exception) {
    }
}

- (void)loadConfiguration
{
    NSError *readError = nil;
    NSString *contents = [NSString stringWithContentsOfFile:self.configurationPath
                                                   encoding:NSUTF8StringEncoding
                                                      error:&readError];
    if (contents.length == 0) {
        if (readError != nil) {
            [self saveConfiguration];
        }
        return;
    }
    NSMutableDictionary<NSString *, NSString *> *values = [NSMutableDictionary dictionary];
    [contents enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        (void)stop;
        NSRange separator = [line rangeOfString:@"="];
        if (separator.location == NSNotFound || separator.location == 0) {
            return;
        }
        NSString *key = [line substringToIndex:separator.location];
        NSString *value = [line substringFromIndex:separator.location + 1];
        values[key] = value;
    }];

    NSString *preset = [values[@"preset"] lowercaseString];
    NSSet<NSString *> *validPresets = [NSSet setWithArray:@[@"system", @"carbon", @"nord", @"gruvbox", @"paper", @"custom"]];
    if (![preset isKindOfClass:[NSString class]] || ![validPresets containsObject:preset]) {
        preset = @"system";
    }
    self.presetName = preset;
    self.palette = PaletteForPreset(preset);
    if ([preset isEqualToString:@"custom"]) {
        self.palette = [self paletteByApplyingValues:values toPalette:self.palette];
    }

    double corner = values[@"corner_radius"].doubleValue;
    if ([values[@"corner_radius"] length] > 0) {
        _cornerRadius = corner <= 2.0 ? 0.0 : (corner <= 6.0 ? 4.0 : 8.0);
    }
    double rowHeight = values[@"row_height"].doubleValue;
    if ([values[@"row_height"] length] > 0) {
        _rowHeight = rowHeight < 24.0 ? 22.0 : (rowHeight < 28.0 ? 26.0 : 30.0);
    }
    _monoUI = ParseBool(values[@"mono_ui"], NO);
    _borderlessWindow = ParseBool(values[@"borderless_window"], NO);

    NSMutableArray<NSString *> *pins = [NSMutableArray arrayWithCapacity:9];
    for (NSUInteger i = 0; i < 9; i++) {
        NSString *key = [NSString stringWithFormat:@"pin_%lu", (unsigned long)(i + 1)];
        [pins addObject:values[key] ?: kDefaultPins[i]];
    }
    self.pinnedPaths = pins;
}

- (HyklThemePalette)paletteByApplyingValues:(NSDictionary<NSString *, NSString *> *)values
                                      toPalette:(HyklThemePalette)palette
{
    NSColor *colors[8] = { palette.bgPrimary, palette.bgSecondary, palette.bgActivePane,
                           palette.textPrimary, palette.textMuted, palette.accent,
                           palette.selectionBackground, palette.separator };
    for (NSUInteger i = 0; i < 8; i++) {
        NSColor *color = ColorFromHex(values[kPaletteTokens[i]]);
        if (color != nil) {
            colors[i] = color;
        }
    }
    return PaletteWithColors(colors[0], colors[1], colors[2], colors[3], colors[4],
                             colors[5], colors[6], colors[7]);
}

- (NSDictionary<NSString *, NSString *> *)hexValuesForPalette:(HyklThemePalette)palette
{
    NSColor *colors[8] = { palette.bgPrimary, palette.bgSecondary, palette.bgActivePane,
                           palette.textPrimary, palette.textMuted, palette.accent,
                           palette.selectionBackground, palette.separator };
    NSMutableDictionary<NSString *, NSString *> *values = [NSMutableDictionary dictionaryWithCapacity:8];
    for (NSUInteger i = 0; i < 8; i++) {
        values[kPaletteTokens[i]] = HexFromColor(colors[i]);
    }
    return values;
}

- (void)persistAndNotify
{
    [self saveConfiguration];
    [[NSNotificationCenter defaultCenter] postNotificationName:HyklThemeDidChangeNotification object:self];
}

- (void)applyPreset:(NSString *)presetName
{
    NSString *preset = presetName.lowercaseString;
    NSSet<NSString *> *valid = [NSSet setWithArray:@[@"system", @"carbon", @"nord", @"gruvbox", @"paper", @"custom"]];
    if (![valid containsObject:preset]) {
        return;
    }
    self.presetName = preset;
    self.palette = [self.presetName isEqualToString:@"custom"]
        ? self.palette : PaletteForPreset(self.presetName);
    [self persistAndNotify];
}

- (void)applyPalette:(HyklThemePalette)palette
{
    self.presetName = @"custom";
    self.palette = palette;
    [self persistAndNotify];
}

- (NSColor *)colorForToken:(NSString *)token
{
    NSUInteger index = [self tokenIndex:token];
    switch (index) {
        case 0: return self.palette.bgPrimary;
        case 1: return self.palette.bgSecondary;
        case 2: return self.palette.bgActivePane;
        case 3: return self.palette.textPrimary;
        case 4: return self.palette.textMuted;
        case 5: return self.palette.accent;
        case 6: return self.palette.selectionBackground;
        case 7: return self.palette.separator;
        default: return self.palette.textPrimary;
    }
}

- (NSUInteger)tokenIndex:(NSString *)token
{
    for (NSUInteger i = 0; i < 8; i++) {
        if ([kPaletteTokens[i] isEqualToString:token]) {
            return i;
        }
    }
    return NSNotFound;
}

- (NSString *)hexForColorToken:(NSString *)token
{
    if ([self tokenIndex:token] == NSNotFound) {
        return nil;
    }
    return HexFromColor([self colorForToken:token]);
}

- (void)setColorHex:(NSString *)hex forToken:(NSString *)token
{
    NSColor *color = ColorFromHex(hex);
    NSUInteger index = [self tokenIndex:token];
    if (color == nil || index == NSNotFound) {
        return;
    }
    HyklThemePalette palette = self.palette;
    switch (index) {
        case 0: palette.bgPrimary = color; break;
        case 1: palette.bgSecondary = color; break;
        case 2: palette.bgActivePane = color; break;
        case 3: palette.textPrimary = color; break;
        case 4: palette.textMuted = color; break;
        case 5: palette.accent = color; break;
        case 6: palette.selectionBackground = color; break;
        case 7: palette.separator = color; break;
    }
    self.palette = palette;
    self.presetName = @"custom";
    [self persistAndNotify];
}

- (NSFont *)fontOfSize:(CGFloat)size weight:(NSFontWeight)weight
{
    return self.monoUI ? [NSFont monospacedSystemFontOfSize:size weight:weight]
                       : [NSFont systemFontOfSize:size weight:weight];
}

- (NSFont *)digitFontOfSize:(CGFloat)size weight:(NSFontWeight)weight
{
    return [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
}

- (void)setCornerRadius:(CGFloat)radius
{
    CGFloat normalized = radius < 2.0 ? 0.0 : (radius < 6.0 ? 4.0 : 8.0);
    if (_cornerRadius != normalized) {
        _cornerRadius = normalized;
        [self persistAndNotify];
    }
}

- (void)setRowHeight:(CGFloat)height
{
    CGFloat normalized = height < 24.0 ? 22.0 : (height < 28.0 ? 26.0 : 30.0);
    if (_rowHeight != normalized) {
        _rowHeight = normalized;
        [self persistAndNotify];
    }
}

- (void)setMonoUI:(BOOL)monoUI
{
    if (_monoUI != monoUI) {
        _monoUI = monoUI;
        [self persistAndNotify];
    }
}

- (void)setBorderlessWindow:(BOOL)borderless
{
    if (_borderlessWindow != borderless) {
        _borderlessWindow = borderless;
        [self persistAndNotify];
    }
}

- (NSString *)pinnedPathAtIndex:(NSUInteger)index
{
    return index < self.pinnedPaths.count ? self.pinnedPaths[index] : @"";
}

- (void)setPinnedPath:(NSString *)path atIndex:(NSUInteger)index
{
    if (index >= 9 || ![path isKindOfClass:[NSString class]]) {
        return;
    }
    NSMutableArray<NSString *> *pins = [self.pinnedPaths mutableCopy];
    while (pins.count < 9) {
        [pins addObject:@""];
    }
    NSString *clean = [path stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    pins[index] = clean;
    self.pinnedPaths = pins;
    [self persistAndNotify];
}

- (NSInteger)togglePinnedPath:(NSString *)path
{
    NSString *standardized = [[path stringByExpandingTildeInPath] stringByStandardizingPath];
    NSMutableArray<NSString *> *pins = [self.pinnedPaths mutableCopy];
    for (NSUInteger i = 0; i < pins.count; i++) {
        NSString *candidate = [[pins[i] stringByExpandingTildeInPath] stringByStandardizingPath];
        if (pins[i].length > 0 && [candidate isEqualToString:standardized]) {
            pins[i] = @"";
            self.pinnedPaths = pins;
            [self persistAndNotify];
            return 0;
        }
    }
    for (NSUInteger i = 0; i < pins.count; i++) {
        if (pins[i].length == 0) {
            pins[i] = standardized;
            self.pinnedPaths = pins;
            [self persistAndNotify];
            return (NSInteger)i + 1;
        }
    }
    return -1;
}

- (void)resetDefaults
{
    self.presetName = @"system";
    self.palette = PaletteForPreset(self.presetName);
    _cornerRadius = 4.0;
    _rowHeight = 26.0;
    _monoUI = NO;
    _borderlessWindow = NO;
    NSMutableArray<NSString *> *pins = [NSMutableArray arrayWithCapacity:9];
    for (NSUInteger i = 0; i < 9; i++) {
        [pins addObject:kDefaultPins[i]];
    }
    self.pinnedPaths = pins;
    [self persistAndNotify];
}

- (void)saveConfiguration
{
    NSString *directory = self.configurationPath.stringByDeletingLastPathComponent;
    NSDictionary *attributes = @{ NSFilePosixPermissions : @0700 };
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:attributes
                                                    error:nil];
    (void)chmod(directory.fileSystemRepresentation, 0700);

    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:24];
    [lines addObject:[@"preset=" stringByAppendingString:self.presetName]];
    NSDictionary<NSString *, NSString *> *hexValues = [self hexValuesForPalette:self.palette];
    for (NSUInteger i = 0; i < 8; i++) {
        [lines addObject:[NSString stringWithFormat:@"%@=%@", kPaletteTokens[i], hexValues[kPaletteTokens[i]]]];
    }
    [lines addObject:[NSString stringWithFormat:@"corner_radius=%.0f", self.cornerRadius]];
    [lines addObject:[NSString stringWithFormat:@"row_height=%.0f", self.rowHeight]];
    [lines addObject:[NSString stringWithFormat:@"mono_ui=%@", self.monoUI ? @"true" : @"false"]];
    [lines addObject:[NSString stringWithFormat:@"borderless_window=%@", self.borderlessWindow ? @"true" : @"false"]];
    for (NSUInteger i = 0; i < 9; i++) {
        [lines addObject:[NSString stringWithFormat:@"pin_%lu=%@", (unsigned long)(i + 1),
                         [self pinnedPathAtIndex:i] ?: @""]];
    }
    NSString *contents = [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    NSData *data = [contents dataUsingEncoding:NSUTF8StringEncoding];
    if (data != nil) {
        (void)[data writeToURL:[NSURL fileURLWithPath:self.configurationPath]
                       options:NSDataWritingAtomic
                         error:nil];
        (void)chmod(self.configurationPath.fileSystemRepresentation, 0600);
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context
{
    (void)change;
    (void)context;
    if (object == NSApp && [keyPath isEqualToString:@"effectiveAppearance"]
        && [self.presetName isEqualToString:@"system"]) {
        self.palette = PaletteForPreset(@"system");
        [[NSNotificationCenter defaultCenter] postNotificationName:HyklThemeDidChangeNotification object:self];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

@end
