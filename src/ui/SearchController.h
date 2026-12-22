#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class SearchController;

@protocol SearchControllerDelegate <NSObject>
@optional
- (void)searchController:(SearchController *)controller revealPath:(NSString *)path;
- (void)searchController:(SearchController *)controller previewURL:(NSURL *)url;
@end

/* Utility panel for Spotlight (MDQuery) or recursive-walk filename search.
   Uses RunLoop notifications for MDQuery and a cancellable GCD walk otherwise. */
@interface SearchController : NSObject

@property (nonatomic, weak, nullable) id<SearchControllerDelegate> delegate;

- (instancetype)init;
- (void)showForDirectory:(NSString *)directory;
- (void)closePanel;
- (void)focusTable;

@end

NS_ASSUME_NONNULL_END
