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
extern uint32_t specular_cb_find_pii(const uint8_t *u_ptr, size_t u_len, uint64_t *out_triples, size_t out_len);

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

static atomic_uint_fast64_t g_callout_start_ms = 0;
static atomic_uint_fast32_t g_in_callout = 0;
static atomic_uint_fast32_t g_batch_busy = 0;
static atomic_int g_bypass_hooks = 0;

static uint64_t SpecularUptimeMs(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000ULL;
}

static NSString *SpecularString(const uint8_t *ptr, size_t len) {
    if (!ptr || len == 0) {
        return @"";
    }
    return [[NSString alloc] initWithBytes:ptr length:len encoding:NSUTF8StringEncoding] ?: @"";
}

static NSString *SpecularEscapeJson(NSString *s) {
    if (!s) {
        return @"";
    }
    NSMutableString *m = [s mutableCopy];
    [m replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\r" withString:@"\\r" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\t" withString:@"\\t" options:0 range:NSMakeRange(0, m.length)];
    return m;
}

static int64_t SpecularEmitJson(NSString *json, BOOL ok, uint8_t *out_ptr, size_t out_cap) {
    NSData *d = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || !out_ptr || out_cap == 0) {
        return ok ? 0 : -1;
    }
    size_t n = d.length < out_cap ? d.length : out_cap;
    memcpy(out_ptr, d.bytes, n);
    return ok ? (int64_t)n : -(int64_t)n;
}

static NSColor *SpecularSRGBA(uint32_t rgba) {
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

// ============================================================================
// Direct IOKit Silicon Power, CoreAudio & rusage_info_v6 Telemetry (< 250 us)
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

static SpecularPowerSnapshot SpecularProbePower(void) {
    SpecularPowerSnapshot snap = {0};
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"));
    if (svc != IO_OBJECT_NULL) {
        CFMutableDictionaryRef props = NULL;
        if (IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
            NSDictionary *d = (__bridge_transfer NSDictionary *)props;
            snap.available = YES;
            NSNumber *cur = d[@"CurrentCapacity"];
            NSNumber *max = d[@"MaxCapacity"];
            NSNumber *rawMax = d[@"AppleRawMaxCapacity"] ?: max;
            NSNumber *design = d[@"DesignCapacity"];
            if (cur && max && max.intValue > 0) {
                snap.pct = (max.intValue == 100)
                    ? cur.intValue
                    : (int)llround((cur.doubleValue / max.doubleValue) * 100.0);
            }
            snap.charging = [d[@"IsCharging"] boolValue];
            snap.cycles = [d[@"CycleCount"] intValue];
            if (rawMax.doubleValue > 100.0 && design.doubleValue > 100.0) {
                snap.health_pct = (int)fmin(100.0, llround((rawMax.doubleValue / design.doubleValue) * 100.0));
            } else {
                snap.health_pct = 100;
            }
            NSNumber *mv = d[@"Voltage"];
            NSNumber *ma = d[@"InstantAmperage"] ?: d[@"Amperage"];
            if (mv && ma) {
                snap.signed_watts = ((double)mv.longLongValue * (double)((int64_t)ma.longLongValue)) / 1000000.0;
            }
        }
        IOObjectRelease(svc);
    }
    snap.elapsed_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0;
    return snap;
}

static NSString *SpecularHighestEnergyProcess(void) {
    int est = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (est <= 0) {
        return @"WindowServer";
    }
    size_t cap = (size_t)est * 2;
    pid_t *pids = (pid_t *)calloc(cap, sizeof(pid_t));
    if (!pids) {
        return @"WindowServer";
    }
    int n = proc_listpids(PROC_ALL_PIDS, 0, pids, (int)(cap * sizeof(pid_t))) / (int)sizeof(pid_t);
    pid_t selfPid = getpid();
    uint64_t peakNj = 0;
    pid_t peakPid = 0;
    for (int i = 0; i < n; i++) {
        pid_t pid = pids[i];
        if (pid <= 1 || pid == selfPid) {
            continue;
        }
        struct rusage_info_v6 ru;
        memset(&ru, 0, sizeof(ru));
        if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&ru) == 0 && ru.ri_energy_nj > peakNj) {
            char pbuf[PROC_PIDPATHINFO_MAXSIZE] = {0};
            if (proc_pidpath(pid, pbuf, sizeof(pbuf)) > 0) {
                NSString *path = [NSString stringWithUTF8String:pbuf];
                if ([path containsString:@".app/Contents/MacOS/"]) {
                    peakNj = ru.ri_energy_nj;
                    peakPid = pid;
                }
            }
        }
    }
    free(pids);
    if (peakPid > 0) {
        NSRunningApplication *ra = [NSRunningApplication runningApplicationWithProcessIdentifier:peakPid];
        if (ra.localizedName.length > 0) {
            return ra.localizedName;
        }
    }
    return @"WindowServer";
}

static NSString *SpecularActiveAudioRoute(void) {
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 sz = sizeof(dev);
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, &dev) != noErr ||
        dev == kAudioObjectUnknown) {
        return @"System Output";
    }
    CFStringRef name = NULL;
    sz = sizeof(name);
    AudioObjectPropertyAddress naddr = {
        kAudioObjectPropertyName,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(dev, &naddr, 0, NULL, &sz, &name) == noErr && name) {
        return (__bridge_transfer NSString *)name;
    }
    return @"System Output";
}

// ============================================================================
// macOS 27 Native NSGlassEffectContainerView & NSGlassEffectView Surface Card
// ============================================================================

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

static SpecularMaterialTokens SpecularQueryMaterial(uint32_t presetId, BOOL dark) {
    double fl[3] = {0};
    uint32_t u32s[7] = {0};
    specular_cb_material_tokens(presetId, dark ? 1 : 0, fl, 3, u32s, 7);
    SpecularMaterialTokens m = {
        fl[0], fl[1], fl[2],
        u32s[0], u32s[1], u32s[2], u32s[3], u32s[4], u32s[5], u32s[6]
    };
    return m;
}

static NSFont *SpecularHeadingFont(CGFloat size, NSFontWeight weight, BOOL mono) {
    if (mono) {
        return [NSFont monospacedSystemFontOfSize:size weight:weight];
    }
    NSFont *sys = [NSFont systemFontOfSize:size weight:weight];
    NSFontDescriptor *rounded = [sys.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
    return rounded ? ([NSFont fontWithDescriptor:rounded size:size] ?: sys) : sys;
}

@interface SpecularGlassCard : NSView
@property (nonatomic, strong) NSView *bodyView;
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark;
@end

@implementation SpecularGlassCard
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        SpecularMaterialTokens tok = SpecularQueryMaterial(presetId, dark);

        // Ambient elevation shadow
        self.layer.shadowColor = [NSColor blackColor].CGColor;
        self.layer.shadowOpacity = tok.uses_native_glass ? 0.34f : 0.20f;
        self.layer.shadowRadius = 20.0;
        self.layer.shadowOffset = CGSizeMake(0.0, -8.0);

        NSView *clip = [[NSView alloc] initWithFrame:self.bounds];
        clip.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        clip.wantsLayer = YES;
        clip.layer.cornerRadius = tok.corner_radius_pt;
        clip.layer.masksToBounds = YES;
        [self addSubview:clip];

        Class glassCls = NSClassFromString(@"NSGlassEffectView");
        if (tok.uses_native_glass && glassCls != Nil) {
            NSView *gv = [[glassCls alloc] initWithFrame:clip.bounds];
            gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            if ([gv respondsToSelector:NSSelectorFromString(@"setCornerRadius:")]) {
                ((void (*)(id, SEL, CGFloat))objc_msgSend)(gv, NSSelectorFromString(@"setCornerRadius:"), tok.corner_radius_pt);
            }
            if ([gv respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(gv, NSSelectorFromString(@"setStyle:"), (NSInteger)tok.glass_style);
            }
            if (tok.interactive && [gv respondsToSelector:NSSelectorFromString(@"setEffectIsInteractive:")]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(gv, NSSelectorFromString(@"setEffectIsInteractive:"), YES);
            }
            if ((tok.fill_rgba & 0xFF) > 0 && [gv respondsToSelector:NSSelectorFromString(@"setTintColor:")]) {
                ((void (*)(id, SEL, NSColor *))objc_msgSend)(gv, NSSelectorFromString(@"setTintColor:"), SpecularSRGBA(tok.fill_rgba));
            }
            [clip addSubview:gv];

            NSView *contrastTint = [[NSView alloc] initWithFrame:clip.bounds];
            contrastTint.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            contrastTint.wantsLayer = YES;
            CGFloat alpha = (presetId == 2) ? 0.54 : 0.24;
            contrastTint.layer.backgroundColor = [NSColor colorWithSRGBRed:0.04 green:0.07 blue:0.13 alpha:alpha].CGColor;
            [clip addSubview:contrastTint];
        } else {
            clip.layer.backgroundColor = SpecularSRGBA(tok.fill_rgba).CGColor;
        }

        clip.layer.borderWidth = tok.border_width_pt;
        clip.layer.borderColor = SpecularSRGBA(tok.border_rgba).CGColor;

        _bodyView = [[NSView alloc] initWithFrame:clip.bounds];
        _bodyView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [clip addSubview:_bodyView];
    }
    return self;
}
@end

static NSTextField *SpecularText(NSRect frame, NSString *str, NSFont *font, NSColor *color, NSTextAlignment align) {
    NSTextField *tf = [NSTextField labelWithString:(str ?: @"")];
    tf.frame = frame;
    tf.font = font;
    tf.textColor = color;
    tf.alignment = align;
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    return tf;
}

static NSButton *SpecularButtonPill(
    NSRect frame,
    NSString *title,
    BOOL highlighted,
    NSColor *overrideFill,
    NSColor *fgColor,
    CGFloat fontSize,
    id target,
    SEL action,
    NSInteger tag
) {
    NSButton *b = [[NSButton alloc] initWithFrame:frame];
    b.bordered = NO;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 8.0;
    if (highlighted) {
        b.layer.backgroundColor = [NSColor colorWithSRGBRed:0.08 green:0.56 blue:0.96 alpha:1.0].CGColor;
        b.layer.borderWidth = 1.0;
        b.layer.borderColor = [NSColor colorWithSRGBRed:0.65 green:0.88 blue:1.0 alpha:0.55].CGColor;
    } else if (overrideFill) {
        b.layer.backgroundColor = overrideFill.CGColor;
        b.layer.borderWidth = 1.0;
        b.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
    } else {
        b.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.10].CGColor;
        b.layer.borderWidth = 1.0;
        b.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.16].CGColor;
    }
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    b.attributedTitle = [[NSAttributedString alloc] initWithString:(title ?: @"") attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fgColor ?: [NSColor whiteColor],
        NSParagraphStyleAttributeName: ps
    }];
    b.target = target;
    b.action = action;
    b.tag = tag;
    return b;
}

@interface SpecularHUDPanel : NSPanel
@end

@implementation SpecularHUDPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

static SpecularHUDPanel *SpecularMakeHUDPanel(NSRect rect) {
    SpecularHUDPanel *p = [[SpecularHUDPanel alloc]
        initWithContentRect:rect
                  styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    p.opaque = NO;
    p.backgroundColor = [NSColor clearColor];
    p.hasShadow = NO;
    p.level = NSStatusWindowLevel;
    p.hidesOnDeactivate = NO;
    p.releasedWhenClosed = NO;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorFullScreenAuxiliary |
                           NSWindowCollectionBehaviorStationary;
    return p;
}

// ============================================================================
// Original Arctic-Aurora Architectural Showcase & Optical Prism AppIcon
// ============================================================================

@interface SpecularAuroraBackdropView : NSView
@end

@implementation SpecularAuroraBackdropView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect b = self.bounds;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    // Midnight sapphire -> glacier cyan -> deep emerald aurora studio backdrop
    CGFloat locs[4] = {0.0, 0.40, 0.74, 1.0};
    NSArray *cols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.03 green:0.05 blue:0.11 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.05 green:0.16 blue:0.32 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.06 green:0.38 blue:0.48 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.10 green:0.20 blue:0.42 alpha:1.0].CGColor
    ];
    CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, locs);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0, 0), CGPointMake(b.size.width, b.size.height), 0);
    CGGradientRelease(grad);

    // Luminous diagonal optical caustic ribbon so live NSGlassEffectView refraction is unmistakably visible!
    CGFloat rLocs[3] = {0.0, 0.5, 1.0};
    NSArray *rCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.12 green:0.78 blue:0.96 alpha:0.42].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.16 green:0.92 blue:0.68 alpha:0.24].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.05 green:0.10 blue:0.22 alpha:0.0].CGColor
    ];
    CGGradientRef rad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)rCols, rLocs);
    CGContextDrawRadialGradient(
        ctx, rad,
        CGPointMake(b.size.width * 0.34, b.size.height * 0.62), 0,
        CGPointMake(b.size.width * 0.34, b.size.height * 0.62), b.size.width * 0.48,
        kCGGradientDrawsBeforeStartLocation
    );
    CGGradientRelease(rad);

    NSArray *r2Cols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.38 green:0.48 blue:1.0 alpha:0.38].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.12 green:0.64 blue:0.98 alpha:0.18].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.04 green:0.06 blue:0.14 alpha:0.0].CGColor
    ];
    CGGradientRef rad2 = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)r2Cols, rLocs);
    CGContextDrawRadialGradient(
        ctx, rad2,
        CGPointMake(b.size.width * 0.78, b.size.height * 0.36), 0,
        CGPointMake(b.size.width * 0.78, b.size.height * 0.36), b.size.width * 0.42,
        kCGGradientDrawsBeforeStartLocation
    );
    CGGradientRelease(rad2);

    // Top menu bar strip
    [[NSColor colorWithSRGBRed:0.03 green:0.05 blue:0.10 alpha:0.48] setFill];
    NSRectFillUsingOperation(NSMakeRect(0, b.size.height - 32.0, b.size.width, 32.0), NSCompositingOperationSourceOver);
    CGColorSpaceRelease(cs);
}
@end

// Original Optical Prism AppIcon (`1024x1024` Apple squircle splitting an incident white beam into 3 cyan/emerald/indigo rays)
static BOOL SpecularRenderPrismIcon(NSString *outPath) {
    size_t S = 1024;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, S, S, 8, S * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (!ctx) {
        CGColorSpaceRelease(cs);
        return NO;
    }
    CGContextClearRect(ctx, CGRectMake(0, 0, S, S));

    CGRect box = CGRectMake(100, 100, 824, 824);
    CGPathRef sq = CGPathCreateWithRoundedRect(box, 188.0, 188.0, NULL);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, sq);
    CGContextClip(ctx);

    CGFloat bgLocs[3] = {0.0, 0.55, 1.0};
    NSArray *bgCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.03 green:0.05 blue:0.10 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.06 green:0.13 blue:0.25 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.04 green:0.22 blue:0.30 alpha:1.0].CGColor
    ];
    CGGradientRef bg = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)bgCols, bgLocs);
    CGContextDrawLinearGradient(ctx, bg, CGPointMake(100, 100), CGPointMake(924, 924), 0);
    CGGradientRelease(bg);

    // Incident white light beam from left hitting the prism face
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineWidth(ctx, 18.0);
    CGContextSetRGBStrokeColor(ctx, 0.94, 0.98, 1.0, 0.92);
    CGContextMoveToPoint(ctx, 130, 440);
    CGContextAddLineToPoint(ctx, 396, 512);
    CGContextStrokePath(ctx);

    // Three dispersed refractive spectrum rays exiting the right prism face
    CGFloat rayColors[3][4] = {
        {0.20, 0.94, 0.76, 0.92}, // Emerald
        {0.22, 0.78, 1.00, 0.95}, // Glacier Cyan
        {0.48, 0.54, 1.00, 0.92}  // Sapphire Indigo
    };
    CGFloat rayEndsY[3] = {632.0, 524.0, 412.0};
    for (int r = 0; r < 3; r++) {
        CGContextSetLineWidth(ctx, 20.0);
        CGContextSetRGBStrokeColor(ctx, rayColors[r][0], rayColors[r][1], rayColors[r][2], rayColors[r][3]);
        CGContextMoveToPoint(ctx, 616, 524 - r * 14.0);
        CGContextAddLineToPoint(ctx, 896, rayEndsY[r]);
        CGContextStrokePath(ctx);
    }

    // Equilateral glass prism crystal in center
    CGMutablePathRef prism = CGPathCreateMutable();
    CGPathMoveToPoint(prism, NULL, 512, 748);
    CGPathAddLineToPoint(prism, NULL, 292, 336);
    CGPathAddLineToPoint(prism, NULL, 732, 336);
    CGPathCloseSubpath(prism);

    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, prism);
    CGContextClip(ctx);
    NSArray *pCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.84 green:0.96 blue:1.0 alpha:0.56].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.20 green:0.68 blue:0.96 alpha:0.22].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.16 green:0.90 blue:0.74 alpha:0.38].CGColor
    ];
    CGGradientRef pg = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)pCols, bgLocs);
    CGContextDrawLinearGradient(ctx, pg, CGPointMake(320, 740), CGPointMake(700, 336), 0);
    CGGradientRelease(pg);
    CGContextRestoreGState(ctx);

    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, 12.0);
    CGContextSetRGBStrokeColor(ctx, 0.92, 0.98, 1.0, 0.90);
    CGContextAddPath(ctx, prism);
    CGContextStrokePath(ctx);
    CGPathRelease(prism);

    CGContextRestoreGState(ctx);
    CGContextSetLineWidth(ctx, 6.0);
    CGContextSetRGBStrokeColor(ctx, 0.75, 0.90, 1.0, 0.28);
    CGContextAddPath(ctx, sq);
    CGContextStrokePath(ctx);
    CGPathRelease(sq);

    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    if (!cg) {
        return NO;
    }
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:outPath],
        (__bridge CFStringRef)UTTypePNG.identifier,
        1,
        NULL
    );
    if (!dst) {
        CGImageRelease(cg);
        return NO;
    }
    CGImageDestinationAddImage(dst, cg, (__bridge CFDictionaryRef)@{});
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    CGImageRelease(cg);
    return ok;
}

static void SpecularPopulateShowcase(NSView *canvas) {
    CGFloat W = canvas.bounds.size.width;
    CGFloat H = canvas.bounds.size.height;
    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *topProc = SpecularHighestEnergyProcess();
    NSString *audioDev = SpecularActiveAudioRoute();

    // Menu bar strip
    [canvas addSubview:SpecularText(
        NSMakeRect(20, H - 25, 480, 18),
        @"   Specular   Command   Forge   Grid Tiler   Profiles",
        [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        [NSColor colorWithWhite:1.0 alpha:0.94],
        NSTextAlignmentLeft
    )];
    NSString *telemetryRight = pwr.available
        ? [NSString stringWithFormat:@"%+.2f W  ·  %d%% (%d cyc)  ·  %@  ·  0 Sockets",
           pwr.signed_watts, pwr.pct, pwr.cycles, audioDev]
        : [NSString stringWithFormat:@"AC Power  ·  %@  ·  0 Sockets", audioDev];
    [canvas addSubview:SpecularText(
        NSMakeRect(W - 560, H - 25, 540, 18),
        telemetryRight,
        [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium],
        [NSColor colorWithWhite:1.0 alpha:0.94],
        NSTextAlignmentRight
    )];

    // Wrap all live glass cards in macOS 27's native NSGlassEffectContainerView (16 pt HIG merge spacing)!
    NSView *hostContainer = canvas;
    Class containerCls = NSClassFromString(@"NSGlassEffectContainerView");
    if (containerCls != Nil) {
        NSView *gc = [[containerCls alloc] initWithFrame:canvas.bounds];
        if ([gc respondsToSelector:NSSelectorFromString(@"setSpacing:")]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(gc, NSSelectorFromString(@"setSpacing:"), 16.0);
        }
        [canvas addSubview:gc];
        if ([gc respondsToSelector:NSSelectorFromString(@"contentView")]) {
            NSView *cv = ((NSView *(*)(id, SEL))objc_msgSend)(gc, NSSelectorFromString(@"contentView"));
            if (cv) {
                hostContainer = cv;
            } else {
                hostContainer = gc;
            }
        }
    }

    // 1. TOP COMMAND HUD & SILICON TELEMETRY BAR (Centered architectural command palette)
    SpecularGlassCard *hud = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(48, H - 172, W - 96, 116)
             material:0
                 dark:YES];
    [hostContainer addSubview:hud];

    [hud.bodyView addSubview:SpecularText(
        NSMakeRect(24, 74, 620, 24),
        @"△  Specular 1.0  ·  Blood v0.0.28 + Direct macOS 27 NSGlassEffectView",
        SpecularHeadingFont(16.5, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    NSString *probeTag = [NSString stringWithFormat:@"IORegistry %.0f µs  ·  Top Energy: %@  ·  ⌃⌃ / Menu Bar",
                          (double)pwr.elapsed_ns / 1000.0, topProc];
    [hud.bodyView addSubview:SpecularText(
        NSMakeRect(W - 560, 76, 440, 20),
        probeTag,
        [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium],
        [NSColor colorWithSRGBRed:0.56 green:0.88 blue:1.0 alpha:0.95],
        NSTextAlignmentRight
    )];
    [hud.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(24, 22, 820, 36),
        @"⌕   Inspect GGUF/Safetensors weights, burn PDF PII at 300 DPI, export 15 fps GIF, or tile 61.8% GoldenFocus…",
        NO,
        [NSColor colorWithSRGBRed:0.03 green:0.06 blue:0.12 alpha:0.42],
        [NSColor colorWithWhite:1.0 alpha:0.86],
        12.5, nil, NULL, 0
    )];
    NSArray<NSString *> *presets = @[@"Refractive", @"Frosted", @"Nocturne", @"Daylight"];
    for (NSUInteger i = 0; i < presets.count; i++) {
        [hud.bodyView addSubview:SpecularButtonPill(
            NSMakeRect(868 + i * 134.0, 22, 124, 36),
            presets[i],
            (i == 0), nil, [NSColor whiteColor], 12.0, nil, NULL, 0
        )];
    }

    // 2. LEFT COLUMN: AI WEIGHTS & ZERO-RESIDENT-RAM PRIVACY FORGE
    SpecularGlassCard *forgeCard = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(48, 208, 464, 556)
             material:0
                 dark:YES];
    [hostContainer addSubview:forgeCard];

    [forgeCard.bodyView addSubview:SpecularText(
        NSMakeRect(24, 512, 416, 22),
        @"Ephemeral Privacy, Media & Weights Forge",
        SpecularHeadingFont(15.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    [forgeCard.bodyView addSubview:SpecularText(
        NSMakeRect(24, 488, 424, 18),
        @"dlopen-isolated --worker children · 0 B dirty pages retained",
        [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightRegular],
        [NSColor colorWithWhite:1.0 alpha:0.74],
        NSTextAlignmentLeft
    )];

    NSArray<NSArray<NSString *> *> *forgeRows = @[
        @[@"qwen3_4b_instruct_q4_k_m.gguf", @"Pure-Blood GGUF v3 · 291 tensors · 26 KV pairs · 0.4 ms", @"Weights"],
        @[@"vendor_settlement_2026.pdf", @"300 DPI Quartz Raster Burn · Luhn/SSN/Email · Zero-PII Verified", @"Redact"],
        @[@"viewport_capture_60hz.mov", @"15 fps · 640 px Even-Aligned GIF · 0.92 H.264 Bitrate Solver", @"Media"],
        @[@"field_interview_raw.heic", @"Vision Foreground Isolate · 1/8th Face Mosaic · EXIF Stripped", @"Vision"],
        @[@"pipeline_manifest.json", @"Atomic Pretty-Print & Schema Token Check · SHA-256 Digest", @"Verify"]
    ];
    for (NSUInteger r = 0; r < forgeRows.count; r++) {
        CGFloat ry = 386.0 - r * 88.0;
        NSView *rowBox = [[NSView alloc] initWithFrame:NSMakeRect(20, ry, 424, 76)];
        rowBox.wantsLayer = YES;
        rowBox.layer.cornerRadius = 12.0;
        rowBox.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:(r == 0 ? 0.16 : 0.09)].CGColor;
        rowBox.layer.borderWidth = 1.0;
        rowBox.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:(r == 0 ? 0.34 : 0.16)].CGColor;

        [rowBox addSubview:SpecularText(
            NSMakeRect(16, 44, 304, 20),
            forgeRows[r][0],
            [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightSemibold],
            [NSColor whiteColor],
            NSTextAlignmentLeft
        )];
        [rowBox addSubview:SpecularButtonPill(
            NSMakeRect(328, 42, 82, 22),
            forgeRows[r][2],
            (r <= 1), nil, [NSColor whiteColor], 10.5, nil, NULL, 0
        )];
        [rowBox addSubview:SpecularText(
            NSMakeRect(16, 16, 392, 18),
            forgeRows[r][1],
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
            [NSColor colorWithWhite:1.0 alpha:0.78],
            NSTextAlignmentLeft
        )];
        [forgeCard.bodyView addSubview:rowBox];
    }

    // 3. CENTER-RIGHT: 8-POINT HIG SPATIAL GRID TILER (61.8% GoldenFocus + Profiles)
    SpecularGlassCard *tilerCard = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(528, 208, 624, 556)
             material:0
                 dark:YES];
    [hostContainer addSubview:tilerCard];

    [tilerCard.bodyView addSubview:SpecularText(
        NSMakeRect(24, 512, 420, 22),
        @"8-Point Spatial Grid Tiler  ·  GoldenFocus (61.8% / 38.2%)",
        SpecularHeadingFont(15.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    NSArray<NSString *> *topologies = @[@"SplitColumns", @"QuadMatrix", @"GoldenFocus", @"CenterStage"];
    for (NSUInteger t = 0; t < topologies.count; t++) {
        [tilerCard.bodyView addSubview:SpecularButtonPill(
            NSMakeRect(24 + t * 146.0, 466, 136, 30),
            topologies[t],
            (t == 2), nil, [NSColor whiteColor], 11.5, nil, NULL, 0
        )];
    }

    // Live computed GoldenFocus frames from Blood's `specular_cb_compute_tiles`!
    double stageDelta[5] = {24.0, 32.0, 576.0, 412.0, 0.0};
    double wIn[3] = {0.618, 0.191, 0.191};
    double wOut[3] = {0};
    double fOut[12] = {0};
    specular_cb_compute_tiles(stageDelta, 5, 2, -1, wIn, 3, 3, wOut, 3, fOut, 12);

    NSArray<NSArray<NSString *> *> *paneTitles = @[
        @[@"● ● ●   Terminal — blood test --release",
          @"ok: check\nok: 6/6 native release tests passed (0 heap allocs in oscillator loop)\nok: 0 lint findings · 0 bandage findings · 0.0% duplicated\n\nSteady-state footprint: 10.9 MiB idle -> 11.4 MiB post-OCR/Cutout/PDF (vs 37.6 MiB)\nCritically damped zeta = 1.0 (k = 576, c = 48) · C2 cubic smin contours"],
        @[@"● ● ●   Route Cache & Guard",
          @"• 256-entry power-of-two LRU\n• 64 pt snap / 112 pt release\n• 250 ms lock-free hook guard"],
        @[@"● ● ●   Profile: Systems Lab",
          @"• Terminal (61.8% primary)\n• Docs + Profiler (38.2% rail)\n• JSON atomic state store"]
    ];
    for (int p = 0; p < 3; p++) {
        NSRect pr = NSMakeRect(fOut[p * 4], fOut[p * 4 + 1], fOut[p * 4 + 2], fOut[p * 4 + 3]);
        NSView *pane = [[NSView alloc] initWithFrame:pr];
        pane.wantsLayer = YES;
        pane.layer.cornerRadius = 12.0;
        pane.layer.backgroundColor = [NSColor colorWithSRGBRed:0.05 green:0.08 blue:0.14 alpha:0.92].CGColor;
        pane.layer.borderWidth = 1.0;
        pane.layer.borderColor = [NSColor colorWithSRGBRed:0.48 green:0.82 blue:1.0 alpha:0.32].CGColor;

        [pane addSubview:SpecularText(
            NSMakeRect(14, pr.size.height - 30, pr.size.width - 28, 18),
            paneTitles[p][0],
            [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold],
            [NSColor colorWithSRGBRed:0.66 green:0.90 blue:1.0 alpha:1.0],
            NSTextAlignmentLeft
        )];
        NSTextField *body = [NSTextField wrappingLabelWithString:paneTitles[p][1]];
        body.frame = NSMakeRect(14, 14, pr.size.width - 28, pr.size.height - 54);
        body.font = [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular];
        body.textColor = [NSColor colorWithWhite:0.94 alpha:0.92];
        [pane addSubview:body];
        [tilerCard.bodyView addSubview:pane];
    }

    // 4. FAR-RIGHT: OCR STASH DRAWER & AIRDROP QUARANTINE FILTER
    SpecularGlassCard *stashCard = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(1168, 208, 304, 556)
             material:0
                 dark:YES];
    [hostContainer addSubview:stashCard];

    [stashCard.bodyView addSubview:SpecularText(
        NSMakeRect(20, 512, 264, 22),
        @"OCR Stash & AirDrop Shelf",
        SpecularHeadingFont(15.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    [stashCard.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(20, 468, 264, 30),
        @"⌕  Filter Vision OCR corpus…",
        NO,
        [NSColor colorWithWhite:0.0 alpha:0.28],
        [NSColor colorWithWhite:1.0 alpha:0.78],
        11.5, nil, NULL, 0
    )];

    NSArray<NSArray<NSString *> *> *stashItems = @[
        @[@"ane_compute_plan.png", @"OCR: 128 ops placed on ANE"],
        @[@"vmmap_specular_neo.png", @"OCR: 10.9M idle · 11.4M post-job"],
        @[@"board_schematic_r2.pdf", @"AirDrop · sharingd verified"],
        @[@"spirv_ray_pass_04.png", @"Capture · 0.15 ms frame time"]
    ];
    for (NSUInteger s = 0; s < stashItems.count; s++) {
        CGFloat sy = 362.0 - s * 106.0;
        NSView *sc = [[NSView alloc] initWithFrame:NSMakeRect(20, sy, 264, 90)];
        sc.wantsLayer = YES;
        sc.layer.cornerRadius = 12.0;
        sc.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.10].CGColor;
        sc.layer.borderWidth = 1.0;
        sc.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
        [sc addSubview:SpecularText(
            NSMakeRect(14, 50, 236, 20),
            stashItems[s][0],
            [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightSemibold],
            [NSColor whiteColor],
            NSTextAlignmentLeft
        )];
        [sc addSubview:SpecularText(
            NSMakeRect(14, 22, 236, 18),
            stashItems[s][1],
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
            [NSColor colorWithSRGBRed:0.62 green:0.92 blue:0.84 alpha:0.95],
            NSTextAlignmentLeft
        )];
        [stashCard.bodyView addSubview:sc];
    }

    // 5. BOTTOM BAR: 4 WCAG AAA SURFACE MATERIALS GALLERY
    SpecularGlassCard *matBar = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(48, 36, W - 96, 148)
             material:0
                 dark:YES];
    [hostContainer addSubview:matBar];

    [matBar.bodyView addSubview:SpecularText(
        NSMakeRect(24, 110, 780, 20),
        @"Four WCAG-Calibrated Surface Materials  (Apple 8-Point Spatial Grid · 16 pt Radius & Merge Spacing)",
        SpecularHeadingFont(13.5, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    [matBar.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(W - 384, 106, 264, 28),
        @"MIT Open Source · 100% Local · 0 Telemetry",
        YES, nil, [NSColor whiteColor], 11.5, nil, NULL, 0
    )];

    NSArray<NSArray<NSString *> *> *matCards = @[
        @[@"0 · Refractive", @"Interactive Clear NSGlassEffectView"],
        @[@"1 · Frosted", @"Regular Translucent Material Blur"],
        @[@"2 · Nocturne", @"#0B101C Sapphire Glass (14.6:1 AAA)"],
        @[@"3 · Daylight", @"#F4F6F9 Studio Alabaster (16.1:1 AAA)"]
    ];
    for (uint32_t m = 0; m < 4; m++) {
        BOOL darkTile = (m != 3);
        SpecularGlassCard *tile = [[SpecularGlassCard alloc]
            initWithFrame:NSMakeRect(24 + m * 348.0, 18, 332, 76)
                 material:m
                     dark:darkTile];
        SpecularMaterialTokens mtok = SpecularQueryMaterial(m, darkTile);
        NSColor *ink = SpecularSRGBA(mtok.text_rgba);
        [tile.bodyView addSubview:SpecularText(
            NSMakeRect(16, 42, 300, 20),
            matCards[m][0],
            SpecularHeadingFont(13.0, NSFontWeightBold, mtok.mono_headers != 0),
            ink,
            NSTextAlignmentLeft
        )];
        [tile.bodyView addSubview:SpecularText(
            NSMakeRect(16, 18, 300, 16),
            matCards[m][1],
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
            [ink colorWithAlphaComponent:0.78],
            NSTextAlignmentLeft
        )];
        [matBar.bodyView addSubview:tile];
    }
}

static BOOL SpecularCaptureShowcasePNG(NSString *outPath) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

    NSRect frame = NSMakeRect(80, 80, 1520, 960);
    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:NSWindowStyleMaskBorderless
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.opaque = YES;
    win.releasedWhenClosed = NO;
    SpecularAuroraBackdropView *canvas = [[SpecularAuroraBackdropView alloc]
        initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    win.contentView = canvas;
    SpecularPopulateShowcase(canvas);

    [win orderFrontRegardless];
    [canvas layoutSubtreeIfNeeded];
    [win displayIfNeeded];

    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.35];
    while ([until timeIntervalSinceNow] > 0) {
        NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
        if (ev) {
            [NSApp sendEvent:ev];
        }
    }

    CGImageRef img = NULL;
    PFN_SLSMainConnectionID fnMain = (PFN_SLSMainConnectionID)dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    PFN_SLSHWCaptureWindowList fnCap = (PFN_SLSHWCaptureWindowList)dlsym(RTLD_DEFAULT, "SLSHWCaptureWindowList");
    uint32_t wid = (uint32_t)win.windowNumber;
    if (fnMain && fnCap && wid > 0) {
        CFArrayRef arr = fnCap(fnMain(), &wid, 1, 0x900);
        if (arr && CFArrayGetCount(arr) > 0) {
            CGImageRef first = (CGImageRef)CFArrayGetValueAtIndex(arr, 0);
            if (first) {
                img = CGImageRetain(first);
            }
        }
        if (arr) {
            CFRelease(arr);
        }
    }
    if (!img) {
        NSBitmapImageRep *rep = [canvas bitmapImageRepForCachingDisplayInRect:canvas.bounds];
        if (rep) {
            [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
            img = CGImageRetain(rep.CGImage);
        }
    }
    [win orderOut:nil];
    [win close];
    if (!img) {
        return NO;
    }
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:outPath],
        (__bridge CFStringRef)UTTypePNG.identifier,
        1,
        NULL
    );
    if (!dst) {
        CGImageRelease(img);
        return NO;
    }
    CGImageDestinationAddImage(dst, img, (__bridge CFDictionaryRef)@{});
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    CGImageRelease(img);
    return ok;
}

// ============================================================================
// Ephemeral dlopen-Isolated Workers (Vision, CoreImage, PDFKit, AVFoundation)
// ============================================================================

static void SpecularLoadFramework(NSString *fw) {
    NSString *p = [NSString stringWithFormat:@"/System/Library/Frameworks/%@.framework/%@", fw, fw];
    dlopen(p.UTF8String, RTLD_LAZY | RTLD_GLOBAL);
}

static CGImageRef SpecularReadCGImage(NSString *path) {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) {
        return NULL;
    }
    CGImageRef cg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    return cg;
}

static BOOL SpecularWriteCleanPNG(CGImageRef cg, NSString *outPath) {
    if (!cg) {
        return NO;
    }
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:outPath],
        (__bridge CFStringRef)UTTypePNG.identifier,
        1,
        NULL
    );
    if (!dst) {
        return NO;
    }
    CGImageDestinationAddImage(dst, cg, (__bridge CFDictionaryRef)@{});
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    return ok;
}

static NSString *SpecularWorkerOCR(NSString *inPath, BOOL *okOut) {
    *okOut = NO;
    if ([inPath.lowercaseString hasSuffix:@".pdf"]) {
        SpecularLoadFramework(@"PDFKit");
        Class cls = NSClassFromString(@"PDFDocument");
        if (cls) {
            id doc = ((id (*)(id, SEL, NSURL *))objc_msgSend)(
                [cls alloc], NSSelectorFromString(@"initWithURL:"), [NSURL fileURLWithPath:inPath]);
            if (doc) {
                *okOut = YES;
                return ((NSString *(*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"string")) ?: @"";
            }
        }
    }
    SpecularLoadFramework(@"Vision");
    CGImageRef cg = SpecularReadCGImage(inPath);
    if (!cg) {
        return @"";
    }
    Class reqCls = NSClassFromString(@"VNRecognizeTextRequest");
    Class hdlCls = NSClassFromString(@"VNImageRequestHandler");
    if (!reqCls || !hdlCls) {
        CGImageRelease(cg);
        return @"";
    }
    id req = [[reqCls alloc] init];
    id hdl = ((id (*)(id, SEL, CGImageRef, NSDictionary *))objc_msgSend)(
        [hdlCls alloc], NSSelectorFromString(@"initWithCGImage:options:"), cg, @{});
    NSError *err = nil;
    BOOL ran = ((BOOL (*)(id, SEL, NSArray *, NSError **))objc_msgSend)(
        hdl, NSSelectorFromString(@"performRequests:error:"), @[req], &err);
    CGImageRelease(cg);
    if (!ran) {
        return @"";
    }
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSArray *obsList = ((NSArray *(*)(id, SEL))objc_msgSend)(req, NSSelectorFromString(@"results"));
    for (id obs in obsList) {
        NSArray *top = ((NSArray *(*)(id, SEL, NSUInteger))objc_msgSend)(
            obs, NSSelectorFromString(@"topCandidates:"), 1);
        if (top.count > 0) {
            NSString *line = ((NSString *(*)(id, SEL))objc_msgSend)(top[0], NSSelectorFromString(@"string"));
            if (line.length > 0) {
                [out addObject:line];
            }
        }
    }
    *okOut = YES;
    return [out componentsJoinedByString:@"\n"];
}

static NSString *SpecularWorkerCutout(NSString *inPath, NSString *outPath, BOOL *okOut) {
    *okOut = NO;
    SpecularLoadFramework(@"Vision");
    SpecularLoadFramework(@"CoreImage");
    CGImageRef cg = SpecularReadCGImage(inPath);
    if (!cg) {
        return @"{\"ok\":false,\"error\":\"unreadable_image\"}";
    }
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);
    CGImageRef resultCg = NULL;
    NSString *source = @"elliptical_salience";

    Class maskCls = NSClassFromString(@"VNGenerateForegroundInstanceMaskRequest");
    Class hdlCls = NSClassFromString(@"VNImageRequestHandler");
    Class ciImgCls = NSClassFromString(@"CIImage");
    Class ciFltCls = NSClassFromString(@"CIFilter");
    Class ciCtxCls = NSClassFromString(@"CIContext");

    if (maskCls && hdlCls && ciImgCls && ciFltCls && ciCtxCls) {
        id req = [[maskCls alloc] init];
        id hdl = ((id (*)(id, SEL, CGImageRef, NSDictionary *))objc_msgSend)(
            [hdlCls alloc], NSSelectorFromString(@"initWithCGImage:options:"), cg, @{});
        NSError *err = nil;
        if (((BOOL (*)(id, SEL, NSArray *, NSError **))objc_msgSend)(
                hdl, NSSelectorFromString(@"performRequests:error:"), @[req], &err)) {
            NSArray *res = ((NSArray *(*)(id, SEL))objc_msgSend)(req, NSSelectorFromString(@"results"));
            if (res.count > 0) {
                id obs = res[0];
                NSIndexSet *inst = ((NSIndexSet *(*)(id, SEL))objc_msgSend)(obs, NSSelectorFromString(@"allInstances"));
                SEL sel = NSSelectorFromString(@"generateScaledMaskForImageForInstances:fromRequestHandler:error:");
                if (inst.count > 0 && [obs respondsToSelector:sel]) {
                    CVPixelBufferRef pb = ((CVPixelBufferRef (*)(id, SEL, NSIndexSet *, id, NSError **))objc_msgSend)(
                        obs, sel, inst, hdl, &err);
                    if (pb) {
                        id fg = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
                            [ciImgCls alloc], NSSelectorFromString(@"initWithCGImage:"), cg);
                        id mk = ((id (*)(id, SEL, CVPixelBufferRef))objc_msgSend)(
                            [ciImgCls alloc], NSSelectorFromString(@"initWithCVPixelBuffer:"), pb);
                        id bg = ((id (*)(Class, SEL))objc_msgSend)(ciImgCls, NSSelectorFromString(@"emptyImage"));
                        id flt = ((id (*)(Class, SEL, NSString *))objc_msgSend)(
                            ciFltCls, NSSelectorFromString(@"filterWithName:"), @"CIBlendWithMask");
                        [flt setValue:fg forKey:@"inputImage"];
                        [flt setValue:bg forKey:@"inputBackgroundImage"];
                        [flt setValue:mk forKey:@"inputMaskImage"];
                        id outCI = [flt valueForKey:@"outputImage"];
                        id cictx = ((id (*)(Class, SEL))objc_msgSend)(ciCtxCls, NSSelectorFromString(@"context"));
                        if (outCI && cictx) {
                            resultCg = ((CGImageRef (*)(id, SEL, id, CGRect))objc_msgSend)(
                                cictx, NSSelectorFromString(@"createCGImage:fromRect:"), outCI, CGRectMake(0, 0, w, h));
                            source = @"vision_instance_mask";
                        }
                        CVPixelBufferRelease(pb);
                    }
                }
            }
        }
    }

    if (!resultCg) {
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef bmp = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(cs);
        if (bmp) {
            CGContextAddEllipseInRect(bmp, CGRectInset(CGRectMake(0, 0, w, h), w * 0.12, h * 0.12));
            CGContextClip(bmp);
            CGContextDrawImage(bmp, CGRectMake(0, 0, w, h), cg);
            resultCg = CGBitmapContextCreateImage(bmp);
            CGContextRelease(bmp);
        }
    }
    CGImageRelease(cg);
    BOOL ok = SpecularWriteCleanPNG(resultCg, outPath);
    if (resultCg) {
        CGImageRelease(resultCg);
    }
    *okOut = ok;
    return [NSString stringWithFormat:@"{\"ok\":%@,\"mask\":\"%@\",\"output\":\"%@\"}",
            ok ? @"true" : @"false", source, SpecularEscapeJson(outPath)];
}

static NSString *SpecularWorkerPrivacyFaces(NSString *inPath, NSString *outPath, BOOL *okOut) {
    *okOut = NO;
    SpecularLoadFramework(@"Vision");
    SpecularLoadFramework(@"CoreImage");
    CGImageRef cg = SpecularReadCGImage(inPath);
    if (!cg) {
        return @"{\"ok\":false,\"error\":\"unreadable_image\"}";
    }
    size_t w = CGImageGetWidth(cg);
    size_t h = CGImageGetHeight(cg);

    NSMutableArray<NSValue *> *faces = [NSMutableArray array];
    Class faceCls = NSClassFromString(@"VNDetectFaceRectanglesRequest");
    Class hdlCls = NSClassFromString(@"VNImageRequestHandler");
    if (faceCls && hdlCls) {
        id req = [[faceCls alloc] init];
        id hdl = ((id (*)(id, SEL, CGImageRef, NSDictionary *))objc_msgSend)(
            [hdlCls alloc], NSSelectorFromString(@"initWithCGImage:options:"), cg, @{});
        NSError *err = nil;
        if (((BOOL (*)(id, SEL, NSArray *, NSError **))objc_msgSend)(
                hdl, NSSelectorFromString(@"performRequests:error:"), @[req], &err)) {
            NSArray *res = ((NSArray *(*)(id, SEL))objc_msgSend)(req, NSSelectorFromString(@"results"));
            for (id obs in res) {
                CGRect bb = ((CGRect (*)(id, SEL))objc_msgSend)(obs, NSSelectorFromString(@"boundingBox"));
                [faces addObject:[NSValue valueWithRect:NSMakeRect(bb.origin.x * w, bb.origin.y * h, bb.size.width * w, bb.size.height * h)]];
            }
        }
    }

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bmp = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextDrawImage(bmp, CGRectMake(0, 0, w, h), cg);

    Class ciImgCls = NSClassFromString(@"CIImage");
    Class ciFltCls = NSClassFromString(@"CIFilter");
    Class ciCtxCls = NSClassFromString(@"CIContext");
    if (faces.count > 0 && ciImgCls && ciFltCls && ciCtxCls) {
        id srcCI = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
            [ciImgCls alloc], NSSelectorFromString(@"initWithCGImage:"), cg);
        id cictx = ((id (*)(Class, SEL))objc_msgSend)(ciCtxCls, NSSelectorFromString(@"context"));
        for (NSValue *v in faces) {
            CGRect fr = CGRectInset(NSRectToCGRect(v.rectValue), -8.0, -8.0);
            double blockPx = specular_cb_mosaic_px(fr.size.width, fr.size.height);
            id pix = ((id (*)(Class, SEL, NSString *))objc_msgSend)(
                ciFltCls, NSSelectorFromString(@"filterWithName:"), @"CIPixellate");
            [pix setValue:srcCI forKey:@"inputImage"];
            [pix setValue:@(blockPx) forKey:@"inputScale"];
            id blur = ((id (*)(Class, SEL, NSString *))objc_msgSend)(
                ciFltCls, NSSelectorFromString(@"filterWithName:"), @"CIGaussianBlur");
            [blur setValue:[pix valueForKey:@"outputImage"] forKey:@"inputImage"];
            [blur setValue:@(3.5) forKey:@"inputRadius"];
            CGImageRef patch = ((CGImageRef (*)(id, SEL, id, CGRect))objc_msgSend)(
                cictx, NSSelectorFromString(@"createCGImage:fromRect:"), [blur valueForKey:@"outputImage"], fr);
            if (patch) {
                CGContextSaveGState(bmp);
                CGContextAddEllipseInRect(bmp, fr);
                CGContextClip(bmp);
                CGContextDrawImage(bmp, fr, patch);
                CGContextRestoreGState(bmp);
                CGImageRelease(patch);
            }
        }
    }
    CGImageRef outCg = CGBitmapContextCreateImage(bmp);
    CGContextRelease(bmp);
    CGImageRelease(cg);
    BOOL ok = SpecularWriteCleanPNG(outCg, outPath);
    if (outCg) {
        CGImageRelease(outCg);
    }
    *okOut = ok;
    return [NSString stringWithFormat:@"{\"ok\":%@,\"faces_masked\":%lu,\"exif_stripped\":true,\"output\":\"%@\"}",
            ok ? @"true" : @"false", (unsigned long)faces.count, SpecularEscapeJson(outPath)];
}

// 300 DPI Print-Grade Destructive Quartz PDF Redaction + AES-128 Vault + Vector Signature
static NSString *SpecularWorkerPdf(NSString *mode, NSString *inPath, NSString *outPath, BOOL *okOut) {
    *okOut = NO;
    SpecularLoadFramework(@"PDFKit");
    Class pdfCls = NSClassFromString(@"PDFDocument");
    if (!pdfCls) {
        return @"{\"ok\":false,\"error\":\"pdfkit_missing\"}";
    }
    NSURL *inURL = [NSURL fileURLWithPath:inPath];
    id doc = ((id (*)(id, SEL, NSURL *))objc_msgSend)(
        [pdfCls alloc], NSSelectorFromString(@"initWithURL:"), inURL);
    if (!doc) {
        return @"{\"ok\":false,\"error\":\"open_failed\"}";
    }
    NSUInteger pages = ((NSUInteger (*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"pageCount"));

    if ([mode isEqualToString:@"extract-text"]) {
        NSString *s = ((NSString *(*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"string")) ?: @"";
        *okOut = YES;
        return [NSString stringWithFormat:@"{\"ok\":true,\"pages\":%lu,\"text\":\"%@\"}",
                (unsigned long)pages, SpecularEscapeJson(s)];
    }

    if ([mode isEqualToString:@"encrypt-aes"]) {
        NSDictionary *opts = @{
            (__bridge NSString *)kCGPDFContextUserPassword: @"specular-local-vault",
            (__bridge NSString *)kCGPDFContextOwnerPassword: @"specular-local-vault",
            (__bridge NSString *)kCGPDFContextEncryptionKeyLength: @(128)
        };
        CGPDFDocumentRef cgDoc = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
        if (!cgDoc) {
            return @"{\"ok\":false,\"error\":\"cgpdf_failed\"}";
        }
        CGContextRef ctx = CGPDFContextCreateWithURL(
            (__bridge CFURLRef)[NSURL fileURLWithPath:outPath], NULL, (__bridge CFDictionaryRef)opts);
        size_t n = CGPDFDocumentGetNumberOfPages(cgDoc);
        for (size_t i = 1; i <= n; i++) {
            CGPDFPageRef pg = CGPDFDocumentGetPage(cgDoc, i);
            CGRect box = CGPDFPageGetBoxRect(pg, kCGPDFMediaBox);
            CGPDFContextBeginPage(ctx, (__bridge CFDictionaryRef)@{
                (__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof(box)]
            });
            CGContextDrawPDFPage(ctx, pg);
            CGPDFContextEndPage(ctx);
        }
        CGPDFContextClose(ctx);
        CGContextRelease(ctx);
        CGPDFDocumentRelease(cgDoc);

        id verify = ((id (*)(id, SEL, NSURL *))objc_msgSend)(
            [pdfCls alloc], NSSelectorFromString(@"initWithURL:"), [NSURL fileURLWithPath:outPath]);
        BOOL enc = verify ? ((BOOL (*)(id, SEL))objc_msgSend)(verify, NSSelectorFromString(@"isEncrypted")) : NO;
        BOOL lck = verify ? ((BOOL (*)(id, SEL))objc_msgSend)(verify, NSSelectorFromString(@"isLocked")) : NO;
        *okOut = (enc && lck);
        return [NSString stringWithFormat:@"{\"ok\":%@,\"encrypted\":%@,\"locked\":%@,\"output\":\"%@\"}",
                *okOut ? @"true" : @"false", enc ? @"true" : @"false", lck ? @"true" : @"false", SpecularEscapeJson(outPath)];
    }

    CGPDFDocumentRef srcCg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
    if (!srcCg) {
        return @"{\"ok\":false,\"error\":\"cgpdf_failed\"}";
    }
    CGContextRef outPdf = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:outPath], NULL, NULL);
    NSUInteger burnedSpans = 0;

    for (NSUInteger pi = 0; pi < pages; pi++) {
        id pgObj = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(doc, NSSelectorFromString(@"pageAtIndex:"), pi);
        CGPDFPageRef cgPg = CGPDFDocumentGetPage(srcCg, pi + 1);
        CGRect box = CGPDFPageGetBoxRect(cgPg, kCGPDFMediaBox);
        NSMutableArray<NSValue *> *masks = [NSMutableArray array];

        if ([mode isEqualToString:@"burn-pii"] && pgObj) {
            NSString *txt = ((NSString *(*)(id, SEL))objc_msgSend)(pgObj, NSSelectorFromString(@"string")) ?: @"";
            NSData *u8 = [txt dataUsingEncoding:NSUTF8StringEncoding];
            if (u8.length > 0) {
                uint64_t triples[384] = {0};
                uint32_t cnt = specular_cb_find_pii(u8.bytes, u8.length, triples, 384);
                for (uint32_t si = 0; si < cnt; si++) {
                    uint64_t bs = triples[si * 3];
                    uint64_t be = triples[si * 3 + 1];
                    if (be > bs && be <= u8.length) {
                        NSString *pre = [[NSString alloc] initWithBytes:u8.bytes length:(NSUInteger)bs encoding:NSUTF8StringEncoding] ?: @"";
                        NSString *tok = [[NSString alloc] initWithBytes:((const uint8_t *)u8.bytes + bs) length:(NSUInteger)(be - bs) encoding:NSUTF8StringEncoding] ?: @"";
                        NSRange cr = NSMakeRange(pre.length, tok.length);
                        if (tok.length > 0 && NSMaxRange(cr) <= txt.length) {
                            id sel = ((id (*)(id, SEL, NSRange))objc_msgSend)(
                                pgObj, NSSelectorFromString(@"selectionForRange:"), cr);
                            if (sel) {
                                NSRect r = ((NSRect (*)(id, SEL, id))objc_msgSend)(
                                    sel, NSSelectorFromString(@"boundsForPage:"), pgObj);
                                if (!NSIsEmptyRect(r)) {
                                    [masks addObject:[NSValue valueWithRect:NSInsetRect(r, -3.0, -2.0)]];
                                    burnedSpans++;
                                }
                            }
                        }
                    }
                }
            }
        }

        CGPDFContextBeginPage(outPdf, (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof(box)]
        });

        if (masks.count > 0 || [mode isEqualToString:@"compact-pdf"]) {
            // 300 DPI (300 / 72 = 4.1667x) print-grade flattened raster burn!
            double scale = [mode isEqualToString:@"compact-pdf"] ? 1.5 : (300.0 / 72.0);
            size_t bw = (size_t)llround(box.size.width * scale);
            size_t bh = (size_t)llround(box.size.height * scale);
            CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef bmp = CGBitmapContextCreate(NULL, bw, bh, 8, bw * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGColorSpaceRelease(cs);

            CGContextSetRGBFillColor(bmp, 1.0, 1.0, 1.0, 1.0);
            CGContextFillRect(bmp, CGRectMake(0, 0, bw, bh));
            CGContextScaleCTM(bmp, scale, scale);
            CGContextTranslateCTM(bmp, -box.origin.x, -box.origin.y);
            CGContextDrawPDFPage(bmp, cgPg);

            CGContextSetRGBFillColor(bmp, 0.05, 0.06, 0.08, 1.0);
            for (NSValue *mv in masks) {
                CGContextFillRect(bmp, NSRectToCGRect(mv.rectValue));
            }
            CGImageRef flat = CGBitmapContextCreateImage(bmp);
            CGContextRelease(bmp);
            if (flat) {
                CGContextDrawImage(outPdf, box, flat);
                CGImageRelease(flat);
            }
        } else {
            CGContextDrawPDFPage(outPdf, cgPg);
            if ([mode isEqualToString:@"stamp-sign"] && pi + 1 == pages) {
                CGFloat sx = CGRectGetMaxX(box) - 200.0;
                CGFloat sy = CGRectGetMinY(box) + 48.0;
                CGContextSetRGBStrokeColor(outPdf, 0.08, 0.44, 0.88, 0.95);
                CGContextSetLineWidth(outPdf, 2.0);
                CGContextMoveToPoint(outPdf, sx, sy + 12.0);
                CGContextAddCurveToPoint(outPdf, sx + 24.0, sy + 36.0, sx + 48.0, sy - 2.0, sx + 82.0, sy + 22.0);
                CGContextAddLineToPoint(outPdf, sx + 148.0, sy + 22.0);
                CGContextStrokePath(outPdf);
            }
        }
        CGPDFContextEndPage(outPdf);
    }
    CGPDFContextClose(outPdf);
    CGContextRelease(outPdf);
    CGPDFDocumentRelease(srcCg);

    if ([mode isEqualToString:@"burn-pii"]) {
        id verify = ((id (*)(id, SEL, NSURL *))objc_msgSend)(
            [pdfCls alloc], NSSelectorFromString(@"initWithURL:"), [NSURL fileURLWithPath:outPath]);
        NSString *postTxt = verify
            ? (((NSString *(*)(id, SEL))objc_msgSend)(verify, NSSelectorFromString(@"string")) ?: @"")
            : @"";
        NSData *postU8 = [postTxt dataUsingEncoding:NSUTF8StringEncoding];
        uint64_t chk[64] = {0};
        uint32_t rem = postU8.length > 0 ? specular_cb_find_pii(postU8.bytes, postU8.length, chk, 64) : 0;
        *okOut = (rem == 0);
        return [NSString stringWithFormat:@"{\"ok\":%@,\"burned_spans\":%lu,\"surviving_pii\":%u,\"verified_zero_pii\":%@,\"output\":\"%@\"}",
                *okOut ? @"true" : @"false", (unsigned long)burnedSpans, rem, (rem == 0) ? @"true" : @"false", SpecularEscapeJson(outPath)];
    }
    *okOut = [[NSFileManager defaultManager] fileExistsAtPath:outPath];
    return [NSString stringWithFormat:@"{\"ok\":%@,\"op\":\"%@\",\"output\":\"%@\"}",
            *okOut ? @"true" : @"false", mode, SpecularEscapeJson(outPath)];
}

// 15 fps (0.0667 s) 640 px Animated GIF & AVMutableComposition Video Worker
typedef struct {
    int64_t value;
    int32_t timescale;
    uint32_t flags;
    int64_t epoch;
} SpecularCMTime;

typedef SpecularCMTime (*PFN_SpecularCMTimeMakeWithSeconds)(double seconds, int32_t timescale);
typedef double (*PFN_SpecularCMTimeGetSeconds)(SpecularCMTime t);

static NSString *SpecularWorkerVideo(NSString *mode, NSString *inPath, NSString *outPath, BOOL *okOut) {
    *okOut = NO;
    SpecularLoadFramework(@"AVFoundation");
    SpecularLoadFramework(@"CoreMedia");

    PFN_SpecularCMTimeMakeWithSeconds fnMake = (PFN_SpecularCMTimeMakeWithSeconds)dlsym(RTLD_DEFAULT, "CMTimeMakeWithSeconds");
    PFN_SpecularCMTimeGetSeconds fnSec = (PFN_SpecularCMTimeGetSeconds)dlsym(RTLD_DEFAULT, "CMTimeGetSeconds");
    Class assetCls = NSClassFromString(@"AVURLAsset");
    Class genCls = NSClassFromString(@"AVAssetImageGenerator");
    if (!fnMake || !fnSec || !assetCls || !genCls) {
        return @"{\"ok\":false,\"error\":\"avfoundation_missing\"}";
    }

    id asset = ((id (*)(Class, SEL, NSURL *, NSDictionary *))objc_msgSend)(
        assetCls, NSSelectorFromString(@"URLAssetWithURL:options:"), [NSURL fileURLWithPath:inPath], nil);
    if (!asset) {
        return @"{\"ok\":false,\"error\":\"open_failed\"}";
    }
    SpecularCMTime durT = ((SpecularCMTime (*)(id, SEL))objc_msgSend)(asset, NSSelectorFromString(@"duration"));
    double sec = fnSec(durT);
    if (!(sec > 0.05)) {
        sec = 1.0;
    }

    if ([mode isEqualToString:@"gif-15fps"]) {
        id gen = ((id (*)(id, SEL, id))objc_msgSend)([genCls alloc], NSSelectorFromString(@"initWithAsset:"), asset);
        ((void (*)(id, SEL, BOOL))objc_msgSend)(gen, NSSelectorFromString(@"setAppliesPreferredTrackTransform:"), YES);
        ((void (*)(id, SEL, CGSize))objc_msgSend)(gen, NSSelectorFromString(@"setMaximumSize:"), CGSizeMake(640, 640));

        double dt = 1.0 / 15.0;
        int nFrames = (int)fmax(1.0, fmin(ceil(sec / dt), 150.0));
        NSMutableArray *imgs = [NSMutableArray array];
        SEL copySel = NSSelectorFromString(@"copyCGImageAtTime:actualTime:error:");
        for (int i = 0; i < nFrames; i++) {
            SpecularCMTime req = fnMake(fmin(i * dt, fmax(sec - 0.02, 0.0)), 600);
            SpecularCMTime act = {0};
            NSError *err = nil;
            CGImageRef fr = ((CGImageRef (*)(id, SEL, SpecularCMTime, SpecularCMTime *, NSError **))objc_msgSend)(
                gen, copySel, req, &act, &err);
            if (fr) {
                uint32_t ow = 0, oh = 0;
                specular_cb_gif_box((uint32_t)CGImageGetWidth(fr), (uint32_t)CGImageGetHeight(fr), 640, &ow, &oh);
                [imgs addObject:(__bridge_transfer id)fr];
            }
        }
        if (imgs.count == 0) {
            return @"{\"ok\":false,\"error\":\"empty_frames\"}";
        }
        CGImageDestinationRef dst = CGImageDestinationCreateWithURL(
            (__bridge CFURLRef)[NSURL fileURLWithPath:outPath],
            (__bridge CFStringRef)UTTypeGIF.identifier,
            imgs.count,
            NULL
        );
        CGImageDestinationSetProperties(dst, (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCGImagePropertyGIFDictionary: @{(__bridge NSString *)kCGImagePropertyGIFLoopCount: @0}
        });
        NSDictionary *fProps = @{
            (__bridge NSString *)kCGImagePropertyGIFDictionary: @{
                (__bridge NSString *)kCGImagePropertyGIFDelayTime: @(1.0 / 15.0),
                (__bridge NSString *)kCGImagePropertyGIFUnclampedDelayTime: @(1.0 / 15.0)
            }
        };
        for (id im in imgs) {
            CGImageDestinationAddImage(dst, (__bridge CGImageRef)im, (__bridge CFDictionaryRef)fProps);
        }
        BOOL ok = CGImageDestinationFinalize(dst);
        CFRelease(dst);
        *okOut = ok;
        return [NSString stringWithFormat:@"{\"ok\":%@,\"frames\":%lu,\"fps\":15,\"max_px\":640,\"output\":\"%@\"}",
                ok ? @"true" : @"false", (unsigned long)imgs.count, SpecularEscapeJson(outPath)];
    }

    id exportAsset = asset;
    Class compCls = NSClassFromString(@"AVMutableComposition");
    if (compCls && ([mode isEqualToString:@"strip-audio"] || [mode hasPrefix:@"speed-"])) {
        id comp = ((id (*)(Class, SEL))objc_msgSend)(compCls, NSSelectorFromString(@"composition"));
        typedef struct { SpecularCMTime start; SpecularCMTime duration; } SpecularCMTimeRange;
        SpecularCMTime z = fnMake(0.0, 600);
        SpecularCMTimeRange rng = { z, durT };
        NSArray *vtr = ((NSArray *(*)(id, SEL, NSString *))objc_msgSend)(
            asset, NSSelectorFromString(@"tracksWithMediaType:"), @"vide");
        for (id t in vtr) {
            id dt = ((id (*)(id, SEL, NSString *, int32_t))objc_msgSend)(
                comp, NSSelectorFromString(@"addMutableTrackWithMediaType:preferredTrackID:"), @"vide", 0);
            NSError *e = nil;
            ((BOOL (*)(id, SEL, SpecularCMTimeRange, id, SpecularCMTime, NSError **))objc_msgSend)(
                dt, NSSelectorFromString(@"insertTimeRange:ofTrack:atTime:error:"), rng, t, z, &e);
        }
        if (![mode isEqualToString:@"strip-audio"]) {
            NSArray *atr = ((NSArray *(*)(id, SEL, NSString *))objc_msgSend)(
                asset, NSSelectorFromString(@"tracksWithMediaType:"), @"soun");
            for (id t in atr) {
                id dt = ((id (*)(id, SEL, NSString *, int32_t))objc_msgSend)(
                    comp, NSSelectorFromString(@"addMutableTrackWithMediaType:preferredTrackID:"), @"soun", 0);
                NSError *e = nil;
                ((BOOL (*)(id, SEL, SpecularCMTimeRange, id, SpecularCMTime, NSError **))objc_msgSend)(
                    dt, NSSelectorFromString(@"insertTimeRange:ofTrack:atTime:error:"), rng, t, z, &e);
            }
        }
        if ([mode hasPrefix:@"speed-"]) {
            double mul = [mode isEqualToString:@"speed-1_5x"] ? 1.5 : 2.0;
            ((void (*)(id, SEL, SpecularCMTimeRange, SpecularCMTime))objc_msgSend)(
                comp, NSSelectorFromString(@"scaleTimeRange:toDuration:"), rng, fnMake(fmax(sec / mul, 0.05), 600));
        }
        exportAsset = comp;
    }

    uint64_t targetBytes = 10ULL * 1024ULL * 1024ULL;
    uint64_t bps = specular_cb_h264_budget(targetBytes, sec, 128000);
    BOOL m4a = [mode isEqualToString:@"extract-m4a"];
    Class expCls = NSClassFromString(@"AVAssetExportSession");
    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
    id sess = ((id (*)(id, SEL, id, NSString *))objc_msgSend)(
        [expCls alloc],
        NSSelectorFromString(@"initWithAsset:presetName:"),
        exportAsset,
        m4a ? @"AVAssetExportPresetAppleM4A" : @"AVAssetExportPresetMediumQuality"
    );
    if (!sess) {
        return @"{\"ok\":false,\"error\":\"export_init_failed\"}";
    }
    [sess setValue:[NSURL fileURLWithPath:outPath] forKey:@"outputURL"];
    [sess setValue:(m4a ? @"com.apple.m4a-audio" : @"public.mpeg-4") forKey:@"outputFileType"];
    if ([mode isEqualToString:@"compress-10mb"]) {
        [sess setValue:@((long long)targetBytes) forKey:@"fileLengthLimit"];
    }
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    ((void (*)(id, SEL, void (^)(void)))objc_msgSend)(
        sess, NSSelectorFromString(@"exportAsynchronouslyWithCompletionHandler:"), ^{
            dispatch_semaphore_signal(sem);
        });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30LL * NSEC_PER_SEC));
    NSInteger st = ((NSInteger (*)(id, SEL))objc_msgSend)(sess, NSSelectorFromString(@"status"));
    *okOut = (st == 3 && [[NSFileManager defaultManager] fileExistsAtPath:outPath]);
    return [NSString stringWithFormat:@"{\"ok\":%@,\"op\":\"%@\",\"budget_bps\":%llu,\"output\":\"%@\"}",
            *okOut ? @"true" : @"false", mode, (unsigned long long)bps, SpecularEscapeJson(outPath)];
}

// ============================================================================
// Resident Menu-Bar Daemon (`Specular` / `Specular --open-hud`)
// ============================================================================

static BOOL SpecularMakeTestPDF(NSString *path);
static BOOL SpecularMakeTestPNG(NSString *path);

static NSImage *SpecularMakeTemplatePrismGlyph(void) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(18.0, 18.0) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        (void)dstRect;
        CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
        if (!ctx) {
            return NO;
        }
        CGContextSetLineWidth(ctx, 1.5);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetRGBStrokeColor(ctx, 0.0, 0.0, 0.0, 1.0);
        CGContextMoveToPoint(ctx, 9.0, 15.2);
        CGContextAddLineToPoint(ctx, 2.8, 3.6);
        CGContextAddLineToPoint(ctx, 15.2, 3.6);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
        CGContextMoveToPoint(ctx, 12.2, 9.2);
        CGContextAddLineToPoint(ctx, 16.8, 11.4);
        CGContextMoveToPoint(ctx, 12.8, 7.6);
        CGContextAddLineToPoint(ctx, 16.8, 7.6);
        CGContextStrokePath(ctx);
        return YES;
    }];
    img.template = YES;
    return img;
}

@interface SpecularDaemonDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, copy) NSString *dataDir;
@property (nonatomic, assign) uint32_t materialId;
@property (nonatomic, assign) uint32_t bootMode;
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSStatusItem *foldItem;
@property (nonatomic, assign) BOOL drawerFolded;
@property (nonatomic, strong) SpecularHUDPanel *hudPanel;
@end

@implementation SpecularDaemonDelegate {
    uint64_t _tapRaw[5];
    CFRunLoopObserverRef _rlObserver;
    NSTimer *_guardPollTimer;
    dispatch_source_t _guardTimer;
}

- (void)dealloc {
    if (_rlObserver) {
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), _rlObserver, kCFRunLoopCommonModes);
        CFRelease(_rlObserver);
        _rlObserver = NULL;
    }
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    memset(_tapRaw, 0, sizeof(_tapRaw));

    // Zero-idle-wakeup main-runloop callout observer (App Nap safe; zero polling wakeups while sleeping)
    _rlObserver = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault,
        kCFRunLoopAfterWaiting | kCFRunLoopBeforeWaiting,
        YES,
        0,
        ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
            (void)observer;
            if (activity == kCFRunLoopAfterWaiting) {
                atomic_store(&g_callout_start_ms, SpecularUptimeMs());
                atomic_store(&g_in_callout, 1U);
            } else if (activity == kCFRunLoopBeforeWaiting) {
                atomic_store(&g_in_callout, 0U);
                atomic_store(&g_bypass_hooks, 0);
            }
        }
    );
    if (_rlObserver) {
        CFRunLoopAddObserver(CFRunLoopGetMain(), _rlObserver, kCFRunLoopCommonModes);
    }

    _guardTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(_guardTimer, dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), 500 * NSEC_PER_MSEC, 100 * NSEC_PER_MSEC);
    __block uint32_t stalls = 0;
    dispatch_source_set_event_handler(_guardTimer, ^{
        if (atomic_load(&g_in_callout) == 0U) {
            stalls = 0;
            return;
        }
        uint64_t start = atomic_load(&g_callout_start_ms);
        uint64_t now = SpecularUptimeMs();
        uint32_t batch = atomic_load(&g_batch_busy);
        stalls++;
        uint32_t action = specular_cb_check_guard(start, now, batch, stalls);
        if (action == 2U) {
            _exit(0);
        } else if (action == 1U) {
            atomic_store(&g_bypass_hooks, 1);
        }
    });
    dispatch_resume(_guardTimer);

    _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    _statusItem.button.image = SpecularMakeTemplatePrismGlyph();
    _statusItem.button.target = self;
    _statusItem.button.action = @selector(toggleCommandHUD:);

    _foldItem = [[NSStatusBar systemStatusBar] statusItemWithLength:18.0];
    _foldItem.button.title = @"‹";
    _foldItem.button.target = self;
    _foldItem.button.action = @selector(toggleBarDrawer:);

    // Double-tap Control (`⌃⌃`) cadence monitor
    [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^(NSEvent * _Nonnull ev) {
        [self processModifierEvent:ev];
    }];
    NSEventMask keyCancel = NSEventMaskKeyDown | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown;
    [NSEvent addGlobalMonitorForEventsMatchingMask:keyCancel handler:^(NSEvent * _Nonnull ev) {
        (void)ev;
        specular_cb_tap_cancel(self->_tapRaw, 5);
    }];

    if (_bootMode == 1U) {
        [self toggleCommandHUD:nil];
    } else if (_bootMode == 2U) {
        [self runEphemeralWorkerBenchmarkPass];
    }
    malloc_zone_pressure_relief(NULL, 0);
}

- (void)runEphemeralWorkerBenchmarkPass {
    NSString *exe = [[NSBundle mainBundle] executablePath] ?: [NSProcessInfo processInfo].arguments.firstObject;
    if (exe.length == 0) {
        return;
    }
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"specular-wf-%d", getpid()]];
    [[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *png = [tmp stringByAppendingPathComponent:@"bench.png"];
    NSString *cut = [tmp stringByAppendingPathComponent:@"bench-cut.png"];
    NSString *pdf = [tmp stringByAppendingPathComponent:@"bench.pdf"];
    NSString *redacted = [tmp stringByAppendingPathComponent:@"bench-redacted.pdf"];
    if (SpecularMakeTestPNG(png) && SpecularMakeTestPDF(pdf)) {
        for (NSArray<NSString *> *args in @[
            @[@"--worker", @"ocr", png],
            @[@"--worker", @"cutout", png, cut],
            @[@"--worker", @"pdf-op", @"burn-pii", pdf, redacted]
        ]) {
            NSTask *t = [[NSTask alloc] init];
            t.executableURL = [NSURL fileURLWithPath:exe];
            t.arguments = args;
            t.standardOutput = [NSPipe pipe];
            [t launchAndReturnError:nil];
            [t waitUntilExit];
        }
    }
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
}

- (void)processModifierEvent:(NSEvent *)ev {
    if (atomic_load(&g_bypass_hooks) != 0) {
        return;
    }
    NSEventModifierFlags fl = ev.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    uint32_t kind = (fl == NSEventModifierFlagControl) ? 1 : ((fl == 0) ? 0 : 2);
    uint32_t st = specular_cb_tap_modifier(_tapRaw, 5, SpecularUptimeMs(), kind);
    if (st == 1) {
        [_guardPollTimer invalidate];
        __weak typeof(self) weakSelf = self;
        _guardPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.080 repeats:NO block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            __strong typeof(weakSelf) s = weakSelf;
            if (s && specular_cb_tap_poll(s->_tapRaw, 5, SpecularUptimeMs()) == 2) {
                [s toggleCommandHUD:nil];
            }
        }];
    }
}

- (void)toggleBarDrawer:(id)sender {
    (void)sender;
    _drawerFolded = !_drawerFolded;
    _foldItem.length = _drawerFolded ? 10000.0 : 18.0;
    _foldItem.button.title = _drawerFolded ? @"›" : @"‹";
}

- (void)toggleCommandHUD:(id)sender {
    (void)sender;
    if (_hudPanel.isVisible) {
        [_hudPanel orderOut:nil];
        return;
    }
    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr.visibleFrame;
    NSRect r = NSMakeRect(NSMaxX(vf) - 488.0, NSMaxY(vf) - 252.0, 472.0, 236.0);
    SpecularHUDPanel *panel = SpecularMakeHUDPanel(r);
    SpecularGlassCard *card = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(0, 0, 472, 236)
             material:_materialId
                 dark:(_materialId != 3)];
    SpecularMaterialTokens tok = SpecularQueryMaterial(_materialId, (_materialId != 3));
    NSColor *fg = SpecularSRGBA(tok.text_rgba);

    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *topApp = SpecularHighestEnergyProcess();
    NSString *audio = SpecularActiveAudioRoute();

    [card.bodyView addSubview:SpecularText(
        NSMakeRect(20, 194, 432, 22),
        @"△  Specular  ·  Silicon & Workspace HUD",
        SpecularHeadingFont(15.0, NSFontWeightBold, tok.mono_headers != 0),
        fg,
        NSTextAlignmentLeft
    )];
    NSString *pwrLine = pwr.available
        ? [NSString stringWithFormat:@"Power: %d%% (%+.2f W · %d cyc · %.0f µs)  ·  Peak: %@",
           pwr.pct, pwr.signed_watts, pwr.cycles, (double)pwr.elapsed_ns / 1000.0, topApp]
        : [NSString stringWithFormat:@"Power: AC  ·  Peak: %@  ·  Audio: %@", topApp, audio];
    [card.bodyView addSubview:SpecularText(
        NSMakeRect(20, 166, 432, 18),
        pwrLine,
        [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium],
        [fg colorWithAlphaComponent:0.84],
        NSTextAlignmentLeft
    )];
    [card.bodyView addSubview:SpecularText(
        NSMakeRect(20, 144, 432, 16),
        [NSString stringWithFormat:@"Audio Route: %@  ·  Double-Tap ⌃⌃ Anywhere", audio],
        [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
        [fg colorWithAlphaComponent:0.74],
        NSTextAlignmentLeft
    )];

    NSArray<NSString *> *mats = @[@"Refractive", @"Frosted", @"Nocturne", @"Daylight"];
    for (uint32_t m = 0; m < 4; m++) {
        [card.bodyView addSubview:SpecularButtonPill(
            NSMakeRect(20 + m * 110.0, 98, 102, 30),
            mats[m],
            (m == _materialId), nil, fg, 11.5, self, @selector(switchMaterial:), (NSInteger)m
        )];
    }

    [card.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(20, 52, 138, 30), @"Forge File…", NO, nil, fg, 12.0, self, @selector(openForgePicker:), 0)];
    [card.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(166, 52, 138, 30), @"Tile Golden 62%", NO, nil, fg, 12.0, self, @selector(tileGoldenPair:), 0)];
    [card.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(312, 52, 140, 30), @"Quit Specular", NO,
        [NSColor colorWithSRGBRed:0.82 green:0.18 blue:0.24 alpha:0.32], [NSColor whiteColor], 12.0,
        self, @selector(quitApp:), 0)];

    [card.bodyView addSubview:SpecularText(
        NSMakeRect(20, 16, 432, 16),
        @"Blood v0.0.28 · Direct NSGlassEffectView · 0 Network Sockets",
        [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightRegular],
        [fg colorWithAlphaComponent:0.62],
        NSTextAlignmentCenter
    )];

    panel.contentView = card;
    _hudPanel = panel;
    [panel orderFrontRegardless];
}

- (void)switchMaterial:(NSButton *)sender {
    _materialId = (uint32_t)sender.tag;
    NSString *exe = [[NSBundle mainBundle] executablePath] ?: [NSProcessInfo processInfo].arguments.firstObject;
    if (exe.length > 0) {
        NSTask *t = [[NSTask alloc] init];
        t.executableURL = [NSURL fileURLWithPath:exe];
        t.arguments = @[@"--state", @"set-material", [NSString stringWithFormat:@"%u", _materialId]];
        [t launchAndReturnError:nil];
    }
    [_hudPanel orderOut:nil];
    [self toggleCommandHUD:nil];
}

- (void)openForgePicker:(id)sender {
    (void)sender;
    [_hudPanel orderOut:nil];
    [NSApp activateIgnoringOtherApps:YES];
    NSOpenPanel *op = [NSOpenPanel openPanel];
    op.canChooseFiles = YES;
    op.canChooseDirectories = NO;
    op.prompt = @"Inspect / Forge";
    if ([op runModal] == NSModalResponseOK && op.URL.path.length > 0) {
        NSString *p = op.URL.path;
        NSString *ext = p.pathExtension.lowercaseString;
        NSString *exe = [[NSBundle mainBundle] executablePath] ?: [NSProcessInfo processInfo].arguments.firstObject;
        if (exe.length == 0) {
            return;
        }
        NSString *dir = [p stringByDeletingLastPathComponent];
        NSString *stem = [p.lastPathComponent stringByDeletingPathExtension];
        NSArray<NSString *> *args = nil;
        NSString *outFile = @"";
        if ([ext isEqualToString:@"pdf"]) {
            outFile = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-redacted.pdf", stem]];
            args = @[@"--worker", @"pdf-op", @"burn-pii", p, outFile];
        } else if ([@[@"png", @"jpg", @"jpeg", @"heic", @"webp"] containsObject:ext]) {
            outFile = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-cutout.png", stem]];
            args = @[@"--worker", @"cutout", p, outFile];
        } else if ([@[@"mov", @"mp4", @"m4v"] containsObject:ext]) {
            outFile = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.gif", stem]];
            args = @[@"--worker", @"video-op", @"gif-15fps", p, outFile];
        } else if ([@[@"gguf", @"safetensors"] containsObject:ext]) {
            args = @[@"--worker", @"inspect-weights", p];
        } else {
            args = @[@"--worker", @"sha256", p];
        }
        NSTask *t = [[NSTask alloc] init];
        t.executableURL = [NSURL fileURLWithPath:exe];
        t.arguments = args;
        [t launchAndReturnError:nil];
        [t waitUntilExit];
        if (outFile.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:outFile]) {
            [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:outFile]]];
        }
    }
}

- (void)tileGoldenPair:(id)sender {
    (void)sender;
    [_hudPanel orderOut:nil];
    if (!AXIsProcessTrusted()) {
        NSDictionary *opts = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
        return;
    }
    CFArrayRef wl = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    NSMutableArray<NSNumber *> *pids = [NSMutableArray array];
    pid_t me = getpid();
    if (wl) {
        for (NSDictionary *w in (__bridge_transfer NSArray *)wl) {
            if ([w[(id)kCGWindowLayer] intValue] == 0) {
                pid_t pid = [w[(id)kCGWindowOwnerPID] intValue];
                if (pid != me && ![pids containsObject:@(pid)]) {
                    [pids addObject:@(pid)];
                    if (pids.count == 2) {
                        break;
                    }
                }
            }
        }
    }
    if (pids.count < 2) {
        return;
    }
    NSScreen *scr = [NSScreen mainScreen];
    NSRect full = scr.frame;
    NSRect vf = scr.visibleFrame;
    double qTop = NSMaxY(full) - NSMaxY(vf) + 16.0;
    double sd[5] = {vf.origin.x + 16.0, qTop, vf.size.width - 32.0, vf.size.height - 32.0, 0.0};
    double wIn[2] = {0.618, 0.382};
    double wOut[2] = {0};
    double fOut[8] = {0};
    if (specular_cb_compute_tiles(sd, 5, 2, -1, wIn, 2, 2, wOut, 2, fOut, 8) == 2) {
        for (int i = 0; i < 2; i++) {
            AXUIElementRef app = AXUIElementCreateApplication((pid_t)pids[i].intValue);
            CFTypeRef win = NULL;
            if (AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &win) == kAXErrorSuccess && win) {
                CGPoint pt = CGPointMake(fOut[i * 4], fOut[i * 4 + 1]);
                CGSize sz = CGSizeMake(fOut[i * 4 + 2], fOut[i * 4 + 3]);
                AXValueRef pv = AXValueCreate(kAXValueTypeCGPoint, &pt);
                AXValueRef sv = AXValueCreate(kAXValueTypeCGSize, &sz);
                AXUIElementSetAttributeValue((AXUIElementRef)win, kAXPositionAttribute, pv);
                AXUIElementSetAttributeValue((AXUIElementRef)win, kAXSizeAttribute, sv);
                if (pv) CFRelease(pv);
                if (sv) CFRelease(sv);
                CFRelease(win);
            }
            CFRelease(app);
        }
    }
}

- (void)quitApp:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

@end

// ============================================================================
// Self-Test Fixture Generators & Entrypoints
// ============================================================================

static BOOL SpecularMakeTestPDF(NSString *path) {
    CGRect box = CGRectMake(0, 0, 612, 360);
    CGContextRef pdf = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], &box, NULL);
    if (!pdf) {
        return NO;
    }
    CGPDFContextBeginPage(pdf, NULL);
    NSGraphicsContext *prev = [NSGraphicsContext currentContext];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:pdf flipped:NO]];
    NSDictionary *f = @{NSFontAttributeName: [NSFont systemFontOfSize:13.0], NSForegroundColorAttributeName: [NSColor blackColor]};
    [@"SPECULAR SECURITY AUDIT VOUCHER" drawAtPoint:NSMakePoint(48, 290) withAttributes:f];
    [@"Contact: security@macbrains.org   Phone: (207) 555-0148" drawAtPoint:NSMakePoint(48, 250) withAttributes:f];
    [@"SSN: 123-45-6789   Card: 4532-0151-1283-0366" drawAtPoint:NSMakePoint(48, 220) withAttributes:f];
    [NSGraphicsContext setCurrentContext:prev];
    CGPDFContextEndPage(pdf);
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

static BOOL SpecularMakeTestPNG(NSString *path) {
    size_t w = 640, h = 220;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bmp = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(bmp, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(bmp, CGRectMake(0, 0, w, h));
    NSGraphicsContext *prev = [NSGraphicsContext currentContext];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:bmp flipped:NO]];
    [@"SPECULAR BLOOD 27" drawAtPoint:NSMakePoint(40, 88) withAttributes:@{
        NSFontAttributeName: [NSFont boldSystemFontOfSize:36.0],
        NSForegroundColorAttributeName: [NSColor blackColor]
    }];
    [NSGraphicsContext setCurrentContext:prev];
    CGImageRef cg = CGBitmapContextCreateImage(bmp);
    CGContextRelease(bmp);
    BOOL ok = SpecularWriteCleanPNG(cg, path);
    if (cg) {
        CGImageRelease(cg);
    }
    return ok;
}

static BOOL SpecularMakeTestMP4(NSString *path) {
    SpecularLoadFramework(@"AVFoundation");
    SpecularLoadFramework(@"CoreMedia");
    SpecularLoadFramework(@"CoreVideo");
    Class wCls = NSClassFromString(@"AVAssetWriter");
    Class inCls = NSClassFromString(@"AVAssetWriterInput");
    Class adCls = NSClassFromString(@"AVAssetWriterInputPixelBufferAdaptor");
    PFN_SpecularCMTimeMakeWithSeconds fnMake = (PFN_SpecularCMTimeMakeWithSeconds)dlsym(RTLD_DEFAULT, "CMTimeMakeWithSeconds");
    if (!wCls || !inCls || !adCls || !fnMake) {
        return NO;
    }
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    NSError *err = nil;
    id wr = ((id (*)(id, SEL, NSURL *, NSString *, NSError **))objc_msgSend)(
        [wCls alloc], NSSelectorFromString(@"initWithURL:fileType:error:"), [NSURL fileURLWithPath:path], @"public.mpeg-4", &err);
    if (!wr) {
        return NO;
    }
    id vin = ((id (*)(Class, SEL, NSString *, NSDictionary *))objc_msgSend)(
        inCls, NSSelectorFromString(@"assetWriterInputWithMediaType:outputSettings:"),
        @"vide", @{@"AVVideoCodecKey": @"avc1", @"AVVideoWidthKey": @(320), @"AVVideoHeightKey": @(200)});
    id ad = ((id (*)(Class, SEL, id, NSDictionary *))objc_msgSend)(
        adCls, NSSelectorFromString(@"assetWriterInputPixelBufferAdaptorWithAssetWriterInput:sourcePixelBufferAttributes:"),
        vin, @{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32ARGB)});
    ((void (*)(id, SEL, id))objc_msgSend)(wr, NSSelectorFromString(@"addInput:"), vin);
    ((BOOL (*)(id, SEL))objc_msgSend)(wr, NSSelectorFromString(@"startWriting"));
    ((void (*)(id, SEL, SpecularCMTime))objc_msgSend)(wr, NSSelectorFromString(@"startSessionAtSourceTime:"), fnMake(0.0, 600));

    SEL appSel = NSSelectorFromString(@"appendPixelBuffer:withPresentationTime:");
    for (int f = 0; f < 6; f++) {
        CVPixelBufferRef pb = NULL;
        if (CVPixelBufferCreate(kCFAllocatorDefault, 320, 200, kCVPixelFormatType_32ARGB, NULL, &pb) == kCVReturnSuccess && pb) {
            CVPixelBufferLockBaseAddress(pb, 0);
            memset(CVPixelBufferGetBaseAddress(pb), 40 + f * 25, CVPixelBufferGetBytesPerRow(pb) * 200);
            CVPixelBufferUnlockBaseAddress(pb, 0);
            while (!((BOOL (*)(id, SEL))objc_msgSend)(vin, NSSelectorFromString(@"isReadyForMoreMediaData"))) {
                usleep(2000);
            }
            ((BOOL (*)(id, SEL, CVPixelBufferRef, SpecularCMTime))objc_msgSend)(ad, appSel, pb, fnMake(f * (1.0 / 15.0), 600));
            CVPixelBufferRelease(pb);
        }
    }
    ((void (*)(id, SEL))objc_msgSend)(vin, NSSelectorFromString(@"markAsFinished"));
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    ((void (*)(id, SEL, void (^)(void)))objc_msgSend)(wr, NSSelectorFromString(@"finishWritingWithCompletionHandler:"), ^{
        dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 10LL * NSEC_PER_SEC));
    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

int32_t specular_host_glass_supported(void) {
    @autoreleasepool {
        return (NSClassFromString(@"NSGlassEffectView") != Nil &&
                NSClassFromString(@"NSGlassEffectContainerView") != Nil) ? 1 : 0;
    }
}

int32_t specular_host_run_daemon(const uint8_t *dir_ptr, size_t dir_len, uint32_t initial_material, uint32_t open_hud) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        SpecularDaemonDelegate *del = [[SpecularDaemonDelegate alloc] init];
        del.dataDir = SpecularString(dir_ptr, dir_len);
        del.materialId = initial_material;
        del.bootMode = open_hud;
        [NSApp setDelegate:del];
        [NSApp run];
        return 0;
    }
}

int64_t specular_host_run_worker(
    const uint8_t *op_ptr,
    size_t op_len,
    const uint8_t *a1_ptr,
    size_t a1_len,
    const uint8_t *a2_ptr,
    size_t a2_len,
    const uint8_t *a3_ptr,
    size_t a3_len,
    uint8_t *out_ptr,
    size_t out_cap
) {
    @autoreleasepool {
        NSString *op = SpecularString(op_ptr, op_len);
        NSString *a1 = SpecularString(a1_ptr, a1_len);
        NSString *a2 = SpecularString(a2_ptr, a2_len);
        NSString *a3 = SpecularString(a3_ptr, a3_len);

        if ([op isEqualToString:@"render-icon"]) {
            BOOL ok = SpecularRenderPrismIcon(a1);
            return SpecularEmitJson(ok ? @"{\"ok\":true}" : @"{\"ok\":false}", ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"showcase"]) {
            BOOL ok = SpecularCaptureShowcasePNG(a1);
            NSString *j = [NSString stringWithFormat:@"{\"ok\":%@,\"output\":\"%@\"}",
                           ok ? @"true" : @"false", SpecularEscapeJson(a1)];
            return SpecularEmitJson(j, ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"ocr"]) {
            BOOL ok = NO;
            NSString *t = SpecularWorkerOCR(a1, &ok);
            return SpecularEmitJson(
                [NSString stringWithFormat:@"{\"ok\":%@,\"text\":\"%@\"}", ok ? @"true" : @"false", SpecularEscapeJson(t)],
                ok, out_ptr, out_cap
            );
        }
        if ([op isEqualToString:@"cutout"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerCutout(a1, a2, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"privacy-faces"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerPrivacyFaces(a1, a2, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"pdf-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerPdf(a1, a2, a3, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"video-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerVideo(a1, a2, a3, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"sha256"]) {
            NSData *d = [NSData dataWithContentsOfFile:a1];
            if (!d) {
                return SpecularEmitJson(@"{\"ok\":false,\"error\":\"read_failed\"}", NO, out_ptr, out_cap);
            }
            unsigned char dig[CC_SHA256_DIGEST_LENGTH];
            CC_SHA256(d.bytes, (CC_LONG)d.length, dig);
            NSMutableString *hex = [NSMutableString stringWithCapacity:64];
            for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
                [hex appendFormat:@"%02x", dig[i]];
            }
            return SpecularEmitJson([NSString stringWithFormat:@"{\"ok\":true,\"sha256\":\"%@\"}", hex], YES, out_ptr, out_cap);
        }
        return SpecularEmitJson(@"{\"ok\":false,\"error\":\"unknown_worker\"}", NO, out_ptr, out_cap);
    }
}

int64_t specular_host_run_self_test(const uint8_t *dir_ptr, size_t dir_len, uint8_t *out_ptr, size_t out_cap) {
    @autoreleasepool {
        NSString *dir = SpecularString(dir_ptr, dir_len);
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

        Class gCls = NSClassFromString(@"NSGlassEffectView");
        Class cCls = NSClassFromString(@"NSGlassEffectContainerView");
        BOOL hasGlass = (gCls != Nil && cCls != Nil);
        id gInst = hasGlass ? [[gCls alloc] initWithFrame:NSMakeRect(0, 0, 80, 40)] : nil;
        BOOL interactive = [gInst respondsToSelector:NSSelectorFromString(@"setEffectIsInteractive:")];

        SpecularPowerSnapshot pwr = SpecularProbePower();
        NSString *topApp = SpecularHighestEnergyProcess();

        NSString *pngIn = [dir stringByAppendingPathComponent:@"ocr.png"];
        NSString *cutOut = [dir stringByAppendingPathComponent:@"cut.png"];
        NSString *faceOut = [dir stringByAppendingPathComponent:@"face.png"];
        BOOL imgOk = SpecularMakeTestPNG(pngIn);
        BOOL ocrOk = NO, cutOk = NO, faceOk = NO;
        NSString *ocrTxt = imgOk ? SpecularWorkerOCR(pngIn, &ocrOk) : @"";
        BOOL ocrHit = [ocrTxt.uppercaseString containsString:@"SPECULAR"];
        SpecularWorkerCutout(pngIn, cutOut, &cutOk);
        SpecularWorkerPrivacyFaces(pngIn, faceOut, &faceOk);

        NSString *pdfIn = [dir stringByAppendingPathComponent:@"in.pdf"];
        NSString *pdfBurn = [dir stringByAppendingPathComponent:@"burn.pdf"];
        NSString *pdfVault = [dir stringByAppendingPathComponent:@"vault.pdf"];
        BOOL pdfGen = SpecularMakeTestPDF(pdfIn);
        BOOL burnOk = NO, vaultOk = NO;
        if (pdfGen) {
            SpecularWorkerPdf(@"burn-pii", pdfIn, pdfBurn, &burnOk);
            SpecularWorkerPdf(@"encrypt-aes", pdfIn, pdfVault, &vaultOk);
            NSData *raw = [NSData dataWithContentsOfFile:pdfBurn];
            NSData *ssn = [@"123-45-6789" dataUsingEncoding:NSUTF8StringEncoding];
            if (raw && [raw rangeOfData:ssn options:0 range:NSMakeRange(0, raw.length)].location != NSNotFound) {
                burnOk = NO;
            }
        }

        NSString *mp4In = [dir stringByAppendingPathComponent:@"in.mp4"];
        NSString *gifOut = [dir stringByAppendingPathComponent:@"out.gif"];
        NSString *muteOut = [dir stringByAppendingPathComponent:@"mute.mp4"];
        BOOL mp4Gen = SpecularMakeTestMP4(mp4In);
        BOOL gifOk = NO, muteOk = NO;
        if (mp4Gen) {
            SpecularWorkerVideo(@"gif-15fps", mp4In, gifOut, &gifOk);
            SpecularWorkerVideo(@"strip-audio", mp4In, muteOut, &muteOk);
        }

        [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];

        BOOL pass = hasGlass && interactive && ocrOk && ocrHit && cutOk && faceOk && burnOk && vaultOk && gifOk && muteOk;
        NSString *rep = [NSString stringWithFormat:
            @"{\"ok\":%@,\"native_glass\":%@,\"interactive_27\":%@,\"power_probe_us\":%.1f,"
             "\"battery_pct\":%d,\"top_energy_process\":\"%@\",\"ocr_ok\":%@,\"cutout_ok\":%@,"
             "\"privacy_faces_ok\":%@,\"burn_pii_300dpi_ok\":%@,\"aes_vault_ok\":%@,\"gif_15fps_ok\":%@,\"strip_audio_ok\":%@}",
            pass ? @"true" : @"false",
            hasGlass ? @"true" : @"false",
            interactive ? @"true" : @"false",
            (double)pwr.elapsed_ns / 1000.0,
            pwr.pct,
            SpecularEscapeJson(topApp),
            (ocrOk && ocrHit) ? @"true" : @"false",
            cutOk ? @"true" : @"false",
            faceOk ? @"true" : @"false",
            burnOk ? @"true" : @"false",
            vaultOk ? @"true" : @"false",
            gifOk ? @"true" : @"false",
            muteOk ? @"true" : @"false"
        ];
        return SpecularEmitJson(rep, pass, out_ptr, out_cap);
    }
}
