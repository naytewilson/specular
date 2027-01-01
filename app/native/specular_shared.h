#ifndef SPECULAR_SHARED_H
#define SPECULAR_SHARED_H

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <CommonCrypto/CommonDigest.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <malloc/malloc.h>
#include <objc/message.h>
#include <stdatomic.h>
#include <stdint.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

#import "worker_supervisor.h"
#import "interaction_a11y.h"
#import "prism_and_silicon.h"
#import "forge_media.h"
#import "forge_docs_native.h"
#import "forge_studio.h"
#import "worker_pool.h"
#import "local_intelligence.h"
#import "fs_watcher.h"

// ============================================================================
// Blood 0.0.28 C-ABI Exports (@export in app/callbacks.blood)
// ============================================================================

extern int32_t specular_cb_material_tokens(
    uint32_t preset_id,
    uint32_t dark_mode,
    double *out_floats,
    size_t out_floats_len,
    uint32_t *out_u32s,
    size_t out_u32s_len
);
extern uint32_t specular_cb_step_oscillators(double *raw, size_t raw_len, double dt);
extern uint32_t specular_cb_trace_contours(
    const double *domain_cfg,
    size_t domain_cfg_len,
    const double *boxes_flat,
    size_t boxes_flat_len,
    const double *links_flat,
    size_t links_flat_len,
    const double *cutouts_flat,
    size_t cutouts_flat_len,
    double *out_xy,
    size_t out_xy_len,
    uint32_t *out_ring_counts,
    size_t out_ring_counts_len
);
extern uint32_t specular_cb_tap_modifier(uint64_t *raw, size_t raw_len, uint64_t now_ms, uint32_t mod_kind);
extern void specular_cb_tap_cancel(uint64_t *raw, size_t raw_len);
extern uint32_t specular_cb_tap_poll(uint64_t *raw, size_t raw_len, uint64_t now_ms);
extern uint32_t specular_cb_route_module(
    uint32_t zone_id,
    uint32_t carrying,
    uint32_t dock_orient,
    const double *geom,
    size_t geom_len
);
extern uint32_t specular_cb_check_guard(uint64_t last_ms, uint64_t now_ms, uint32_t batch, uint32_t stalls);
extern uint32_t specular_cb_snap_state(
    const double *boxes_and_disp,
    size_t boxes_len,
    uint32_t snapped,
    uint32_t *out_limit
);
extern uint32_t specular_cb_compute_tiles(
    const double *stage_delta,
    size_t sd_len,
    uint32_t topology_id,
    int32_t seam_idx,
    const double *weights_in,
    size_t weights_in_len,
    uint32_t count,
    double *out_weights,
    size_t out_weights_len,
    double *out_frames,
    size_t out_frames_len
);
extern int64_t specular_cb_score_path(const uint8_t *q_ptr, size_t q_len, const uint8_t *t_ptr, size_t t_len);
extern int32_t specular_cb_airdrop_epoch(const uint8_t *x_ptr, size_t x_len, uint64_t *out_epoch);
extern int32_t specular_cb_is_capture_file(const uint8_t *n_ptr, size_t n_len);
extern uint64_t specular_cb_h264_budget(uint64_t max_bytes, double sec, uint64_t audio_bps);
extern void specular_cb_gif_box(uint32_t w, uint32_t h, uint32_t max_edge, uint32_t *out_w, uint32_t *out_h);
extern double specular_cb_mosaic_px(double fw, double fh);
extern uint32_t specular_cb_capillary_neck(
    double gap,
    double break_gap,
    double base_ra,
    double base_rb,
    double base_blend_k,
    double *out_vals,
    size_t out_len
);
extern void specular_cb_squash_stretch(
    double hx,
    double hy,
    double vx,
    double vy,
    double compliance,
    double *out_dims,
    size_t out_len
);
extern uint32_t specular_cb_find_pii(const uint8_t *u_ptr, size_t u_len, uint64_t *out_triples, size_t out_len);
extern uint32_t specular_cb_unique_name(
    const uint8_t *stem,
    size_t stem_len,
    const uint8_t *ext,
    size_t ext_len,
    const uint8_t *sib_nl,
    size_t sib_len,
    uint8_t *out_buf,
    size_t out_cap
);
extern uint32_t specular_cb_scrub_clipboard(
    const uint8_t *raw,
    size_t raw_len,
    uint8_t *out_buf,
    size_t out_cap
);
extern uint32_t specular_cb_modifier_label(
    uint32_t mod_id,
    uint8_t *out_buf,
    size_t out_cap
);

// ============================================================================
// Dynamic SkyLight Window Capture Symbols
// ============================================================================

typedef uint32_t SLSConnectionID;
typedef SLSConnectionID (*PFN_SLSMainConnectionID)(void);
typedef CFArrayRef (*PFN_SLSHWCaptureWindowList)(
    SLSConnectionID cid,
    const uint32_t *windowList,
    int count,
    uint32_t options
);

// ============================================================================
// Runloop Guard Atomics (250 ms lock-free hook bypass, 8 s hang termination)
// ============================================================================

extern atomic_uint_fast64_t g_callout_start_ms;
extern atomic_uint_fast32_t g_in_callout;
extern atomic_uint_fast32_t g_batch_busy;
extern atomic_int g_bypass_hooks;

// ============================================================================
// Shared Data Structures
// ============================================================================

typedef struct {
    BOOL available;
    int pct;
    BOOL charging;
    int cycles;
    int health_pct;
    double signed_watts;
    uint64_t elapsed_ns;
} SpecularPowerSnapshot;

typedef struct {
    double merge_spacing_pt;
    double corner_radius_pt;
    double border_width_pt;
    uint32_t uses_native_glass;
    uint32_t glass_style;
    uint32_t interactive;
    uint32_t fill_rgba;
    uint32_t border_rgba;
    uint32_t text_rgba;
    uint32_t mono_headers;
} SpecularMaterialTokens;

typedef void (^SpecularFluidGeometryBuilder)(const double *oscValues, size_t oscCount,
                                             double *boxesOut, size_t *boxCount,
                                             double *linksOut, size_t *linkCount);

// ============================================================================
// Objective-C Interfaces
// ============================================================================

@interface SpecularGlassCard : NSView
@property (nonatomic, strong) NSView *bodyView;
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark;
@end

@interface SpecularCapsuleButton : NSButton
@property (nonatomic, assign) BOOL capsuleHighlighted;
@property (nonatomic, strong) CALayer *hoverLayer;
@end

@interface SpecularFluidClusterView : NSView
@property (nonatomic, strong) NSView *bodyView;
@property (nonatomic, assign) double cellPt;
@property (nonatomic, assign) double blendK;
@property (nonatomic, copy) void (^onSpringSettle)(void);
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark;
- (void)setMaterial:(uint32_t)presetId dark:(BOOL)dark;
- (void)setVirtualCursorPoint:(NSPoint)pt active:(BOOL)active;
- (void)setStaticBoxes:(const double *)boxes count:(size_t)boxCount
                 links:(const double *)links linkCount:(size_t)linkCount;
- (void)startSpringOscillators:(const double *)initialOsc count:(size_t)oscCount
                       builder:(SpecularFluidGeometryBuilder)builder;
- (void)retargetOscillators:(const double *)newTargets count:(size_t)count
                 completion:(void (^)(void))completion;
- (void)stopDisplayLink;
@end

@interface SpecularHUDPanel : NSPanel
@end

@interface SpecularAuroraBackdropView : NSView
@end

@interface SpecularEdgeDropClusterView : SpecularFluidClusterView <NSDraggingDestination>
@property (nonatomic, copy) void (^onFileDropped)(NSString *path);
@end

@interface SpecularDaemonDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, copy) NSString *dataDir;
@property (nonatomic, assign) uint32_t materialId;
@property (nonatomic, assign) uint32_t bootMode;
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSStatusItem *foldItem;
@property (nonatomic, assign) BOOL drawerFolded;
@property (nonatomic, strong) SpecularHUDPanel *hudPanel;
@property (nonatomic, strong) SpecularHUDPanel *edgePanel;
@property (nonatomic, strong) SpecularHUDPanel *seamPanel;
- (void)toggleCommandHUD:(id)sender;
- (void)switchMaterial:(NSButton *)sender;
- (void)openForgePicker:(id)sender;
- (void)tileGoldenPair:(id)sender;
- (void)quitApp:(id)sender;
@end

// ============================================================================
// Shared Helpers (glass_surface.m, hud_and_bar.m, workers_and_reel.m)
// ============================================================================

uint64_t SpecularUptimeMs(void);
NSString *SpecularString(const uint8_t *ptr, size_t len);
NSString *SpecularEscapeJson(NSString *s);
int64_t SpecularEmitJson(NSString *json, BOOL ok, uint8_t *out_ptr, size_t out_cap);
NSColor *SpecularSRGBA(uint32_t rgba);
SpecularPowerSnapshot SpecularProbePower(void);
NSString *SpecularHighestEnergyProcess(void);
NSString *SpecularActiveAudioRoute(void);
SpecularMaterialTokens SpecularQueryMaterial(uint32_t presetId, BOOL dark);
NSFont *SpecularHeadingFont(CGFloat size, NSFontWeight weight, BOOL mono);
NSTextField *SpecularText(NSRect frame, NSString *str, NSFont *font, NSColor *color, NSTextAlignment align);
NSTextField *SpecularTextWithWrap(
    NSRect frame,
    NSString *str,
    NSFont *font,
    NSColor *color,
    NSTextAlignment align,
    NSLineBreakMode lineBreakMode,
    NSUInteger maxLines
);
NSButton *SpecularButtonPill(
    NSRect frame,
    NSString *title,
    BOOL highlighted,
    NSColor *overrideFill,
    NSColor *fgColor,
    CGFloat fontSize,
    id target,
    SEL action,
    NSInteger tag
);
SpecularHUDPanel *SpecularMakeHUDPanel(NSRect rect);

void SpecularBuildHUDGeometryEx(
    double dropOffset,
    double dropVel,
    double wobblePos,
    double wobbleVel,
    double shelfOffset,
    double *boxesOut,
    size_t *boxCount,
    double *linksOut,
    size_t *linkCount,
    double *outMainDy,
    double *outShelfDy,
    double *outBlendK,
    BOOL *outPinched
);
void SpecularBuildHUDGeometry(
    double dropOffset,
    double *boxesOut,
    size_t *boxCount,
    double *linksOut,
    size_t *linkCount
);
SpecularFluidClusterView *SpecularBuildHUDClusterView(
    NSRect frame,
    uint32_t materialId,
    id target,
    SEL materialAction,
    SEL forgeAction,
    SEL tileAction,
    SEL quitAction,
    BOOL animateFromMenuBar
);

void SpecularLoadFramework(NSString *fw);
void SpecularDispatchFileWorker(NSString *p);

// B02 Context Event Coalescer (app/native/context_events.m)
typedef void (^SpecularCoalescedEventBatchBlock)(NSArray<NSDictionary *> *events, uint64_t displayGeneration, uint64_t seqGapCount, BOOL needsReconcile);
void SpecularStartContextEvents(NSArray<NSString *> *watchDirs, uint64_t windowMs, SpecularCoalescedEventBatchBlock handler);
void SpecularStopContextEvents(void);
void SpecularRevokeContextSource(NSString *bundleOrKey);

// B04 Durable WAL Storage Transactions (app/native/storage_tx.m)
BOOL SpecularTxExecuteCopy(NSString *journalPath, uint64_t txId, NSString *srcPath, NSString *destDir, NSString *stem, NSString *ext, BOOL simulateEnospc, NSString **outCommittedPath, NSString **outError);
NSUInteger SpecularTxRecoverJournal(NSString *journalPath);
BOOL SpecularTxUndo(NSString *journalPath, uint64_t txId, NSString **outError);

// ============================================================================
// Cross-Module Hooks (Frozen for Wave 1-4 parallel builders)
// ============================================================================

// glass_surface.m
void SpecularTriggerPinchHaptic(BOOL enabled);
void SpecularPresentUndoDroplet(NSString *actionTitle, NSString *originPath, NSString *resultPath, uint32_t materialId);
NSRect SpecularNotchSafeMenuAnchorRect(NSScreen *screen, CGFloat width, CGFloat height);

// edge_and_dock.m
void SpecularStartEdgeAndDockControllers(SpecularDaemonDelegate *delegate, NSString *dataDir);
void SpecularUpdateEdgeAndDockMaterial(uint32_t materialId);

// window_stage.m
void SpecularStartMagneticStageMonitor(SpecularDaemonDelegate *delegate, NSString *dataDir);
void SpecularTileTopologyNow(uint32_t topologyId, uint32_t materialId);
void SpecularSaveCurrentStageProfile(NSString *title, uint32_t topologyId, NSString *dataDir);
void SpecularRestoreStageProfile(NSString *profileId, uint32_t materialId, NSString *dataDir);

// workers_and_reel.m
BOOL SpecularMakeTestPDF(NSString *path);
BOOL SpecularMakeTestPNG(NSString *path);
NSString *SpecularCollisionSafeOutputPath(NSString *dir, NSString *stem, NSString *ext);

#endif // SPECULAR_SHARED_H
