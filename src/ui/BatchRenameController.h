#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class BatchRenameController;

@protocol BatchRenameControllerDelegate <NSObject>
@optional
- (void)batchRenameControllerDidClose:(BatchRenameController *)controller;
@end

/* Utility panel for previewing and applying batch renames through the C17
   planner/applier in power.c. */
@interface BatchRenameController : NSObject

@property (nonatomic, weak, nullable) id<BatchRenameControllerDelegate> delegate;

- (instancetype)init;
- (void)showForDirectory:(NSString *)directory names:(NSArray<NSString *> *)names;
- (void)closePanel;

@end

NS_ASSUME_NONNULL_END
