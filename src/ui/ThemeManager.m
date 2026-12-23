#import "ThemeManager.h"

#import <math.h>
#import <sys/stat.h>

NSNotificationName const HyklThemeDidChangeNotification = @"HyklThemeDidChangeNotification";

static NSString *const kHyklThemeSyncDistributedNotification = @"com.hykl.themeDidChange";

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

static NSString *HyklThemeSyncDirectory(void)
{
    return [NSHomeDirectory() stringByAppendingPathComponent:@".config/hykl"];
}

static NSString *HyklThemeSyncPath(void)
{
    return [HyklThemeSyncDirectory() stringByAppendingPathComponent:@"theme"];
}

static HyklTheme *FindTheme(NSArray<HyklTheme *> *themes, NSString *identifier)
{
    if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) {
        return nil;
    }
    for (HyklTheme *theme in themes) {
        if ([theme.identifier isEqualToString:identifier]) {
            return theme;
        }
    }
    return nil;
}

#pragma mark - HyklTheme

@interface HyklTheme ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *displayName;
@property (nonatomic, strong, readwrite) NSColor *windowBg;
@property (nonatomic, strong, readwrite) NSColor *titlebarBg;
@property (nonatomic, strong, readwrite) NSColor *paneActiveBg;
@property (nonatomic, strong, readwrite) NSColor *paneInactiveBg;
@property (nonatomic, strong, readwrite) NSColor *chromeActiveBg;
@property (nonatomic, strong, readwrite) NSColor *chromeInactiveBg;
@property (nonatomic, strong, readwrite) NSColor *filterInputBg;
@property (nonatomic, strong, readwrite) NSColor *hairline;
@property (nonatomic, strong, readwrite) NSColor *hairlineSubtle;
@property (nonatomic, strong, readwrite) NSColor *textPrimary;
@property (nonatomic, strong, readwrite) NSColor *textSecondary;
@property (nonatomic, strong, readwrite) NSColor *textMuted;
@property (nonatomic, strong, readwrite) NSColor *textCut;
@property (nonatomic, strong, readwrite) NSColor *accent;
@property (nonatomic, strong, readwrite) NSColor *accentSoft;
@property (nonatomic, strong, readwrite) NSColor *rowCursorActive;
@property (nonatomic, strong, readwrite) NSColor *rowCursorInactive;
@property (nonatomic, strong, readwrite) NSColor *rowHover;
@property (nonatomic, strong, readwrite) NSColor *rowMultiSelectBg;
@property (nonatomic, strong, readwrite) NSColor *rowMultiSelectBar;
@property (nonatomic, strong, readwrite) NSColor *folderIconActive;
@property (nonatomic, strong, readwrite) NSColor *folderIconInactive;
@property (nonatomic, strong, readwrite) NSColor *diffOnlyBg;
@property (nonatomic, strong, readwrite) NSColor *diffOnlyFg;
@property (nonatomic, strong, readwrite) NSColor *diffNewBg;
@property (nonatomic, strong, readwrite) NSColor *diffNewFg;
@property (nonatomic, strong, readwrite) NSColor *diffOldBg;
@property (nonatomic, strong, readwrite) NSColor *diffOldFg;
@property (nonatomic, strong, readwrite) NSColor *diffSizeBg;
@property (nonatomic, strong, readwrite) NSColor *diffSizeFg;

- (instancetype)initWithIdentifier:(NSString *)identifier
                       displayName:(NSString *)displayName
                            colors:(NSDictionary<NSString *, NSColor *> *)colors
                            isDark:(BOOL)isDark;
@end

@implementation HyklTheme

- (instancetype)initWithIdentifier:(NSString *)identifier
                       displayName:(NSString *)displayName
                            colors:(NSDictionary<NSString *, NSColor *> *)colors
                            isDark:(BOOL)isDark
{
    self = [super init];
    if (self != nil) {
        _identifier = [identifier copy];
        _displayName = [displayName copy];
        _windowBg = colors[@"windowBg"];
        _titlebarBg = colors[@"titlebarBg"];
        _paneActiveBg = colors[@"paneActiveBg"];
        _paneInactiveBg = colors[@"paneInactiveBg"];
        _chromeActiveBg = colors[@"chromeActiveBg"];
        _chromeInactiveBg = colors[@"chromeInactiveBg"];
        _filterInputBg = colors[@"filterInputBg"];
        _hairline = colors[@"hairline"];
        _hairlineSubtle = colors[@"hairlineSubtle"];
        _textPrimary = colors[@"textPrimary"];
        _textSecondary = colors[@"textSecondary"];
        _textMuted = colors[@"textMuted"];
        _textCut = colors[@"textCut"];
        _accent = colors[@"accent"];
        _accentSoft = colors[@"accentSoft"];
        _rowCursorActive = colors[@"rowCursorActive"];
        _rowCursorInactive = colors[@"rowCursorInactive"];
        _rowHover = colors[@"rowHover"];
        _rowMultiSelectBg = colors[@"rowMultiSelectBg"];
        _rowMultiSelectBar = colors[@"rowMultiSelectBar"];
        _folderIconActive = colors[@"folderIconActive"];
        _folderIconInactive = colors[@"folderIconInactive"];
        _diffOnlyBg = colors[@"diffOnlyBg"];
        _diffOnlyFg = colors[@"diffOnlyFg"];
        _diffNewBg = colors[@"diffNewBg"];
        _diffNewFg = colors[@"diffNewFg"];
        _diffOldBg = colors[@"diffOldBg"];
        _diffOldFg = colors[@"diffOldFg"];
        _diffSizeBg = colors[@"diffSizeBg"];
        _diffSizeFg = colors[@"diffSizeFg"];
        _isDark = isDark;
    }
    return self;
}

- (NSString *)name
{
    return self.displayName;
}

@end

static NSColor *ThemeColor(NSString *hex)
{
    return ColorFromHex(hex);
}

static NSColor *ThemeSoftColor(NSString *hex)
{
    return [ColorFromHex(hex) colorWithAlphaComponent:0.18];
}

static HyklTheme *MakeTheme(NSString *identifier, NSString *displayName,
                            NSDictionary<NSString *, NSColor *> *colors, BOOL isDark)
{
    return [[HyklTheme alloc] initWithIdentifier:identifier
                                     displayName:displayName
                                          colors:colors
                                          isDark:isDark];
}

static NSColor *ThemeAlphaColor(NSString *hex, CGFloat alpha)
{
    return [ThemeColor(hex) colorWithAlphaComponent:alpha];
}

static NSArray<HyklTheme *> *BuildThemes(void)
{
    HyklTheme *nativeMinimal = MakeTheme(@"native-minimal", @"Native Minimal", @{
        @"windowBg": ThemeColor(@"#1C1C1C"),
        @"titlebarBg": ThemeColor(@"#232323"),
        @"paneActiveBg": ThemeColor(@"#1E1E1E"),
        @"paneInactiveBg": ThemeColor(@"#191919"),
        @"chromeActiveBg": ThemeColor(@"#1C1C1C"),
        @"chromeInactiveBg": ThemeColor(@"#181818"),
        @"filterInputBg": ThemeColor(@"#141414"),
        @"hairline": ThemeColor(@"#2C2C2C"),
        @"hairlineSubtle": ThemeColor(@"#242424"),
        @"textPrimary": ThemeColor(@"#E5E5E7"),
        @"textSecondary": ThemeColor(@"#98989D"),
        @"textMuted": ThemeColor(@"#636366"),
        @"textCut": ThemeColor(@"#58585C"),
        @"accent": ThemeColor(@"#0A84FF"),
        @"accentSoft": ThemeSoftColor(@"#0A84FF"),
        @"rowCursorActive": ThemeColor(@"#24456E"),
        @"rowCursorInactive": ThemeColor(@"#2A2A2D"),
        @"rowHover": ThemeColor(@"#26262A"),
        @"rowMultiSelectBg": ThemeColor(@"#2B2A22"),
        @"rowMultiSelectBar": ThemeColor(@"#D9A441"),
        @"folderIconActive": ThemeColor(@"#0A84FF"),
        @"folderIconInactive": ThemeAlphaColor(@"#0A84FF", 0.55),
        @"diffOnlyBg": ThemeColor(@"#2E2438"),
        @"diffOnlyFg": ThemeColor(@"#C084FC"),
        @"diffNewBg": ThemeColor(@"#1E3326"),
        @"diffNewFg": ThemeColor(@"#4ADE80"),
        @"diffOldBg": ThemeColor(@"#33291E"),
        @"diffOldFg": ThemeColor(@"#FBBF24"),
        @"diffSizeBg": ThemeColor(@"#1E2B38"),
        @"diffSizeFg": ThemeColor(@"#60A5FA"),
    }, YES);

    HyklTheme *nord = MakeTheme(@"nord", @"Nord", @{
        @"windowBg": ThemeColor(@"#272C36"),
        @"titlebarBg": ThemeColor(@"#3B4252"),
        @"paneActiveBg": ThemeColor(@"#2E3440"),
        @"paneInactiveBg": ThemeColor(@"#272C36"),
        @"chromeActiveBg": ThemeColor(@"#3B4252"),
        @"chromeInactiveBg": ThemeColor(@"#323946"),
        @"filterInputBg": ThemeColor(@"#242933"),
        @"hairline": ThemeColor(@"#4C566A"),
        @"hairlineSubtle": ThemeColor(@"#434C5E"),
        @"textPrimary": ThemeColor(@"#ECEFF4"),
        @"textSecondary": ThemeColor(@"#D8DEE9"),
        @"textMuted": ThemeColor(@"#81A1C1"),
        @"textCut": ThemeColor(@"#81A1C1"),
        @"accent": ThemeColor(@"#88C0D0"),
        @"accentSoft": ThemeSoftColor(@"#88C0D0"),
        @"rowCursorActive": ThemeColor(@"#434C5E"),
        @"rowCursorInactive": ThemeColor(@"#3B4252"),
        @"rowHover": ThemeColor(@"#3B4252"),
        @"rowMultiSelectBg": ThemeColor(@"#3E4452"),
        @"rowMultiSelectBar": ThemeColor(@"#EBCB8B"),
        @"folderIconActive": ThemeColor(@"#88C0D0"),
        @"folderIconInactive": ThemeAlphaColor(@"#88C0D0", 0.55),
        @"diffOnlyBg": ThemeSoftColor(@"#B48EAD"),
        @"diffOnlyFg": ThemeColor(@"#B48EAD"),
        @"diffNewBg": ThemeSoftColor(@"#A3BE8C"),
        @"diffNewFg": ThemeColor(@"#A3BE8C"),
        @"diffOldBg": ThemeSoftColor(@"#D08770"),
        @"diffOldFg": ThemeColor(@"#D08770"),
        @"diffSizeBg": ThemeSoftColor(@"#8FBCBB"),
        @"diffSizeFg": ThemeColor(@"#8FBCBB"),
    }, YES);

    HyklTheme *catppuccinMocha = MakeTheme(@"catppuccin-mocha", @"Catppuccin Mocha", @{
        @"windowBg": ThemeColor(@"#181825"),
        @"titlebarBg": ThemeColor(@"#11111B"),
        @"paneActiveBg": ThemeColor(@"#1E1E2E"),
        @"paneInactiveBg": ThemeColor(@"#181825"),
        @"chromeActiveBg": ThemeColor(@"#11111B"),
        @"chromeInactiveBg": ThemeColor(@"#181825"),
        @"filterInputBg": ThemeColor(@"#11111B"),
        @"hairline": ThemeColor(@"#45475A"),
        @"hairlineSubtle": ThemeColor(@"#313244"),
        @"textPrimary": ThemeColor(@"#CDD6F4"),
        @"textSecondary": ThemeColor(@"#B4BEFE"),
        @"textMuted": ThemeColor(@"#585B70"),
        @"textCut": ThemeColor(@"#585B70"),
        @"accent": ThemeColor(@"#CBA6F7"),
        @"accentSoft": ThemeSoftColor(@"#CBA6F7"),
        @"rowCursorActive": ThemeColor(@"#313244"),
        @"rowCursorInactive": ThemeColor(@"#262738"),
        @"rowHover": ThemeColor(@"#262738"),
        @"rowMultiSelectBg": ThemeColor(@"#332E3C"),
        @"rowMultiSelectBar": ThemeColor(@"#F9E2AF"),
        @"folderIconActive": ThemeColor(@"#CBA6F7"),
        @"folderIconInactive": ThemeAlphaColor(@"#CBA6F7", 0.55),
        @"diffOnlyBg": ThemeSoftColor(@"#F5C2E7"),
        @"diffOnlyFg": ThemeColor(@"#F5C2E7"),
        @"diffNewBg": ThemeSoftColor(@"#A6E3A1"),
        @"diffNewFg": ThemeColor(@"#A6E3A1"),
        @"diffOldBg": ThemeSoftColor(@"#FAB387"),
        @"diffOldFg": ThemeColor(@"#FAB387"),
        @"diffSizeBg": ThemeSoftColor(@"#89DCEB"),
        @"diffSizeFg": ThemeColor(@"#89DCEB"),
    }, YES);

    HyklTheme *gruvboxDark = MakeTheme(@"gruvbox-dark", @"Gruvbox Dark", @{
        @"windowBg": ThemeColor(@"#1D2021"),
        @"titlebarBg": ThemeColor(@"#32302F"),
        @"paneActiveBg": ThemeColor(@"#282828"),
        @"paneInactiveBg": ThemeColor(@"#1D2021"),
        @"chromeActiveBg": ThemeColor(@"#32302F"),
        @"chromeInactiveBg": ThemeColor(@"#262423"),
        @"filterInputBg": ThemeColor(@"#1D2021"),
        @"hairline": ThemeColor(@"#504945"),
        @"hairlineSubtle": ThemeColor(@"#3C3836"),
        @"textPrimary": ThemeColor(@"#EBDBB2"),
        @"textSecondary": ThemeColor(@"#A89984"),
        @"textMuted": ThemeColor(@"#928374"),
        @"textCut": ThemeColor(@"#928374"),
        @"accent": ThemeColor(@"#FE8019"),
        @"accentSoft": ThemeColor(@"#3C3836"),
        @"rowCursorActive": ThemeColor(@"#3C3836"),
        @"rowCursorInactive": ThemeColor(@"#32302F"),
        @"rowHover": ThemeColor(@"#32302F"),
        @"rowMultiSelectBg": ThemeColor(@"#32361A"),
        @"rowMultiSelectBar": ThemeColor(@"#B8BB26"),
        @"folderIconActive": ThemeColor(@"#83A598"),
        @"folderIconInactive": ThemeColor(@"#458588"),
        @"diffOnlyBg": ThemeColor(@"#442E3B"),
        @"diffOnlyFg": ThemeColor(@"#D3869B"),
        @"diffNewBg": ThemeColor(@"#2D381E"),
        @"diffNewFg": ThemeColor(@"#B8BB26"),
        @"diffOldBg": ThemeColor(@"#422B1E"),
        @"diffOldFg": ThemeColor(@"#FABD2F"),
        @"diffSizeBg": ThemeColor(@"#233538"),
        @"diffSizeFg": ThemeColor(@"#8EC07C"),
    }, YES);

    HyklTheme *adwaitaWhite = MakeTheme(@"adwaita-white", @"Adwaita White", @{
        @"windowBg": ThemeColor(@"#F6F5F4"),
        @"titlebarBg": ThemeColor(@"#F6F5F4"),
        @"paneActiveBg": ThemeColor(@"#FFFFFF"),
        @"paneInactiveBg": ThemeColor(@"#F6F5F4"),
        @"chromeActiveBg": ThemeColor(@"#F6F5F4"),
        @"chromeInactiveBg": ThemeColor(@"#ECEBE9"),
        @"filterInputBg": ThemeColor(@"#FFFFFF"),
        @"hairline": ThemeColor(@"#DEDDDA"),
        @"hairlineSubtle": ThemeColor(@"#E8E7E4"),
        @"textPrimary": ThemeColor(@"#241F31"),
        @"textSecondary": ThemeColor(@"#5E5C64"),
        @"textMuted": ThemeColor(@"#9A9996"),
        @"textCut": ThemeColor(@"#9A9996"),
        @"accent": ThemeColor(@"#3584E4"),
        @"accentSoft": ThemeSoftColor(@"#3584E4"),
        @"rowCursorActive": ThemeColor(@"#DCE9F9"),
        @"rowCursorInactive": ThemeColor(@"#E8E7E4"),
        @"rowHover": ThemeColor(@"#ECEBE9"),
        @"rowMultiSelectBg": ThemeColor(@"#FDF4D0"),
        @"rowMultiSelectBar": ThemeColor(@"#F6D32D"),
        @"folderIconActive": ThemeColor(@"#3584E4"),
        @"folderIconInactive": ThemeAlphaColor(@"#3584E4", 0.55),
        @"diffOnlyBg": ThemeSoftColor(@"#9141AC"),
        @"diffOnlyFg": ThemeColor(@"#9141AC"),
        @"diffNewBg": ThemeSoftColor(@"#2EC27E"),
        @"diffNewFg": ThemeColor(@"#2EC27E"),
        @"diffOldBg": ThemeSoftColor(@"#FF7800"),
        @"diffOldFg": ThemeColor(@"#FF7800"),
        @"diffSizeBg": ThemeSoftColor(@"#1C71D8"),
        @"diffSizeFg": ThemeColor(@"#1C71D8"),
    }, NO);

    HyklTheme *greenTerminal = MakeTheme(@"green-terminal", @"Green Terminal", @{
        @"windowBg": ThemeColor(@"#050805"),
        @"titlebarBg": ThemeColor(@"#0D1A0D"),
        @"paneActiveBg": ThemeColor(@"#0A120A"),
        @"paneInactiveBg": ThemeColor(@"#050805"),
        @"chromeActiveBg": ThemeColor(@"#0D1A0D"),
        @"chromeInactiveBg": ThemeColor(@"#070F07"),
        @"filterInputBg": ThemeColor(@"#050805"),
        @"hairline": ThemeColor(@"#1B381B"),
        @"hairlineSubtle": ThemeColor(@"#132613"),
        @"textPrimary": ThemeColor(@"#33FF66"),
        @"textSecondary": ThemeColor(@"#00C832"),
        @"textMuted": ThemeColor(@"#398A39"),
        @"textCut": ThemeColor(@"#398A39"),
        @"accent": ThemeColor(@"#00FF41"),
        @"accentSoft": ThemeSoftColor(@"#00FF41"),
        @"rowCursorActive": ThemeColor(@"#132613"),
        @"rowCursorInactive": ThemeColor(@"#0D1A0D"),
        @"rowHover": ThemeColor(@"#0D1A0D"),
        @"rowMultiSelectBg": ThemeColor(@"#1B381B"),
        @"rowMultiSelectBar": ThemeColor(@"#99FFB3"),
        @"folderIconActive": ThemeColor(@"#00FF41"),
        @"folderIconInactive": ThemeAlphaColor(@"#00FF41", 0.55),
        @"diffOnlyBg": ThemeSoftColor(@"#CCFFD9"),
        @"diffOnlyFg": ThemeColor(@"#CCFFD9"),
        @"diffNewBg": ThemeSoftColor(@"#66FF8C"),
        @"diffNewFg": ThemeColor(@"#66FF8C"),
        @"diffOldBg": ThemeSoftColor(@"#45A845"),
        @"diffOldFg": ThemeColor(@"#45A845"),
        @"diffSizeBg": ThemeSoftColor(@"#00E639"),
        @"diffSizeFg": ThemeColor(@"#00E639"),
    }, YES);

    return @[ nativeMinimal, nord, catppuccinMocha, gruvboxDark, adwaitaWhite, greenTerminal ];
}

#pragma mark - ThemeManager

static NSString *const kHyklThemeIdentifierKey = @"HyklThemeIdentifier";
static NSString *const kHyklCornerRadiusKey = @"HyklCornerRadius";
static NSString *const kHyklRowHeightKey = @"HyklRowHeight";
static NSString *const kHyklRowDensityKey = @"HyklRowDensity";
static NSString *const kHyklIconStyleKey = @"HyklIconStyle";
static NSString *const kHyklTypographyKey = @"HyklTypography";
static NSString *const kHyklMonoUIKey = @"HyklMonoUI";
static NSString *const kHyklBorderlessWindowKey = @"HyklBorderlessWindow";
static NSString *const kHyklPinnedPathsKey = @"HyklPinnedPaths";

@interface ThemeManager ()
@property (nonatomic, strong, readwrite) HyklTheme *currentTheme;
@property (nonatomic, copy, readwrite) NSArray<HyklTheme *> *allThemes;
- (void)notifyThemeDidChange;
- (void)writeExternalThemeIdentifier:(NSString *)identifier;
- (void)postDistributedThemeIdentifier:(NSString *)identifier;
- (void)distributedThemeDidChange:(NSNotification *)notification;
@end

@implementation ThemeManager

+ (instancetype)sharedManager
{
    static ThemeManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[ThemeManager alloc] init];
    });
    return manager;
}

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _allThemes = BuildThemes();
        NSString *stored = nil;
        NSError *readError = nil;
        NSString *external = [NSString stringWithContentsOfFile:HyklThemeSyncPath()
                                                       encoding:NSUTF8StringEncoding
                                                          error:&readError];
        if (external.length > 0) {
            NSArray<NSString *> *lines = [external componentsSeparatedByCharactersInSet:
                [NSCharacterSet newlineCharacterSet]];
            stored = [lines.firstObject stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
        HyklTheme *selected = FindTheme(_allThemes, stored);
        if (selected == nil) {
            stored = [[NSUserDefaults standardUserDefaults] stringForKey:kHyklThemeIdentifierKey];
            selected = FindTheme(_allThemes, stored);
        } else {
            [[NSUserDefaults standardUserDefaults] setObject:selected.identifier
                                                      forKey:kHyklThemeIdentifierKey];
        }
        _currentTheme = selected ?: _allThemes.firstObject;
        [[NSDistributedNotificationCenter defaultCenter]
            addObserver:self
               selector:@selector(distributedThemeDidChange:)
                   name:kHyklThemeSyncDistributedNotification
                 object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

- (void)writeExternalThemeIdentifier:(NSString *)identifier
{
    NSString *directory = HyklThemeSyncDirectory();
    NSFileManager *manager = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if (![manager fileExistsAtPath:directory isDirectory:&isDirectory]) {
        [manager createDirectoryAtPath:directory
           withIntermediateDirectories:YES
                            attributes:@{ NSFilePosixPermissions : @0755 }
                                 error:nil];
    }
    (void)chmod(directory.fileSystemRepresentation, 0755);
    NSString *contents = [identifier stringByAppendingString:@"\n"];
    NSData *data = [contents dataUsingEncoding:NSUTF8StringEncoding];
    [data writeToFile:HyklThemeSyncPath() atomically:YES];
}

- (void)postDistributedThemeIdentifier:(NSString *)identifier
{
    [[NSDistributedNotificationCenter defaultCenter]
        postNotificationName:kHyklThemeSyncDistributedNotification
                      object:identifier
                    userInfo:nil
          deliverImmediately:YES];
}

- (void)distributedThemeDidChange:(NSNotification *)notification
{
    id object = notification.object;
    if (![object isKindOfClass:[NSString class]]) {
        return;
    }
    NSString *identifier = (NSString *)object;
    void (^apply)(void) = ^{
        HyklTheme *selected = FindTheme(self.allThemes, identifier);
        if (selected == nil
            || [selected.identifier isEqualToString:self.currentTheme.identifier]) {
            return;
        }
        self.currentTheme = selected;
        [[NSUserDefaults standardUserDefaults] setObject:selected.identifier
                                                  forKey:kHyklThemeIdentifierKey];
        [self notifyThemeDidChange];
    };
    if ([NSThread isMainThread]) {
        apply();
    } else {
        dispatch_async(dispatch_get_main_queue(), apply);
    }
}

- (void)notifyThemeDidChange
{
    void (^notify)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:HyklThemeDidChangeNotification
                                                            object:self];
    };
    if ([NSThread isMainThread]) {
        notify();
    } else {
        dispatch_async(dispatch_get_main_queue(), notify);
    }
}

- (void)selectThemeWithIdentifier:(NSString *)identifier
{
    HyklTheme *selected = FindTheme(self.allThemes, identifier);
    if (selected == nil) {
        return;
    }
    self.currentTheme = selected;
    [[NSUserDefaults standardUserDefaults] setObject:selected.identifier
                                              forKey:kHyklThemeIdentifierKey];
    [self writeExternalThemeIdentifier:selected.identifier];
    [self postDistributedThemeIdentifier:selected.identifier];
    [self notifyThemeDidChange];
}

- (CGFloat)cornerRadius
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    double value = [defaults objectForKey:kHyklCornerRadiusKey] != nil
        ? [defaults doubleForKey:kHyklCornerRadiusKey] : 4.0;
    return value <= 2.0 ? 0.0 : (value <= 6.0 ? 4.0 : 8.0);
}

- (void)setCornerRadius:(CGFloat)radius
{
    CGFloat normalized = radius < 2.0 ? 0.0 : (radius < 6.0 ? 4.0 : 8.0);
    if (self.cornerRadius == normalized) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setDouble:normalized forKey:kHyklCornerRadiusKey];
    [self notifyThemeDidChange];
}

- (HyklRowDensity)rowDensity
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:kHyklRowDensityKey] != nil) {
        NSInteger value = [defaults integerForKey:kHyklRowDensityKey];
        if (value == HyklRowDensityComfortable) {
            return HyklRowDensityComfortable;
        }
        if (value == HyklRowDensityBalanced) {
            return HyklRowDensityBalanced;
        }
        return HyklRowDensityCompact;
    }
    if ([defaults objectForKey:kHyklRowHeightKey] != nil) {
        double value = [defaults doubleForKey:kHyklRowHeightKey];
        if (value < 24.0) {
            return HyklRowDensityCompact;
        }
        if (value < 28.0) {
            return HyklRowDensityBalanced;
        }
        return HyklRowDensityComfortable;
    }
    return HyklRowDensityBalanced;
}

- (void)setRowDensity:(HyklRowDensity)density
{
    HyklRowDensity normalized = HyklRowDensityCompact;
    if (density == HyklRowDensityComfortable) {
        normalized = HyklRowDensityComfortable;
    } else if (density == HyklRowDensityBalanced) {
        normalized = HyklRowDensityBalanced;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL stored = [defaults objectForKey:kHyklRowDensityKey] != nil;
    if (stored && self.rowDensity == normalized) {
        return;
    }
    [defaults setInteger:normalized forKey:kHyklRowDensityKey];
    [defaults removeObjectForKey:kHyklRowHeightKey];
    [self notifyThemeDidChange];
}

- (CGFloat)rowHeight
{
    switch (self.rowDensity) {
        case HyklRowDensityCompact: return 22.0;
        case HyklRowDensityBalanced: return 26.0;
        case HyklRowDensityComfortable: return 30.0;
    }
    return 26.0;
}

- (void)setRowHeight:(CGFloat)height
{
    HyklRowDensity density = height < 24.0 ? HyklRowDensityCompact
        : (height < 28.0 ? HyklRowDensityBalanced : HyklRowDensityComfortable);
    [self setRowDensity:density];
}

- (HyklIconStyle)iconStyle
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:kHyklIconStyleKey] == nil) {
        return HyklIconStyleMinimal;
    }
    return [defaults integerForKey:kHyklIconStyleKey] == HyklIconStyleSystem
        ? HyklIconStyleSystem : HyklIconStyleMinimal;
}

- (void)setIconStyle:(HyklIconStyle)style
{
    HyklIconStyle normalized = style == HyklIconStyleSystem
        ? HyklIconStyleSystem : HyklIconStyleMinimal;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL stored = [defaults objectForKey:kHyklIconStyleKey] != nil;
    if (stored && self.iconStyle == normalized) {
        return;
    }
    [defaults setInteger:normalized forKey:kHyklIconStyleKey];
    [self notifyThemeDidChange];
}

- (HyklTypography)typography
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:kHyklTypographyKey] != nil) {
        NSInteger value = [defaults integerForKey:kHyklTypographyKey];
        if (value == HyklTypographyRounded) {
            return HyklTypographyRounded;
        }
        if (value == HyklTypographyMono) {
            return HyklTypographyMono;
        }
        return HyklTypographySystem;
    }
    if ([defaults objectForKey:kHyklMonoUIKey] != nil
        && [defaults boolForKey:kHyklMonoUIKey]) {
        return HyklTypographyMono;
    }
    return HyklTypographySystem;
}

- (void)setTypography:(HyklTypography)typography
{
    HyklTypography normalized = HyklTypographySystem;
    if (typography == HyklTypographyRounded) {
        normalized = HyklTypographyRounded;
    } else if (typography == HyklTypographyMono) {
        normalized = HyklTypographyMono;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL stored = [defaults objectForKey:kHyklTypographyKey] != nil;
    if (stored && self.typography == normalized) {
        return;
    }
    [defaults setInteger:normalized forKey:kHyklTypographyKey];
    [defaults removeObjectForKey:kHyklMonoUIKey];
    [self notifyThemeDidChange];
}

- (BOOL)monoUI
{
    return self.typography == HyklTypographyMono;
}

- (void)setMonoUI:(BOOL)monoUI
{
    [self setTypography:monoUI ? HyklTypographyMono : HyklTypographySystem];
}

- (BOOL)borderlessWindow
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:kHyklBorderlessWindowKey];
}

- (void)setBorderlessWindow:(BOOL)borderless
{
    if (self.borderlessWindow == borderless) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setBool:borderless forKey:kHyklBorderlessWindowKey];
    [self notifyThemeDidChange];
}

- (NSArray<NSString *> *)pinnedPaths
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *stored = [defaults arrayForKey:kHyklPinnedPathsKey];
    NSMutableArray<NSString *> *pins = [NSMutableArray arrayWithCapacity:9];
    for (NSUInteger i = 0; i < 9; i++) {
        NSString *path = @"";
        if (stored != nil && i < stored.count && [stored[i] isKindOfClass:[NSString class]]) {
            path = stored[i];
        } else if (stored == nil) {
            path = kDefaultPins[i];
        }
        [pins addObject:path];
    }
    return [pins copy];
}

- (NSString *)pinnedPathAtIndex:(NSUInteger)index
{
    NSArray<NSString *> *pins = self.pinnedPaths;
    return index < pins.count ? pins[index] : @"";
}

- (void)setPinnedPath:(NSString *)path atIndex:(NSUInteger)index
{
    if (index >= 9 || ![path isKindOfClass:[NSString class]]) {
        return;
    }
    NSMutableArray<NSString *> *pins = [self.pinnedPaths mutableCopy];
    NSString *clean = [path stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([pins[index] isEqualToString:clean]) {
        return;
    }
    pins[index] = clean;
    [[NSUserDefaults standardUserDefaults] setObject:[pins copy] forKey:kHyklPinnedPathsKey];
    [self notifyThemeDidChange];
}

- (NSInteger)togglePinnedPath:(NSString *)path
{
    NSString *standardized = [[path stringByExpandingTildeInPath] stringByStandardizingPath];
    if (standardized.length == 0) {
        return -1;
    }
    NSMutableArray<NSString *> *pins = [self.pinnedPaths mutableCopy];
    for (NSUInteger i = 0; i < pins.count; i++) {
        NSString *candidate = [[pins[i] stringByExpandingTildeInPath] stringByStandardizingPath];
        if (pins[i].length > 0 && [candidate isEqualToString:standardized]) {
            pins[i] = @"";
            [[NSUserDefaults standardUserDefaults] setObject:[pins copy] forKey:kHyklPinnedPathsKey];
            [self notifyThemeDidChange];
            return 0;
        }
    }
    for (NSUInteger i = 0; i < pins.count; i++) {
        if (pins[i].length == 0) {
            pins[i] = standardized;
            [[NSUserDefaults standardUserDefaults] setObject:[pins copy] forKey:kHyklPinnedPathsKey];
            [self notifyThemeDidChange];
            return (NSInteger)i + 1;
        }
    }
    return -1;
}

- (void)resetDefaults
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setDouble:4.0 forKey:kHyklCornerRadiusKey];
    [defaults setInteger:HyklRowDensityBalanced forKey:kHyklRowDensityKey];
    [defaults removeObjectForKey:kHyklRowHeightKey];
    [defaults setInteger:HyklIconStyleMinimal forKey:kHyklIconStyleKey];
    [defaults setInteger:HyklTypographySystem forKey:kHyklTypographyKey];
    [defaults removeObjectForKey:kHyklMonoUIKey];
    [defaults setBool:NO forKey:kHyklBorderlessWindowKey];
    [defaults setObject:@[@"~", @"~/Desktop", @"~/Documents", @"~/Downloads", @"/tmp",
                          @"", @"", @"", @""] forKey:kHyklPinnedPathsKey];
    HyklTheme *defaultTheme = self.allThemes.firstObject;
    if (defaultTheme != nil) {
        self.currentTheme = defaultTheme;
        [defaults setObject:defaultTheme.identifier forKey:kHyklThemeIdentifierKey];
        [self writeExternalThemeIdentifier:defaultTheme.identifier];
        [self postDistributedThemeIdentifier:defaultTheme.identifier];
    }
    [self notifyThemeDidChange];
}

static NSFont *ThemeFontWithTypography(CGFloat size, NSFontWeight weight,
                                      HyklTypography typography)
{
    NSFont *base = [NSFont systemFontOfSize:size weight:weight];
    if (base == nil) {
        return nil;
    }
    if (typography == HyklTypographyMono) {
        NSFontDescriptor *descriptor =
            [base.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignMonospaced];
        NSFont *font = descriptor != nil
            ? [NSFont fontWithDescriptor:descriptor size:size] : nil;
        return font ?: [NSFont monospacedSystemFontOfSize:size weight:weight];
    }
    NSFontDescriptorSystemDesign design = typography == HyklTypographyRounded
        ? NSFontDescriptorSystemDesignRounded : NSFontDescriptorSystemDesignDefault;
    NSFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorWithDesign:design];
    if (descriptor != nil) {
        NSFont *font = [NSFont fontWithDescriptor:descriptor size:size];
        if (font != nil) {
            return font;
        }
    }
    return base;
}

+ (NSFont *)uiFont
{
    return ThemeFontWithTypography(12.5, NSFontWeightRegular,
                                   ThemeManager.sharedManager.typography);
}

+ (NSFont *)uiSmallFont
{
    return ThemeFontWithTypography(12.0, NSFontWeightRegular,
                                   ThemeManager.sharedManager.typography);
}

+ (NSFont *)monoFont
{
    return [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular];
}

+ (NSFont *)badgeFont
{
    return [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightMedium];
}

- (NSFont *)uiFont
{
    return ThemeFontWithTypography(12.5, NSFontWeightRegular, self.typography);
}

- (NSFont *)uiSmallFont
{
    return ThemeFontWithTypography(12.0, NSFontWeightRegular, self.typography);
}

- (NSFont *)monoFont { return [ThemeManager monoFont]; }
- (NSFont *)badgeFont { return [ThemeManager badgeFont]; }

+ (CGFloat)titlebarH { return 36.0; }
+ (CGFloat)tabbarH { return 26.0; }
+ (CGFloat)pathbarH { return 28.0; }
+ (CGFloat)filterbarH { return 28.0; }
+ (CGFloat)colHeaderH { return 22.0; }
+ (CGFloat)rowH { return 24.0; }
+ (CGFloat)statusbarH { return 24.0; }
+ (CGFloat)padX { return 10.0; }

- (CGFloat)titlebarH { return [ThemeManager titlebarH]; }
- (CGFloat)tabbarH { return [ThemeManager tabbarH]; }
- (CGFloat)pathbarH { return [ThemeManager pathbarH]; }
- (CGFloat)filterbarH { return [ThemeManager filterbarH]; }
- (CGFloat)colHeaderH { return [ThemeManager colHeaderH]; }
- (CGFloat)rowH { return [ThemeManager rowH]; }
- (CGFloat)statusbarH { return [ThemeManager statusbarH]; }
- (CGFloat)padX { return [ThemeManager padX]; }

@end
