#import "KeybindingsManager.h"

#import <limits.h>

NSNotificationName const HyklKeybindingsDidChangeNotification =
    @"HyklKeybindingsDidChangeNotification";

NSString * const HyklActionMoveDown = @"move_down";
NSString * const HyklActionMoveUp = @"move_up";
NSString * const HyklActionParentDirectory = @"parent_directory";
NSString * const HyklActionOpenSelected = @"open_selected";
NSString * const HyklActionTop = @"go_top";
NSString * const HyklActionBottom = @"go_bottom";
NSString * const HyklActionPageDown = @"page_down";
NSString * const HyklActionPageUp = @"page_up";
NSString * const HyklActionFocusLeftPane = @"focus_left_pane";
NSString * const HyklActionFocusRightPane = @"focus_right_pane";
NSString * const HyklActionSwitchPane = @"switch_pane";
NSString * const HyklActionQuickLook = @"quick_look";
NSString * const HyklActionFocusPathField = @"focus_path_field";
NSString * const HyklActionFocusFilterField = @"focus_filter_field";
NSString * const HyklActionPinnedSlotPrefix = @"pinned_slot_";

NSString * const HyklActionCreateFolder = @"create_folder";
NSString * const HyklActionRename = @"rename";
NSString * const HyklActionTrash = @"trash";
NSString * const HyklActionDeletePermanently = @"delete_permanently";
NSString * const HyklActionCopy = @"copy";
NSString * const HyklActionCut = @"cut";
NSString * const HyklActionPaste = @"paste";
NSString * const HyklActionCopyToOtherPane = @"copy_to_other_pane";
NSString * const HyklActionMoveToOtherPane = @"move_to_other_pane";
NSString * const HyklActionMoveToPinnedSlotPrefix = @"move_pinned_";
NSString * const HyklActionCopyToPinnedSlotPrefix = @"copy_pinned_";

NSString * const HyklActionSearch = @"search";
NSString * const HyklActionShortcutsHelp = @"shortcuts_help";
NSString * const HyklActionToggleHidden = @"toggle_hidden";
NSString * const HyklActionReload = @"reload";
NSString * const HyklActionToggleMark = @"toggle_mark";
NSString * const HyklActionToggleMultiSelect = @"toggle_multi_select";
NSString * const HyklActionCalculateSelectedSize = @"calculate_selected_size";
NSString * const HyklActionCalculateAllSizes = @"calculate_all_sizes";
NSString * const HyklActionBatchRename = @"batch_rename";

NSString * const HyklActionNewTab = @"new_tab";
NSString * const HyklActionCloseTab = @"close_tab";
NSString * const HyklActionNextTab = @"next_tab";
NSString * const HyklActionPreviousTab = @"previous_tab";
NSString * const HyklActionPinCurrentDirectory = @"pin_current_directory";
NSString * const HyklActionOpenInTerminal = @"open_in_terminal";
NSString * const HyklActionCycleTheme = @"cycle_theme";
NSString * const HyklActionSettings = @"settings";
NSString * const HyklActionQuit = @"quit";

static NSString *const kHyklKeybindingsDefaultsKey = @"HyklKeybindings";

enum {
    KeyCodeA = 0,
    KeyCodeS = 1,
    KeyCodeD = 2,
    KeyCodeF = 3,
    KeyCodeH = 4,
    KeyCodeG = 5,
    KeyCodeZ = 6,
    KeyCodeX = 7,
    KeyCodeC = 8,
    KeyCodeV = 9,
    KeyCodeB = 11,
    KeyCodeQ = 12,
    KeyCodeW = 13,
    KeyCodeE = 14,
    KeyCodeR = 15,
    KeyCodeY = 16,
    KeyCodeT = 17,
    KeyCode1 = 18,
    KeyCode2 = 19,
    KeyCode3 = 20,
    KeyCode4 = 21,
    KeyCode6 = 22,
    KeyCode5 = 23,
    KeyCodeEqual = 24,
    KeyCode9 = 25,
    KeyCode7 = 26,
    KeyCodeMinus = 27,
    KeyCode8 = 28,
    KeyCode0 = 29,
    KeyCodeRightBracket = 30,
    KeyCodeO = 31,
    KeyCodeU = 32,
    KeyCodeLeftBracket = 33,
    KeyCodeI = 34,
    KeyCodeP = 35,
    KeyCodeReturn = 36,
    KeyCodeL = 37,
    KeyCodeJ = 38,
    KeyCodeQuote = 39,
    KeyCodeK = 40,
    KeyCodeSemicolon = 41,
    KeyCodeBackslash = 42,
    KeyCodeComma = 43,
    KeyCodeSlash = 44,
    KeyCodeN = 45,
    KeyCodeM = 46,
    KeyCodePeriod = 47,
    KeyCodeTab = 48,
    KeyCodeSpace = 49,
    KeyCodeGrave = 50,
    KeyCodeDelete = 51,
    KeyCodeEscape = 53,
    KeyCodeKeypadEnter = 76,
    KeyCodeF5 = 96,
    KeyCodeF6 = 97,
    KeyCodeF7 = 98,
    KeyCodeF8 = 100,
    KeyCodeF2 = 120,
    KeyCodeLeft = 123,
    KeyCodeRight = 124,
    KeyCodeDown = 125,
    KeyCodeUp = 126,
};

static NSEventModifierFlags HyklAllowedModifiers(void)
{
    return NSEventModifierFlagShift | NSEventModifierFlagControl | NSEventModifierFlagCommand;
}

static unsigned short KeyCodeForLetter(unichar letter)
{
    unichar lower = letter;
    if (lower >= 'A' && lower <= 'Z') {
        lower = (unichar)(lower + ('a' - 'A'));
    }
    switch (lower) {
        case 'a': return KeyCodeA;
        case 'b': return KeyCodeB;
        case 'c': return KeyCodeC;
        case 'd': return KeyCodeD;
        case 'e': return KeyCodeE;
        case 'f': return KeyCodeF;
        case 'g': return KeyCodeG;
        case 'h': return KeyCodeH;
        case 'i': return KeyCodeI;
        case 'j': return KeyCodeJ;
        case 'k': return KeyCodeK;
        case 'l': return KeyCodeL;
        case 'm': return KeyCodeM;
        case 'n': return KeyCodeN;
        case 'o': return KeyCodeO;
        case 'p': return KeyCodeP;
        case 'q': return KeyCodeQ;
        case 'r': return KeyCodeR;
        case 's': return KeyCodeS;
        case 't': return KeyCodeT;
        case 'u': return KeyCodeU;
        case 'v': return KeyCodeV;
        case 'w': return KeyCodeW;
        case 'x': return KeyCodeX;
        case 'y': return KeyCodeY;
        case 'z': return KeyCodeZ;
        default: return USHRT_MAX;
    }
}

static unsigned short KeyCodeForCharacter(unichar ch)
{
    if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) {
        return KeyCodeForLetter(ch);
    }
    if (ch >= '1' && ch <= '9') {
        static const unsigned short digits[9] = {
            KeyCode1, KeyCode2, KeyCode3, KeyCode4, KeyCode5,
            KeyCode6, KeyCode7, KeyCode8, KeyCode9
        };
        return digits[ch - '1'];
    }
    if (ch == '0') {
        return KeyCode0;
    }
    switch (ch) {
        case '/': return KeyCodeSlash;
        case '.': return KeyCodePeriod;
        case ',': return KeyCodeComma;
        case ';': return KeyCodeSemicolon;
        case '[': return KeyCodeLeftBracket;
        case ']': return KeyCodeRightBracket;
        case '-': return KeyCodeMinus;
        case '=': return KeyCodeEqual;
        case '\\': return KeyCodeBackslash;
        case '`': return KeyCodeGrave;
        case '\'': return KeyCodeQuote;
        default: return USHRT_MAX;
    }
}

static NSString *BaseKeyName(unsigned short keyCode)
{
    switch (keyCode) {
        case KeyCodeA: return @"a";
        case KeyCodeB: return @"b";
        case KeyCodeC: return @"c";
        case KeyCodeD: return @"d";
        case KeyCodeE: return @"e";
        case KeyCodeF: return @"f";
        case KeyCodeG: return @"g";
        case KeyCodeH: return @"h";
        case KeyCodeI: return @"i";
        case KeyCodeJ: return @"j";
        case KeyCodeK: return @"k";
        case KeyCodeL: return @"l";
        case KeyCodeM: return @"m";
        case KeyCodeN: return @"n";
        case KeyCodeO: return @"o";
        case KeyCodeP: return @"p";
        case KeyCodeQ: return @"q";
        case KeyCodeR: return @"r";
        case KeyCodeS: return @"s";
        case KeyCodeT: return @"t";
        case KeyCodeU: return @"u";
        case KeyCodeV: return @"v";
        case KeyCodeW: return @"w";
        case KeyCodeX: return @"x";
        case KeyCodeY: return @"y";
        case KeyCodeZ: return @"z";
        case KeyCode1: return @"1";
        case KeyCode2: return @"2";
        case KeyCode3: return @"3";
        case KeyCode4: return @"4";
        case KeyCode5: return @"5";
        case KeyCode6: return @"6";
        case KeyCode7: return @"7";
        case KeyCode8: return @"8";
        case KeyCode9: return @"9";
        case KeyCode0: return @"0";
        case KeyCodeMinus: return @"-";
        case KeyCodeEqual: return @"=";
        case KeyCodeLeftBracket: return @"[";
        case KeyCodeRightBracket: return @"]";
        case KeyCodeBackslash: return @"\\";
        case KeyCodeSemicolon: return @";";
        case KeyCodeQuote: return @"'";
        case KeyCodeComma: return @",";
        case KeyCodePeriod: return @".";
        case KeyCodeSlash: return @"/";
        case KeyCodeGrave: return @"`";
        case KeyCodeSpace: return @"Space";
        case KeyCodeTab: return @"Tab";
        case KeyCodeReturn: return @"Enter";
        case KeyCodeKeypadEnter: return @"Enter";
        case KeyCodeDelete: return @"Backspace";
        case KeyCodeEscape: return @"Esc";
        case KeyCodeUp: return @"↑";
        case KeyCodeDown: return @"↓";
        case KeyCodeLeft: return @"←";
        case KeyCodeRight: return @"→";
        case KeyCodeF2: return @"F2";
        case KeyCodeF5: return @"F5";
        case KeyCodeF6: return @"F6";
        case KeyCodeF7: return @"F7";
        case KeyCodeF8: return @"F8";
        default: return @"?";
    }
}

static BOOL IsLetterKeyCode(unsigned short keyCode)
{
    NSString *name = BaseKeyName(keyCode);
    if (name.length != 1) {
        return NO;
    }
    unichar ch = [name characterAtIndex:0];
    return ch >= 'a' && ch <= 'z';
}

static NSString *ShiftedKeyName(unsigned short keyCode)
{
    switch (keyCode) {
        case KeyCode1: return @"!";
        case KeyCode2: return @"@";
        case KeyCode3: return @"#";
        case KeyCode4: return @"$";
        case KeyCode5: return @"%";
        case KeyCode6: return @"^";
        case KeyCode7: return @"&";
        case KeyCode8: return @"*";
        case KeyCode9: return @"(";
        case KeyCode0: return @")";
        case KeyCodeMinus: return @"_";
        case KeyCodeEqual: return @"+";
        case KeyCodeLeftBracket: return @"{";
        case KeyCodeRightBracket: return @"}";
        case KeyCodeBackslash: return @"|";
        case KeyCodeSemicolon: return @":";
        case KeyCodeQuote: return @"\"";
        case KeyCodeComma: return @"<";
        case KeyCodePeriod: return @">";
        case KeyCodeSlash: return @"?";
        case KeyCodeGrave: return @"~";
        default: return @"";
    }
}

@implementation HyklKeyBinding

- (instancetype)initWithAction:(NSString *)action
                         label:(NSString *)label
                      category:(HyklKeybindingCategory)category
                       keyCode:(unsigned short)keyCode
                     modifiers:(NSEventModifierFlags)modifiers
                   chordPrefix:(nullable NSString *)chordPrefix
{
    self = [super init];
    if (self != nil) {
        _action = [action copy];
        _label = [label copy];
        _category = category;
        _keyCode = keyCode;
        _modifiers = modifiers;
        NSString *trimmed = [chordPrefix stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
        _chordPrefix = trimmed.length > 0 ? [trimmed copy] : nil;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone
{
    (void)zone;
    return self;
}

@end

@interface KeybindingsManager ()
@property (nonatomic, copy, readwrite) NSArray<HyklKeyBinding *> *allBindings;
@property (nonatomic, copy, readwrite) NSArray<HyklKeyBinding *> *allActions;
@property (nonatomic, strong) NSArray<HyklKeyBinding *> *defaultBindings;
@end

@implementation KeybindingsManager

+ (instancetype)sharedManager
{
    static KeybindingsManager *manager;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[KeybindingsManager alloc] init];
    });
    return manager;
}

+ (NSString *)titleForCategory:(HyklKeybindingCategory)category
{
    switch (category) {
        case HyklKeybindingCategoryNavigation: return @"Navigation";
        case HyklKeybindingCategoryFiles: return @"Files";
        case HyklKeybindingCategorySearchView: return @"Search & View";
        case HyklKeybindingCategoryTabsApp: return @"Tabs & App";
    }
    return @"";
}

+ (NSEventModifierFlags)normalizedModifiers:(NSEventModifierFlags)modifiers
{
    return modifiers & HyklAllowedModifiers();
}

+ (BOOL)isAllowedModifierMask:(NSEventModifierFlags)modifiers
{
    NSEventModifierFlags allowed = HyklAllowedModifiers();
    return (modifiers & ~allowed) == 0;
}

+ (NSString *)displayStringForKeyCode:(unsigned short)keyCode
                            modifiers:(NSEventModifierFlags)modifiers
                          chordPrefix:(nullable NSString *)chordPrefix
{
    NSEventModifierFlags normalized = [self normalizedModifiers:modifiers];
    BOOL command = (normalized & NSEventModifierFlagCommand) != 0;
    BOOL control = (normalized & NSEventModifierFlagControl) != 0;
    BOOL shift = (normalized & NSEventModifierFlagShift) != 0;
    NSString *base = BaseKeyName(keyCode);
    NSString *keyString = base;
    if (command || control) {
        NSMutableString *prefix = [NSMutableString string];
        if (command) {
            [prefix appendString:@"⌘"];
        }
        if (control) {
            [prefix appendString:@"⌃"];
        }
        if (shift) {
            [prefix appendString:@"⇧"];
        }
        if (IsLetterKeyCode(keyCode)) {
            keyString = base.uppercaseString;
        }
        keyString = [prefix stringByAppendingString:keyString];
    } else if (shift) {
        NSString *shifted = ShiftedKeyName(keyCode);
        if (shifted.length > 0) {
            keyString = shifted;
        } else if (IsLetterKeyCode(keyCode)) {
            keyString = [@"Shift+" stringByAppendingString:base.uppercaseString];
        } else {
            keyString = [@"Shift+" stringByAppendingString:base];
        }
    }
    NSString *trimmedChord = [chordPrefix stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (trimmedChord.length > 0) {
        return [NSString stringWithFormat:@"%@ %@", trimmedChord, keyString];
    }
    return keyString;
}

+ (NSString *)menuKeyEquivalentForKeyCode:(unsigned short)keyCode
{
    switch (keyCode) {
        case KeyCodeUp:
            return [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey];
        case KeyCodeDown:
            return [NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey];
        case KeyCodeLeft:
            return [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey];
        case KeyCodeRight:
            return [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey];
        case KeyCodeReturn:
        case KeyCodeKeypadEnter:
            return @"\\r";
        case KeyCodeDelete:
            return [NSString stringWithFormat:@"%C", (unichar)NSBackspaceCharacter];
        case KeyCodeSpace:
            return @" ";
        default: {
            NSString *name = BaseKeyName(keyCode);
            if (name.length == 1) {
                return name;
            }
            return @"";
        }
    }
}

- (instancetype)init
{
    self = [super init];
    if (self != nil) {
        _defaultBindings = [self buildDefaultBindings];
        [self reloadBindings];
    }
    return self;
}

- (void)addDefaultBindingsTo:(NSMutableArray<HyklKeyBinding *> *)bindings
                       action:(NSString *)action
                        label:(NSString *)label
                     category:(HyklKeybindingCategory)category
                      keyCode:(unsigned short)keyCode
                    modifiers:(NSEventModifierFlags)modifiers
                  chordPrefix:(nullable NSString *)chordPrefix
{
    [bindings addObject:[[HyklKeyBinding alloc] initWithAction:action
                                                         label:label
                                                      category:category
                                                       keyCode:keyCode
                                                     modifiers:[KeybindingsManager normalizedModifiers:modifiers]
                                                   chordPrefix:chordPrefix]];
}

- (void)addDefaultBindingsTo:(NSMutableArray<HyklKeyBinding *> *)bindings
                       action:(NSString *)action
                        label:(NSString *)label
                     category:(HyklKeybindingCategory)category
                      keyCode:(unsigned short)keyCode
                    modifiers:(NSEventModifierFlags)modifiers
                  chordPrefix:(nullable NSString *)chordPrefix
                   alternates:(NSArray<NSArray *> *)alternates
{
    [self addDefaultBindingsTo:bindings action:action label:label category:category
                       keyCode:keyCode modifiers:modifiers chordPrefix:chordPrefix];
    for (NSArray *alternate in alternates) {
        if (alternate.count < 2) {
            continue;
        }
        unsigned short altKey = (unsigned short)[alternate[0] unsignedShortValue];
        NSEventModifierFlags altMods = (NSEventModifierFlags)[alternate[1] unsignedLongLongValue];
        NSString *altChord = alternate.count > 2 && [alternate[2] isKindOfClass:[NSString class]]
            ? alternate[2] : nil;
        [self addDefaultBindingsTo:bindings action:action label:label category:category
                           keyCode:altKey modifiers:altMods chordPrefix:altChord];
    }
}

- (NSArray<HyklKeyBinding *> *)buildDefaultBindings
{
    NSMutableArray<HyklKeyBinding *> *bindings = [NSMutableArray array];
    NSEventModifierFlags cmd = NSEventModifierFlagCommand;
    NSEventModifierFlags shift = NSEventModifierFlagShift;
    NSEventModifierFlags ctrl = NSEventModifierFlagControl;

    /* Navigation */
    [self addDefaultBindingsTo:bindings action:HyklActionMoveDown label:@"Move Down"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeJ
                     modifiers:0 chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionMoveUp label:@"Move Up"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeK
                     modifiers:0 chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionParentDirectory label:@"Parent Directory"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeH
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeUp), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionOpenSelected label:@"Open Selected"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeL
                     modifiers:0 chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionTop label:@"Go to Top"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeG
                     modifiers:0 chordPrefix:@"g"];
    [self addDefaultBindingsTo:bindings action:HyklActionBottom label:@"Go to Bottom"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeG
                     modifiers:shift chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionPageDown label:@"Page Down"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeD
                     modifiers:ctrl chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionPageUp label:@"Page Up"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeU
                     modifiers:ctrl chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionFocusLeftPane label:@"Focus Left Pane"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeH
                     modifiers:ctrl chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionFocusRightPane label:@"Focus Right Pane"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeL
                     modifiers:ctrl chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionSwitchPane label:@"Switch Pane"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeTab
                     modifiers:0 chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionQuickLook label:@"Quick Look"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeSpace
                     modifiers:0 chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionFocusPathField label:@"Focus Path Field"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeSemicolon
                     modifiers:shift chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeL), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionFocusFilterField label:@"Focus Filter Field"
                      category:HyklKeybindingCategoryNavigation keyCode:KeyCodeSlash
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeF), @(cmd) ] ]];
    static const unsigned short digitCodes[9] = {
        KeyCode1, KeyCode2, KeyCode3, KeyCode4, KeyCode5,
        KeyCode6, KeyCode7, KeyCode8, KeyCode9
    };
    for (NSUInteger i = 0; i < 9; i++) {
        NSString *action = [NSString stringWithFormat:@"%@%lu", HyklActionPinnedSlotPrefix,
                            (unsigned long)(i + 1)];
        NSString *label = [NSString stringWithFormat:@"Go to Pinned Slot %lu",
                           (unsigned long)(i + 1)];
        [self addDefaultBindingsTo:bindings action:action label:label
                          category:HyklKeybindingCategoryNavigation keyCode:digitCodes[i]
                         modifiers:0 chordPrefix:@"g"
                        alternates:@[ @[ @(digitCodes[i]), @(cmd) ] ]];
    }

    /* Files */
    [self addDefaultBindingsTo:bindings action:HyklActionCreateFolder label:@"Create Folder"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeA
                     modifiers:0 chordPrefix:nil
                    alternates:@[
                        @[ @(KeyCodeF7), @0 ],
                        @[ @(KeyCodeN), @0, @"g" ],
                        @[ @(KeyCodeN), @(cmd | shift) ]
                    ]];
    [self addDefaultBindingsTo:bindings action:HyklActionRename label:@"Rename"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeW
                     modifiers:0 chordPrefix:@"c"
                    alternates:@[
                        @[ @(KeyCodeF2), @0 ],
                        @[ @(KeyCodeR), @(shift) ]
                    ]];
    [self addDefaultBindingsTo:bindings action:HyklActionTrash label:@"Move to Trash"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeD
                     modifiers:shift chordPrefix:nil
                    alternates:@[
                        @[ @(KeyCodeF8), @0 ],
                        @[ @(KeyCodeDelete), @(cmd) ]
                    ]];
    [self addDefaultBindingsTo:bindings action:HyklActionDeletePermanently label:@"Delete Permanently"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeX
                     modifiers:shift chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeDelete), @(cmd | shift) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionCopy label:@"Copy"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeY
                     modifiers:0 chordPrefix:@"y"
                    alternates:@[ @[ @(KeyCodeC), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionCut label:@"Cut"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeD
                     modifiers:0 chordPrefix:@"d"
                    alternates:@[ @[ @(KeyCodeX), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionPaste label:@"Paste"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeP
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeV), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionCopyToOtherPane label:@"Copy to Other Pane"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeY
                     modifiers:shift chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeF5), @0 ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionMoveToOtherPane label:@"Move to Other Pane"
                      category:HyklKeybindingCategoryFiles keyCode:KeyCodeM
                     modifiers:shift chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeF6), @0 ] ]];
    for (NSUInteger i = 0; i < 9; i++) {
        NSString *moveAction = [NSString stringWithFormat:@"%@%lu",
                                HyklActionMoveToPinnedSlotPrefix, (unsigned long)(i + 1)];
        NSString *moveLabel = [NSString stringWithFormat:@"Move to Pinned Slot %lu",
                               (unsigned long)(i + 1)];
        [self addDefaultBindingsTo:bindings action:moveAction label:moveLabel
                          category:HyklKeybindingCategoryFiles keyCode:digitCodes[i]
                         modifiers:0 chordPrefix:@"m"];
        NSString *copyAction = [NSString stringWithFormat:@"%@%lu",
                                HyklActionCopyToPinnedSlotPrefix, (unsigned long)(i + 1)];
        NSString *copyLabel = [NSString stringWithFormat:@"Copy to Pinned Slot %lu",
                               (unsigned long)(i + 1)];
        [self addDefaultBindingsTo:bindings action:copyAction label:copyLabel
                          category:HyklKeybindingCategoryFiles keyCode:digitCodes[i]
                         modifiers:0 chordPrefix:@"y"];
    }

    /* Search & View */
    [self addDefaultBindingsTo:bindings action:HyklActionSearch label:@"Search"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeF
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeF), @(cmd | shift) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionShortcutsHelp label:@"Shortcuts Help"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeSlash
                     modifiers:shift chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionToggleHidden label:@"Toggle Hidden Files"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodePeriod
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodePeriod), @(cmd | shift) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionReload label:@"Reload"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeR
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeR), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionToggleMark label:@"Toggle Mark & Advance"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeV
                     modifiers:0 chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionToggleMultiSelect label:@"Select All / Multi-Select"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeV
                     modifiers:shift chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionCalculateSelectedSize label:@"Calculate Selected Folder Size"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeS
                     modifiers:0 chordPrefix:@"g"];
    [self addDefaultBindingsTo:bindings action:HyklActionCalculateAllSizes label:@"Calculate All Folder Sizes"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeS
                     modifiers:shift chordPrefix:@"g"];
    [self addDefaultBindingsTo:bindings action:HyklActionBatchRename label:@"Batch Rename"
                      category:HyklKeybindingCategorySearchView keyCode:KeyCodeB
                     modifiers:0 chordPrefix:@"g"
                    alternates:@[ @[ @(KeyCodeB), @(cmd | shift) ] ]];

    /* Tabs & App */
    [self addDefaultBindingsTo:bindings action:HyklActionNewTab label:@"New Tab"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeN
                     modifiers:0 chordPrefix:@"g"
                    alternates:@[ @[ @(KeyCodeT), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionCloseTab label:@"Close Tab / Window"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeX
                     modifiers:0 chordPrefix:@"g"
                    alternates:@[
                        @[ @(KeyCodeW), @0, @"g" ],
                        @[ @(KeyCodeW), @(cmd) ]
                    ]];
    [self addDefaultBindingsTo:bindings action:HyklActionNextTab label:@"Next Tab"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeRightBracket
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeRightBracket), @(cmd | shift) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionPreviousTab label:@"Previous Tab"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeLeftBracket
                     modifiers:0 chordPrefix:nil
                    alternates:@[ @[ @(KeyCodeLeftBracket), @(cmd | shift) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionPinCurrentDirectory label:@"Pin Current Directory"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeP
                     modifiers:0 chordPrefix:@"g"
                    alternates:@[ @[ @(KeyCodeP), @(cmd | shift) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionOpenInTerminal label:@"Open in Terminal"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeT
                     modifiers:0 chordPrefix:@"g"
                    alternates:@[ @[ @(KeyCodeReturn), @(cmd) ] ]];
    [self addDefaultBindingsTo:bindings action:HyklActionCycleTheme label:@"Cycle Theme"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeT
                     modifiers:(cmd | shift) chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionSettings label:@"Settings"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeComma
                     modifiers:cmd chordPrefix:nil];
    [self addDefaultBindingsTo:bindings action:HyklActionQuit label:@"Quit Hykl"
                      category:HyklKeybindingCategoryTabsApp keyCode:KeyCodeQ
                     modifiers:cmd chordPrefix:nil];

    return [bindings copy];
}

- (nullable HyklKeyBinding *)customBindingForAction:(NSString *)action
                                          fromValues:(NSDictionary *)values
                                           template:(HyklKeyBinding *)template
{
    id entry = values[action];
    if (![entry isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *dict = (NSDictionary *)entry;
    id keyObject = dict[@"keyCode"];
    if (![keyObject isKindOfClass:[NSNumber class]]) {
        return nil;
    }
    NSInteger rawKey = [keyObject integerValue];
    if (rawKey < 0 || rawKey > USHRT_MAX) {
        return nil;
    }
    NSEventModifierFlags rawModifiers = 0;
    if ([dict[@"modifiers"] isKindOfClass:[NSNumber class]]) {
        rawModifiers = (NSEventModifierFlags)[dict[@"modifiers"] unsignedLongLongValue];
    }
    if (![KeybindingsManager isAllowedModifierMask:rawModifiers]) {
        return nil;
    }
    NSString *chord = [dict[@"chordPrefix"] isKindOfClass:[NSString class]]
        ? dict[@"chordPrefix"] : nil;
    return [[HyklKeyBinding alloc] initWithAction:template.action
                                            label:template.label
                                         category:template.category
                                          keyCode:(unsigned short)rawKey
                                        modifiers:[KeybindingsManager normalizedModifiers:rawModifiers]
                                      chordPrefix:chord];
}

- (void)reloadBindings
{
    NSDictionary *custom = [[NSUserDefaults standardUserDefaults]
        dictionaryForKey:kHyklKeybindingsDefaultsKey];
    NSMutableArray<HyklKeyBinding *> *active = [NSMutableArray array];
    NSMutableSet<NSString *> *customAdded = [NSMutableSet set];
    for (HyklKeyBinding *fallback in self.defaultBindings) {
        if (custom != nil) {
            HyklKeyBinding *customBinding = [self customBindingForAction:fallback.action
                                                               fromValues:custom
                                                                template:fallback];
            if (customBinding != nil) {
                if (![customAdded containsObject:fallback.action]) {
                    [customAdded addObject:fallback.action];
                    [active addObject:customBinding];
                }
                continue;
            }
        }
        [active addObject:fallback];
    }
    self.allBindings = active;
    NSMutableArray<HyklKeyBinding *> *actions = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (HyklKeyBinding *binding in active) {
        if (![seen containsObject:binding.action]) {
            [seen addObject:binding.action];
            [actions addObject:binding];
        }
    }
    self.allActions = actions;
}

- (void)notifyDidChange
{
    void (^notify)(void) = ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:HyklKeybindingsDidChangeNotification object:self];
    };
    if ([NSThread isMainThread]) {
        notify();
    } else {
        dispatch_async(dispatch_get_main_queue(), notify);
    }
}

- (NSArray<HyklKeyBinding *> *)actionsForCategory:(HyklKeybindingCategory)category
{
    NSMutableArray<HyklKeyBinding *> *result = [NSMutableArray array];
    for (HyklKeyBinding *binding in self.allActions) {
        if (binding.category == category) {
            [result addObject:binding];
        }
    }
    return result;
}

- (NSArray<HyklKeyBinding *> *)bindingsForAction:(NSString *)action
{
    NSMutableArray<HyklKeyBinding *> *result = [NSMutableArray array];
    if (![action isKindOfClass:[NSString class]]) {
        return result;
    }
    for (HyklKeyBinding *binding in self.allBindings) {
        if ([binding.action isEqualToString:action]) {
            [result addObject:binding];
        }
    }
    return result;
}

- (nullable HyklKeyBinding *)bindingForAction:(NSString *)action
{
    if (![action isKindOfClass:[NSString class]]) {
        return nil;
    }
    for (HyklKeyBinding *binding in self.allBindings) {
        if ([binding.action isEqualToString:action]) {
            return binding;
        }
    }
    return nil;
}

- (nullable HyklKeyBinding *)menuBindingForAction:(NSString *)action
{
    NSArray<HyklKeyBinding *> *bindings = [self bindingsForAction:action];
    for (HyklKeyBinding *binding in bindings) {
        if ((binding.modifiers & NSEventModifierFlagCommand) != 0
            && binding.chordPrefix.length == 0) {
            return binding;
        }
    }
    return nil;
}

- (NSString *)displayStringForAction:(NSString *)action
{
    HyklKeyBinding *binding = [self bindingForAction:action];
    if (binding == nil) {
        return @"";
    }
    return [KeybindingsManager displayStringForKeyCode:binding.keyCode
                                             modifiers:binding.modifiers
                                           chordPrefix:binding.chordPrefix];
}

- (nullable NSString *)actionForKeyCode:(unsigned short)keyCode
                              modifiers:(NSEventModifierFlags)modifiers
                            chordPrefix:(nullable NSString *)chordPrefix
{
    if (![KeybindingsManager isAllowedModifierMask:modifiers]) {
        return nil;
    }
    NSEventModifierFlags normalized = [KeybindingsManager normalizedModifiers:modifiers];
    NSString *prefix = [chordPrefix isKindOfClass:[NSString class]]
        ? [chordPrefix stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString
        : nil;
    if (prefix.length == 0) {
        prefix = nil;
    }
    for (HyklKeyBinding *binding in self.allBindings) {
        if (binding.keyCode != keyCode
            || binding.modifiers != normalized) {
            continue;
        }
        NSString *bindingPrefix = binding.chordPrefix;
        if (prefix == nil && bindingPrefix == nil) {
            return binding.action;
        }
        if (prefix != nil && bindingPrefix != nil
            && [prefix isEqualToString:bindingPrefix]) {
            return binding.action;
        }
    }
    return nil;
}

- (nullable NSString *)chordPrefixForKeyCode:(unsigned short)keyCode
                                    modifiers:(NSEventModifierFlags)modifiers
{
    if (![KeybindingsManager isAllowedModifierMask:modifiers]) {
        return nil;
    }
    NSEventModifierFlags normalized = [KeybindingsManager normalizedModifiers:modifiers];
    if (normalized != 0) {
        return nil;
    }
    for (HyklKeyBinding *binding in self.allBindings) {
        if (binding.chordPrefix.length == 0) {
            continue;
        }
        unichar first = [binding.chordPrefix characterAtIndex:0];
        if (KeyCodeForCharacter(first) == keyCode) {
            return binding.chordPrefix;
        }
    }
    return nil;
}

- (nullable HyklKeyBinding *)conflictingBindingForBinding:(HyklKeyBinding *)binding
                                            excludingAction:(nullable NSString *)action
{
    if (binding == nil) {
        return nil;
    }
    NSEventModifierFlags normalized = [KeybindingsManager normalizedModifiers:binding.modifiers];
    for (HyklKeyBinding *existing in self.allBindings) {
        if (action != nil && [existing.action isEqualToString:action]) {
            continue;
        }
        if (existing.keyCode == binding.keyCode
            && existing.modifiers == normalized
            && ((existing.chordPrefix == nil && binding.chordPrefix == nil)
                || [existing.chordPrefix isEqualToString:binding.chordPrefix])) {
            return existing;
        }
    }
    return nil;
}

- (BOOL)hasAction:(NSString *)action
{
    for (HyklKeyBinding *binding in self.defaultBindings) {
        if ([binding.action isEqualToString:action]) {
            return YES;
        }
    }
    return NO;
}

- (void)setBinding:(HyklKeyBinding *)binding forAction:(NSString *)action
{
    if (binding == nil || ![action isKindOfClass:[NSString class]]) {
        return;
    }
    if (![KeybindingsManager isAllowedModifierMask:binding.modifiers]) {
        return;
    }
    HyklKeyBinding *template = [self bindingForAction:action];
    if (template == nil || ![self hasAction:action]) {
        return;
    }
    HyklKeyBinding *normalized = [[HyklKeyBinding alloc]
        initWithAction:action
                 label:template.label
              category:template.category
               keyCode:binding.keyCode
             modifiers:[KeybindingsManager normalizedModifiers:binding.modifiers]
           chordPrefix:binding.chordPrefix];
    NSDictionary *entry = @{
        @"keyCode": @(normalized.keyCode),
        @"modifiers": @((unsigned long long)normalized.modifiers),
        @"chordPrefix": normalized.chordPrefix ?: @""
    };
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *custom = [[defaults dictionaryForKey:kHyklKeybindingsDefaultsKey]
        mutableCopy];
    if (custom == nil) {
        custom = [NSMutableDictionary dictionary];
    }
    custom[action] = entry;
    [defaults setObject:[custom copy] forKey:kHyklKeybindingsDefaultsKey];
    [self reloadBindings];
    [self notifyDidChange];
}

- (void)resetToDefaults
{
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kHyklKeybindingsDefaultsKey];
    [self reloadBindings];
    [self notifyDidChange];
}

@end
