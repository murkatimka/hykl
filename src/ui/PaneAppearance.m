#import "PaneAppearance.h"

#import "ThemeManager.h"

@implementation HyklPaneAppearance

+ (void)styleField:(NSTextField *)field
             theme:(HyklThemeManager *)theme
          fontSize:(CGFloat)fontSize
             color:(NSColor *)color
{
    field.bezeled = NO;
    field.drawsBackground = YES;
    field.backgroundColor = theme.palette.bgSecondary;
    field.textColor = color;
    field.font = [theme fontOfSize:fontSize weight:NSFontWeightRegular];
    field.wantsLayer = YES;
    field.layer.cornerRadius = theme.cornerRadius;
    field.layer.backgroundColor = theme.palette.bgSecondary.CGColor;
}

+ (void)applyTheme:(HyklThemeManager *)theme
             root:(NSView *)root
            table:(NSTableView *)table
         pathField:(NSTextField *)pathField
       filterField:(NSSearchField *)filterField
           tabBar:(NSStackView *)tabBar
       statusField:(NSTextField *)statusField
            active:(BOOL)active
{
    root.wantsLayer = YES;
    root.layer.backgroundColor = (active ? theme.palette.bgActivePane : theme.palette.bgPrimary).CGColor;
    root.layer.cornerRadius = theme.cornerRadius;
    root.layer.masksToBounds = YES;

    [self styleField:pathField theme:theme fontSize:12.0 color:theme.palette.textPrimary];
    [self styleField:filterField theme:theme fontSize:12.0 color:theme.palette.textPrimary];
    statusField.font = [theme fontOfSize:10.0 weight:NSFontWeightRegular];
    statusField.textColor = theme.palette.textMuted;
    tabBar.wantsLayer = YES;
    tabBar.layer.backgroundColor = NSColor.clearColor.CGColor;
    for (NSView *view in tabBar.arrangedSubviews) {
        if ([view isKindOfClass:[NSButton class]]) {
            NSButton *button = (NSButton *)view;
            button.wantsLayer = YES;
            button.layer.cornerRadius = theme.cornerRadius;
            button.font = [theme fontOfSize:11.0 weight:NSFontWeightRegular];
        }
    }
    table.backgroundColor = active ? theme.palette.bgActivePane : theme.palette.bgPrimary;
    table.rowHeight = theme.rowHeight;
    table.usesAlternatingRowBackgroundColors = NO;
    table.gridColor = theme.palette.separator;
}

@end
