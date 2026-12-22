#import "HyklWindow.h"

@implementation HyklWindow

- (BOOL)canBecomeKeyWindow
{
    return YES;
}

- (BOOL)canBecomeMainWindow
{
    return YES;
}

- (void)applyBorderlessMode:(BOOL)borderless
{
    if (borderless) {
        self.styleMask = NSWindowStyleMaskBorderless | NSWindowStyleMaskResizable;
        self.titleVisibility = NSWindowTitleHidden;
        self.titlebarAppearsTransparent = YES;
        self.movableByWindowBackground = YES;
        return;
    }
    self.styleMask = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
        | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        | NSWindowStyleMaskFullSizeContentView;
    self.titleVisibility = NSWindowTitleHidden;
    self.titlebarAppearsTransparent = YES;
    self.movableByWindowBackground = YES;
    [self standardWindowButton:NSWindowCloseButton].hidden = YES;
    [self standardWindowButton:NSWindowMiniaturizeButton].hidden = YES;
    [self standardWindowButton:NSWindowZoomButton].hidden = YES;
}

@end
