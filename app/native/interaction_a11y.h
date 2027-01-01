#ifndef SPECULAR_INTERACTION_A11Y_H
#define SPECULAR_INTERACTION_A11Y_H

#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, SpecularA11yKeyAction) {
    SpecularA11yKeyNone = 0,
    SpecularA11yKeyNext = 1,
    SpecularA11yKeyPrev = 2,
    SpecularA11yKeyActivate = 3,
    SpecularA11yKeyCancel = 4
};

typedef struct {
    BOOL accessibility_trusted;
    BOOL screen_capture_allowed;
    BOOL degraded_window_ops;
    BOOL degraded_ocr_capture;
} SpecularPermissionState;

/// Query current AX and ScreenCapture permissions with graceful degradation flags.
SpecularPermissionState SpecularQueryPermissions(void);

/// Produce structured onboarding/degradation guidance JSON dictionary.
NSDictionary *SpecularPermissionGuidanceDict(SpecularPermissionState state);

/// Apply consistent VoiceOver accessibility metadata to any NSView/NSControl.
void SpecularApplyA11yMetadata(NSView *view,
                               NSAccessibilityRole role,
                               NSString *label,
                               NSString *value,
                               NSString *helpText);

/// Normalize macOS key event into keyboard-only navigation action.
SpecularA11yKeyAction SpecularClassifyNavKey(unsigned short keyCode, NSEventModifierFlags modifiers);

@interface SpecularA11yFocusRing : NSObject
@property (nonatomic, copy, readonly) NSArray<NSString *> *itemIds;
@property (nonatomic, assign, readonly) NSInteger focusedIndex;
@property (nonatomic, assign, readonly) BOOL cancelled;

- (instancetype)initWithItemIds:(NSArray<NSString *> *)itemIds;
- (void)resetWithItemIds:(NSArray<NSString *> *)itemIds;
- (NSString *)focusedItemId;
/// Process Tab / Shift+Tab / Arrow / Return / Escape. Returns activated itemId on Enter/Space, or nil.
- (NSString *)handleKeyAction:(SpecularA11yKeyAction)action;
@end

@interface SpecularGestureBinding : NSObject
@property (nonatomic, copy) NSString *bindingId;
@property (nonatomic, copy) NSString *modifierLabel; // normalized: Control/Option/Shift/Command
@property (nonatomic, copy) NSString *gestureName;
@property (nonatomic, copy) NSString *actionId;
@property (nonatomic, assign) BOOL enabled;
@end

NSArray<SpecularGestureBinding *> *SpecularDefaultGestureBindings(void);
NSString *SpecularNormalizeModifierName(uint32_t modifierId);

#endif
