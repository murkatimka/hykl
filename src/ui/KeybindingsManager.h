#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const HyklKeybindingsDidChangeNotification;

typedef NS_ENUM(NSInteger, HyklKeybindingCategory) {
    HyklKeybindingCategoryNavigation = 0,
    HyklKeybindingCategoryFiles = 1,
    HyklKeybindingCategorySearchView = 2,
    HyklKeybindingCategoryTabsApp = 3,
};

extern NSString * const HyklActionMoveDown;
extern NSString * const HyklActionMoveUp;
extern NSString * const HyklActionParentDirectory;
extern NSString * const HyklActionOpenSelected;
extern NSString * const HyklActionTop;
extern NSString * const HyklActionBottom;
extern NSString * const HyklActionPageDown;
extern NSString * const HyklActionPageUp;
extern NSString * const HyklActionFocusLeftPane;
extern NSString * const HyklActionFocusRightPane;
extern NSString * const HyklActionSwitchPane;
extern NSString * const HyklActionQuickLook;
extern NSString * const HyklActionFocusPathField;
extern NSString * const HyklActionFocusFilterField;
extern NSString * const HyklActionPinnedSlotPrefix;

extern NSString * const HyklActionCreateFolder;
extern NSString * const HyklActionRename;
extern NSString * const HyklActionTrash;
extern NSString * const HyklActionDeletePermanently;
extern NSString * const HyklActionCopy;
extern NSString * const HyklActionCut;
extern NSString * const HyklActionPaste;
extern NSString * const HyklActionCopyToOtherPane;
extern NSString * const HyklActionMoveToOtherPane;
extern NSString * const HyklActionMoveToPinnedSlotPrefix;
extern NSString * const HyklActionCopyToPinnedSlotPrefix;

extern NSString * const HyklActionSearch;
extern NSString * const HyklActionShortcutsHelp;
extern NSString * const HyklActionToggleHidden;
extern NSString * const HyklActionReload;
extern NSString * const HyklActionToggleMark;
extern NSString * const HyklActionToggleMultiSelect;
extern NSString * const HyklActionCalculateSelectedSize;
extern NSString * const HyklActionCalculateAllSizes;
extern NSString * const HyklActionBatchRename;

extern NSString * const HyklActionNewTab;
extern NSString * const HyklActionCloseTab;
extern NSString * const HyklActionNextTab;
extern NSString * const HyklActionPreviousTab;
extern NSString * const HyklActionPinCurrentDirectory;
extern NSString * const HyklActionOpenInTerminal;
extern NSString * const HyklActionCycleTheme;
extern NSString * const HyklActionSettings;
extern NSString * const HyklActionQuit;

@interface HyklKeyBinding : NSObject <NSCopying>
@property (nonatomic, copy, readonly) NSString *action;
@property (nonatomic, copy, readonly) NSString *label;
@property (nonatomic, assign, readonly) HyklKeybindingCategory category;
@property (nonatomic, assign, readonly) unsigned short keyCode;
@property (nonatomic, assign, readonly) NSEventModifierFlags modifiers;
@property (nonatomic, copy, readonly, nullable) NSString *chordPrefix;

- (instancetype)initWithAction:(NSString *)action
                         label:(NSString *)label
                      category:(HyklKeybindingCategory)category
                       keyCode:(unsigned short)keyCode
                     modifiers:(NSEventModifierFlags)modifiers
                   chordPrefix:(nullable NSString *)chordPrefix;
@end

@interface KeybindingsManager : NSObject

+ (instancetype)sharedManager;

@property (nonatomic, copy, readonly) NSArray<HyklKeyBinding *> *allActions;
@property (nonatomic, copy, readonly) NSArray<HyklKeyBinding *> *allBindings;

+ (NSString *)titleForCategory:(HyklKeybindingCategory)category;
+ (NSEventModifierFlags)normalizedModifiers:(NSEventModifierFlags)modifiers;
+ (BOOL)isAllowedModifierMask:(NSEventModifierFlags)modifiers;
+ (NSString *)displayStringForKeyCode:(unsigned short)keyCode
                            modifiers:(NSEventModifierFlags)modifiers
                          chordPrefix:(nullable NSString *)chordPrefix;
+ (NSString *)menuKeyEquivalentForKeyCode:(unsigned short)keyCode;

- (NSArray<HyklKeyBinding *> *)actionsForCategory:(HyklKeybindingCategory)category;
- (nullable HyklKeyBinding *)bindingForAction:(NSString *)action;
- (NSArray<HyklKeyBinding *> *)bindingsForAction:(NSString *)action;
- (nullable HyklKeyBinding *)menuBindingForAction:(NSString *)action;
- (NSString *)displayStringForAction:(NSString *)action;
- (nullable NSString *)actionForKeyCode:(unsigned short)keyCode
                              modifiers:(NSEventModifierFlags)modifiers
                            chordPrefix:(nullable NSString *)chordPrefix;
- (nullable NSString *)chordPrefixForKeyCode:(unsigned short)keyCode
                                    modifiers:(NSEventModifierFlags)modifiers;
- (nullable HyklKeyBinding *)conflictingBindingForBinding:(HyklKeyBinding *)binding
                                            excludingAction:(nullable NSString *)action;
- (void)setBinding:(HyklKeyBinding *)binding forAction:(NSString *)action;
- (void)resetToDefaults;

@end

NS_ASSUME_NONNULL_END
