#import "interaction_a11y.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>

SpecularPermissionState SpecularQueryPermissions(void) {
    SpecularPermissionState st;
    st.accessibility_trusted = AXIsProcessTrusted() ? YES : NO;
    st.screen_capture_allowed = CGPreflightScreenCaptureAccess() ? YES : NO;
    st.degraded_window_ops = !st.accessibility_trusted;
    st.degraded_ocr_capture = !st.screen_capture_allowed;
    return st;
}

NSDictionary *SpecularPermissionGuidanceDict(SpecularPermissionState state) {
    NSMutableArray<NSDictionary *> *steps = [NSMutableArray array];
    if (!state.accessibility_trusted) {
        [steps addObject:@{
            @"permission": @"accessibility",
            @"granted": @NO,
            @"degraded_mode": @"Stage tiling, drag-to-snap, and window fan run in read-only preview mode.",
            @"settings_path": @"System Settings > Privacy & Security > Accessibility > Specular"
        }];
    }
    if (!state.screen_capture_allowed) {
        [steps addObject:@{
            @"permission": @"screen_capture",
            @"granted": @NO,
            @"degraded_mode": @"On-screen capture OCR is disabled; local file PDF/image OCR remains available.",
            @"settings_path": @"System Settings > Privacy & Security > Screen & System Audio Recording > Specular"
        }];
    }
    return @{
        @"accessibility_trusted": @(state.accessibility_trusted),
        @"screen_capture_allowed": @(state.screen_capture_allowed),
        @"degraded_window_ops": @(state.degraded_window_ops),
        @"degraded_ocr_capture": @(state.degraded_ocr_capture),
        @"fully_authorized": @(state.accessibility_trusted && state.screen_capture_allowed),
        @"onboarding_steps": steps
    };
}

void SpecularApplyA11yMetadata(NSView *view,
                               NSAccessibilityRole role,
                               NSString *label,
                               NSString *value,
                               NSString *helpText) {
    if (!view) {
        return;
    }
    [view setAccessibilityElement:YES];
    if (role) {
        [view setAccessibilityRole:role];
    }
    if (label.length > 0) {
        [view setAccessibilityLabel:label];
    }
    if (value != nil) {
        [view setAccessibilityValue:value];
    }
    if (helpText.length > 0) {
        [view setAccessibilityHelp:helpText];
    }
}

SpecularA11yKeyAction SpecularClassifyNavKey(unsigned short keyCode, NSEventModifierFlags modifiers) {
    BOOL shift = (modifiers & NSEventModifierFlagShift) != 0;
    switch (keyCode) {
        case 48: // Tab
            return shift ? SpecularA11yKeyPrev : SpecularA11yKeyNext;
        case 125: // Down arrow
        case 124: // Right arrow
            return SpecularA11yKeyNext;
        case 126: // Up arrow
        case 123: // Left arrow
            return SpecularA11yKeyPrev;
        case 36: // Return
        case 76: // Keypad Enter
        case 49: // Space
            return SpecularA11yKeyActivate;
        case 53: // Escape
            return SpecularA11yKeyCancel;
        default:
            return SpecularA11yKeyNone;
    }
}

@implementation SpecularA11yFocusRing {
    NSArray<NSString *> *_itemIds;
    NSInteger _focusedIndex;
    BOOL _cancelled;
}

- (instancetype)initWithItemIds:(NSArray<NSString *> *)itemIds {
    self = [super init];
    if (self) {
        [self resetWithItemIds:itemIds];
    }
    return self;
}

- (void)resetWithItemIds:(NSArray<NSString *> *)itemIds {
    _itemIds = [itemIds copy] ?: @[];
    _focusedIndex = (_itemIds.count > 0) ? 0 : -1;
    _cancelled = NO;
}

- (NSString *)focusedItemId {
    if (_cancelled || _focusedIndex < 0 || (NSUInteger)_focusedIndex >= _itemIds.count) {
        return nil;
    }
    return _itemIds[(NSUInteger)_focusedIndex];
}

- (NSString *)handleKeyAction:(SpecularA11yKeyAction)action {
    NSInteger count = (NSInteger)_itemIds.count;
    switch (action) {
        case SpecularA11yKeyNext:
            if (count > 0) {
                _cancelled = NO;
                _focusedIndex = (_focusedIndex + 1) % count;
            }
            return nil;
        case SpecularA11yKeyPrev:
            if (count > 0) {
                _cancelled = NO;
                _focusedIndex = (_focusedIndex - 1 + count) % count;
            }
            return nil;
        case SpecularA11yKeyActivate:
            return [self focusedItemId];
        case SpecularA11yKeyCancel:
            _cancelled = YES;
            _focusedIndex = -1;
            return nil;
        default:
            return nil;
    }
}

@end

@implementation SpecularGestureBinding
@end

NSString *SpecularNormalizeModifierName(uint32_t modifierId) {
    switch (modifierId) {
        case 0: return @"Control";
        case 1: return @"Option";
        case 2: return @"Shift";
        case 3: return @"Command";
        default: return @"Option";
    }
}

NSArray<SpecularGestureBinding *> *SpecularDefaultGestureBindings(void) {
    NSArray<NSArray *> *specs = @[
        @[@"hud.toggle", @1, @"Double-tap", @"prism.toggle_lens"],
        @[@"stage.snap", @3, @"Window edge drag", @"stage.snap_group"],
        @[@"shelf.reveal", @0, @"Edge hover 320ms", @"shelf.toggle"],
        @[@"fan.raise", @2, @"Dock hover 180ms", @"dock.window_fan"],
        @[@"pour.route", @3, @"Bezel drag pour", @"shelf.deep_pour"]
    ];
    NSMutableArray<SpecularGestureBinding *> *out = [NSMutableArray arrayWithCapacity:specs.count];
    for (NSArray *s in specs) {
        SpecularGestureBinding *b = [[SpecularGestureBinding alloc] init];
        b.bindingId = s[0];
        b.modifierLabel = SpecularNormalizeModifierName([s[1] unsignedIntValue]);
        b.gestureName = s[2];
        b.actionId = s[3];
        b.enabled = YES;
        [out addObject:b];
    }
    return out;
}
