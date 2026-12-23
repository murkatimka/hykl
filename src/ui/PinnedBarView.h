#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class PinnedBarView;

@protocol PinnedBarViewDelegate <NSObject>
- (void)pinnedBarView:(PinnedBarView *)view didSelectSlot:(NSUInteger)slot;
@end

@interface PinnedBarView : NSView
@property (nonatomic, weak, nullable) id<PinnedBarViewDelegate> delegate;
@property (nonatomic, copy) NSString *activePath;

- (void)reloadPinnedPaths;

@end

NS_ASSUME_NONNULL_END
