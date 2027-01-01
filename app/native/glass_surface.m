#import "specular_shared.h"

// ============================================================================
// Runloop Guard Atomics (250 ms lock-free hook bypass, 8 s hang termination)
// ============================================================================

atomic_uint_fast64_t g_callout_start_ms = 0;
atomic_uint_fast32_t g_in_callout = 0;
atomic_uint_fast32_t g_batch_busy = 0;
atomic_int g_bypass_hooks = 0;


uint64_t SpecularUptimeMs(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000ULL;
}

NSString *SpecularString(const uint8_t *ptr, size_t len) {
    if (!ptr || len == 0) {
        return @"";
    }
    return [[NSString alloc] initWithBytes:ptr length:len encoding:NSUTF8StringEncoding] ?: @"";
}

NSString *SpecularEscapeJson(NSString *s) {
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

int64_t SpecularEmitJson(NSString *json, BOOL ok, uint8_t *out_ptr, size_t out_cap) {
    NSData *d = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || !out_ptr || out_cap == 0) {
        return ok ? 0 : -1;
    }
    size_t n = d.length < out_cap ? d.length : out_cap;
    memcpy(out_ptr, d.bytes, n);
    return ok ? (int64_t)n : -(int64_t)n;
}

NSColor *SpecularSRGBA(uint32_t rgba) {
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}


SpecularPowerSnapshot SpecularProbePower(void) {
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

NSString *SpecularHighestEnergyProcess(void) {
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

NSString *SpecularActiveAudioRoute(void) {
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


SpecularMaterialTokens SpecularQueryMaterial(uint32_t presetId, BOOL dark) {
    double fl[3] = {0};
    uint32_t u32s[7] = {0};
    specular_cb_material_tokens(presetId, dark ? 1 : 0, fl, 3, u32s, 7);
    SpecularMaterialTokens m = {
        fl[0], fl[1], fl[2],
        u32s[0], u32s[1], u32s[2], u32s[3], u32s[4], u32s[5], u32s[6]
    };
    return m;
}

NSFont *SpecularHeadingFont(CGFloat size, NSFontWeight weight, BOOL mono) {
    if (mono) {
        return [NSFont monospacedSystemFontOfSize:size weight:weight];
    }
    NSFont *sys = [NSFont systemFontOfSize:size weight:weight];
    NSFontDescriptor *rounded = [sys.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
    return rounded ? ([NSFont fontWithDescriptor:rounded size:size] ?: sys) : sys;
}


static BOOL SpecularReduceMotion(void) {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
}

static BOOL SpecularReduceTransparency(void) {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceTransparency];
}

static BOOL SpecularIncreaseContrast(void) {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldIncreaseContrast];
}

static NSColor *SpecularDaylightOpaqueColor(void) {
    SpecularMaterialTokens day = SpecularQueryMaterial(3, NO);
    uint32_t rgba = (day.fill_rgba | 0xFFu);
    return SpecularSRGBA(rgba);
}

@implementation SpecularGlassCard
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        BOOL reduceTransparency = SpecularReduceTransparency();
        BOOL increaseContrast = SpecularIncreaseContrast();
        SpecularMaterialTokens tok = (reduceTransparency || increaseContrast)
            ? SpecularQueryMaterial(3, NO)
            : SpecularQueryMaterial(presetId, dark);
        BOOL useGlass = (!reduceTransparency && !increaseContrast && tok.uses_native_glass);
        CGFloat rad = tok.corner_radius_pt;

        // Deep soft ambient elevation shadow
        self.layer.shadowColor = [NSColor blackColor].CGColor;
        self.layer.shadowOpacity = useGlass ? 0.32f : 0.22f;
        self.layer.shadowRadius = 28.0;
        self.layer.shadowOffset = CGSizeMake(0.0, -12.0);

        NSView *clip = [[NSView alloc] initWithFrame:self.bounds];
        clip.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        clip.wantsLayer = YES;
        clip.layer.cornerRadius = rad;
        clip.layer.masksToBounds = YES;
        [self addSubview:clip];

        Class glassCls = NSClassFromString(@"NSGlassEffectView");
        if (useGlass && glassCls != Nil) {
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
            clip.layer.backgroundColor = (reduceTransparency
                ? SpecularDaylightOpaqueColor()
                : SpecularSRGBA(tok.fill_rgba)).CGColor;
        }

        // Directional 135-degree Fresnel dual-rim border masked by a 1.4 pt stroked CAShapeLayer
        if (useGlass) {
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
            clip.layer.borderWidth = fmax(tok.border_width_pt, increaseContrast ? 2.0 : (reduceTransparency ? 1.5 : 0.0));
            clip.layer.borderColor = increaseContrast
                ? [NSColor colorWithSRGBRed:0.06 green:0.08 blue:0.12 alpha:1.0].CGColor
                : SpecularSRGBA(reduceTransparency ? (tok.border_rgba | 0xFFu) : tok.border_rgba).CGColor;
        }

        _bodyView = [[NSView alloc] initWithFrame:clip.bounds];
        _bodyView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [clip addSubview:_bodyView];
    }
    return self;
}
@end

NSTextField *SpecularTextWithWrap(
    NSRect frame,
    NSString *str,
    NSFont *font,
    NSColor *color,
    NSTextAlignment align,
    NSLineBreakMode lineBreakMode,
    NSUInteger maxLines
) {
    NSString *text = str ?: @"";
    BOOL wraps = (lineBreakMode == NSLineBreakByWordWrapping ||
                  lineBreakMode == NSLineBreakByCharWrapping ||
                  maxLines != 1);

    NSTextField *tf = [NSTextField labelWithString:text];
    tf.frame = frame;
    tf.usesSingleLineMode = !wraps;
    tf.cell.wraps = wraps;
    tf.cell.scrollable = NO;
    tf.lineBreakMode = lineBreakMode;
    tf.maximumNumberOfLines = maxLines;

    NSColor *c = color ?: [NSColor whiteColor];
    NSColor *srgb = [c colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    CGFloat brightness = srgb ? (0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent) : 1.0;

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = align;
    ps.lineBreakMode = lineBreakMode;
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
    tf.attributedStringValue = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    return tf;
}

NSTextField *SpecularText(NSRect frame, NSString *str, NSFont *font, NSColor *color, NSTextAlignment align) {
    return SpecularTextWithWrap(frame, str, font, color, align, NSLineBreakByTruncatingTail, 1);
}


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


@implementation SpecularFluidClusterView {
    NSView *_clipHost;
    NSView *_glassView;
    NSView *_nocturneDepth;
    CAGradientLayer *_causticLayer;
    CAGradientLayer *_cursorCausticLayer;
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
    NSPoint _cursorPt;
    BOOL _cursorActive;
    double _lastBoxes[5 * 12];
    size_t _lastBoxCount;
    double _lastLinks[6 * 12];
    size_t _lastLinkCount;
    BOOL _wasPinchedState;
    CFTimeInterval _lastHapticTs;
    double _frameDeltasMs[256];
    size_t _frameDeltaCount;
    size_t _frameDeltaCursor;
    uint64_t _frameMissCount;
    uint64_t _idleCallbackCount;
    double _targetHz;
    BOOL _springSettled;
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

        // Internal cursor-tracked radial caustic lens flare (180 x 180 pt)
        _cursorCausticLayer = [CAGradientLayer layer];
        _cursorCausticLayer.type = kCAGradientLayerRadial;
        _cursorCausticLayer.bounds = CGRectMake(0.0, 0.0, 180.0, 180.0);
        _cursorCausticLayer.position = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
        _cursorCausticLayer.colors = @[
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.26].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.45 green:0.90 blue:1.0 alpha:0.12].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor
        ];
        _cursorCausticLayer.locations = @[@0.0, @0.48, @1.0];
        _cursorCausticLayer.startPoint = CGPointMake(0.5, 0.5);
        _cursorCausticLayer.endPoint = CGPointMake(1.0, 1.0);
        _cursorCausticLayer.opacity = 0.0f;
        [_clipHost.layer addSublayer:_cursorCausticLayer];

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
        NSNotificationCenter *wsnc = [[NSWorkspace sharedWorkspace] notificationCenter];
        [wsnc addObserver:self
                 selector:@selector(handleAccessibilityOptionsChanged:)
                     name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                   object:nil];
        [wsnc addObserver:self
                 selector:@selector(handleSystemDidWake:)
                     name:NSWorkspaceDidWakeNotification
                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [self stopDisplayLink];
}

- (void)handleAccessibilityOptionsChanged:(NSNotification *)note {
    (void)note;
    [self setMaterial:_presetId dark:_dark];
}

- (void)handleSystemDidWake:(NSNotification *)note {
    (void)note;
    [self resetAfterWakeOrInterrupt];
}

- (void)resetAfterWakeOrInterrupt {
    _lastTs = CACurrentMediaTime();
    _wasPinchedState = NO;
    _targetHz = [self queryDisplayRefreshRateHz];
    if (_springSettled) {
        [self stopDisplayLink];
    }
}

- (double)queryDisplayRefreshRateHz {
    NSScreen *scr = self.window.screen ?: [NSScreen mainScreen];
    if (scr && [scr respondsToSelector:@selector(maximumFramesPerSecond)]) {
        NSInteger fps = scr.maximumFramesPerSecond;
        if (fps > 0) {
            return (double)fps;
        }
    }
    return 60.0;
}

- (BOOL)isDisplayLinkActive {
    return (_displayLink != nil && !_displayLink.paused);
}

static int SpecularCmpDouble(const void *a, const void *b) {
    double da = *(const double *)a;
    double db = *(const double *)b;
    return (da < db) ? -1 : ((da > db) ? 1 : 0);
}

- (NSDictionary *)motionTelemetrySnapshot {
    double hz = (_targetHz >= 1.0) ? _targetHz : [self queryDisplayRefreshRateHz];
    double budgetMs = 1000.0 / hz;
    double p50 = 0.0, p95 = 0.0, p99 = 0.0;
    size_t n = _frameDeltaCount;
    if (n > 0) {
        double sorted[256];
        memcpy(sorted, _frameDeltasMs, n * sizeof(double));
        qsort(sorted, n, sizeof(double), SpecularCmpDouble);
        size_t i50 = (size_t)llround(0.50 * (double)(n - 1));
        size_t i95 = (size_t)llround(0.95 * (double)(n - 1));
        size_t i99 = (size_t)llround(0.99 * (double)(n - 1));
        p50 = sorted[i50];
        p95 = sorted[i95];
        p99 = sorted[i99];
    }
    NSScreen *scr = self.window.screen ?: [NSScreen mainScreen];
    double scale = scr ? scr.backingScaleFactor : 1.0;
    return @{
        @"target_hz": @(hz),
        @"budget_ms": @(budgetMs),
        @"sample_count": @((uint64_t)n),
        @"p50_ms": @(p50),
        @"p95_ms": @(p95),
        @"p99_ms": @(p99),
        @"miss_count": @(_frameMissCount),
        @"idle_callbacks": @(_idleCallbackCount),
        @"display_link_active": @([self isDisplayLinkActive]),
        @"reduce_motion": @(SpecularReduceMotion()),
        @"reduce_transparency": @(SpecularReduceTransparency()),
        @"increase_contrast": @(SpecularIncreaseContrast()),
        @"backing_scale": @(scale)
    };
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in [self.trackingAreas copy]) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc]
        initWithRect:self.bounds
             options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect)
               owner:self
            userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    [self setVirtualCursorPoint:local active:YES];
}

- (void)mouseEntered:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    [self setVirtualCursorPoint:local active:YES];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self setVirtualCursorPoint:_cursorPt active:NO];
}

- (void)setVirtualCursorPoint:(NSPoint)pt active:(BOOL)active {
    _cursorPt = pt;
    _cursorActive = active;

    CGFloat w = fmax(self.bounds.size.width, 1.0);
    CGFloat h = fmax(self.bounds.size.height, 1.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (active) {
        CGFloat nx = fmin(fmax(pt.x / w, 0.0), 1.0);
        CGFloat ny = fmin(fmax(pt.y / h, 0.0), 1.0);
        _rimGradLayer.startPoint = CGPointMake(nx, ny);
        _rimGradLayer.endPoint = CGPointMake(1.0 - nx, 1.0 - ny);
        _cursorCausticLayer.position = CGPointMake(pt.x, pt.y);
        _cursorCausticLayer.opacity = 1.0f;
    } else {
        _rimGradLayer.startPoint = CGPointMake(0.0, 1.0);
        _rimGradLayer.endPoint = CGPointMake(1.0, 0.0);
        _cursorCausticLayer.opacity = 0.0f;
    }
    [CATransaction commit];

    // If not currently driven by an active display link, re-trace contour so the +6 pt ferrofluid bulge updates live
    if ((!_displayLink || _displayLink.paused) && _lastBoxCount > 0) {
        [self applyContourBoxes:_lastBoxes count:_lastBoxCount links:_lastLinks linkCount:_lastLinkCount];
    }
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
    BOOL reduceTransparency = SpecularReduceTransparency();
    BOOL increaseContrast = SpecularIncreaseContrast();
    SpecularMaterialTokens tok = (reduceTransparency || increaseContrast)
        ? SpecularQueryMaterial(3, NO)
        : SpecularQueryMaterial(presetId, dark);
    if (!reduceTransparency && !increaseContrast && tok.uses_native_glass && _glassView) {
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
        _cursorCausticLayer.hidden = NO;
        _rimGradLayer.hidden = NO;
    } else {
        _glassView.hidden = YES;
        _nocturneDepth.hidden = YES;
        _causticLayer.hidden = YES;
        _cursorCausticLayer.hidden = YES;
        _rimGradLayer.hidden = YES;
        _clipHost.layer.backgroundColor = (reduceTransparency
            ? SpecularDaylightOpaqueColor()
            : SpecularSRGBA(tok.fill_rgba)).CGColor;
    }
}

- (void)applyRimDispersionForPeakVelocity:(double)peakVel {
    if (_rimGradLayer.hidden) {
        return;
    }
    double disp = fmin(fmax(peakVel / 900.0, 0.0), 1.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (disp > 0.02) {
        double wA = 0.82 - 0.10 * disp;
        double cR = 0.68 - 0.24 * disp;
        double cG = 0.92 - 0.02 * disp;
        double cA = 0.26 + 0.30 * disp;
        NSColor *warmCoral = [NSColor colorWithSRGBRed:1.0 green:0.56 blue:0.44 alpha:(0.22 + 0.42 * disp)];
        NSColor *coolCyan = [NSColor colorWithSRGBRed:cR green:cG blue:1.0 alpha:cA];
        NSColor *crest = [NSColor colorWithWhite:1.0 alpha:wA];
        _rimGradLayer.colors = @[
            (__bridge id)warmCoral.CGColor,
            (__bridge id)coolCyan.CGColor,
            (__bridge id)crest.CGColor
        ];
    } else {
        _rimGradLayer.colors = @[
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.82].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.68 green:0.92 blue:1.0 alpha:0.26].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.46].CGColor
        ];
    }
    [CATransaction commit];
}

- (void)applyContourBoxes:(const double *)boxes count:(size_t)boxCount
                    links:(const double *)links linkCount:(size_t)linkCount {
    size_t clampedBoxes = (boxCount > 11) ? 11 : boxCount;
    size_t clampedLinks = (linkCount > 12) ? 12 : linkCount;
    if (boxes && clampedBoxes > 0) {
        memcpy(_lastBoxes, boxes, clampedBoxes * 5 * sizeof(double));
    }
    _lastBoxCount = clampedBoxes;
    if (links && clampedLinks > 0) {
        memcpy(_lastLinks, links, clampedLinks * 6 * sizeof(double));
    }
    _lastLinkCount = clampedLinks;

    double effBoxes[5 * 12];
    size_t effCount = clampedBoxes;
    if (boxes && clampedBoxes > 0) {
        memcpy(effBoxes, boxes, clampedBoxes * 5 * sizeof(double));
    }

    // Ferrofluid cursor wall bulge (+6 pt swell toward cursor when near a glass wall)
    if (_cursorActive && effCount > 0 && effCount < 12) {
        double bestDist = 1e9;
        double bulgeX = _cursorPt.x;
        double bulgeY = _cursorPt.y;
        for (size_t i = 0; i < effCount; i++) {
            double cx = effBoxes[i * 5 + 0];
            double cy = effBoxes[i * 5 + 1];
            double hx = effBoxes[i * 5 + 2];
            double hy = effBoxes[i * 5 + 3];
            double clampX = fmin(fmax(_cursorPt.x, cx - hx), cx + hx);
            double clampY = fmin(fmax(_cursorPt.y, cy - hy), cy + hy);
            double dx = _cursorPt.x - clampX;
            double dy = _cursorPt.y - clampY;
            double d = hypot(dx, dy);
            if (d < bestDist) {
                bestDist = d;
                // Place a 22 pt radius bulge whose center sits inside the wall and swells +6 pt toward cursor
                if (d > 0.5) {
                    bulgeX = clampX + (dx / d) * (-16.0);
                    bulgeY = clampY + (dy / d) * (-16.0);
                } else {
                    // Cursor is inside the box: pull nearest edge slightly outward
                    double dLeft = fabs(_cursorPt.x - (cx - hx));
                    double dRight = fabs((cx + hx) - _cursorPt.x);
                    double dBot = fabs(_cursorPt.y - (cy - hy));
                    double dTop = fabs((cy + hy) - _cursorPt.y);
                    double minE = fmin(fmin(dLeft, dRight), fmin(dBot, dTop));
                    bestDist = minE;
                    if (minE == dLeft) {
                        bulgeX = (cx - hx) + 16.0;
                        bulgeY = _cursorPt.y;
                    } else if (minE == dRight) {
                        bulgeX = (cx + hx) - 16.0;
                        bulgeY = _cursorPt.y;
                    } else if (minE == dBot) {
                        bulgeX = _cursorPt.x;
                        bulgeY = (cy - hy) + 16.0;
                    } else {
                        bulgeX = _cursorPt.x;
                        bulgeY = (cy + hy) - 16.0;
                    }
                }
            }
        }
        if (bestDist < 54.0) {
            double pull = 1.0 - (bestDist / 54.0);
            double rad = 16.0 + 6.0 * pull;
            effBoxes[effCount * 5 + 0] = bulgeX;
            effBoxes[effCount * 5 + 1] = bulgeY;
            effBoxes[effCount * 5 + 2] = rad;
            effBoxes[effCount * 5 + 3] = rad;
            effBoxes[effCount * 5 + 4] = rad;
            effCount++;
        }
    }

    double minX = -24.0, minY = -24.0;
    double maxX = self.bounds.size.width + 24.0, maxY = self.bounds.size.height + 24.0;
    for (size_t i = 0; i < effCount; i++) {
        double cx = effBoxes[i * 5 + 0], cy = effBoxes[i * 5 + 1];
        double hx = effBoxes[i * 5 + 2], hy = effBoxes[i * 5 + 3];
        if (cx - hx - 48.0 < minX) minX = cx - hx - 48.0;
        if (cy - hy - 48.0 < minY) minY = cy - hy - 48.0;
        if (cx + hx + 48.0 > maxX) maxX = cx + hx + 48.0;
        if (cy + hy + 48.0 > maxY) maxY = cy + hy + 48.0;
    }
    double domCfg[6] = {minX, minY, maxX - minX, maxY - minY, _cellPt, _blendK};
    size_t xyCap = 32768;
    double *outXY = (double *)calloc(xyCap, sizeof(double));
    if (!outXY) {
        return;
    }
    uint32_t ringCounts[32];
    uint32_t nRings = specular_cb_trace_contours(
        domCfg, 6,
        effBoxes, effCount * 5,
        links, clampedLinks * 6,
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
    _targetHz = [self queryDisplayRefreshRateHz];
    _frameDeltaCount = 0;
    _frameDeltaCursor = 0;
    _frameMissCount = 0;
    _idleCallbackCount = 0;
    _springSettled = NO;
    _wasPinchedState = NO;

    if (SpecularReduceMotion()) {
        for (size_t i = 0; i < _oscCount; i++) {
            _osc[i * 5 + 0] = _osc[i * 5 + 2];
            _osc[i * 5 + 1] = 0.0;
        }
        double boxes[5 * 12];
        double links[6 * 12];
        size_t bc = 0, lc = 0;
        if (_builder) {
            _builder(_osc, _oscCount, boxes, &bc, links, &lc);
            [self applyContourBoxes:boxes count:bc links:links linkCount:lc];
        }
        [self applyRimDispersionForPeakVelocity:0.0];
        if (self.onSpringSettle) {
            void (^cb)(void) = self.onSpringSettle;
            self.onSpringSettle = nil;
            cb();
        }
        return;
    }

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

- (void)retargetOscillators:(const double *)newTargets count:(size_t)count
                 completion:(void (^)(void))completion {
    self.onSpringSettle = completion;
    size_t n = (count < _oscCount) ? count : _oscCount;
    for (size_t i = 0; i < n; i++) {
        _osc[i * 5 + 2] = newTargets[i];
    }
    if (SpecularReduceMotion()) {
        for (size_t i = 0; i < _oscCount; i++) {
            _osc[i * 5 + 0] = _osc[i * 5 + 2];
            _osc[i * 5 + 1] = 0.0;
        }
        double boxes[5 * 12];
        double links[6 * 12];
        size_t bc = 0, lc = 0;
        if (_builder) {
            _builder(_osc, _oscCount, boxes, &bc, links, &lc);
            [self applyContourBoxes:boxes count:bc links:links linkCount:lc];
        }
        [self applyRimDispersionForPeakVelocity:0.0];
        if (self.onSpringSettle) {
            void (^cb)(void) = self.onSpringSettle;
            self.onSpringSettle = nil;
            cb();
        }
        return;
    }
    _lastTs = CACurrentMediaTime();
    _targetHz = [self queryDisplayRefreshRateHz];
    _springSettled = NO;
    _wasPinchedState = NO;
    if (!_displayLink && [self respondsToSelector:@selector(displayLinkWithTarget:selector:)]) {
        _displayLink = [self displayLinkWithTarget:self selector:@selector(stepFluidSpring:)];
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    } else if (_displayLink) {
        _displayLink.paused = NO;
    }
}

- (void)stepFluidSpring:(CADisplayLink *)link {
    if (_springSettled) {
        _idleCallbackCount++;
        [self stopDisplayLink];
        return;
    }
    CFTimeInterval now = link.timestamp > 0 ? link.timestamp : CACurrentMediaTime();
    double rawDt = now - _lastTs;
    _lastTs = now;
    double hz = (_targetHz >= 1.0) ? _targetHz : [self queryDisplayRefreshRateHz];
    double budgetMs = 1000.0 / hz;
    if (rawDt > 0.0 && rawDt < 0.25) {
        double dtMs = rawDt * 1000.0;
        _frameDeltasMs[_frameDeltaCursor] = dtMs;
        _frameDeltaCursor = (_frameDeltaCursor + 1) % 256;
        if (_frameDeltaCount < 256) {
            _frameDeltaCount++;
        }
        if (dtMs > budgetMs + 0.05) {
            _frameMissCount++;
        }
    }
    double dt = (rawDt <= 0.0 || rawDt > 0.05) ? (1.0 / hz) : rawDt;
    if (SpecularReduceMotion()) {
        for (size_t i = 0; i < _oscCount; i++) {
            _osc[i * 5 + 0] = _osc[i * 5 + 2];
            _osc[i * 5 + 1] = 0.0;
        }
        double boxes[5 * 12];
        double links[6 * 12];
        size_t bc = 0, lc = 0;
        if (_builder) {
            _builder(_osc, _oscCount, boxes, &bc, links, &lc);
            [self applyContourBoxes:boxes count:bc links:links linkCount:lc];
        }
        [self applyRimDispersionForPeakVelocity:0.0];
        _springSettled = YES;
        [self stopDisplayLink];
        if (self.onSpringSettle) {
            void (^cb)(void) = self.onSpringSettle;
            self.onSpringSettle = nil;
            cb();
        }
        return;
    }

    uint32_t active = specular_cb_step_oscillators(_osc, _oscCount * 5, dt);
    double peakVel = 0.0;
    for (size_t i = 0; i < _oscCount; i++) {
        double av = fabs(_osc[i * 5 + 1]);
        if (av > peakVel) {
            peakVel = av;
        }
    }
    [self applyRimDispersionForPeakVelocity:peakVel];

    double boxes[5 * 12];
    double links[6 * 12];
    size_t bc = 0, lc = 0;
    if (_builder) {
        _builder(_osc, _oscCount, boxes, &bc, links, &lc);
        [self applyContourBoxes:boxes count:bc links:links linkCount:lc];
    }

    // Track capillary pinch-off transition via link count drop between boxes without spamming haptics
    BOOL nowPinched = (bc >= 2 && lc == 0);
    if (nowPinched && !_wasPinchedState && (now - _lastHapticTs) >= 0.35 && peakVel > 120.0) {
        _lastHapticTs = now;
        SpecularTriggerPinchHaptic(YES);
    }
    _wasPinchedState = nowPinched;

    if (active == 0) {
        [self applyRimDispersionForPeakVelocity:0.0];
        _springSettled = YES;
        [self stopDisplayLink];
        if (self.onSpringSettle) {
            void (^cb)(void) = self.onSpringSettle;
            self.onSpringSettle = nil;
            cb();
        }
    }
}
@end


@implementation SpecularHUDPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

SpecularHUDPanel *SpecularMakeHUDPanel(NSRect rect) {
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
// Cross-Module Glass Surface Hooks
// ============================================================================

static void SpecularRunStateCommandAsync(NSArray<NSString *> *args) {
    NSString *exe = [NSBundle mainBundle].executablePath;
    if (exe.length == 0) {
        exe = [[NSProcessInfo processInfo] arguments].firstObject;
    }
    if (exe.length == 0 || args.count == 0) {
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @try {
            NSTask *task = [[NSTask alloc] init];
            task.executableURL = [NSURL fileURLWithPath:exe];
            task.arguments = args;
            task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
            task.standardError = [NSFileHandle fileHandleWithNullDevice];
            [task launchAndReturnError:nil];
        } @catch (NSException *ex) {
            (void)ex;
        }
    });
}

void SpecularTriggerPinchHaptic(BOOL enabled) {
    if (!enabled) {
        return;
    }
    void (^fire)(void) = ^{
        id<NSHapticFeedbackPerformer> performer = [NSHapticFeedbackManager defaultPerformer];
        [performer performFeedbackPattern:NSHapticFeedbackPatternAlignment
                          performanceTime:NSHapticFeedbackPerformanceTimeNow];
    };
    if ([NSThread isMainThread]) {
        fire();
    } else {
        dispatch_async(dispatch_get_main_queue(), fire);
    }
}

@interface SpecularUndoDropletHostView : NSView
@property (nonatomic, copy) void (^onHoverChanged)(BOOL hovered);
@end

@implementation SpecularUndoDropletHostView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in [self.trackingAreas copy]) {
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
    if (self.onHoverChanged) {
        self.onHoverChanged(YES);
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.onHoverChanged) {
        self.onHoverChanged(NO);
    }
}
@end

@interface SpecularUndoDropletController : NSObject
@property (nonatomic, strong) SpecularHUDPanel *panel;
@property (nonatomic, strong) SpecularFluidClusterView *cluster;
@property (nonatomic, strong) CAShapeLayer *ringLayer;
@property (nonatomic, strong) NSTextField *subtitleLabel;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, copy) NSString *actionTitle;
@property (nonatomic, copy) NSString *originPath;
@property (nonatomic, copy) NSString *resultPath;
@property (nonatomic, assign) NSTimeInterval remainingSec;
@property (nonatomic, assign) CFTimeInterval lastTickTs;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL dismissed;
- (void)presentWithMaterial:(uint32_t)materialId;
- (void)dismissAnimated:(BOOL)animated;
@end

static SpecularUndoDropletController *gActiveUndoDroplet = nil;

@implementation SpecularUndoDropletController

- (void)dealloc {
    [_timer invalidate];
    _timer = nil;
}

- (void)presentWithMaterial:(uint32_t)materialId {
    static const CGFloat kCapsuleW = 340.0;
    static const CGFloat kCapsuleH = 64.0;
    static const CGFloat kPad = 8.0;
    CGFloat panelW = kCapsuleW + kPad * 2.0;
    CGFloat panelH = kCapsuleH + kPad * 2.0;

    NSScreen *scr = [NSScreen mainScreen];
    NSRect safeAnchor = SpecularNotchSafeMenuAnchorRect(scr, panelW, panelH);
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0.0, 0.0, 1440.0, 900.0);
    CGFloat x = NSMinX(vf) + (NSWidth(vf) - panelW) * 0.5;
    CGFloat y = NSMinY(vf) + 18.0;
    if (y + panelH > NSMaxY(safeAnchor) && NSMaxY(safeAnchor) > NSMinY(vf) + panelH) {
        y = NSMaxY(safeAnchor) - panelH;
    }
    x = fmin(fmax(x, NSMinX(vf) + 8.0), fmax(NSMinX(vf) + 8.0, NSMaxX(vf) - panelW - 8.0));

    _panel = SpecularMakeHUDPanel(NSMakeRect(x, y, panelW, panelH));
    NSView *content = _panel.contentView;
    content.wantsLayer = YES;

    _cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(kPad, kPad, kCapsuleW, kCapsuleH)
             material:materialId
                 dark:(materialId == 2)];
    _cluster.blendK = 18.0;
    double box[5] = {kCapsuleW * 0.5, kCapsuleH * 0.5, kCapsuleW * 0.5 - 4.0, kCapsuleH * 0.5 - 4.0, (kCapsuleH * 0.5 - 4.0)};
    [_cluster setStaticBoxes:box count:1 links:NULL linkCount:0];
    [content addSubview:_cluster];

    SpecularUndoDropletHostView *hoverHost = [[SpecularUndoDropletHostView alloc] initWithFrame:_cluster.bodyView.bounds];
    hoverHost.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    __weak SpecularUndoDropletController *weakSelf = self;
    hoverHost.onHoverChanged = ^(BOOL hovered) {
        SpecularUndoDropletController *strongSelf = weakSelf;
        if (!strongSelf || strongSelf.dismissed) {
            return;
        }
        strongSelf.hovered = hovered;
        strongSelf.lastTickTs = CACurrentMediaTime();
        strongSelf.subtitleLabel.stringValue = hovered
            ? @"Timer paused while hovered"
            : ((strongSelf.resultPath.lastPathComponent.length > 0)
                ? strongSelf.resultPath.lastPathComponent
                : @"Undo available");
    };
    [_cluster.bodyView addSubview:hoverHost];

    // 28 x 28 pt circular countdown progress ring
    CGRect ringBounds = CGRectMake(16.0, (kCapsuleH - 28.0) * 0.5, 28.0, 28.0);
    CGMutablePathRef circlePath = CGPathCreateMutable();
    CGPathAddArc(circlePath, NULL, 14.0, 14.0, 11.0, M_PI_2, M_PI_2 - 2.0 * M_PI, true);

    CAShapeLayer *trackLayer = [CAShapeLayer layer];
    trackLayer.frame = ringBounds;
    trackLayer.path = circlePath;
    trackLayer.fillColor = [NSColor clearColor].CGColor;
    trackLayer.strokeColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    trackLayer.lineWidth = 2.6;
    [hoverHost.layer addSublayer:trackLayer];

    _ringLayer = [CAShapeLayer layer];
    _ringLayer.frame = ringBounds;
    _ringLayer.path = circlePath;
    _ringLayer.fillColor = [NSColor clearColor].CGColor;
    _ringLayer.strokeColor = [NSColor colorWithSRGBRed:0.32 green:0.86 blue:1.0 alpha:0.96].CGColor;
    _ringLayer.lineWidth = 2.6;
    _ringLayer.lineCap = kCALineCapRound;
    _ringLayer.strokeEnd = 1.0;
    [hoverHost.layer addSublayer:_ringLayer];
    CGPathRelease(circlePath);

    NSString *title = _actionTitle.length > 0 ? _actionTitle : @"Action complete";
    NSString *subtitle = _resultPath.lastPathComponent.length > 0
        ? _resultPath.lastPathComponent
        : @"Undo available";

    BOOL highContrastLight = SpecularReduceTransparency() || SpecularIncreaseContrast() || (materialId == 3);
    NSColor *fg = highContrastLight
        ? [NSColor colorWithSRGBRed:0.08 green:0.10 blue:0.14 alpha:1.0]
        : [NSColor whiteColor];
    NSColor *subFg = highContrastLight
        ? [NSColor colorWithSRGBRed:0.26 green:0.30 blue:0.36 alpha:0.92]
        : [NSColor colorWithWhite:1.0 alpha:0.74];

    NSTextField *titleLabel = SpecularText(
        NSMakeRect(54.0, 32.0, 200.0, 20.0),
        title,
        SpecularHeadingFont(13.0, NSFontWeightSemibold, NO),
        fg,
        NSTextAlignmentLeft
    );
    [hoverHost addSubview:titleLabel];

    _subtitleLabel = SpecularText(
        NSMakeRect(54.0, 14.0, 200.0, 16.0),
        subtitle,
        [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular],
        subFg,
        NSTextAlignmentLeft
    );
    [hoverHost addSubview:_subtitleLabel];

    NSButton *undoBtn = SpecularButtonPill(
        NSMakeRect(kCapsuleW - 78.0, (kCapsuleH - 30.0) * 0.5, 64.0, 30.0),
        @"Undo",
        YES,
        nil,
        [NSColor whiteColor],
        12.0,
        self,
        @selector(handleUndoClicked:),
        0
    );
    [hoverHost addSubview:undoBtn];

    _remainingSec = 6.0;
    _lastTickTs = CACurrentMediaTime();
    _hovered = NO;
    _dismissed = NO;

    SpecularRunStateCommandAsync(@[
        @"--state", @"push-undo",
        title,
        _originPath ?: @"",
        _resultPath ?: @""
    ]);

    if (SpecularReduceMotion()) {
        _panel.alphaValue = 1.0;
        [_panel orderFrontRegardless];
    } else {
        _panel.alphaValue = 0.0;
        [_panel orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.22;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            _panel.animator.alphaValue = 1.0;
        }];
    }

    _timer = [NSTimer scheduledTimerWithTimeInterval:0.05
                                              target:self
                                            selector:@selector(tickCountdown:)
                                            userInfo:nil
                                             repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)tickCountdown:(NSTimer *)timer {
    (void)timer;
    if (_dismissed) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    double dt = now - _lastTickTs;
    _lastTickTs = now;
    if (_hovered || dt <= 0.0) {
        return;
    }
    if (dt > 0.25) {
        dt = 0.05;
    }
    _remainingSec -= dt;
    CGFloat frac = (CGFloat)fmax(0.0, fmin(1.0, _remainingSec / 6.0));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _ringLayer.strokeEnd = frac;
    [CATransaction commit];
    if (_remainingSec <= 0.0) {
        [self dismissAnimated:YES];
    }
}

- (void)handleUndoClicked:(id)sender {
    (void)sender;
    if (_dismissed) {
        return;
    }
    if (_resultPath.length > 0 && ![_resultPath isEqualToString:_originPath]) {
        NSFileManager *fm = [NSFileManager defaultManager];
        if ([fm fileExistsAtPath:_resultPath]) {
            [fm removeItemAtPath:_resultPath error:nil];
        }
    }
    SpecularRunStateCommandAsync(@[@"--state", @"pop-undo"]);
    SpecularTriggerPinchHaptic(YES);
    [self dismissAnimated:YES];
}

- (void)dismissAnimated:(BOOL)animated {
    if (_dismissed) {
        return;
    }
    _dismissed = YES;
    [_timer invalidate];
    _timer = nil;

    SpecularHUDPanel *panel = _panel;
    void (^cleanup)(void) = ^{
        [panel orderOut:nil];
        if (gActiveUndoDroplet == self) {
            gActiveUndoDroplet = nil;
        }
    };

    if (!animated || SpecularReduceMotion()) {
        cleanup();
        return;
    }

    NSView *cv = panel.contentView;
    CGRect b = cv.bounds;
    CATransform3D shrink = CATransform3DIdentity;
    shrink = CATransform3DTranslate(shrink, b.size.width * 0.5, b.size.height * 0.5, 0.0);
    shrink = CATransform3DScale(shrink, 0.86, 0.86, 1.0);
    shrink = CATransform3DTranslate(shrink, -b.size.width * 0.5, -b.size.height * 0.5, 0.0);

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.20;
        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
        panel.animator.alphaValue = 0.0;
        if (cv.layer) {
            cv.layer.transform = shrink;
        }
    } completionHandler:cleanup];
}

@end

void SpecularPresentUndoDroplet(NSString *actionTitle, NSString *originPath, NSString *resultPath, uint32_t materialId) {
    void (^show)(void) = ^{
        if (gActiveUndoDroplet) {
            [gActiveUndoDroplet dismissAnimated:NO];
            gActiveUndoDroplet = nil;
        }
        SpecularUndoDropletController *ctrl = [[SpecularUndoDropletController alloc] init];
        ctrl.actionTitle = actionTitle;
        ctrl.originPath = originPath;
        ctrl.resultPath = resultPath;
        gActiveUndoDroplet = ctrl;
        [ctrl presentWithMaterial:materialId];
    };
    if ([NSThread isMainThread]) {
        show();
    } else {
        dispatch_async(dispatch_get_main_queue(), show);
    }
}

NSRect SpecularNotchSafeMenuAnchorRect(NSScreen *screen, CGFloat width, CGFloat height) {
    NSScreen *scr = screen ?: [NSScreen mainScreen];
    if (!scr) {
        return NSMakeRect(0.0, 0.0, width, height);
    }
    NSRect vf = scr.visibleFrame;
    CGFloat x = NSMaxX(vf) - width - 16.0;
    CGFloat y = NSMaxY(vf) - height;

    if ([scr respondsToSelector:@selector(auxiliaryTopLeftArea)] &&
        [scr respondsToSelector:@selector(auxiliaryTopRightArea)]) {
        NSRect auxLeft = scr.auxiliaryTopLeftArea;
        NSRect auxRight = scr.auxiliaryTopRightArea;
        if (NSWidth(auxLeft) > 0.0 && NSWidth(auxRight) > 0.0) {
            CGFloat notchRightEdge = NSMinX(auxRight);
            if (x < notchRightEdge) {
                if (NSMaxX(vf) - notchRightEdge >= width + 16.0) {
                    x = notchRightEdge + 8.0;
                } else {
                    y = fmin(y, NSMinY(auxRight) - height - 4.0);
                }
            }
        }
    }

    CGFloat minX = NSMinX(vf) + 8.0;
    CGFloat maxX = fmax(minX, NSMaxX(vf) - width - 8.0);
    x = fmin(fmax(x, minX), maxX);

    CGFloat minY = NSMinY(vf) + 8.0;
    CGFloat maxY = fmax(minY, NSMaxY(vf) - height);
    y = fmin(fmax(y, minY), maxY);

    return NSMakeRect(x, y, width, height);
}
