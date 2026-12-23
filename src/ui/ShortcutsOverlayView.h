#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ShortcutsOverlayView : NSView
@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@property (nonatomic, assign, readonly, getter=isPresented) BOOL presented;

- (instancetype)initWithHostView:(NSView *)hostView;
- (void)showOverlay;
- (void)dismissOverlay;
- (void)toggleOverlay;
@end

NS_ASSUME_NONNULL_END
