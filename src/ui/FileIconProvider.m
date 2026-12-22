#import "FileIconProvider.h"

#import "ThemeManager.h"
#import "archive.h"

#import <dispatch/dispatch.h>

@implementation HyklFileIconProvider

+ (NSString *)symbolForEntry:(const HyklEntry *)entry name:(NSString *)name
{
    if (entry->type == HYKL_ENTRY_DIR) {
        return @"folder.fill";
    }
    if (entry->type == HYKL_ENTRY_SYMLINK) {
        return @"link";
    }
    if (hykl_archive_is_supported(name.fileSystemRepresentation)) {
        return @"doc.zipper";
    }
    NSString *extension = name.pathExtension.lowercaseString;
    if ([extension isEqualToString:@"pdf"]) {
        return @"doc.richtext";
    }
    static NSSet<NSString *> *images;
    static NSSet<NSString *> *audio;
    static NSSet<NSString *> *video;
    static NSSet<NSString *> *executables;
    static NSSet<NSString *> *text;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        images = [NSSet setWithArray:@[@"png", @"jpg", @"jpeg", @"gif", @"tif", @"tiff", @"heic", @"webp", @"bmp", @"svg"]];
        audio = [NSSet setWithArray:@[@"mp3", @"m4a", @"aac", @"wav", @"flac", @"aiff", @"ogg"]];
        video = [NSSet setWithArray:@[@"mov", @"mp4", @"m4v", @"mkv", @"avi", @"webm"]];
        executables = [NSSet setWithArray:@[@"app", @"sh", @"command", @"run", @"exe"]];
        text = [NSSet setWithArray:@[@"txt", @"md", @"rtf", @"csv", @"log", @"json", @"xml", @"yaml", @"yml", @"c", @"h", @"m", @"mm", @"swift", @"py", @"js", @"ts", @"html", @"css", @"sh", @"toml", @"conf"]];
    });
    if ([images containsObject:extension]) {
        return @"photo";
    }
    if ([audio containsObject:extension]) {
        return @"music.note";
    }
    if ([video containsObject:extension]) {
        return @"film";
    }
    if ([executables containsObject:extension]) {
        return @"terminal";
    }
    return [text containsObject:extension] ? @"doc.text" : @"doc";
}

+ (NSImage *)imageForEntry:(const HyklEntry *)entry name:(NSString *)name
{
    NSString *symbol = [self symbolForEntry:entry name:name];
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    NSImage *image = cache[symbol];
    if (image == nil) {
        image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        if (image == nil) {
            image = [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
        }
        if (image != nil) {
            image = [image copy];
            image.size = NSMakeSize(16.0, 16.0);
            cache[symbol] = image;
        }
    }
    return image ?: [[NSImage alloc] initWithSize:NSMakeSize(16.0, 16.0)];
}

+ (NSColor *)tintForEntry:(const HyklEntry *)entry name:(NSString *)name
{
    HyklThemeManager *theme = [HyklThemeManager shared];
    return entry->type == HYKL_ENTRY_DIR ? theme.palette.accent : theme.palette.textMuted;
}

@end
