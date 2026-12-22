#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#import "vfs.h"

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@end

@interface AppDelegate ()
- (void)buildMainMenu;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    (void)notification;

    [self buildMainMenu];

    NSRect contentRect = NSMakeRect(0.0, 0.0, 1000.0, 650.0);
    NSWindowStyleMask styleMask = NSWindowStyleMaskTitled
                                | NSWindowStyleMaskClosable
                                | NSWindowStyleMaskMiniaturizable
                                | NSWindowStyleMaskResizable;

    NSWindow *window = [[NSWindow alloc] initWithContentRect:contentRect
                                                   styleMask:styleMask
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"Funcler";
    window.releasedWhenClosed = NO;
    [window center];

    NSView *contentView = [[NSView alloc] initWithFrame:contentRect];
    window.contentView = contentView;

    /* The version string comes from the C17 core, so this reference proves
       that src/core/vfs.c is really compiled and linked into the binary. */
    NSString *coreVersion = [NSString stringWithUTF8String:funcler_core_version()];
    NSString *versionText = [NSString stringWithFormat:@"Funcler Core %@", coreVersion];

    NSTextField *versionLabel = [NSTextField labelWithString:versionText];
    versionLabel.font = [NSFont systemFontOfSize:16.0];
    versionLabel.alignment = NSTextAlignmentCenter;
    versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [contentView addSubview:versionLabel];

    [NSLayoutConstraint activateConstraints:@[
        [versionLabel.centerXAnchor constraintEqualToAnchor:contentView.centerXAnchor],
        [versionLabel.centerYAnchor constraintEqualToAnchor:contentView.centerYAnchor],
    ]];

    self.window = window;

    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
    (void)sender;
    return YES;
}

- (void)buildMainMenu
{
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main Menu"];

    NSMenuItem *appMenuItem = [[NSMenuItem alloc] initWithTitle:@"Funcler"
                                                          action:nil
                                                   keyEquivalent:@""];
    [mainMenu addItem:appMenuItem];

    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Funcler"];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit Funcler"
                                                     action:@selector(terminate:)
                                              keyEquivalent:@"q"];
    quitItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    quitItem.target = NSApp;
    [appMenu addItem:quitItem];

    appMenuItem.submenu = appMenu;
    NSApp.mainMenu = mainMenu;
}

@end

/* NSApplication holds its delegate weakly, so the process keeps its own
   strong reference for the whole application lifetime. */
static AppDelegate *gAppDelegate = nil;

int main(void)
{
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];

        gAppDelegate = [[AppDelegate alloc] init];
        application.delegate = gAppDelegate;

        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        [application run];
    }

    return 0;
}
