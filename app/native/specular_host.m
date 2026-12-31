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
        CGFloat rad = tok.corner_radius_pt;

        // Deep soft ambient elevation shadow
        self.layer.shadowColor = [NSColor blackColor].CGColor;
        self.layer.shadowOpacity = tok.uses_native_glass ? 0.32f : 0.22f;
        self.layer.shadowRadius = 28.0;
        self.layer.shadowOffset = CGSizeMake(0.0, -12.0);

        NSView *clip = [[NSView alloc] initWithFrame:self.bounds];
        clip.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        clip.wantsLayer = YES;
        clip.layer.cornerRadius = rad;
        clip.layer.masksToBounds = YES;
        [self addSubview:clip];

        Class glassCls = NSClassFromString(@"NSGlassEffectView");
        if (tok.uses_native_glass && glassCls != Nil) {
            NSView *gv = [[glassCls alloc] initWithFrame:clip.bounds];
            gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            if ([gv respondsToSelector:NSSelectorFromString(@"setCornerRadius:")]) {
                ((void (*)(id, SEL, CGFloat))objc_msgSend)(gv, NSSelectorFromString(@"setCornerRadius:"), rad);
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

            // Pure un-veiled crystal glass for Refractive (0) & Frosted (1); subtle sapphire depth only for Nocturne (2)
            if (presetId == 2) {
                NSView *nocturneDepth = [[NSView alloc] initWithFrame:clip.bounds];
                nocturneDepth.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
                nocturneDepth.wantsLayer = YES;
                nocturneDepth.layer.backgroundColor = [NSColor colorWithSRGBRed:0.04 green:0.07 blue:0.14 alpha:0.22].CGColor;
                [clip addSubview:nocturneDepth];
            }

            // Top-edge optical caustic sheen (top 22% of card: white@0.26 -> white@0.0)
            CAGradientLayer *caustic = [CAGradientLayer layer];
            caustic.frame = CGRectMake(0.0, clip.bounds.size.height * 0.78, clip.bounds.size.width, clip.bounds.size.height * 0.22);
            caustic.colors = @[
                (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.26].CGColor,
                (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor
            ];
            caustic.startPoint = CGPointMake(0.5, 1.0);
            caustic.endPoint = CGPointMake(0.5, 0.0);
            [clip.layer addSublayer:caustic];
        } else {
            clip.layer.backgroundColor = SpecularSRGBA(tok.fill_rgba).CGColor;
        }

        // Directional 135-degree Fresnel dual-rim border masked by a 1.4 pt stroked CAShapeLayer
        if (tok.uses_native_glass) {
            CAGradientLayer *rimGrad = [CAGradientLayer layer];
            rimGrad.frame = self.bounds;
            rimGrad.colors = @[
                (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.78].CGColor,
                (__bridge id)[NSColor colorWithSRGBRed:0.68 green:0.92 blue:1.0 alpha:0.22].CGColor,
                (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.42].CGColor
            ];
            rimGrad.locations = @[@0.0, @0.5, @1.0];
            rimGrad.startPoint = CGPointMake(0.0, 1.0);
            rimGrad.endPoint = CGPointMake(1.0, 0.0);

            CAShapeLayer *rimMask = [CAShapeLayer layer];
            rimMask.frame = self.bounds;
            CGPathRef rimPath = CGPathCreateWithRoundedRect(CGRectInset(self.bounds, 0.7, 0.7), rad, rad, NULL);
            rimMask.path = rimPath;
            CGPathRelease(rimPath);
            rimMask.fillColor = [NSColor clearColor].CGColor;
            rimMask.strokeColor = [NSColor whiteColor].CGColor;
            rimMask.lineWidth = 1.4;
            rimGrad.mask = rimMask;
            [self.layer addSublayer:rimGrad];
        } else {
            clip.layer.borderWidth = tok.border_width_pt;
            clip.layer.borderColor = SpecularSRGBA(tok.border_rgba).CGColor;
        }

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
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    NSColor *c = color ?: [NSColor whiteColor];
    NSColor *srgb = [c colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    CGFloat brightness = srgb ? (0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent) : 1.0;

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = align;
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithDictionary:@{
        NSFontAttributeName: font ?: [NSFont systemFontOfSize:13.0],
        NSForegroundColorAttributeName: c,
        NSParagraphStyleAttributeName: ps
    }];
    if (brightness > 0.7) {
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowBlurRadius = 2.5;
        sh.shadowOffset = NSMakeSize(0.0, -1.0);
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.34];
        attrs[NSShadowAttributeName] = sh;
    }
    tf.attributedStringValue = [[NSAttributedString alloc] initWithString:(str ?: @"") attributes:attrs];
    return tf;
}

@interface SpecularCapsuleButton : NSButton
@property (nonatomic, assign) BOOL capsuleHighlighted;
@property (nonatomic, strong) CALayer *hoverLayer;
@end

@implementation SpecularCapsuleButton
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc]
        initWithRect:self.bounds
             options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect)
               owner:self
            userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    self.hoverLayer.opacity = 1.0f;
    [CATransaction commit];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.18];
    self.hoverLayer.opacity = 0.0f;
    [CATransaction commit];
}

- (void)mouseDown:(NSEvent *)event {
    CGRect b = self.bounds;
    CATransform3D down = CATransform3DIdentity;
    down = CATransform3DTranslate(down, b.size.width * 0.5, b.size.height * 0.5, 0.0);
    down = CATransform3DScale(down, 0.96, 0.96, 1.0);
    down = CATransform3DTranslate(down, -b.size.width * 0.5, -b.size.height * 0.5, 0.0);
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.08];
    self.layer.transform = down;
    [CATransaction commit];
    [super mouseDown:event];
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.16];
    self.layer.transform = CATransform3DIdentity;
    [CATransaction commit];
}
@end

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
    SpecularCapsuleButton *b = [[SpecularCapsuleButton alloc] initWithFrame:frame];
    b.bordered = NO;
    b.wantsLayer = YES;
    b.layer.masksToBounds = YES;
    b.capsuleHighlighted = highlighted;

    CGFloat corner = (frame.size.height <= 42.0 && frame.size.width < 320.0)
        ? (frame.size.height * 0.5)
        : 14.0;
    b.layer.cornerRadius = corner;

    if (highlighted) {
        CAGradientLayer *bg = [CAGradientLayer layer];
        bg.frame = b.bounds;
        bg.colors = @[
            (__bridge id)[NSColor colorWithSRGBRed:0.10 green:0.64 blue:0.98 alpha:0.96].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.05 green:0.42 blue:0.88 alpha:0.96].CGColor
        ];
        bg.startPoint = CGPointMake(0.5, 1.0);
        bg.endPoint = CGPointMake(0.5, 0.0);
        [b.layer addSublayer:bg];
        b.layer.borderWidth = 1.0;
        b.layer.borderColor = [NSColor colorWithSRGBRed:0.75 green:0.94 blue:1.0 alpha:0.75].CGColor;
    } else if (overrideFill) {
        b.layer.backgroundColor = overrideFill.CGColor;
        b.layer.borderWidth = 1.0;
        b.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.28].CGColor;
    } else {
        b.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;
        b.layer.borderWidth = 1.0;
        b.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.28].CGColor;
    }

    // Top-lit glass gradient sheen
    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.frame = b.bounds;
    sheen.colors = @[
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.22].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.04].CGColor
    ];
    sheen.startPoint = CGPointMake(0.5, 1.0);
    sheen.endPoint = CGPointMake(0.5, 0.0);
    [b.layer addSublayer:sheen];

    // Hover brightness lift overlay
    CALayer *hover = [CALayer layer];
    hover.frame = b.bounds;
    hover.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.14].CGColor;
    hover.opacity = 0.0f;
    [b.layer addSublayer:hover];
    b.hoverLayer = hover;

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    NSColor *fg = fgColor ?: [NSColor whiteColor];
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowBlurRadius = 2.0;
    sh.shadowOffset = NSMakeSize(0.0, -1.0);
    sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.30];
    b.attributedTitle = [[NSAttributedString alloc] initWithString:(title ?: @"") attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fg,
        NSParagraphStyleAttributeName: ps,
        NSShadowAttributeName: sh
    }];
    b.target = target;
    b.action = action;
    b.tag = tag;
    return b;
}

// ============================================================================
// Live C2 smin_cubic Fluid-Glass Sculpture View (Blood Marching-Squares + CADisplayLink)
// ============================================================================

typedef void (^SpecularFluidGeometryBuilder)(const double *oscValues, size_t oscCount,
                                             double *boxesOut, size_t *boxCount,
                                             double *linksOut, size_t *linkCount);

@interface SpecularFluidClusterView : NSView
@property (nonatomic, strong) NSView *bodyView;
@property (nonatomic, assign) double cellPt;
@property (nonatomic, assign) double blendK;
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark;
- (void)setMaterial:(uint32_t)presetId dark:(BOOL)dark;
- (void)setStaticBoxes:(const double *)boxes count:(size_t)boxCount
                 links:(const double *)links linkCount:(size_t)linkCount;
- (void)startSpringOscillators:(const double *)initialOsc count:(size_t)oscCount
                       builder:(SpecularFluidGeometryBuilder)builder;
- (void)stopDisplayLink;
@end

@implementation SpecularFluidClusterView {
    NSView *_clipHost;
    NSView *_glassView;
    NSView *_nocturneDepth;
    CAGradientLayer *_causticLayer;
    CAShapeLayer *_contourMaskLayer;
    CAGradientLayer *_rimGradLayer;
    CAShapeLayer *_rimStrokeMask;
    uint32_t _presetId;
    BOOL _dark;
    double _osc[5 * 16];
    size_t _oscCount;
    SpecularFluidGeometryBuilder _builder;
    CADisplayLink *_displayLink;
    CFTimeInterval _lastTs;
}

- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        _cellPt = 4.0;
        _blendK = 22.0;
        _presetId = presetId;
        _dark = dark;

        self.layer.shadowColor = [NSColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.32f;
        self.layer.shadowRadius = 28.0;
        self.layer.shadowOffset = CGSizeMake(0.0, -12.0);

        _clipHost = [[NSView alloc] initWithFrame:self.bounds];
        _clipHost.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _clipHost.wantsLayer = YES;
        _clipHost.layer.masksToBounds = YES;
        _contourMaskLayer = [CAShapeLayer layer];
        _contourMaskLayer.frame = self.bounds;
        _contourMaskLayer.fillColor = [NSColor whiteColor].CGColor;
        _clipHost.layer.mask = _contourMaskLayer;
        [self addSubview:_clipHost];

        Class glassCls = NSClassFromString(@"NSGlassEffectView");
        if (glassCls != Nil) {
            _glassView = [[glassCls alloc] initWithFrame:_clipHost.bounds];
            _glassView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [_clipHost addSubview:_glassView];
        }

        _nocturneDepth = [[NSView alloc] initWithFrame:_clipHost.bounds];
        _nocturneDepth.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _nocturneDepth.wantsLayer = YES;
        _nocturneDepth.layer.backgroundColor = [NSColor colorWithSRGBRed:0.04 green:0.07 blue:0.14 alpha:0.22].CGColor;
        [_clipHost addSubview:_nocturneDepth];

        _causticLayer = [CAGradientLayer layer];
        _causticLayer.frame = CGRectMake(0.0, self.bounds.size.height * 0.76, self.bounds.size.width, self.bounds.size.height * 0.24);
        _causticLayer.colors = @[
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.24].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor
        ];
        _causticLayer.startPoint = CGPointMake(0.5, 1.0);
        _causticLayer.endPoint = CGPointMake(0.5, 0.0);
        [_clipHost.layer addSublayer:_causticLayer];

        // Sibling Fresnel rim layer above _clipHost so the 1.6 pt stroke is never clipped in half
        _rimGradLayer = [CAGradientLayer layer];
        _rimGradLayer.frame = self.bounds;
        _rimGradLayer.colors = @[
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.82].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.68 green:0.92 blue:1.0 alpha:0.26].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.46].CGColor
        ];
        _rimGradLayer.locations = @[@0.0, @0.5, @1.0];
        _rimGradLayer.startPoint = CGPointMake(0.0, 1.0);
        _rimGradLayer.endPoint = CGPointMake(1.0, 0.0);

        _rimStrokeMask = [CAShapeLayer layer];
        _rimStrokeMask.frame = self.bounds;
        _rimStrokeMask.fillColor = [NSColor clearColor].CGColor;
        _rimStrokeMask.strokeColor = [NSColor whiteColor].CGColor;
        _rimStrokeMask.lineWidth = 1.6;
        _rimGradLayer.mask = _rimStrokeMask;
        [self.layer addSublayer:_rimGradLayer];

        _bodyView = [[NSView alloc] initWithFrame:self.bounds];
        _bodyView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_bodyView];

        [self setMaterial:presetId dark:dark];
    }
    return self;
}

- (void)dealloc {
    [self stopDisplayLink];
}

- (void)stopDisplayLink {
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
}

- (void)setMaterial:(uint32_t)presetId dark:(BOOL)dark {
    _presetId = presetId;
    _dark = dark;
    SpecularMaterialTokens tok = SpecularQueryMaterial(presetId, dark);
    if (tok.uses_native_glass && _glassView) {
        _glassView.hidden = NO;
        _clipHost.layer.backgroundColor = [NSColor clearColor].CGColor;
        if ([_glassView respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(_glassView, NSSelectorFromString(@"setStyle:"), (NSInteger)tok.glass_style);
        }
        if ([_glassView respondsToSelector:NSSelectorFromString(@"setEffectIsInteractive:")]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(_glassView, NSSelectorFromString(@"setEffectIsInteractive:"), tok.interactive != 0);
        }
        if ([_glassView respondsToSelector:NSSelectorFromString(@"setTintColor:")]) {
            NSColor *tint = (tok.fill_rgba & 0xFF) > 0 ? SpecularSRGBA(tok.fill_rgba) : [NSColor clearColor];
            ((void (*)(id, SEL, NSColor *))objc_msgSend)(_glassView, NSSelectorFromString(@"setTintColor:"), tint);
        }
        _nocturneDepth.hidden = (presetId != 2);
        _causticLayer.hidden = NO;
        _rimGradLayer.hidden = NO;
    } else {
        _glassView.hidden = YES;
        _nocturneDepth.hidden = YES;
        _causticLayer.hidden = YES;
        _rimGradLayer.hidden = YES;
        _clipHost.layer.backgroundColor = SpecularSRGBA(tok.fill_rgba).CGColor;
    }
}

- (void)applyContourBoxes:(const double *)boxes count:(size_t)boxCount
                    links:(const double *)links linkCount:(size_t)linkCount {
    double domCfg[6] = {-24.0, -24.0, self.bounds.size.width + 48.0, self.bounds.size.height + 48.0, _cellPt, _blendK};
    size_t xyCap = 32768;
    double *outXY = (double *)calloc(xyCap, sizeof(double));
    if (!outXY) {
        return;
    }
    uint32_t ringCounts[32];
    uint32_t nRings = specular_cb_trace_contours(
        domCfg, 6,
        boxes, boxCount * 5,
        links, linkCount * 6,
        NULL, 0,
        outXY, xyCap,
        ringCounts, 32
    );
    CGMutablePathRef path = CGPathCreateMutable();
    size_t offset = 0;
    for (uint32_t r = 0; r < nRings; r++) {
        uint32_t n = ringCounts[r];
        if (n >= 3 && (offset + n) * 2 <= xyCap) {
            CGFloat lastX = outXY[(offset + n - 1) * 2];
            CGFloat lastY = outXY[(offset + n - 1) * 2 + 1];
            CGFloat firstX = outXY[offset * 2];
            CGFloat firstY = outXY[offset * 2 + 1];
            CGPathMoveToPoint(path, NULL, (lastX + firstX) * 0.5, (lastY + firstY) * 0.5);
            for (uint32_t i = 0; i < n; i++) {
                uint32_t next = (i + 1) % n;
                CGFloat px = outXY[(offset + i) * 2];
                CGFloat py = outXY[(offset + i) * 2 + 1];
                CGFloat nx = outXY[(offset + next) * 2];
                CGFloat ny = outXY[(offset + next) * 2 + 1];
                CGPathAddQuadCurveToPoint(path, NULL, px, py, (px + nx) * 0.5, (py + ny) * 0.5);
            }
            CGPathCloseSubpath(path);
        }
        offset += n;
    }
    free(outXY);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _contourMaskLayer.path = path;
    _rimStrokeMask.path = path;
    self.layer.shadowPath = path;
    [CATransaction commit];
    CGPathRelease(path);
}

- (void)setStaticBoxes:(const double *)boxes count:(size_t)boxCount
                 links:(const double *)links linkCount:(size_t)linkCount {
    [self stopDisplayLink];
    [self applyContourBoxes:boxes count:boxCount links:links linkCount:linkCount];
}

- (void)startSpringOscillators:(const double *)initialOsc count:(size_t)oscCount
                       builder:(SpecularFluidGeometryBuilder)builder {
    [self stopDisplayLink];
    if (oscCount > 16) {
        oscCount = 16;
    }
    _oscCount = oscCount;
    if (initialOsc && oscCount > 0) {
        memcpy(_osc, initialOsc, oscCount * 5 * sizeof(double));
    }
    _builder = [builder copy];
    _lastTs = CACurrentMediaTime();

    double boxes[5 * 12];
    double links[6 * 12];
    size_t bc = 0, lc = 0;
    if (_builder) {
        _builder(_osc, _oscCount, boxes, &bc, links, &lc);
        [self applyContourBoxes:boxes count:bc links:links linkCount:lc];
    }

    if ([self respondsToSelector:@selector(displayLinkWithTarget:selector:)]) {
        _displayLink = [self displayLinkWithTarget:self selector:@selector(stepFluidSpring:)];
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)stepFluidSpring:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp > 0 ? link.timestamp : CACurrentMediaTime();
    double dt = now - _lastTs;
    _lastTs = now;
    if (dt <= 0.0 || dt > 0.05) {
        dt = 1.0 / 60.0;
    }
    uint32_t active = specular_cb_step_oscillators(_osc, _oscCount * 5, dt);
    double boxes[5 * 12];
    double links[6 * 12];
    size_t bc = 0, lc = 0;
    if (_builder) {
        _builder(_osc, _oscCount, boxes, &bc, links, &lc);
        [self applyContourBoxes:boxes count:bc links:links linkCount:lc];
    }
    if (active == 0) {
        link.paused = YES;
    }
}
@end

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
    CGFloat W = b.size.width;
    CGFloat H = b.size.height;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    // Deep twilight indigo (#0B1026) base sweeping to midnight marine
    CGFloat locs[4] = {0.0, 0.38, 0.72, 1.0};
    NSArray *cols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.063 blue:0.149 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.078 green:0.086 blue:0.220 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.055 green:0.165 blue:0.286 alpha:1.0].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.075 blue:0.173 alpha:1.0].CGColor
    ];
    CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, locs);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0, 0), CGPointMake(W, H), 0);
    CGGradientRelease(grad);

    // Warm golden-amber & coral sunset diagonal caustic ribbon (#F97316 / #FB7185 / #FACC15)
    CGFloat rLocs[3] = {0.0, 0.48, 1.0};
    NSArray *warmCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.980 green:0.800 blue:0.082 alpha:0.46].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.976 green:0.451 blue:0.086 alpha:0.36].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.984 green:0.443 blue:0.522 alpha:0.0].CGColor
    ];
    CGGradientRef warmRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)warmCols, rLocs);
    CGContextDrawRadialGradient(
        ctx, warmRad,
        CGPointMake(W * 0.28, H * 0.34), 0,
        CGPointMake(W * 0.28, H * 0.34), W * 0.44,
        kCGGradientDrawsBeforeStartLocation
    );
    CGGradientRelease(warmRad);

    NSArray *coralCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.984 green:0.443 blue:0.522 alpha:0.44].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.976 green:0.451 blue:0.086 alpha:0.22].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.063 blue:0.149 alpha:0.0].CGColor
    ];
    CGGradientRef coralRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)coralCols, rLocs);
    CGContextDrawRadialGradient(
        ctx, coralRad,
        CGPointMake(W * 0.56, H * 0.22), 0,
        CGPointMake(W * 0.56, H * 0.22), W * 0.38,
        kCGGradientDrawsBeforeStartLocation
    );
    CGGradientRelease(coralRad);

    // Intersecting luminous glacier cyan & emerald prism beams (#38BDF8 / #34D399)
    NSArray *cyanCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.220 green:0.741 blue:0.973 alpha:0.48].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.204 green:0.827 blue:0.600 alpha:0.28].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.063 blue:0.149 alpha:0.0].CGColor
    ];
    CGGradientRef cyanRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cyanCols, rLocs);
    CGContextDrawRadialGradient(
        ctx, cyanRad,
        CGPointMake(W * 0.72, H * 0.68), 0,
        CGPointMake(W * 0.72, H * 0.68), W * 0.46,
        kCGGradientDrawsBeforeStartLocation
    );
    CGGradientRelease(cyanRad);

    NSArray *emeraldCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.204 green:0.827 blue:0.600 alpha:0.36].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.220 green:0.741 blue:0.973 alpha:0.18].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.063 blue:0.149 alpha:0.0].CGColor
    ];
    CGGradientRef emRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)emeraldCols, rLocs);
    CGContextDrawRadialGradient(
        ctx, emRad,
        CGPointMake(W * 0.34, H * 0.78), 0,
        CGPointMake(W * 0.34, H * 0.78), W * 0.36,
        kCGGradientDrawsBeforeStartLocation
    );
    CGGradientRelease(emRad);

    // Subtle crisp optical light arcs so NSGlassEffectView refraction visibly bends light across curved necks
    CGContextSaveGState(ctx);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineWidth(ctx, 2.2);
    CGContextSetRGBStrokeColor(ctx, 1.0, 0.88, 0.62, 0.24);
    CGContextMoveToPoint(ctx, -W * 0.05, H * 0.16);
    CGContextAddCurveToPoint(ctx, W * 0.28, H * 0.54, W * 0.62, H * 0.22, W * 1.05, H * 0.74);
    CGContextStrokePath(ctx);

    CGContextSetLineWidth(ctx, 1.8);
    CGContextSetRGBStrokeColor(ctx, 0.42, 0.88, 1.0, 0.28);
    CGContextMoveToPoint(ctx, -W * 0.05, H * 0.78);
    CGContextAddCurveToPoint(ctx, W * 0.32, H * 0.48, W * 0.66, H * 0.82, W * 1.05, H * 0.32);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    // Translucent top menu bar strip
    [[NSColor colorWithSRGBRed:0.04 green:0.06 blue:0.14 alpha:0.38] setFill];
    NSRectFillUsingOperation(NSMakeRect(0, H - 32.0, W, 32.0), NSCompositingOperationSourceOver);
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

@interface SpecularMiniThumbView : NSView
@property (nonatomic, assign) NSInteger kind; // 0=photo, 1=pdf, 2=video, 3=weights, 4=sunset, 5=sketch, 6=ray
@end

@implementation SpecularMiniThumbView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGRect b = self.bounds;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGPathRef clip = CGPathCreateWithRoundedRect(b, 10.0, 10.0, NULL);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, clip);
    CGContextClip(ctx);

    CGFloat locs[2] = {0.0, 1.0};
    NSArray *cols = nil;
    if (_kind == 0 || _kind == 4) {
        cols = @[
            (__bridge id)[NSColor colorWithSRGBRed:0.98 green:0.52 blue:0.24 alpha:1.0].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.18 green:0.32 blue:0.68 alpha:1.0].CGColor
        ];
    } else if (_kind == 1 || _kind == 5) {
        cols = @[
            (__bridge id)[NSColor colorWithSRGBRed:0.94 green:0.96 blue:0.99 alpha:1.0].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.82 green:0.88 blue:0.95 alpha:1.0].CGColor
        ];
    } else if (_kind == 2) {
        cols = @[
            (__bridge id)[NSColor colorWithSRGBRed:0.14 green:0.68 blue:0.94 alpha:1.0].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.14 green:0.22 blue:0.46 alpha:1.0].CGColor
        ];
    } else {
        cols = @[
            (__bridge id)[NSColor colorWithSRGBRed:0.12 green:0.78 blue:0.66 alpha:1.0].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.12 green:0.18 blue:0.38 alpha:1.0].CGColor
        ];
    }
    CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, locs);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(b.size.width, b.size.height), 0);
    CGGradientRelease(g);

    if (_kind == 0 || _kind == 4) {
        // Alpine peak + warm sun disc
        CGContextSetRGBFillColor(ctx, 1.0, 0.90, 0.56, 0.92);
        CGContextFillEllipseInRect(ctx, CGRectMake(b.size.width * 0.62, b.size.height * 0.58, 12, 12));
        CGContextSetRGBFillColor(ctx, 0.08, 0.12, 0.24, 0.85);
        CGContextMoveToPoint(ctx, 0, 0);
        CGContextAddLineToPoint(ctx, b.size.width * 0.42, b.size.height * 0.56);
        CGContextAddLineToPoint(ctx, b.size.width * 0.72, b.size.height * 0.22);
        CGContextAddLineToPoint(ctx, b.size.width, b.size.height * 0.44);
        CGContextAddLineToPoint(ctx, b.size.width, 0);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    } else if (_kind == 1 || _kind == 5) {
        // Crisp document lines + redaction bar
        CGContextSetRGBFillColor(ctx, 0.22, 0.28, 0.38, 0.65);
        CGContextFillRect(ctx, CGRectMake(7, b.size.height - 14, b.size.width - 14, 3));
        CGContextFillRect(ctx, CGRectMake(7, b.size.height - 22, b.size.width - 20, 3));
        CGContextSetRGBFillColor(ctx, 0.06, 0.08, 0.12, 0.92);
        CGContextFillRect(ctx, CGRectMake(7, b.size.height - 32, b.size.width - 18, 5));
        CGContextSetRGBFillColor(ctx, 0.12, 0.52, 0.92, 0.85);
        CGContextFillRect(ctx, CGRectMake(7, 8, b.size.width * 0.46, 3));
    } else if (_kind == 2) {
        // Play triangle glyph
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.92);
        CGFloat cx = b.size.width * 0.5, cy = b.size.height * 0.5;
        CGContextMoveToPoint(ctx, cx - 5, cy + 7);
        CGContextAddLineToPoint(ctx, cx + 8, cy);
        CGContextAddLineToPoint(ctx, cx - 5, cy - 7);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
    } else {
        // Tensor matrix / optical ray prism
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.88);
        CGContextSetLineWidth(ctx, 1.6);
        CGFloat cx = b.size.width * 0.5, cy = b.size.height * 0.5;
        CGContextMoveToPoint(ctx, cx, cy + 11);
        CGContextAddLineToPoint(ctx, cx - 10, cy - 8);
        CGContextAddLineToPoint(ctx, cx + 10, cy - 8);
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
    }

    CGContextRestoreGState(ctx);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.36);
    CGContextAddPath(ctx, clip);
    CGContextStrokePath(ctx);
    CGPathRelease(clip);
    CGColorSpaceRelease(cs);
}
@end

@interface SpecularPrismCanvasView : NSView
@end

@implementation SpecularPrismCanvasView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGRect b = self.bounds;
    CGFloat W = b.size.width, H = b.size.height;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    // Subtle studio gradient inside the Creative Studio Canvas
    CGFloat locs[2] = {0.0, 1.0};
    NSArray *cols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.08 green:0.12 blue:0.24 alpha:0.65].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.14 green:0.22 blue:0.38 alpha:0.45].CGColor
    ];
    CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, locs);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(W, H), 0);
    CGGradientRelease(g);

    // Incident light beam + dispersed warm coral/gold/cyan spectrum rays
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineWidth(ctx, 4.5);
    CGContextSetRGBStrokeColor(ctx, 1.0, 0.98, 0.96, 0.92);
    CGContextMoveToPoint(ctx, W * 0.08, H * 0.44);
    CGContextAddLineToPoint(ctx, W * 0.41, H * 0.52);
    CGContextStrokePath(ctx);

    CGFloat rays[3][4] = {
        {0.98, 0.80, 0.24, 0.92},
        {0.98, 0.46, 0.52, 0.90},
        {0.24, 0.82, 0.98, 0.94}
    };
    CGFloat endY[3] = {H * 0.68, H * 0.50, H * 0.32};
    for (int i = 0; i < 3; i++) {
        CGContextSetLineWidth(ctx, 5.0);
        CGContextSetRGBStrokeColor(ctx, rays[i][0], rays[i][1], rays[i][2], rays[i][3]);
        CGContextMoveToPoint(ctx, W * 0.58, H * (0.54 - i * 0.04));
        CGContextAddLineToPoint(ctx, W * 0.92, endY[i]);
        CGContextStrokePath(ctx);
    }

    // Translucent equilateral glass prism
    CGMutablePathRef tri = CGPathCreateMutable();
    CGPathMoveToPoint(tri, NULL, W * 0.50, H * 0.78);
    CGPathAddLineToPoint(tri, NULL, W * 0.32, H * 0.26);
    CGPathAddLineToPoint(tri, NULL, W * 0.68, H * 0.26);
    CGPathCloseSubpath(tri);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, tri);
    CGContextClip(ctx);
    NSArray *pCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.42].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.32 green:0.84 blue:1.0 alpha:0.22].CGColor
    ];
    CGGradientRef pg = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)pCols, locs);
    CGContextDrawLinearGradient(ctx, pg, CGPointMake(W * 0.34, H * 0.78), CGPointMake(W * 0.66, H * 0.26), 0);
    CGGradientRelease(pg);
    CGContextRestoreGState(ctx);

    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineWidth(ctx, 2.2);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.88);
    CGContextAddPath(ctx, tri);
    CGContextStrokePath(ctx);
    CGPathRelease(tri);
    CGColorSpaceRelease(cs);
}
@end

static void SpecularBuildHUDGeometry(double dropOffset, double *boxesOut, size_t *boxCount,
                                     double *linksOut, size_t *linkCount) {
    // 500 x 308 pt coordinate space (y=0 bottom, y=308 top menu bar)
    // 1. Top Menu-Bar Liquid Droplet Anchor (hx=44, hy=12, r=12)
    // 2. Main Sculptural Glass Lens (hx=228, hy=94, r=28)
    // 3. Fused Floating Action Pill Shelf (hx=204, hy=28, r=24)
    double mainCy = 186.0 + dropOffset;
    double shelfCy = 46.0 + dropOffset * 1.15;
    double boxes[15] = {
        250.0, 294.0,  44.0, 12.0, 12.0,
        250.0, mainCy, 228.0, 94.0, 28.0,
        250.0, shelfCy, 204.0, 28.0, 24.0
    };
    // Tapered liquid neck from menu bar droplet (ra=16 -> rb=22) + twin bridges to lower action shelf
    double links[18] = {
        250.0, 292.0, 16.0, 250.0, mainCy + 74.0, 22.0,
        164.0, mainCy - 78.0, 14.0, 164.0, shelfCy + 18.0, 14.0,
        336.0, mainCy - 78.0, 14.0, 336.0, shelfCy + 18.0, 14.0
    };
    memcpy(boxesOut, boxes, sizeof(boxes));
    *boxCount = 3;
    memcpy(linksOut, links, sizeof(links));
    *linkCount = 3;
}

static SpecularFluidClusterView *SpecularBuildHUDClusterView(
    NSRect frame,
    uint32_t materialId,
    id target,
    SEL materialAction,
    SEL forgeAction,
    SEL tileAction,
    SEL quitAction,
    BOOL animateFromMenuBar
) {
    BOOL dark = (materialId != 3);
    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:frame
             material:materialId
                 dark:dark];
    cluster.cellPt = 2.5;
    cluster.blendK = 20.0;

    if (animateFromMenuBar) {
        double initOsc[5] = {54.0, 0.0, 0.0, 576.0, 48.0};
        [cluster startSpringOscillators:initOsc count:1 builder:^(const double *oscValues, size_t oscCount,
                                                                  double *boxesOut, size_t *boxCount,
                                                                  double *linksOut, size_t *linkCount) {
            double drop = (oscCount > 0) ? oscValues[0] : 0.0;
            SpecularBuildHUDGeometry(drop, boxesOut, boxCount, linksOut, linkCount);
        }];
    } else {
        double boxes[15];
        double links[18];
        size_t bc = 0, lc = 0;
        SpecularBuildHUDGeometry(0.0, boxes, &bc, links, &lc);
        [cluster setStaticBoxes:boxes count:bc links:links linkCount:lc];
    }

    SpecularMaterialTokens tok = SpecularQueryMaterial(materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *audio = SpecularActiveAudioRoute();
    NSString *shortAudio = [audio containsString:@"Speaker"] ? @"Speakers" : audio;
    NSString *statusPillText = pwr.available
        ? [NSString stringWithFormat:@"%d%% · Quiet %.1f W · %@", pwr.pct, fabs(pwr.signed_watts), shortAudio]
        : [NSString stringWithFormat:@"AC Power · Quiet · %@", shortAudio];

    // Main Sculptural Glass Lens contents (centered around y=186, h=188)
    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(42, 232, 160, 26),
        @"Specular",
        SpecularHeadingFont(20.0, NSFontWeightBold, tok.mono_headers != 0),
        fg,
        NSTextAlignmentLeft
    )];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(204, 231, 254, 26),
        statusPillText,
        NO,
        [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.14 : 0.07)],
        fg, 11.5, nil, NULL, 0
    )];

    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(42, 198, 416, 18),
        @"Materials  ·  Liquid Lenses & Fluid Clusters",
        [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
        [fg colorWithAlphaComponent:0.82],
        NSTextAlignmentLeft
    )];

    NSArray<NSString *> *mats = @[@"Refractive", @"Frosted", @"Nocturne", @"Daylight"];
    for (uint32_t m = 0; m < 4; m++) {
        [cluster.bodyView addSubview:SpecularButtonPill(
            NSMakeRect(42 + m * 106.0, 146, 98, 34),
            mats[m],
            (m == materialId), nil, (m == materialId ? [NSColor whiteColor] : fg),
            12.0, target, materialAction, (NSInteger)m
        )];
    }

    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(42, 112, 416, 16),
        @"Drop any photo, PDF, video, or model weight to process locally",
        [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
        [fg colorWithAlphaComponent:0.74],
        NSTextAlignmentCenter
    )];

    // Fused Floating Action Pill Shelf contents (centered at y=46, h=56)
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(66, 30, 148, 32), @"Inspect & Redact…", NO, nil, fg, 12.0, target, forgeAction, 0)];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(222, 30, 134, 32), @"Golden 62% Stage", NO, nil, fg, 12.0, target, tileAction, 0)];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(364, 30, 70, 32), @"Quit", NO,
        [NSColor colorWithSRGBRed:0.86 green:0.22 blue:0.28 alpha:0.30],
        (dark ? [NSColor whiteColor] : fg), 12.0, target, quitAction, 0)];

    return cluster;
}

static void SpecularPopulateShowcase(NSView *canvas) {
    CGFloat W = canvas.bounds.size.width;
    CGFloat H = canvas.bounds.size.height;
    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *audioDev = SpecularActiveAudioRoute();
    NSString *shortAudio = [audioDev containsString:@"Speaker"] ? @"Speakers" : audioDev;

    // Translucent top menu bar strip text
    [canvas addSubview:SpecularText(
        NSMakeRect(20, H - 25, 480, 18),
        @"   Specular   Liquid Lenses   Fluid Clusters   Materials",
        [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        [NSColor colorWithWhite:1.0 alpha:0.94],
        NSTextAlignmentLeft
    )];
    NSString *menuRight = pwr.available
        ? [NSString stringWithFormat:@"%d%% · Quiet %.1f W · %@", pwr.pct, fabs(pwr.signed_watts), shortAudio]
        : [NSString stringWithFormat:@"AC Power · Quiet · %@", shortAudio];
    [canvas addSubview:SpecularText(
        NSMakeRect(W - 460, H - 25, 440, 18),
        menuRight,
        [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
        [NSColor colorWithWhite:1.0 alpha:0.94],
        NSTextAlignmentRight
    )];

    // 1. TOP CENTER MENU-BAR LIQUID DETACH SCULPTURE (SpecularFluidClusterView)
    NSRect topFrame = NSMakeRect((W - 860.0) * 0.5, H - 188.0, 860.0, 160.0);
    SpecularFluidClusterView *topLens = [[SpecularFluidClusterView alloc]
        initWithFrame:topFrame material:0 dark:YES];
    topLens.cellPt = 2.5;
    topLens.blendK = 22.0;
    double topBoxes[10] = {
        430.0, 148.0, 62.0, 10.0, 10.0,
        430.0,  64.0, 414.0, 52.0, 28.0
    };
    double topLinks[6] = {
        430.0, 146.0, 18.0, 430.0, 106.0, 26.0
    };
    [topLens setStaticBoxes:topBoxes count:2 links:topLinks linkCount:1];
    [canvas addSubview:topLens];

    [topLens.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(34, 46, 396, 36),
        @"⌕  Drop any photo, PDF, video, or model weight…",
        NO, [NSColor colorWithWhite:1.0 alpha:0.12],
        [NSColor colorWithWhite:1.0 alpha:0.92], 12.5, nil, NULL, 0
    )];
    NSArray<NSString *> *presets = @[@"Refractive", @"Frosted", @"Nocturne", @"Daylight"];
    for (NSUInteger i = 0; i < presets.count; i++) {
        [topLens.bodyView addSubview:SpecularButtonPill(
            NSMakeRect(442 + i * 96.0, 48, 88, 32),
            presets[i], (i == 0), nil, [NSColor whiteColor], 11.5, nil, NULL, 0
        )];
    }

    // 2. LEFT FUSED VISUAL DROP & QUICK-ACTION SCULPTURE (Main gallery lens + side quick-drop bubble)
    NSRect leftFrame = NSMakeRect(28.0, 212.0, 476.0, 528.0);
    SpecularFluidClusterView *leftCluster = [[SpecularFluidClusterView alloc]
        initWithFrame:leftFrame material:0 dark:YES];
    leftCluster.cellPt = 2.5;
    leftCluster.blendK = 22.0;
    double leftBoxes[10] = {
        208.0, 264.0, 196.0, 250.0, 28.0,
        432.0, 396.0,  32.0,  62.0, 28.0
    };
    double leftLinks[6] = {
        388.0, 396.0, 18.0, 412.0, 396.0, 16.0
    };
    [leftCluster setStaticBoxes:leftBoxes count:2 links:leftLinks linkCount:1];
    [canvas addSubview:leftCluster];

    [leftCluster.bodyView addSubview:SpecularText(
        NSMakeRect(34, 474, 340, 24),
        @"Fluid Drop Studio",
        SpecularHeadingFont(17.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    [leftCluster.bodyView addSubview:SpecularText(
        NSMakeRect(34, 452, 340, 18),
        @"Instant on-device cutouts, redaction & model inspection",
        [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular],
        [NSColor colorWithWhite:1.0 alpha:0.82],
        NSTextAlignmentLeft
    )];
    [leftCluster.bodyView addSubview:SpecularText(
        NSMakeRect(408, 384, 48, 24),
        @"+",
        SpecularHeadingFont(22.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentCenter
    )];

    NSArray<NSArray<NSString *> *> *dropItems = @[
        @[@"Alpine Subject.heic", @"Instant Cutout & Face Privacy", @"Isolate"],
        @[@"Studio Agreement.pdf", @"300 DPI Clean Redaction", @"Redact"],
        @[@"Canvas Reel.mov", @"15 fps Crisp GIF · Smart Size", @"Convert"],
        @[@"Qwen3-4B-Instruct.gguf", @"291 Tensors · Instant Header Peek", @"Inspect"]
    ];
    for (NSUInteger r = 0; r < dropItems.count; r++) {
        CGFloat ry = 350.0 - r * 102.0;
        NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(30, ry, 356, 86)];
        row.wantsLayer = YES;
        row.layer.cornerRadius = 16.0;
        row.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:(r == 0 ? 0.16 : 0.10)].CGColor;
        row.layer.borderWidth = 1.0;
        row.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.26].CGColor;

        SpecularMiniThumbView *thumb = [[SpecularMiniThumbView alloc] initWithFrame:NSMakeRect(12, 15, 56, 56)];
        thumb.kind = (NSInteger)r;
        [row addSubview:thumb];

        [row addSubview:SpecularText(
            NSMakeRect(80, 48, 184, 20),
            dropItems[r][0],
            SpecularHeadingFont(13.0, NSFontWeightSemibold, NO),
            [NSColor whiteColor],
            NSTextAlignmentLeft
        )];
        [row addSubview:SpecularText(
            NSMakeRect(80, 24, 186, 18),
            dropItems[r][1],
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
            [NSColor colorWithWhite:1.0 alpha:0.82],
            NSTextAlignmentLeft
        )];
        [row addSubview:SpecularButtonPill(
            NSMakeRect(272, 28, 72, 30),
            dropItems[r][2], (r == 0), nil, [NSColor whiteColor], 11.5, nil, NULL, 0
        )];
        [leftCluster.bodyView addSubview:row];
    }

    // 3. CENTER TACTILE GOLDENFOCUS (61.8% / 38.2%) SPATIAL STAGE (SpecularGlassCard)
    SpecularGlassCard *stageCard = [[SpecularGlassCard alloc]
        initWithFrame:NSMakeRect(516.0, 224.0, 668.0, 504.0)
             material:0
                 dark:YES];
    [canvas addSubview:stageCard];

    [stageCard.bodyView addSubview:SpecularText(
        NSMakeRect(24, 462, 360, 24),
        @"GoldenFocus Spatial Stage",
        SpecularHeadingFont(17.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    [stageCard.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(496, 460, 148, 28),
        @"61.8% / 38.2% Snap",
        YES, nil, [NSColor whiteColor], 11.5, nil, NULL, 0
    )];

    double stageDelta[5] = {24.0, 24.0, 620.0, 418.0, 0.0};
    double wIn[3] = {0.618, 0.191, 0.191};
    double wOut[3] = {0};
    double fOut[12] = {0};
    specular_cb_compute_tiles(stageDelta, 5, 2, -1, wIn, 3, 3, wOut, 3, fOut, 12);

    NSArray<NSString *> *winTitles = @[@"Creative Studio Canvas", @"Research Notes", @"Media Inspector"];
    for (int p = 0; p < 3; p++) {
        NSRect pr = NSMakeRect(fOut[p * 4], fOut[p * 4 + 1], fOut[p * 4 + 2], fOut[p * 4 + 3]);
        NSView *pane = [[NSView alloc] initWithFrame:pr];
        pane.wantsLayer = YES;
        pane.layer.cornerRadius = 16.0;
        pane.layer.masksToBounds = YES;
        pane.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;
        pane.layer.borderWidth = 1.0;
        pane.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.32].CGColor;

        // Traffic light dots + window title
        CGFloat dotColors[3][3] = {{1.0, 0.38, 0.34}, {1.0, 0.78, 0.24}, {0.20, 0.84, 0.44}};
        for (int d = 0; d < 3; d++) {
            NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(14 + d * 14.0, pr.size.height - 24, 9, 9)];
            dot.wantsLayer = YES;
            dot.layer.cornerRadius = 4.5;
            dot.layer.backgroundColor = [NSColor colorWithSRGBRed:dotColors[d][0] green:dotColors[d][1] blue:dotColors[d][2] alpha:0.92].CGColor;
            [pane addSubview:dot];
        }
        [pane addSubview:SpecularText(
            NSMakeRect(60, pr.size.height - 28, pr.size.width - 72, 18),
            winTitles[p],
            SpecularHeadingFont(12.5, NSFontWeightSemibold, NO),
            [NSColor whiteColor],
            NSTextAlignmentLeft
        )];

        if (p == 0) {
            SpecularPrismCanvasView *art = [[SpecularPrismCanvasView alloc]
                initWithFrame:NSMakeRect(12, 12, pr.size.width - 24, pr.size.height - 48)];
            art.wantsLayer = YES;
            art.layer.cornerRadius = 12.0;
            art.layer.masksToBounds = YES;
            [pane addSubview:art];
        } else if (p == 1) {
            [pane addSubview:SpecularText(
                NSMakeRect(16, pr.size.height - 72, pr.size.width - 32, 20),
                @"Light Dispersion Study",
                SpecularHeadingFont(13.0, NSFontWeightSemibold, NO),
                [NSColor whiteColor],
                NSTextAlignmentLeft
            )];
            [pane addSubview:SpecularText(
                NSMakeRect(16, 22, pr.size.width - 32, pr.size.height - 100),
                @"Amber & cyan caustics across C2 glass.",
                [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
                [NSColor colorWithWhite:1.0 alpha:0.84],
                NSTextAlignmentLeft
            )];
        } else {
            [pane addSubview:SpecularText(
                NSMakeRect(16, pr.size.height - 72, pr.size.width - 32, 20),
                @"Active Lens Properties",
                SpecularHeadingFont(13.0, NSFontWeightSemibold, NO),
                [NSColor whiteColor],
                NSTextAlignmentLeft
            )];
            [pane addSubview:SpecularText(
                NSMakeRect(16, 22, pr.size.width - 32, pr.size.height - 100),
                @"Clear Glass · 135° Fresnel Rim",
                [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
                [NSColor colorWithWhite:1.0 alpha:0.84],
                NSTextAlignmentLeft
            )];
        }
        [stageCard.bodyView addSubview:pane];
    }

    // 4. RIGHT BEZEL ORGANIC SCREEN-EDGE STASH DROPLET (SpecularFluidClusterView swelling from right edge)
    NSRect rightFrame = NSMakeRect(W - 318.0, 224.0, 318.0, 504.0);
    SpecularFluidClusterView *stashDrop = [[SpecularFluidClusterView alloc]
        initWithFrame:rightFrame material:0 dark:YES];
    stashDrop.cellPt = 2.5;
    stashDrop.blendK = 24.0;
    double rightBoxes[10] = {
        178.0, 252.0, 134.0, 236.0, 30.0,
        304.0, 252.0,  20.0, 120.0, 16.0
    };
    double rightLinks[6] = {
        280.0, 252.0, 34.0, 310.0, 252.0, 44.0
    };
    [stashDrop setStaticBoxes:rightBoxes count:2 links:rightLinks linkCount:1];
    [canvas addSubview:stashDrop];

    [stashDrop.bodyView addSubview:SpecularText(
        NSMakeRect(66, 448, 220, 24),
        @"Edge Stash",
        SpecularHeadingFont(17.0, NSFontWeightBold, NO),
        [NSColor whiteColor],
        NSTextAlignmentLeft
    )];
    [stashDrop.bodyView addSubview:SpecularText(
        NSMakeRect(66, 426, 220, 18),
        @"Recent captures & AirDrop shelf",
        [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular],
        [NSColor colorWithWhite:1.0 alpha:0.82],
        NSTextAlignmentLeft
    )];

    NSArray<NSArray<NSString *> *> *stashItems = @[
        @[@"Sunset Study.png", @"Vision OCR Indexed"],
        @[@"Board Sketch.pdf", @"AirDrop Ready"],
        @[@"Ray Pass.png", @"Studio Capture"]
    ];
    for (NSUInteger s = 0; s < stashItems.count; s++) {
        CGFloat sy = 314.0 - s * 116.0;
        NSView *sc = [[NSView alloc] initWithFrame:NSMakeRect(62, sy, 228, 96)];
        sc.wantsLayer = YES;
        sc.layer.cornerRadius = 16.0;
        sc.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.12].CGColor;
        sc.layer.borderWidth = 1.0;
        sc.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.26].CGColor;

        SpecularMiniThumbView *st = [[SpecularMiniThumbView alloc] initWithFrame:NSMakeRect(12, 20, 56, 56)];
        st.kind = (NSInteger)(4 + s);
        [sc addSubview:st];

        [sc addSubview:SpecularText(
            NSMakeRect(78, 52, 138, 20),
            stashItems[s][0],
            SpecularHeadingFont(13.0, NSFontWeightSemibold, NO),
            [NSColor whiteColor],
            NSTextAlignmentLeft
        )];
        [sc addSubview:SpecularText(
            NSMakeRect(78, 28, 138, 18),
            stashItems[s][1],
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
            [NSColor colorWithSRGBRed:0.74 green:0.96 blue:0.90 alpha:0.95],
            NSTextAlignmentLeft
        )];
        [stashDrop.bodyView addSubview:sc];
    }

    // 5. BOTTOM FLOATING JEWEL DOCK: 4 side-by-side rounded material lenses floating over the caustic ribbon
    NSArray<NSArray<NSString *> *> *matCards = @[
        @[@"Refractive", @"Clear Liquid Glass · Live Caustics"],
        @[@"Frosted", @"Soft Translucent Studio Diffusion"],
        @[@"Nocturne", @"Deep Sapphire Glass · High Contrast"],
        @[@"Daylight", @"Crisp Alabaster · Editorial Clarity"]
    ];
    CGFloat dockW = 336.0;
    CGFloat dockGap = 24.0;
    CGFloat dockStart = (W - (dockW * 4.0 + dockGap * 3.0)) * 0.5;
    for (uint32_t m = 0; m < 4; m++) {
        BOOL darkTile = (m != 3);
        SpecularGlassCard *tile = [[SpecularGlassCard alloc]
            initWithFrame:NSMakeRect(dockStart + m * (dockW + dockGap), 42.0, dockW, 118.0)
                 material:m
                     dark:darkTile];
        SpecularMaterialTokens mtok = SpecularQueryMaterial(m, darkTile);
        NSColor *ink = SpecularSRGBA(mtok.text_rgba);
        [tile.bodyView addSubview:SpecularText(
            NSMakeRect(22, 68, dockW - 44.0, 24),
            matCards[m][0],
            SpecularHeadingFont(16.0, NSFontWeightBold, mtok.mono_headers != 0),
            ink,
            NSTextAlignmentLeft
        )];
        [tile.bodyView addSubview:SpecularText(
            NSMakeRect(22, 34, dockW - 44.0, 20),
            matCards[m][1],
            [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
            [ink colorWithAlphaComponent:0.84],
            NSTextAlignmentLeft
        )];
        [canvas addSubview:tile];
    }
}

static BOOL SpecularCaptureWindowPNG(NSWindow *win, NSView *canvas, NSString *outPath) {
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
    return SpecularCaptureWindowPNG(win, canvas, outPath);
}

static BOOL SpecularCaptureShowcaseHUDPNG(NSString *outPath) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSRect frame = NSMakeRect(120, 120, 960, 620);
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

    // Top menu bar strip text
    [canvas addSubview:SpecularText(
        NSMakeRect(20, 620.0 - 25.0, 420, 18),
        @"   Specular   Liquid Lenses   Materials",
        [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        [NSColor colorWithWhite:1.0 alpha:0.94],
        NSTextAlignmentLeft
    )];

    // Centered 500 x 308 fused 3-body Menu-Bar Detach + Command Lens + Floating Action Shelf HUD
    SpecularFluidClusterView *hud = SpecularBuildHUDClusterView(
        NSMakeRect((960.0 - 500.0) * 0.5, 620.0 - 32.0 - 308.0, 500.0, 308.0),
        0, nil, NULL, NULL, NULL, NULL, NO
    );
    [canvas addSubview:hud];

    return SpecularCaptureWindowPNG(win, canvas, outPath);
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
        if ([_hudPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
            [(SpecularFluidClusterView *)_hudPanel.contentView stopDisplayLink];
        }
        [_hudPanel orderOut:nil];
        return;
    }
    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr.visibleFrame;
    NSRect r = NSMakeRect(NSMaxX(vf) - 516.0, NSMaxY(vf) - 308.0, 500.0, 308.0);
    if (!_hudPanel) {
        _hudPanel = SpecularMakeHUDPanel(r);
    } else {
        [_hudPanel setFrame:r display:NO];
    }
    SpecularFluidClusterView *cluster = SpecularBuildHUDClusterView(
        NSMakeRect(0, 0, 500.0, 308.0),
        _materialId,
        self,
        @selector(switchMaterial:),
        @selector(openForgePicker:),
        @selector(tileGoldenPair:),
        @selector(quitApp:),
        YES
    );
    _hudPanel.contentView = cluster;
    [_hudPanel orderFrontRegardless];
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
    if (_hudPanel.isVisible && [_hudPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
        SpecularFluidClusterView *cluster = (SpecularFluidClusterView *)_hudPanel.contentView;
        [cluster setMaterial:_materialId dark:(_materialId != 3)];
        // Refresh pill highlights and foreground ink in-place without tearing down the panel
        SpecularFluidClusterView *fresh = SpecularBuildHUDClusterView(
            NSMakeRect(0, 0, 500.0, 308.0),
            _materialId,
            self,
            @selector(switchMaterial:),
            @selector(openForgePicker:),
            @selector(tileGoldenPair:),
            @selector(quitApp:),
            NO
        );
        for (NSView *sub in [cluster.bodyView.subviews copy]) {
            [sub removeFromSuperview];
        }
        for (NSView *sub in [fresh.bodyView.subviews copy]) {
            [sub removeFromSuperview];
            [cluster.bodyView addSubview:sub];
        }
        [cluster setNeedsDisplay:YES];
    }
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
        if ([op isEqualToString:@"showcase-hud"]) {
            BOOL ok = SpecularCaptureShowcaseHUDPNG(a1);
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
