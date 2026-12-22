#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const HyklThemeDidChangeNotification;

/* The eight public color tokens used by pane, pinned-bar and window styling. */
typedef struct {
    __strong NSColor *bgPrimary;
    __strong NSColor *bgSecondary;
    __strong NSColor *bgActivePane;
    __strong NSColor *textPrimary;
    __strong NSColor *textMuted;
    __strong NSColor *accent;
    __strong NSColor *selectionBackground;
    __strong NSColor *separator;
} HyklThemePalette;

@interface HyklThemeManager : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, readonly) NSString *presetName;
@property (nonatomic, assign, readonly) HyklThemePalette palette;
@property (nonatomic, assign, readonly) CGFloat cornerRadius;
@property (nonatomic, assign, readonly) CGFloat rowHeight;
@property (nonatomic, assign, readonly) BOOL monoUI;
@property (nonatomic, assign, readonly) BOOL borderlessWindow;
@property (nonatomic, copy, readonly) NSArray<NSString *> *pinnedPaths;
@property (nonatomic, copy, readonly) NSString *configurationPath;

- (void)applyPreset:(NSString *)presetName;
- (void)applyPalette:(HyklThemePalette)palette;
- (void)setColorHex:(NSString *)hex forToken:(NSString *)token;
- (nullable NSString *)hexForColorToken:(NSString *)token;
- (NSColor *)colorForToken:(NSString *)token;
- (NSFont *)fontOfSize:(CGFloat)size weight:(NSFontWeight)weight;
- (NSFont *)digitFontOfSize:(CGFloat)size weight:(NSFontWeight)weight;

- (void)setCornerRadius:(CGFloat)radius;
- (void)setRowHeight:(CGFloat)height;
- (void)setMonoUI:(BOOL)monoUI;
- (void)setBorderlessWindow:(BOOL)borderless;

/* Slots use zero-based indices at the API boundary and are displayed as 1..9. */
- (NSString *)pinnedPathAtIndex:(NSUInteger)index;
- (void)setPinnedPath:(NSString *)path atIndex:(NSUInteger)index;
/* Returns slot index + 1 when pinned, 0 when unpinned, -1 when no slot is free. */
- (NSInteger)togglePinnedPath:(NSString *)path;
- (void)resetDefaults;
- (void)saveConfiguration;

@end

NS_ASSUME_NONNULL_END
