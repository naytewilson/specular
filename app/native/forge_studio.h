#ifndef SPECULAR_FORGE_STUDIO_H
#define SPECULAR_FORGE_STUDIO_H

#import <AppKit/AppKit.h>

#ifdef __cplusplus
extern "C" {
#endif

NS_ASSUME_NONNULL_BEGIN

// Visual interactive multi-step DAG pipeline builder + A/B split-curtain
// comparison with 2.5x circular glass loupe + selective PDF redaction span
// toggle overlays + loop-safe trigger rules.
@interface ForgeStudioView : NSView
// Existing public API (preserved from v3.0.0)
@property (nonatomic, copy) NSString *pipelineTitle;
@property (nonatomic, assign) BOOL dryRunMode;
@property (nonatomic, assign) uint64_t beforeBytes;
@property (nonatomic, assign) uint64_t afterBytes;
@property (nonatomic, assign) BOOL selfWriteSuppressed;
@property (nonatomic, assign) BOOL duplicateSuppressed;
@property (nonatomic, strong, nullable) NSImage *beforeImage;
@property (nonatomic, strong, nullable) NSImage *afterImage;
@property (nonatomic, copy, nullable) NSString *beforeImagePath;
@property (nonatomic, copy, nullable) NSString *afterImagePath;

// Interactive v3.1.0 studio state
@property (nonatomic, assign) CGFloat splitRatio;              // 0.0..1.0 (default 0.50)
@property (nonatomic, assign) BOOL loupeEnabled;               // default YES
@property (nonatomic, assign) NSPoint loupePoint;              // normalized [0..1] inside A/B preview
@property (nonatomic, assign) CGFloat loupeZoom;               // default 2.5
@property (nonatomic, assign) NSInteger focusedNodeIndex;
@property (nonatomic, assign) NSInteger focusedSpanIndex;
@property (nonatomic, copy, nullable) NSString *lastCycleError;
@property (nonatomic, copy, nullable) void (^onRunDAG)(void);

- (void)configureDefaultScreenshotPreset;
- (void)loadBeforeImageFromPath:(nullable NSString *)beforePath afterImageFromPath:(nullable NSString *)afterPath;
- (void)setProgress:(double)progress forStepIndex:(NSInteger)index status:(NSString *)status;
- (BOOL)renderPNGToPath:(NSString *)outputPath;

// Interactive DAG edge & redaction span APIs
- (NSArray<NSDictionary *> *)redactionSpans;
- (void)setRedactionSpans:(NSArray<NSDictionary *> *)spans;
- (void)toggleRedactionSpanAtIndex:(NSInteger)index;
- (BOOL)addEdgeFromNode:(NSInteger)fromIdx
                 toNode:(NSInteger)toIdx
                  error:(NSString * _Nullable * _Nullable)errOut;
@end

// Render a 1280x800 Retina showcase PNG of the upgraded interactive studio
// (curved Bezier wires, draggable node ports, clickable PDF redaction span
// badges with 1 excluded + 2 selected, active split-curtain slider, and live
// 2.5x circular magnified glass loupe).
BOOL SpecularRenderForgeStudioInteractivePNG(NSString *outPath);

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
}
#endif

#endif // SPECULAR_FORGE_STUDIO_H
