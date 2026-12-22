#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, HyklTransferMode) {
    HyklTransferModeCopy = 0,
    HyklTransferModeMove = 1,
};

@interface HyklTransferTarget : NSObject
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *path;
@property (nonatomic, assign, readonly, getter=isReadOnly) BOOL readOnly;
- (instancetype)initWithTitle:(NSString *)title path:(NSString *)path readOnly:(BOOL)readOnly;
@end

@class TransferPickerController;
@protocol TransferPickerControllerDelegate <NSObject>
- (void)transferPicker:(TransferPickerController *)picker didChooseTarget:(HyklTransferTarget *)target;
@end

@interface TransferPickerController : NSObject
@property (nonatomic, weak, nullable) id<TransferPickerControllerDelegate> delegate;
- (void)showWithPaths:(NSArray<NSString *> *)paths
              targets:(NSArray<HyklTransferTarget *> *)targets
                 mode:(HyklTransferMode)mode;
- (void)closePanel;
@end

NS_ASSUME_NONNULL_END
