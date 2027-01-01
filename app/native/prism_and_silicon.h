#ifndef SPECULAR_PRISM_AND_SILICON_H
#define SPECULAR_PRISM_AND_SILICON_H

#import <AppKit/AppKit.h>
#import "interaction_a11y.h"

typedef NS_ENUM(NSInteger, SpecularPrismSurface) {
    SpecularPrismSurfaceHUD = 0,
    SpecularPrismSurfaceDock = 1,
    SpecularPrismSurfaceCommandLens = 2,
    SpecularPrismSurfaceRadialFan = 3
};

@interface SpecularPrismAction : NSObject
@property (nonatomic, copy) NSString *actionId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *category; // action | file | app | window | memory
@property (nonatomic, copy) NSString *shortcutHint;
@end

@interface SpecularPrismOperationProgress : NSObject
@property (nonatomic, copy) NSString *operationId;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) double fraction; // 0.0 .. 1.0
@property (nonatomic, assign) BOOL active;
@end

@interface SpecularPrismController : NSObject
@property (nonatomic, assign, readonly) SpecularPrismSurface activeSurface;
@property (nonatomic, copy, readonly) NSArray<SpecularPrismAction *> *actions;
@property (nonatomic, strong, readonly) SpecularA11yFocusRing *focusRing;
@property (nonatomic, strong, readonly) SpecularPrismOperationProgress *inFlight;
@property (nonatomic, assign, readonly) double lastSearchMs;

- (instancetype)initWithActions:(NSArray<SpecularPrismAction *> *)actions;
- (void)switchToSurface:(SpecularPrismSurface)surface;
- (void)setActions:(NSArray<SpecularPrismAction *> *)actions;
- (NSArray<SpecularPrismAction *> *)filterActionsForQuery:(NSString *)query;
- (NSArray<NSString *> *)actionIdsForCurrentSurface;
- (NSString *)activateByPointerAtIndex:(NSUInteger)index;
- (NSString *)activateByKeyboardAction:(SpecularA11yKeyAction)keyAction;
- (void)updateInFlightOperation:(NSString *)opId label:(NSString *)label fraction:(double)fraction active:(BOOL)active;
- (NSView *)renderCommandLensViewWithFrame:(NSRect)frame query:(NSString *)query;
- (NSView *)renderSpatialShelfViewWithFrame:(NSRect)frame collections:(NSArray<NSDictionary *> *)collections;
@end

@interface SpecularSiliconSnapshot : NSObject
@property (nonatomic, assign) double cpuPercent;
@property (nonatomic, copy) NSString *gpuStatus; // percentage string or "unavailable"
@property (nonatomic, assign) int memoryPressureLevel; // 1=normal, 2=warn, 4=critical
@property (nonatomic, assign) uint64_t memUsedBytes;
@property (nonatomic, assign) uint64_t memTotalBytes;
@property (nonatomic, assign) uint64_t diskFreeBytes;
@property (nonatomic, assign) uint64_t diskTotalBytes;
@property (nonatomic, copy) NSString *thermalState;
@property (nonatomic, copy) NSString *audioDevice;
@property (nonatomic, assign) uint64_t netRxDeltaBytes;
@property (nonatomic, assign) uint64_t netTxDeltaBytes;
@property (nonatomic, assign) BOOL sampledLive;
- (NSDictionary *)toDictionary;
@end

@interface SpecularSiliconLensController : NSObject
@property (nonatomic, assign, readonly) BOOL visible;
@property (nonatomic, assign, readonly) BOOL timerActive;
@property (nonatomic, strong, readonly) SpecularSiliconSnapshot *latestSnapshot;

- (void)showOnDemand;
- (void)hideAndStop;
- (SpecularSiliconSnapshot *)sampleNow;
- (NSView *)renderSiliconLensViewWithFrame:(NSRect)frame;
@end

#endif
