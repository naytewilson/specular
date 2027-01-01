#ifndef SPECULAR_FORGE_STUDIO_H
#define SPECULAR_FORGE_STUDIO_H

#import <AppKit/AppKit.h>

#ifdef __cplusplus
extern "C" {
#endif

NS_ASSUME_NONNULL_BEGIN

// Visual multi-step DAG pipeline builder + A/B byte comparison + trigger rules.
@interface ForgeStudioView : NSView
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
- (void)configureDefaultScreenshotPreset;
- (void)loadBeforeImageFromPath:(nullable NSString *)beforePath afterImageFromPath:(nullable NSString *)afterPath;
- (void)setProgress:(double)progress forStepIndex:(NSInteger)index status:(NSString *)status;
- (BOOL)renderPNGToPath:(NSString *)outputPath;
@end

NS_ASSUME_NONNULL_END

#ifdef __cplusplus
}
#endif

#endif // SPECULAR_FORGE_STUDIO_H
