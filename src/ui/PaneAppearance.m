#import "PaneAppearance.h"

#import "ThemeManager.h"

@implementation HyklPaneAppearance

+ (void)styleField:(NSTextField *)field
             theme:(HyklTheme *)theme
             color:(NSColor *)color
{
    field.bezeled = NO;
    field.drawsBackground = YES;
    field.backgroundColor = theme.filterInputBg;
    field.textColor = color;
    field.font = [ThemeManager uiSmallFont];
    field.wantsLayer = YES;
    field.layer.cornerRadius = ThemeManager.sharedManager.cornerRadius;
    field.layer.backgroundColor = theme.filterInputBg.CGColor;
}

+ (void)applyTheme:(HyklTheme *)theme
             root:(NSView *)root
            table:(NSTableView *)table
         pathField:(NSTextField *)pathField
       filterField:(NSSearchField *)filterField
           tabBar:(NSStackView *)tabBar
       statusField:(NSTextField *)statusField
            active:(BOOL)active
{
    CGFloat radius = ThemeManager.sharedManager.cornerRadius;
    root.wantsLayer = YES;
    root.layer.backgroundColor = (active ? theme.paneActiveBg : theme.paneInactiveBg).CGColor;
    root.layer.cornerRadius = radius;
    root.layer.masksToBounds = YES;

    [self styleField:pathField theme:theme color:active ? theme.textPrimary : theme.textSecondary];
    [self styleField:filterField theme:theme color:theme.textPrimary];
    statusField.font = [ThemeManager monoFont];
    statusField.textColor = theme.textSecondary;
    tabBar.wantsLayer = YES;
    tabBar.layer.backgroundColor = (active ? theme.chromeActiveBg : theme.chromeInactiveBg).CGColor;
    for (NSView *view in tabBar.arrangedSubviews) {
        if ([view isKindOfClass:[NSButton class]]) {
            NSButton *button = (NSButton *)view;
            button.wantsLayer = YES;
            button.layer.cornerRadius = radius;
            button.font = [ThemeManager uiSmallFont];
        }
    }
    table.backgroundColor = active ? theme.paneActiveBg : theme.paneInactiveBg;
    table.rowHeight = ThemeManager.sharedManager.rowHeight;
    table.usesAlternatingRowBackgroundColors = NO;
    table.gridColor = theme.hairlineSubtle;
}

@end
