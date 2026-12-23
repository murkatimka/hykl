#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const HyklThemeDidChangeNotification;

typedef NS_ENUM(NSInteger, HyklIconStyle) {
    HyklIconStyleSystem = 0,
    HyklIconStyleMinimal = 1,
};

typedef NS_ENUM(NSInteger, HyklRowDensity) {
    HyklRowDensityCompact = 0,
    HyklRowDensityBalanced = 1,
    HyklRowDensityComfortable = 2,
};

typedef NS_ENUM(NSInteger, HyklTypography) {
    HyklTypographySystem = 0,
    HyklTypographyMono = 1,
    HyklTypographyRounded = 2,
};

/* Immutable design-token theme used by the refreshed UI. */
@interface HyklTheme : NSObject

@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *displayName;
@property (nonatomic, copy, readonly) NSString *name;

@property (nonatomic, strong, readonly) NSColor *windowBg;
@property (nonatomic, strong, readonly) NSColor *titlebarBg;
@property (nonatomic, strong, readonly) NSColor *paneActiveBg;
@property (nonatomic, strong, readonly) NSColor *paneInactiveBg;
@property (nonatomic, strong, readonly) NSColor *chromeActiveBg;
@property (nonatomic, strong, readonly) NSColor *chromeInactiveBg;
@property (nonatomic, strong, readonly) NSColor *filterInputBg;
@property (nonatomic, strong, readonly) NSColor *hairline;
@property (nonatomic, strong, readonly) NSColor *hairlineSubtle;
@property (nonatomic, strong, readonly) NSColor *textPrimary;
@property (nonatomic, strong, readonly) NSColor *textSecondary;
@property (nonatomic, strong, readonly) NSColor *textMuted;
@property (nonatomic, strong, readonly) NSColor *textCut;
@property (nonatomic, strong, readonly) NSColor *accent;
@property (nonatomic, strong, readonly) NSColor *accentSoft;
@property (nonatomic, strong, readonly) NSColor *rowCursorActive;
@property (nonatomic, strong, readonly) NSColor *rowCursorInactive;
@property (nonatomic, strong, readonly) NSColor *rowHover;
@property (nonatomic, strong, readonly) NSColor *rowMultiSelectBg;
@property (nonatomic, strong, readonly) NSColor *rowMultiSelectBar;
@property (nonatomic, strong, readonly) NSColor *folderIconActive;
@property (nonatomic, strong, readonly) NSColor *folderIconInactive;
@property (nonatomic, strong, readonly) NSColor *diffOnlyBg;
@property (nonatomic, strong, readonly) NSColor *diffOnlyFg;
@property (nonatomic, strong, readonly) NSColor *diffNewBg;
@property (nonatomic, strong, readonly) NSColor *diffNewFg;
@property (nonatomic, strong, readonly) NSColor *diffOldBg;
@property (nonatomic, strong, readonly) NSColor *diffOldFg;
@property (nonatomic, strong, readonly) NSColor *diffSizeBg;
@property (nonatomic, strong, readonly) NSColor *diffSizeFg;
@property (nonatomic, assign, readonly) BOOL isDark;

@end

@interface ThemeManager : NSObject

+ (instancetype)sharedManager;

@property (nonatomic, strong, readonly) HyklTheme *currentTheme;
@property (nonatomic, copy, readonly) NSArray<HyklTheme *> *allThemes;

- (void)selectThemeWithIdentifier:(NSString *)identifier;

/* General preferences and pinned paths, persisted in NSUserDefaults. */
@property (nonatomic, assign, readonly) CGFloat cornerRadius;
@property (nonatomic, assign, readonly) HyklRowDensity rowDensity;
@property (nonatomic, assign, readonly) CGFloat rowHeight;
@property (nonatomic, assign, readonly) HyklIconStyle iconStyle;
@property (nonatomic, assign, readonly) HyklTypography typography;
@property (nonatomic, assign, readonly) BOOL monoUI;
@property (nonatomic, assign, readonly) BOOL borderlessWindow;
@property (nonatomic, copy, readonly) NSArray<NSString *> *pinnedPaths;

- (void)setCornerRadius:(CGFloat)radius;
- (void)setRowDensity:(HyklRowDensity)density;
- (void)setRowHeight:(CGFloat)height;
- (void)setIconStyle:(HyklIconStyle)style;
- (void)setTypography:(HyklTypography)typography;
- (void)setMonoUI:(BOOL)monoUI;
- (void)setBorderlessWindow:(BOOL)borderless;

/* Slots use zero-based indices at the API boundary and are displayed as 1..9. */
- (NSString *)pinnedPathAtIndex:(NSUInteger)index;
- (void)setPinnedPath:(NSString *)path atIndex:(NSUInteger)index;
/* Returns slot index + 1 when pinned, 0 when unpinned, -1 when no slot is free. */
- (NSInteger)togglePinnedPath:(NSString *)path;
- (void)resetDefaults;

/* Shared typography helpers. */
@property (class, nonatomic, readonly) NSFont *uiFont;
@property (class, nonatomic, readonly) NSFont *uiSmallFont;
@property (class, nonatomic, readonly) NSFont *monoFont;
@property (class, nonatomic, readonly) NSFont *badgeFont;
- (NSFont *)uiFont;
- (NSFont *)uiSmallFont;
- (NSFont *)monoFont;
- (NSFont *)badgeFont;

/* Shared layout metrics. */
@property (class, nonatomic, readonly) CGFloat titlebarH;
@property (class, nonatomic, readonly) CGFloat tabbarH;
@property (class, nonatomic, readonly) CGFloat pathbarH;
@property (class, nonatomic, readonly) CGFloat filterbarH;
@property (class, nonatomic, readonly) CGFloat colHeaderH;
@property (class, nonatomic, readonly) CGFloat rowH;
@property (class, nonatomic, readonly) CGFloat statusbarH;
@property (class, nonatomic, readonly) CGFloat padX;
- (CGFloat)titlebarH;
- (CGFloat)tabbarH;
- (CGFloat)pathbarH;
- (CGFloat)filterbarH;
- (CGFloat)colHeaderH;
- (CGFloat)rowH;
- (CGFloat)statusbarH;
- (CGFloat)padX;

@end

NS_ASSUME_NONNULL_END
