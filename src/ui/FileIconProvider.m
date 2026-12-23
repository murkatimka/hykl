#import "FileIconProvider.h"

#import "ThemeManager.h"
#import "archive.h"

#import <dispatch/dispatch.h>

static NSMutableDictionary<NSString *, NSImage *> *IconCache(void)
{
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
        [[NSNotificationCenter defaultCenter] addObserverForName:HyklThemeDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            (void)note;
            @synchronized (cache) {
                [cache removeAllObjects];
            }
        }];
    });
    return cache;
}

@implementation HyklFileIconProvider

+ (void)clearCache
{
    NSMutableDictionary<NSString *, NSImage *> *cache = IconCache();
    @synchronized (cache) {
        [cache removeAllObjects];
    }
}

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

+ (NSImage *)systemImageForEntry:(const HyklEntry *)entry
                            name:(NSString *)name
                        fullPath:(NSString *)fullPath
{
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSImage *image = nil;
    if (entry->type == HYKL_ENTRY_DIR) {
        if (fullPath.length > 0) {
            image = [workspace iconForFile:fullPath];
        }
        if (image == nil) {
            image = [workspace iconForFileType:NSFileTypeForHFSTypeCode(kGenericFolderIcon)];
        }
    } else {
        NSString *extension = name.pathExtension.lowercaseString ?: @"";
        if (extension.length > 0) {
            image = [workspace iconForFileType:extension];
        } else if (fullPath.length > 0) {
            image = [workspace iconForFile:fullPath];
        }
        if (image == nil) {
            image = [workspace iconForFileType:NSFileTypeForHFSTypeCode(kGenericDocumentIcon)];
        }
    }
    return image;
}

+ (NSImage *)imageForEntry:(const HyklEntry *)entry
                      name:(NSString *)name
                  fullPath:(NSString *)fullPath
{
    if (entry == NULL) {
        return [[NSImage alloc] initWithSize:NSMakeSize(16.0, 16.0)];
    }
    ThemeManager *manager = ThemeManager.sharedManager;
    BOOL minimal = manager.iconStyle == HyklIconStyleMinimal;
    NSString *cacheKey = nil;
    if (minimal) {
        cacheKey = [@"minimal:" stringByAppendingString:[self symbolForEntry:entry name:name]];
    } else if (entry->type == HYKL_ENTRY_DIR) {
        cacheKey = @"system:folder";
    } else {
        cacheKey = [@"system:" stringByAppendingString:(name.pathExtension.lowercaseString ?: @"")];
    }
    NSMutableDictionary<NSString *, NSImage *> *cache = IconCache();
    @synchronized (cache) {
        NSImage *image = cache[cacheKey];
        if (image == nil) {
            if (minimal) {
                NSString *symbol = [self symbolForEntry:entry name:name];
                image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
                if (image == nil) {
                    image = [NSImage imageWithSystemSymbolName:@"doc" accessibilityDescription:nil];
                }
                if (image != nil) {
                    NSImageSymbolConfiguration *configuration =
                        [NSImageSymbolConfiguration configurationWithPointSize:12.0
                                                                         weight:NSFontWeightMedium];
                    image = [image imageWithSymbolConfiguration:configuration] ?: [image copy];
                }
            } else {
                image = [[self systemImageForEntry:entry name:name fullPath:fullPath] copy];
            }
            if (image != nil) {
                image.size = NSMakeSize(16.0, 16.0);
                cache[cacheKey] = image;
            }
        }
        return image ?: [[NSImage alloc] initWithSize:NSMakeSize(16.0, 16.0)];
    }
}

+ (NSColor *)tintForEntry:(const HyklEntry *)entry name:(NSString *)name
{
    (void)name;
    HyklTheme *theme = ThemeManager.sharedManager.currentTheme;
    if (entry != NULL && entry->type == HYKL_ENTRY_DIR) {
        return theme.folderIconActive;
    }
    return theme.textSecondary;
}
@end
