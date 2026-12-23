#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <math.h>

static NSColor *HexColor(unsigned int rgb)
{
    return [NSColor colorWithSRGBRed:(CGFloat)((rgb >> 16) & 0xFFu) / 255.0
                               green:(CGFloat)((rgb >> 8) & 0xFFu) / 255.0
                                blue:(CGFloat)(rgb & 0xFFu) / 255.0
                               alpha:1.0];
}

static NSData *RenderIconPNG(CGFloat pixelSize)
{
    NSInteger pixels = (NSInteger)lrint(pixelSize);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:pixels
                      pixelsHigh:pixels
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    if (rep == nil) {
        return nil;
    }
    NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (context == nil) {
        return nil;
    }
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:context];
    CGContextRef cg = context.CGContext;
    CGFloat scale = pixelSize / 1024.0;
    CGContextScaleCTM(cg, scale, scale);
    CGContextSetShouldAntialias(cg, true);

    NSRect canvas = NSMakeRect(0.0, 0.0, 1024.0, 1024.0);
    CGFloat borderWidth = 1.0 / scale;
    NSRect borderRect = NSInsetRect(canvas, borderWidth / 2.0, borderWidth / 2.0);
    NSBezierPath *squircle = [NSBezierPath bezierPathWithRoundedRect:borderRect
                                                             xRadius:230.0
                                                             yRadius:230.0];
    [HexColor(0x1E1E22) setFill];
    [squircle fill];
    [HexColor(0x3A3A40) setStroke];
    [squircle setLineWidth:borderWidth];
    [squircle stroke];

    NSRect leftPane = NSMakeRect(150.0, 218.0, 330.0, 588.0);
    NSRect rightPane = NSMakeRect(544.0, 218.0, 330.0, 588.0);
    CGFloat paneStroke = MAX(8.0, 1.0 / scale);

    NSBezierPath *rightPath = [NSBezierPath bezierPathWithRoundedRect:rightPane
                                                              xRadius:44.0
                                                              yRadius:44.0];
    [HexColor(0x18191D) setFill];
    [rightPath fill];
    [HexColor(0x34353B) setStroke];
    [rightPath setLineWidth:paneStroke];
    [rightPath stroke];

    NSBezierPath *leftPath = [NSBezierPath bezierPathWithRoundedRect:leftPane
                                                             xRadius:44.0
                                                             yRadius:44.0];
    [HexColor(0x252931) setFill];
    [leftPath fill];
    [HexColor(0x5E86AD) setStroke];
    [leftPath setLineWidth:paneStroke];
    [leftPath stroke];

    NSArray<NSNumber *> *leftRows = @[ @610.0, @535.0, @460.0, @385.0 ];
    for (NSUInteger i = 0; i < leftRows.count; i++) {
        CGFloat width = i == 0 ? 196.0 : (i == 1 ? 160.0 : (i == 2 ? 210.0 : 138.0));
        NSRect row = NSMakeRect(196.0, leftRows[i].doubleValue, width, 18.0);
        NSBezierPath *bar = [NSBezierPath bezierPathWithRoundedRect:row
                                                             xRadius:9.0
                                                             yRadius:9.0];
        [(i == 0 ? HexColor(0x7FA6C9) : HexColor(0x4A5666)) setFill];
        [bar fill];
    }
    NSArray<NSNumber *> *rightRows = @[ @610.0, @535.0, @460.0 ];
    for (NSUInteger i = 0; i < rightRows.count; i++) {
        CGFloat width = i == 0 ? 176.0 : (i == 1 ? 126.0 : 158.0);
        NSRect row = NSMakeRect(590.0, rightRows[i].doubleValue, width, 18.0);
        NSBezierPath *bar = [NSBezierPath bezierPathWithRoundedRect:row
                                                             xRadius:9.0
                                                             yRadius:9.0];
        [HexColor(0x3E4047) setFill];
        [bar fill];
    }

    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static BOOL WriteIcon(NSString *path, CGFloat pixelSize)
{
    NSData *png = RenderIconPNG(pixelSize);
    if (png == nil) {
        fprintf(stderr, "gen_icon: failed to render %gpx icon\n", pixelSize);
        return NO;
    }
    NSError *error = nil;
    if (![png writeToFile:path options:NSDataWritingAtomic error:&error]) {
        fprintf(stderr, "gen_icon: failed to write %s: %s\n",
                path.UTF8String, error.localizedDescription.UTF8String ?: "unknown error");
        return NO;
    }
    return YES;
}

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        NSString *output = argc > 1
            ? [NSString stringWithUTF8String:argv[1]]
            : @"resources/AppIcon.icns";
        NSString *iconset = [NSTemporaryDirectory()
            stringByAppendingPathComponent:@"HyklAppIcon.iconset"];
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm removeItemAtPath:iconset error:nil];
        NSError *error = nil;
        if (![fm createDirectoryAtPath:iconset
           withIntermediateDirectories:YES
                            attributes:nil
                                 error:&error]) {
            fprintf(stderr, "gen_icon: %s\n", error.localizedDescription.UTF8String);
            return 1;
        }

        NSArray<NSArray *> *sizes = @[
            @[ @16.0, @"icon_16x16.png" ],
            @[ @32.0, @"icon_16x16@2x.png" ],
            @[ @32.0, @"icon_32x32.png" ],
            @[ @64.0, @"icon_32x32@2x.png" ],
            @[ @128.0, @"icon_128x128.png" ],
            @[ @256.0, @"icon_128x128@2x.png" ],
            @[ @256.0, @"icon_256x256.png" ],
            @[ @512.0, @"icon_256x256@2x.png" ],
            @[ @512.0, @"icon_512x512.png" ],
            @[ @1024.0, @"icon_512x512@2x.png" ],
        ];
        for (NSArray *entry in sizes) {
            CGFloat size = [entry[0] doubleValue];
            NSString *name = entry[1];
            NSString *path = [iconset stringByAppendingPathComponent:name];
            if (!WriteIcon(path, size)) {
                [fm removeItemAtPath:iconset error:nil];
                return 1;
            }
        }

        NSString *parent = [output stringByDeletingLastPathComponent];
        if (parent.length > 0) {
            [fm createDirectoryAtPath:parent
          withIntermediateDirectories:YES
                           attributes:nil
                                error:nil];
        }
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/iconutil"];
        task.arguments = @[@"-c", @"icns", @"-o", output, iconset];
        NSError *launchError = nil;
        if (![task launchAndReturnError:&launchError]) {
            fprintf(stderr, "gen_icon: iconutil launch failed: %s\n",
                    launchError.localizedDescription.UTF8String ?: "unknown error");
            [fm removeItemAtPath:iconset error:nil];
            return 1;
        }
        [task waitUntilExit];
        [fm removeItemAtPath:iconset error:nil];
        if (task.terminationStatus != 0) {
            fprintf(stderr, "gen_icon: iconutil exited with status %d\n",
                    task.terminationStatus);
            return 1;
        }
    }
    return 0;
}
