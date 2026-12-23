#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SettingsController : NSObject
@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@property (nonatomic, assign, readonly, getter=isPresented) BOOL presented;
@property (nonatomic, assign, readonly, getter=isRecordingShortcut) BOOL recordingShortcut;

- (instancetype)initWithHostView:(NSView *)hostView;
- (void)showSettings;
- (void)toggleSettings;
- (void)dismissSettings;
@end

NS_ASSUME_NONNULL_END
