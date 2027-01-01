#import "specular_shared.h"
#include <mach/mach.h>

static uint64_t SpecularAvailableUnifiedMemoryBytes(void) {
    mach_port_t host = mach_host_self();
    vm_size_t pageSize = 4096;
    host_page_size(host, &pageSize);
    vm_statistics64_data_t vmStats;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    kern_return_t kr = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vmStats, &count);
    mach_port_deallocate(mach_task_self(), host);
    if (kr == KERN_SUCCESS) {
        uint64_t availPages = (uint64_t)vmStats.free_count + (uint64_t)vmStats.inactive_count + (uint64_t)vmStats.purgeable_count;
        return availPages * (uint64_t)pageSize;
    }
    return [NSProcessInfo processInfo].physicalMemory / 2ULL;
}

// ============================================================================
// HUD Geometry, Menu-Bar Status Delegate, Action Fan & Preferences Lens
// ============================================================================

static NSString *SpecularExecutablePath(void) {
    return [[NSBundle mainBundle] executablePath] ?: [NSProcessInfo processInfo].arguments.firstObject;
}

static NSString *SpecularRunCLIAndCapture(NSArray<NSString *> *args, int *outExitCode) {
    NSString *exe = SpecularExecutablePath();
    if (exe.length == 0) {
        if (outExitCode) *outExitCode = -1;
        return @"";
    }
    NSString *errText = nil;
    return SpecularSupervisorRunCLI(exe, args, 30.0, outExitCode, &errText);
}

static NSString *SpecularFormatBytes(uint64_t bytes) {
    double b = (double)bytes;
    if (b >= 1073741824.0) {
        return [NSString stringWithFormat:@"%.2f GB", b / 1073741824.0];
    }
    if (b >= 1048576.0) {
        return [NSString stringWithFormat:@"%.1f MB", b / 1048576.0];
    }
    if (b >= 1024.0) {
        return [NSString stringWithFormat:@"%.1f KB", b / 1024.0];
    }
    return [NSString stringWithFormat:@"%llu B", (unsigned long long)bytes];
}

// ============================================================================
// Direct IORegistry Bluetooth/AirPods Battery & Non-Prompting EventKit Probes
// ============================================================================

static int SpecularProbeBluetoothBatteryPct(NSString **outDeviceName) {
    io_iterator_t iter = 0;
    CFMutableDictionaryRef match = IOServiceMatching("AppleDeviceManagementHIDEventService");
    if (!match) {
        return -1;
    }
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) != KERN_SUCCESS || iter == 0) {
        return -1;
    }
    int foundPct = -1;
    NSString *foundName = nil;
    io_object_t svc = 0;
    int scanned = 0;
    while ((svc = IOIteratorNext(iter)) != 0 && scanned < 16) {
        scanned++;
        CFTypeRef pctRef = IORegistryEntryCreateCFProperty(svc, CFSTR("BatteryPercent"), kCFAllocatorDefault, 0);
        if (pctRef) {
            if (CFGetTypeID(pctRef) == CFNumberGetTypeID()) {
                int v = -1;
                if (CFNumberGetValue((CFNumberRef)pctRef, kCFNumberIntType, &v) && v >= 0 && v <= 100) {
                    foundPct = v;
                    CFTypeRef nameRef = IORegistryEntryCreateCFProperty(svc, CFSTR("Product"), kCFAllocatorDefault, 0);
                    if (nameRef) {
                        if (CFGetTypeID(nameRef) == CFStringGetTypeID()) {
                            foundName = [(__bridge NSString *)nameRef copy];
                        }
                        CFRelease(nameRef);
                    }
                }
            }
            CFRelease(pctRef);
        }
        IOObjectRelease(svc);
        if (foundPct >= 0) {
            break;
        }
    }
    IOObjectRelease(iter);
    if (outDeviceName) {
        *outDeviceName = foundName ?: @"BT";
    }
    return foundPct;
}

static NSString *SpecularProbeNextMeetingCountdown(void) {
    static BOOL sLoaded = NO;
    static Class sStoreCls = Nil;
    if (!sLoaded) {
        sLoaded = YES;
        void *handle = dlopen("/System/Library/Frameworks/EventKit.framework/EventKit", RTLD_LAZY);
        if (handle) {
            sStoreCls = NSClassFromString(@"EKEventStore");
        }
    }
    if (!sStoreCls) {
        return @"";
    }
    SEL authSel = NSSelectorFromString(@"authorizationStatusForEntityType:");
    if (![sStoreCls respondsToSelector:authSel]) {
        return @"";
    }
    typedef NSInteger (*PFN_AuthStatus)(id, SEL, NSUInteger);
    PFN_AuthStatus getAuth = (PFN_AuthStatus)[sStoreCls methodForSelector:authSel];
    NSInteger status = getAuth(sStoreCls, authSel, 0); // EKEntityTypeEvent == 0
    // Strictly non-prompting: only query if already Authorized (3) or FullAccess (4)
    if (status != 3 && status != 4) {
        return @"";
    }
    id store = [[sStoreCls alloc] init];
    SEL predSel = NSSelectorFromString(@"predicateForEventsWithStartDate:endDate:calendars:");
    SEL evSel = NSSelectorFromString(@"eventsMatchingPredicate:");
    if (!store || ![store respondsToSelector:predSel] || ![store respondsToSelector:evSel]) {
        return @"";
    }
    NSDate *now = [NSDate date];
    NSDate *later = [now dateByAddingTimeInterval:6.0 * 3600.0];
    typedef id (*PFN_MakePred)(id, SEL, NSDate *, NSDate *, id);
    typedef NSArray *(*PFN_MatchEv)(id, SEL, id);
    PFN_MakePred makePred = (PFN_MakePred)[store methodForSelector:predSel];
    PFN_MatchEv matchEv = (PFN_MatchEv)[store methodForSelector:evSel];
    id pred = makePred(store, predSel, now, later, nil);
    if (!pred) {
        return @"";
    }
    NSArray *events = matchEv(store, evSel, pred);
    if (!events || events.count == 0) {
        return @"Clear";
    }
    SEL startSel = NSSelectorFromString(@"startDate");
    NSDate *soonest = nil;
    for (id ev in events) {
        if (![ev respondsToSelector:startSel]) {
            continue;
        }
        typedef NSDate *(*PFN_StartDate)(id, SEL);
        NSDate *sd = ((PFN_StartDate)[ev methodForSelector:startSel])(ev, startSel);
        if (sd && [sd timeIntervalSinceDate:now] >= -60.0) {
            if (!soonest || [sd compare:soonest] == NSOrderedAscending) {
                soonest = sd;
            }
        }
    }
    if (!soonest) {
        return @"Clear";
    }
    double mins = [soonest timeIntervalSinceDate:now] / 60.0;
    if (mins < 1.0) {
        return @"Now";
    }
    if (mins < 60.0) {
        return [NSString stringWithFormat:@"In %dm", (int)llround(mins)];
    }
    return [NSString stringWithFormat:@"In %.1fh", mins / 60.0];
}

// ============================================================================
// ServiceManagement Launch-at-Login Dynamic Bridge (Zero Static Framework)
// ============================================================================

static Class SpecularSMAppServiceClass(void) {
    static BOOL sTried = NO;
    static Class sCls = Nil;
    if (!sTried) {
        sTried = YES;
        dlopen("/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement", RTLD_LAZY);
        sCls = NSClassFromString(@"SMAppService");
    }
    return sCls;
}

static BOOL SpecularQueryLaunchAtLoginEnabled(void) {
    Class cls = SpecularSMAppServiceClass();
    SEL mainSel = NSSelectorFromString(@"mainAppService");
    SEL statusSel = NSSelectorFromString(@"status");
    if (!cls || ![cls respondsToSelector:mainSel]) {
        return NO;
    }
    typedef id (*PFN_Main)(id, SEL);
    id svc = ((PFN_Main)[cls methodForSelector:mainSel])(cls, mainSel);
    if (!svc || ![svc respondsToSelector:statusSel]) {
        return NO;
    }
    typedef NSInteger (*PFN_Status)(id, SEL);
    NSInteger st = ((PFN_Status)[svc methodForSelector:statusSel])(svc, statusSel);
    return (st == 1); // SMAppServiceStatusEnabled == 1
}

static BOOL SpecularSetLaunchAtLoginEnabled(BOOL enable) {
    Class cls = SpecularSMAppServiceClass();
    SEL mainSel = NSSelectorFromString(@"mainAppService");
    if (!cls || ![cls respondsToSelector:mainSel]) {
        return NO;
    }
    typedef id (*PFN_Main)(id, SEL);
    id svc = ((PFN_Main)[cls methodForSelector:mainSel])(cls, mainSel);
    SEL opSel = NSSelectorFromString(enable ? @"registerAndReturnError:" : @"unregisterAndReturnError:");
    if (!svc || ![svc respondsToSelector:opSel]) {
        return NO;
    }
    typedef BOOL (*PFN_Op)(id, SEL, NSError **);
    NSError *err = nil;
    return ((PFN_Op)[svc methodForSelector:opSel])(svc, opSel, &err);
}

// ============================================================================
// Live 24-Sample CoreGraphics Wattage Sparkline View
// ============================================================================

@interface SpecularWattageSparklineView : NSView
@property (nonatomic, strong) NSColor *strokeColor;
- (void)pushSampleWatts:(double)watts;
@end

@implementation SpecularWattageSparklineView {
    double _samples[24];
    NSUInteger _count;
    NSUInteger _head;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        memset(_samples, 0, sizeof(_samples));
        _count = 0;
        _head = 0;
        _strokeColor = [NSColor colorWithSRGBRed:0.30 green:0.78 blue:0.96 alpha:0.95];
    }
    return self;
}

- (void)pushSampleWatts:(double)watts {
    double w = fmax(0.0, fabs(watts));
    if (_count == 0) {
        for (NSUInteger i = 0; i < 24; i++) {
            _samples[i] = w;
        }
        _count = 24;
        _head = 0;
    } else {
        _samples[_head] = w;
        _head = (_head + 1) % 24;
    }
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    if (!ctx || _count < 2) {
        return;
    }
    NSRect b = NSInsetRect(self.bounds, 1.5, 2.0);
    if (b.size.width <= 2.0 || b.size.height <= 2.0) {
        return;
    }
    double maxW = 1.0;
    for (NSUInteger i = 0; i < 24; i++) {
        if (_samples[i] > maxW) maxW = _samples[i];
    }
    CGFloat stepX = b.size.width / 23.0;
    CGMutablePathRef line = CGPathCreateMutable();
    CGMutablePathRef fill = CGPathCreateMutable();
    for (NSUInteger i = 0; i < 24; i++) {
        NSUInteger idx = (_head + i) % 24;
        double norm = fmin(fmax(_samples[idx] / (maxW * 1.15), 0.04), 1.0);
        CGFloat x = b.origin.x + (CGFloat)i * stepX;
        CGFloat y = b.origin.y + (CGFloat)(norm * b.size.height);
        if (i == 0) {
            CGPathMoveToPoint(line, NULL, x, y);
            CGPathMoveToPoint(fill, NULL, x, b.origin.y);
            CGPathAddLineToPoint(fill, NULL, x, y);
        } else {
            CGPathAddLineToPoint(line, NULL, x, y);
            CGPathAddLineToPoint(fill, NULL, x, y);
        }
    }
    CGPathAddLineToPoint(fill, NULL, b.origin.x + b.size.width, b.origin.y);
    CGPathCloseSubpath(fill);

    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, fill);
    CGContextSetFillColorWithColor(ctx, [[_strokeColor colorWithAlphaComponent:0.18] CGColor]);
    CGContextFillPath(ctx);

    CGContextAddPath(ctx, line);
    CGContextSetStrokeColorWithColor(ctx, [_strokeColor CGColor]);
    CGContextSetLineWidth(ctx, 1.4);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    CGPathRelease(line);
    CGPathRelease(fill);
}

@end

// ============================================================================
// Live Trackpad Bezier Ink Signature Pad View (for PDF stamp-sign)
// ============================================================================

@interface SpecularSignaturePadView : NSView
@property (nonatomic, strong) NSMutableArray<NSBezierPath *> *strokes;
@property (nonatomic, strong) NSColor *inkColor;
- (void)clearInk;
- (BOOL)hasInk;
- (BOOL)exportPNGToPath:(NSString *)path;
@end

@implementation SpecularSignaturePadView {
    NSBezierPath *_activePath;
    NSPoint _lastPt;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _strokes = [NSMutableArray array];
        _inkColor = [NSColor colorWithSRGBRed:0.06 green:0.09 blue:0.16 alpha:0.96];
        self.wantsLayer = YES;
        self.layer.cornerRadius = 10.0;
        self.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.92].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.16].CGColor;
        self.layer.borderWidth = 1.0;
    }
    return self;
}

- (void)clearInk {
    [_strokes removeAllObjects];
    _activePath = nil;
    [self setNeedsDisplay:YES];
}

- (BOOL)hasInk {
    return _strokes.count > 0;
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    _activePath = [NSBezierPath bezierPath];
    _activePath.lineWidth = 2.4;
    _activePath.lineCapStyle = NSLineCapStyleRound;
    _activePath.lineJoinStyle = NSLineJoinStyleRound;
    [_activePath moveToPoint:pt];
    _lastPt = pt;
    [_strokes addObject:_activePath];
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!_activePath) return;
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    NSPoint mid = NSMakePoint((_lastPt.x + pt.x) * 0.5, (_lastPt.y + pt.y) * 0.5);
    [_activePath curveToPoint:mid controlPoint1:_lastPt controlPoint2:_lastPt];
    _lastPt = pt;
    [self setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    _activePath = nil;
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [[NSColor colorWithWhite:1.0 alpha:0.94] setFill];
    NSRectFill(self.bounds);
    [[NSColor colorWithWhite:0.0 alpha:0.12] setStroke];
    NSBezierPath *baseline = [NSBezierPath bezierPath];
    [baseline moveToPoint:NSMakePoint(16.0, 26.0)];
    [baseline lineToPoint:NSMakePoint(self.bounds.size.width - 16.0, 26.0)];
    CGFloat dash[2] = {3.0, 3.0};
    [baseline setLineDash:dash count:2 phase:0.0];
    [baseline stroke];

    [_inkColor setStroke];
    for (NSBezierPath *p in _strokes) {
        [p stroke];
    }
}

- (BOOL)exportPNGToPath:(NSString *)path {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:(NSInteger)(self.bounds.size.width * 2.0)
                      pixelsHigh:(NSInteger)(self.bounds.size.height * 2.0)
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    if (!rep) return NO;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext setCurrentContext:gc];
    CGContextRef ctx = gc.CGContext;
    CGContextScaleCTM(ctx, 2.0, 2.0);
    [_inkColor setStroke];
    for (NSBezierPath *p in _strokes) {
        [p stroke];
    }
    [NSGraphicsContext restoreGraphicsState];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png && [png writeToFile:path atomically:YES];
}

@end

// ============================================================================
// CoreGraphics Scale-Half Image Helper (Collision-Safe Local Fallback)
// ============================================================================

static BOOL SpecularScaleImageHalf(NSString *inPath, NSString *outPath) {
    NSURL *inURL = [NSURL fileURLWithPath:inPath];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)inURL, NULL);
    if (!src) return NO;
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!img) return NO;
    size_t w = CGImageGetWidth(img);
    size_t h = CGImageGetHeight(img);
    size_t nw = (w > 1) ? (w / 2) : 1;
    size_t nh = (h > 1) ? (h / 2) : 1;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, nw, nh, 8, nw * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        CGImageRelease(img);
        return NO;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)nw, (CGFloat)nh), img);
    CGImageRef outImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGImageRelease(img);
    if (!outImg) return NO;
    NSURL *outURL = [NSURL fileURLWithPath:outPath];
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL((__bridge CFURLRef)outURL, CFSTR("public.png"), 1, NULL);
    if (!dst) {
        CGImageRelease(outImg);
        return NO;
    }
    CGImageDestinationAddImage(dst, outImg, NULL);
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    CGImageRelease(outImg);
    return ok;
}

// ============================================================================
// HUD Geometry (Preserved 500 x 308 Compatibility for Showcase & Motion Reel)
// ============================================================================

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
) {
    double mainCy = 186.0 + dropOffset;
    double shelfCy = 46.0 + dropOffset + shelfOffset;

    double dims[2] = {228.0, 94.0};
    specular_cb_squash_stretch(228.0, 94.0, wobblePos * 14.0, dropVel + wobbleVel, 0.00026, dims, 2);
    double mainHx = fmin(fmax(dims[0], 204.0), 244.0);
    double mainHy = fmin(fmax(dims[1], 80.0), 108.0);

    double gap = fmax(0.0, (294.0 - 10.0) - (mainCy + mainHy));
    double neckVals[3] = {16.0, 22.0, 20.0};
    uint32_t attached = specular_cb_capillary_neck(gap, 62.0, 16.0, 22.0, 20.0, neckVals, 3);

    double topCy = attached ? 294.0 : 303.0;
    double topHy = attached ? 12.0 : 7.0;
    double topHx = attached ? 44.0 : 34.0;

    double shelfGap = fmax(0.0, (mainCy - mainHy) - (shelfCy + 28.0));
    double shelfNeck[3] = {14.0, 14.0, 18.0};
    uint32_t shelfAttached = specular_cb_capillary_neck(shelfGap, 72.0, 14.0, 14.0, 18.0, shelfNeck, 3);

    double boxes[15] = {
        250.0, topCy,   topHx,  topHy,  10.0,
        250.0, mainCy,  mainHx, mainHy, 28.0,
        250.0, shelfCy, 204.0,  28.0,   24.0
    };
    memcpy(boxesOut, boxes, sizeof(boxes));
    *boxCount = 3;

    size_t lc = 0;
    if (attached) {
        linksOut[lc * 6 + 0] = 250.0;
        linksOut[lc * 6 + 1] = topCy - 2.0;
        linksOut[lc * 6 + 2] = neckVals[0];
        linksOut[lc * 6 + 3] = 250.0;
        linksOut[lc * 6 + 4] = mainCy + mainHy - 16.0;
        linksOut[lc * 6 + 5] = neckVals[1];
        lc++;
    }
    if (shelfAttached && shelfCy < mainCy - 40.0) {
        linksOut[lc * 6 + 0] = 164.0;
        linksOut[lc * 6 + 1] = mainCy - mainHy + 12.0;
        linksOut[lc * 6 + 2] = shelfNeck[0];
        linksOut[lc * 6 + 3] = 164.0;
        linksOut[lc * 6 + 4] = shelfCy + 18.0;
        linksOut[lc * 6 + 5] = shelfNeck[1];
        lc++;

        linksOut[lc * 6 + 0] = 336.0;
        linksOut[lc * 6 + 1] = mainCy - mainHy + 12.0;
        linksOut[lc * 6 + 2] = shelfNeck[0];
        linksOut[lc * 6 + 3] = 336.0;
        linksOut[lc * 6 + 4] = shelfCy + 18.0;
        linksOut[lc * 6 + 5] = shelfNeck[1];
        lc++;
    }
    *linkCount = lc;
    if (outMainDy) *outMainDy = dropOffset;
    if (outShelfDy) *outShelfDy = dropOffset + shelfOffset;
    if (outBlendK) *outBlendK = attached ? fmax(14.0, neckVals[2]) : 20.0;
    if (outPinched) *outPinched = (attached == 0);
}

void SpecularBuildHUDGeometry(double dropOffset, double *boxesOut, size_t *boxCount,
                              double *linksOut, size_t *linkCount) {
    SpecularBuildHUDGeometryEx(dropOffset, 0.0, 0.0, 0.0, 0.0, boxesOut, boxCount, linksOut, linkCount, NULL, NULL, NULL, NULL);
}

SpecularFluidClusterView *SpecularBuildHUDClusterView(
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

    SpecularMaterialTokens tok = SpecularQueryMaterial(materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *audio = SpecularActiveAudioRoute();
    NSString *shortAudio = [audio containsString:@"Speaker"] ? @"Speakers" : audio;
    NSString *statusPillText = pwr.available
        ? [NSString stringWithFormat:@"%d%% · Quiet %.1f W · %@", pwr.pct, fabs(pwr.signed_watts), shortAudio]
        : [NSString stringWithFormat:@"AC Power · Quiet · %@", shortAudio];

    NSView *mainGroup = [[NSView alloc] initWithFrame:cluster.bodyView.bounds];
    NSView *shelfGroup = [[NSView alloc] initWithFrame:cluster.bodyView.bounds];
    [cluster.bodyView addSubview:mainGroup];
    [cluster.bodyView addSubview:shelfGroup];

    [mainGroup addSubview:SpecularText(
        NSMakeRect(42, 232, 160, 26),
        @"Specular",
        SpecularHeadingFont(20.0, NSFontWeightBold, tok.mono_headers != 0),
        fg,
        NSTextAlignmentLeft
    )];
    [mainGroup addSubview:SpecularButtonPill(
        NSMakeRect(204, 231, 254, 26),
        statusPillText,
        NO,
        [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.14 : 0.07)],
        fg, 11.5, nil, NULL, 0
    )];

    [mainGroup addSubview:SpecularText(
        NSMakeRect(42, 198, 416, 18),
        @"Materials  ·  Liquid Lenses & Fluid Clusters",
        [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
        [fg colorWithAlphaComponent:0.82],
        NSTextAlignmentLeft
    )];

    NSArray<NSString *> *mats = @[@"Refractive", @"Frosted", @"Nocturne", @"Daylight"];
    for (uint32_t m = 0; m < 4; m++) {
        [mainGroup addSubview:SpecularButtonPill(
            NSMakeRect(42 + m * 106.0, 146, 98, 34),
            mats[m],
            (m == materialId), nil, (m == materialId ? [NSColor whiteColor] : fg),
            12.0, target, materialAction, (NSInteger)m
        )];
    }

    [mainGroup addSubview:SpecularText(
        NSMakeRect(42, 112, 416, 16),
        @"Drop any photo, PDF, video, or model weight to process locally",
        [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
        [fg colorWithAlphaComponent:0.74],
        NSTextAlignmentCenter
    )];

    [shelfGroup addSubview:SpecularButtonPill(
        NSMakeRect(66, 30, 148, 32), @"Inspect & Redact…", NO, nil, fg, 12.0, target, forgeAction, 0)];
    [shelfGroup addSubview:SpecularButtonPill(
        NSMakeRect(222, 30, 134, 32), @"Golden 62% Stage", NO, nil, fg, 12.0, target, tileAction, 0)];
    [shelfGroup addSubview:SpecularButtonPill(
        NSMakeRect(364, 30, 70, 32), @"Quit", NO,
        [NSColor colorWithSRGBRed:0.86 green:0.22 blue:0.28 alpha:0.30],
        (dark ? [NSColor whiteColor] : fg), 12.0, target, quitAction, 0)];

    if (animateFromMenuBar) {
        double initOsc[15] = {
            116.0, 0.0, 0.0, 484.0, 33.4,
              0.0, 0.0, 0.0, 900.0, 28.8,
             86.0, 0.0, 0.0, 420.0, 32.0
        };
        __weak SpecularFluidClusterView *weakCluster = cluster;
        __block BOOL wasPinched = NO;
        [cluster startSpringOscillators:initOsc count:3 builder:^(const double *oscValues, size_t oscCount,
                                                                  double *boxesOut, size_t *boxCount,
                                                                  double *linksOut, size_t *linkCount) {
            double drop = (oscCount > 0) ? oscValues[0] : 0.0;
            double dropVel = (oscCount > 0) ? oscValues[1] : 0.0;
            double wobPos = (oscCount > 1) ? oscValues[5] : 0.0;
            double wobVel = (oscCount > 1) ? oscValues[6] : 0.0;
            double shelfOff = (oscCount > 2) ? oscValues[10] : 0.0;
            double mainDy = 0.0, shelfDy = 0.0, dynK = 20.0;
            BOOL pinched = NO;
            SpecularBuildHUDGeometryEx(drop, dropVel, wobPos, wobVel, shelfOff,
                                       boxesOut, boxCount, linksOut, linkCount,
                                       &mainDy, &shelfDy, &dynK, &pinched);
            if (pinched && !wasPinched) {
                wasPinched = YES;
            }
            SpecularFluidClusterView *sc = weakCluster;
            if (sc) {
                sc.blendK = dynK;
                mainGroup.frame = NSMakeRect(0.0, mainDy, sc.bounds.size.width, sc.bounds.size.height);
                shelfGroup.frame = NSMakeRect(0.0, shelfDy, sc.bounds.size.width, sc.bounds.size.height);
                CGFloat alphaMain = fmin(fmax(1.0 - (mainDy / 120.0), 0.0), 1.0);
                CGFloat alphaShelf = fmin(fmax(1.0 - (shelfOff / 86.0), 0.0), 1.0);
                mainGroup.alphaValue = alphaMain;
                shelfGroup.alphaValue = alphaMain * alphaShelf;
            }
        }];
    } else {
        double boxes[15];
        double links[18];
        size_t bc = 0, lc = 0;
        SpecularBuildHUDGeometry(0.0, boxes, &bc, links, &lc);
        [cluster setStaticBoxes:boxes count:bc links:links linkCount:lc];
    }

    return cluster;
}

// ============================================================================
// Template Menu-Bar Glyph
// ============================================================================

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

// ============================================================================
// Collision-Safe Default File Worker Dispatch
// ============================================================================

void SpecularDispatchFileWorker(NSString *p) {
    if (p.length == 0) {
        return;
    }
    NSString *ext = p.pathExtension.lowercaseString;
    NSString *dir = [p stringByDeletingLastPathComponent];
    NSString *stem = [p.lastPathComponent stringByDeletingPathExtension];
    NSArray<NSString *> *args = nil;
    NSString *opName = @"sha256";
    NSString *outFile = @"";
    if ([ext isEqualToString:@"pdf"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:@"-redacted"], @"pdf");
        opName = @"burn-pii";
        args = @[@"--worker", @"pdf-op", @"burn-pii", p, outFile];
    } else if ([@[@"png", @"jpg", @"jpeg", @"heic", @"webp"] containsObject:ext]) {
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:@"-cutout"], @"png");
        opName = @"cutout";
        args = @[@"--worker", @"cutout", p, outFile];
    } else if ([@[@"mov", @"mp4", @"m4v"] containsObject:ext]) {
        outFile = SpecularCollisionSafeOutputPath(dir, stem, @"gif");
        opName = @"gif-15fps";
        args = @[@"--worker", @"video-op", @"gif-15fps", p, outFile];
    } else if ([@[@"gguf", @"safetensors", @"mlpackage", @"mlmodelc"] containsObject:ext]) {
        opName = @"inspect-weights";
        args = @[@"--worker", @"inspect-weights", p];
    } else {
        args = @[@"--worker", @"sha256", p];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int rc = -1;
        (void)SpecularRunCLIAndCapture(args, &rc);
        if (outFile.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:outFile]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                SpecularPresentUndoDroplet(opName, p, outFile, 0);
                [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:outFile]]];
            });
        }
    });
}

// ============================================================================
// Daemon Delegate
// ============================================================================

static const CGFloat kHUDWidth = 520.0;
static const CGFloat kHUDHeight = 428.0;

@interface SpecularDaemonDelegate ()
- (void)openForgeFanForPath:(NSString *)path;
@end

@implementation SpecularDaemonDelegate {
    uint64_t _tapRaw[5];
    CFRunLoopObserverRef _rlObserver;
    NSTimer *_guardPollTimer;
    NSTimer *_sparklineTimer;
    dispatch_source_t _guardTimer;
    BOOL _hudRetracting;

    // Persisted v2.0 preferences
    uint32_t _stashEdge;       // 0 = Left, 1 = Right
    uint32_t _hotkeyModifier;  // 1=Control, 2=Option, 3=Shift, 4=Command
    BOOL _hapticsEnabled;
    BOOL _launchAtLogin;
    BOOL _launchAtLoginQueried;
    BOOL _prefsVisible;
    NSString *_clipboardFeedback;
    _Atomic uint32_t _guardTimerArmed;

    // Silicon & Media strip live widgets
    SpecularWattageSparklineView *_sparklineView;
    NSTextField *_stripLabel;

    // W1C Capillary Forge Action Fan & Result Popover
    SpecularHUDPanel *_forgePanel;
    SpecularHUDPanel *_resultPanel;
    SpecularHUDPanel *_signPanel;
    SpecularSignaturePadView *_signaturePad;
    NSString *_forgeTargetPath;
    uint32_t _videoTargetMB;
    NSString *_lastResultText;

    // W3C Tearable Menu-Bar Overflow Capsule
    SpecularHUDPanel *_overflowPanel;
    BOOL _overflowDocked;
}

- (void)dealloc {
    if (_sparklineTimer) {
        [_sparklineTimer invalidate];
        _sparklineTimer = nil;
    }
    if (_rlObserver) {
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), _rlObserver, kCFRunLoopCommonModes);
        CFRelease(_rlObserver);
        _rlObserver = NULL;
    }
}

- (void)armGuardTimerIfNeeded {
    if (!_guardTimer) {
        return;
    }
    if (atomic_exchange(&_guardTimerArmed, 1U) == 0U) {
        dispatch_source_set_timer(_guardTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                                  500 * NSEC_PER_MSEC,
                                  100 * NSEC_PER_MSEC);
    }
}

- (void)disarmGuardTimerIfIdle {
    if (!_guardTimer) {
        return;
    }
    if (atomic_load(&g_in_callout) == 0U && atomic_load(&g_batch_busy) == 0U) {
        if (atomic_exchange(&_guardTimerArmed, 0U) != 0U) {
            dispatch_source_set_timer(_guardTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        }
    }
}

- (NSString *)settingsFilePath {
    if (_dataDir.length == 0) {
        return nil;
    }
    return [_dataDir stringByAppendingPathComponent:@"settings.json"];
}

- (void)loadPrefsFromState {
    _stashEdge = 1;
    _hotkeyModifier = 1;
    _hapticsEnabled = YES;
    _launchAtLogin = NO;
    _launchAtLoginQueried = NO;
    _videoTargetMB = 10;

    // Zero-fork in-process settings.json load (never spawns Specular --state get-prefs on boot;
    // SMAppService launch-at-login query is deferred until Preferences drawer actually opens).
    NSString *path = [self settingsFilePath];
    if (path.length == 0) {
        return;
    }
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (d.length == 0) {
        return;
    }
    NSDictionary *obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        return;
    }
    if ([obj[@"active_material"] isKindOfClass:[NSNumber class]]) {
        _materialId = (uint32_t)MIN(MAX([obj[@"active_material"] integerValue], 0), 3);
    }
    if ([obj[@"stash_edge"] isKindOfClass:[NSNumber class]]) {
        _stashEdge = (uint32_t)MIN(MAX([obj[@"stash_edge"] integerValue], 0), 2);
    }
    if ([obj[@"hotkey_modifier"] isKindOfClass:[NSNumber class]]) {
        NSInteger m = [obj[@"hotkey_modifier"] integerValue];
        _hotkeyModifier = (m >= 1 && m <= 4) ? (uint32_t)m : 1U;
    }
    if ([obj[@"haptics_enabled"] isKindOfClass:[NSNumber class]]) {
        _hapticsEnabled = [obj[@"haptics_enabled"] boolValue];
    }
    if ([obj[@"launch_at_login"] isKindOfClass:[NSNumber class]]) {
        _launchAtLogin = [obj[@"launch_at_login"] boolValue];
    }
}

- (void)persistPrefsAsync {
    NSString *path = [self settingsFilePath];
    if (path.length == 0) {
        return;
    }
    uint32_t materialId = _materialId;
    uint32_t stashEdge = _stashEdge;
    uint32_t hotkeyMod = _hotkeyModifier;
    BOOL haptics = _hapticsEnabled;
    BOOL launchAtLogin = _launchAtLogin;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSMutableDictionary *dict = nil;
            NSData *existing = [NSData dataWithContentsOfFile:path];
            if (existing.length > 0) {
                id parsed = [NSJSONSerialization JSONObjectWithData:existing options:NSJSONReadingMutableContainers error:nil];
                if ([parsed isKindOfClass:[NSMutableDictionary class]]) {
                    dict = (NSMutableDictionary *)parsed;
                } else if ([parsed isKindOfClass:[NSDictionary class]]) {
                    dict = [(NSDictionary *)parsed mutableCopy];
                }
            }
            if (!dict) {
                dict = [NSMutableDictionary dictionaryWithDictionary:@{
                    @"secondary_tz": @"UTC",
                    @"bar_drawer_folded": @(YES),
                    @"default_topology": @(0)
                }];
            }
            dict[@"active_material"] = @(materialId);
            dict[@"stash_edge"] = @(stashEdge);
            dict[@"hotkey_modifier"] = @(hotkeyMod);
            dict[@"haptics_enabled"] = @(haptics);
            dict[@"launch_at_login"] = @(launchAtLogin);

            NSString *dir = [path stringByDeletingLastPathComponent];
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSData *out = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
            if (out.length > 0) {
                [out writeToFile:path atomically:YES];
            }
        }
    });
}

- (void)handleFinderIntentNotification:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    NSString *path = [info[@"path"] isKindOfClass:[NSString class]] ? info[@"path"] : nil;
    if (path.length > 0) {
        SpecularDispatchFileWorker(path);
    }
}

- (void)stripMetadataService:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    (void)userData; (void)error;
    NSArray<NSURL *> *urls = [pboard readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    for (NSURL *u in urls) {
        BOOL ok = NO;
        SpecularMediaDispatchWorkerJSON(@"strip-exif", [NSString stringWithFormat:@"{\"input\":\"%@\",\"output\":\"%@.clean.%@\"}", SpecularEscapeJson(u.path), SpecularEscapeJson(u.path.stringByDeletingPathExtension), SpecularEscapeJson(u.pathExtension ?: @"png")], &ok);
    }
}

- (void)ocrExtractService:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    (void)userData; (void)error;
    NSArray<NSURL *> *urls = [pboard readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.firstObject.path.length > 0) {
        SpecularWorkerPoolRunJSON(@"ocr", urls.firstObject.path, @"", @"", NULL);
    }
}

- (void)redactPDFService:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    (void)userData; (void)error;
    NSArray<NSURL *> *urls = [pboard readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.firstObject.path.length > 0) {
        NSString *outPath = [NSString stringWithFormat:@"%@.redacted.pdf", urls.firstObject.path.stringByDeletingPathExtension];
        SpecularDocsRedactSelectiveJSON(urls.firstObject.path, outPath, nil, nil);
    }
}

- (void)sendToShelfService:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    (void)userData; (void)error;
    NSArray<NSURL *> *urls = [pboard readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.firstObject.path.length > 0) {
        SpecularDispatchFileWorker(urls.firstObject.path);
    }
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    memset(_tapRaw, 0, sizeof(_tapRaw));
    [self loadPrefsFromState];
    [NSApp setServicesProvider:self];
    [[NSDistributedNotificationCenter defaultCenter]
        addObserver:self
           selector:@selector(handleFinderIntentNotification:)
               name:@"com.specular.app.intent"
             object:nil];

    atomic_store(&_guardTimerArmed, 0U);
    _guardTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(_guardTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    __weak typeof(self) weakGuardSelf = self;
    __block uint32_t stalls = 0;
    dispatch_source_set_event_handler(_guardTimer, ^{
        __strong typeof(weakGuardSelf) gs = weakGuardSelf;
        if (!gs) {
            return;
        }
        if (atomic_load(&g_in_callout) == 0U && atomic_load(&g_batch_busy) == 0U) {
            stalls = 0;
            [gs disarmGuardTimerIfIdle];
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

    __weak typeof(self) weakRLSelf = self;
    _rlObserver = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault,
        kCFRunLoopAfterWaiting | kCFRunLoopBeforeWaiting,
        YES,
        0,
        ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
            (void)observer;
            __strong typeof(weakRLSelf) rs = weakRLSelf;
            if (activity == kCFRunLoopAfterWaiting) {
                atomic_store(&g_callout_start_ms, SpecularUptimeMs());
                atomic_store(&g_in_callout, 1U);
                if (rs) {
                    [rs armGuardTimerIfNeeded];
                }
            } else if (activity == kCFRunLoopBeforeWaiting) {
                atomic_store(&g_in_callout, 0U);
                atomic_store(&g_bypass_hooks, 0);
                if (rs) {
                    [rs disarmGuardTimerIfIdle];
                }
            }
        }
    );
    if (_rlObserver) {
        CFRunLoopAddObserver(CFRunLoopGetMain(), _rlObserver, kCFRunLoopCommonModes);
    }

    _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    _statusItem.button.image = SpecularMakeTemplatePrismGlyph();
    _statusItem.button.toolTip = @"Specular Command HUD";
    _statusItem.button.target = self;
    _statusItem.button.action = @selector(toggleCommandHUD:);

    _foldItem = [[NSStatusBar systemStatusBar] statusItemWithLength:22.0];
    _foldItem.button.title = @"≡";
    _foldItem.button.toolTip = @"Toggle Tearable Overflow Capsule";
    _foldItem.button.target = self;
    _foldItem.button.action = @selector(toggleBarDrawer:);

    [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^(NSEvent * _Nonnull ev) {
        [self processModifierEvent:ev];
    }];
    NSEventMask keyCancel = NSEventMaskKeyDown | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown;
    [NSEvent addGlobalMonitorForEventsMatchingMask:keyCancel handler:^(NSEvent * _Nonnull ev) {
        (void)ev;
        specular_cb_tap_cancel(self->_tapRaw, 5);
    }];

    SpecularStartEdgeAndDockControllers(self, _dataDir);
    SpecularStartMagneticStageMonitor(self, _dataDir);

    if (_bootMode == 1U) {
        [self toggleCommandHUD:nil];
        const char *marker = getenv("SPECULAR_BENCH_MARKER");
        if (marker && marker[0] != '\0') {
            NSString *mp = [NSString stringWithUTF8String:marker];
            NSString *json = [NSString stringWithFormat:@"{\"ok\":true,\"boot_mode\":1,\"children_ok\":0,\"peak_child_footprint_bytes\":0,\"pid\":%d}\n", getpid()];
            [json writeToFile:mp atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    } else if (_bootMode == 2U) {
        [self runEphemeralWorkerBenchmarkPass];
    } else {
        const char *marker = getenv("SPECULAR_BENCH_MARKER");
        if (marker && marker[0] != '\0') {
            NSString *mp = [NSString stringWithUTF8String:marker];
            NSString *json = [NSString stringWithFormat:@"{\"ok\":true,\"boot_mode\":0,\"children_ok\":0,\"peak_child_footprint_bytes\":0,\"pid\":%d}\n", getpid()];
            [json writeToFile:mp atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    }
    malloc_zone_pressure_relief(NULL, 0);
}

- (void)runEphemeralWorkerBenchmarkPass {
    NSString *exe = SpecularExecutablePath();
    if (exe.length == 0) {
        return;
    }
    const char *envOut = getenv("SPECULAR_BENCH_OUT_DIR");
    const char *envPng = getenv("SPECULAR_FIXTURE_PNG");
    const char *envPdf = getenv("SPECULAR_FIXTURE_PDF");
    BOOL ownsTmp = !(envOut && envOut[0] != '\0');
    NSString *tmp = ownsTmp
        ? [NSTemporaryDirectory() stringByAppendingPathComponent:
           [NSString stringWithFormat:@"specular-wf-%d", getpid()]]
        : [NSString stringWithUTF8String:envOut];
    [[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *png = (envPng && envPng[0] != '\0') ? [NSString stringWithUTF8String:envPng] : [tmp stringByAppendingPathComponent:@"bench.png"];
    NSString *pdf = (envPdf && envPdf[0] != '\0') ? [NSString stringWithUTF8String:envPdf] : [tmp stringByAppendingPathComponent:@"bench.pdf"];
    NSString *cut = [tmp stringByAppendingPathComponent:@"cutout.png"];
    NSString *ocrOut = [tmp stringByAppendingPathComponent:@"ocr.txt"];
    NSString *redacted = [tmp stringByAppendingPathComponent:@"bench-redacted.pdf"];

    BOOL fixturesReady = YES;
    if (!(envPng && envPng[0] != '\0')) {
        fixturesReady = fixturesReady && SpecularMakeTestPNG(png);
    } else {
        fixturesReady = fixturesReady && [[NSFileManager defaultManager] fileExistsAtPath:png];
    }
    if (!(envPdf && envPdf[0] != '\0')) {
        fixturesReady = fixturesReady && SpecularMakeTestPDF(pdf);
    } else {
        fixturesReady = fixturesReady && [[NSFileManager defaultManager] fileExistsAtPath:pdf];
    }

    BOOL allOk = NO;
    BOOL ocrOk = NO;
    BOOL cutoutOk = NO;
    BOOL pdfOk = NO;
    int childrenOk = 0;
    uint64_t peakChildFootprint = 0;
    uint64_t peakSimultaneousFootprint = 0;
    uint64_t totalWorkerWallMs = 0;
    uint64_t spawnMsTotal = 0;
    uint64_t initMsTotal = 0;
    uint64_t computeMsTotal = 0;

    if (fixturesReady) {
        allOk = YES;
        NSArray<NSArray<NSString *> *> *jobs = @[
            @[@"--worker", @"ocr", png],
            @[@"--worker", @"cutout", png, cut],
            @[@"--worker", @"pdf-op", @"burn-pii", pdf, redacted]
        ];
        for (NSArray<NSString *> *args in jobs) {
            NSString *op = args.count > 1 ? args[1] : @"";
            uint64_t t0 = SpecularUptimeMs();
            SpecularSupervisorResult *res = SpecularSupervisorRun(exe, args, nil);
            uint64_t t1 = SpecularUptimeMs();
            uint64_t stepWall = (res.wallMs > 0) ? res.wallMs : (t1 >= t0 ? (t1 - t0) : 0);
            totalWorkerWallMs += stepWall;
            uint64_t measSpawn = MIN(res.spawnMs, stepWall);
            uint64_t measCompute = stepWall > measSpawn ? (stepWall - measSpawn) : 0ULL;
            spawnMsTotal += measSpawn;
            computeMsTotal += measCompute;

            if (res.peakFootprintBytes > peakChildFootprint) {
                peakChildFootprint = res.peakFootprintBytes;
            }
            if (res.peakSimultaneousBytes > peakSimultaneousFootprint) {
                peakSimultaneousFootprint = res.peakSimultaneousBytes;
            }
            if (res.ok && res.exitCode == 0) {
                childrenOk++;
                if ([op isEqualToString:@"ocr"]) {
                    NSData *jd = [res.stdoutString dataUsingEncoding:NSUTF8StringEncoding];
                    NSDictionary *obj = jd ? [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil] : nil;
                    NSString *txt = [obj isKindOfClass:[NSDictionary class]] ? (obj[@"text"] ?: res.stdoutString) : res.stdoutString;
                    if (txt.length > 0) {
                        [txt writeToFile:ocrOut atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    }
                    ocrOk = [[NSFileManager defaultManager] fileExistsAtPath:ocrOut];
                } else if ([op isEqualToString:@"cutout"]) {
                    cutoutOk = [[NSFileManager defaultManager] fileExistsAtPath:cut];
                } else if ([op isEqualToString:@"pdf-op"]) {
                    pdfOk = [[NSFileManager defaultManager] fileExistsAtPath:redacted];
                }
            } else {
                allOk = NO;
                NSLog(@"specular: benchmark worker %@ failed (exit=%d): %@",
                      op, res.exitCode, res.errorReason);
            }
        }
    }
    if (ownsTmp) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    }
    const char *marker = getenv("SPECULAR_BENCH_MARKER");
    if (marker && marker[0] != '\0') {
        NSString *mp = [NSString stringWithUTF8String:marker];
        NSString *json = [NSString stringWithFormat:
            @"{\"ok\":%@,\"boot_mode\":2,\"children_ok\":%d,\"ocr_ok\":%@,\"cutout_ok\":%@,\"pdf_ok\":%@,"
             "\"peak_child_footprint_bytes\":%llu,\"peak_simultaneous_bytes\":%llu,"
             "\"worker_spawn_ms\":%llu,\"framework_init_ms\":%llu,\"transform_compute_ms\":%llu,"
             "\"total_worker_wall_ms\":%llu,\"pid\":%d}\n",
            allOk ? @"true" : @"false", childrenOk,
            ocrOk ? @"true" : @"false",
            cutoutOk ? @"true" : @"false",
            pdfOk ? @"true" : @"false",
            (unsigned long long)peakChildFootprint,
            (unsigned long long)peakSimultaneousFootprint,
            (unsigned long long)spawnMsTotal,
            (unsigned long long)initMsTotal,
            (unsigned long long)computeMsTotal,
            (unsigned long long)totalWorkerWallMs,
            getpid()];
        [json writeToFile:mp atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

// ============================================================================
// Configurable Double-Tap Hotkey Monitor (⌃⌃ / ⌥⌥ / ⇧⇧ / ⌘⌘)
// ============================================================================

- (void)processModifierEvent:(NSEvent *)ev {
    if (atomic_load(&g_bypass_hooks) != 0) {
        return;
    }
    NSEventModifierFlags fl = ev.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSEventModifierFlags targetFlag = NSEventModifierFlagControl;
    switch (_hotkeyModifier) {
        case 2: targetFlag = NSEventModifierFlagOption; break;
        case 3: targetFlag = NSEventModifierFlagShift; break;
        case 4: targetFlag = NSEventModifierFlagCommand; break;
        default: targetFlag = NSEventModifierFlagControl; break;
    }
    uint32_t kind = (fl == targetFlag) ? 1 : ((fl == 0) ? 0 : 2);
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

// ============================================================================
// W3C Tearable Menu-Bar Overflow Capsule (Replaces 10000 pt Spacer Stub)
// ============================================================================

- (void)buildOverflowCapsuleContent:(SpecularFluidClusterView *)cluster {
    BOOL dark = (_materialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(_materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    for (NSView *sub in [cluster.bodyView.subviews copy]) {
        [sub removeFromSuperview];
    }
    CGFloat w = cluster.bounds.size.width;
    CGFloat h = cluster.bounds.size.height;
    double boxes[5] = {w * 0.5, h * 0.5, w * 0.5 - 8.0, h * 0.5 - 8.0, 22.0};
    [cluster setStaticBoxes:boxes count:1 links:NULL linkCount:0];

    NSString *dockTitle = _overflowDocked ? @"Undock" : @"Dock Edge";
    NSButton *b1 = SpecularButtonPill(NSMakeRect(16, 16, 60, 28), @"HUD", NO, nil, fg, 11.0, self, @selector(toggleCommandHUD:), 0);
    b1.toolTip = @"Toggle Command HUD";
    NSButton *b2 = SpecularButtonPill(NSMakeRect(82, 16, 62, 28), @"Forge", NO, nil, fg, 11.0, self, @selector(openForgePicker:), 0);
    b2.toolTip = @"Open Unified Forge Action Fan";
    NSButton *b3 = SpecularButtonPill(NSMakeRect(150, 16, 82, 28), @"Clean Clip", NO, nil, fg, 11.0, self, @selector(cleanClipboard:), 0);
    b3.toolTip = @"Strip tracking parameters or format JSON on clipboard";
    NSButton *b4 = SpecularButtonPill(NSMakeRect(238, 16, 84, 28), @"Golden 62%", NO, nil, fg, 11.0, self, @selector(tileGoldenPair:), 0);
    b4.toolTip = @"Apply GoldenFocus 62% stage topology";
    NSButton *b5 = SpecularButtonPill(NSMakeRect(328, 16, 76, 28), dockTitle, _overflowDocked, nil,
                                      (_overflowDocked ? [NSColor whiteColor] : fg), 11.0, self, @selector(toggleOverflowDock:), 0);
    b5.toolTip = @"Tear capsule between floating menu drawer and screen edge";
    for (NSView *v in @[b1, b2, b3, b4, b5]) {
        [cluster.bodyView addSubview:v];
    }
}

- (NSRect)overflowFrameForCurrentState {
    NSScreen *scr = [NSScreen mainScreen];
    CGFloat w = 420.0;
    CGFloat h = 60.0;
    if (_overflowDocked && scr) {
        NSRect vf = scr.visibleFrame;
        CGFloat x = (_stashEdge == 0) ? (NSMinX(vf) + 12.0) : (NSMaxX(vf) - w - 12.0);
        return NSMakeRect(x, NSMaxY(vf) - h - 18.0, w, h);
    }
    return SpecularNotchSafeMenuAnchorRect(scr, w, h);
}

- (void)toggleBarDrawer:(id)sender {
    (void)sender;
    _drawerFolded = !_drawerFolded;
    _foldItem.button.title = _drawerFolded ? @"×" : @"≡";
    SpecularTriggerPinchHaptic(_hapticsEnabled);

    if (!_drawerFolded) {
        [_overflowPanel orderOut:nil];
        return;
    }
    NSRect r = [self overflowFrameForCurrentState];
    if (!_overflowPanel) {
        _overflowPanel = SpecularMakeHUDPanel(r);
        _overflowPanel.movableByWindowBackground = YES;
    } else {
        [_overflowPanel setFrame:r display:NO];
    }
    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, r.size.width, r.size.height)
             material:_materialId
                 dark:(_materialId != 3)];
    cluster.cellPt = 2.5;
    cluster.blendK = 16.0;
    [self buildOverflowCapsuleContent:cluster];
    _overflowPanel.contentView = cluster;
    [_overflowPanel orderFrontRegardless];
}

- (void)toggleOverflowDock:(id)sender {
    (void)sender;
    _overflowDocked = !_overflowDocked;
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    if (_overflowPanel) {
        [_overflowPanel setFrame:[self overflowFrameForCurrentState] display:YES animate:YES];
        if ([_overflowPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
            [self buildOverflowCapsuleContent:(SpecularFluidClusterView *)_overflowPanel.contentView];
        }
    }
}

// ============================================================================
// Live HUD Silicon & Media Strip Refresh (Active Only While HUD Is Visible)
// ============================================================================

- (void)refreshSiliconStrip {
    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *audio = SpecularActiveAudioRoute();
    NSString *shortAudio = [audio containsString:@"Speaker"] ? @"Speakers" : audio;
    NSString *btName = nil;
    int btPct = SpecularProbeBluetoothBatteryPct(&btName);
    NSString *nextEv = SpecularProbeNextMeetingCountdown();

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (pwr.available) {
        [parts addObject:[NSString stringWithFormat:@"%d%% · %.1f W", pwr.pct, fabs(pwr.signed_watts)]];
    } else {
        [parts addObject:@"AC Power"];
    }
    [parts addObject:shortAudio];
    if (btPct >= 0) {
        [parts addObject:[NSString stringWithFormat:@"%@ %d%%", btName ?: @"BT", btPct]];
    }
    if (nextEv.length > 0) {
        [parts addObject:[NSString stringWithFormat:@"Cal: %@", nextEv]];
    }
    if (_stripLabel) {
        _stripLabel.stringValue = [parts componentsJoinedByString:@"  ·  "];
    }
    if (_sparklineView) {
        [_sparklineView pushSampleWatts:(pwr.available ? pwr.signed_watts : 0.0)];
    }
}

- (void)startSparklineUpdates {
    [_sparklineTimer invalidate];
    [self refreshSiliconStrip];
    __weak typeof(self) weakSelf = self;
    _sparklineTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.hudPanel.isVisible) {
            [timer invalidate];
            return;
        }
        [s refreshSiliconStrip];
    }];
}

- (void)stopSparklineUpdates {
    [_sparklineTimer invalidate];
    _sparklineTimer = nil;
}

// ============================================================================
// Extended Interactive HUD Builder (520 x 428 pt)
// ============================================================================

- (void)populateHUDCluster:(SpecularFluidClusterView *)cluster {
    BOOL dark = (_materialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(_materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    NSColor *subtleFill = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.14 : 0.07)];
    NSColor *mutedFg = [fg colorWithAlphaComponent:0.78];

    for (NSView *sub in [cluster.bodyView.subviews copy]) {
        [sub removeFromSuperview];
    }

    // Two fused fluid boxes: Main sculptural lens (top) + Action pill shelf (bottom)
    double boxes[15] = {
        kHUDWidth * 0.5, 414.0,  46.0,  11.0, 10.0,
        kHUDWidth * 0.5, 240.0, 240.0, 152.0, 28.0,
        kHUDWidth * 0.5,  46.0, 214.0,  28.0, 24.0
    };
    double links[18] = {
        kHUDWidth * 0.5, 410.0, 14.0, kHUDWidth * 0.5, 382.0, 20.0,
        170.0, 100.0, 14.0, 170.0, 66.0, 14.0,
        350.0, 100.0, 14.0, 350.0, 66.0, 14.0
    };
    [cluster setStaticBoxes:boxes count:3 links:links linkCount:3];

    // Header Row
    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(40, 348, 128, 26),
        @"Specular",
        SpecularHeadingFont(20.0, NSFontWeightBold, tok.mono_headers != 0),
        fg,
        NSTextAlignmentLeft
    )];

    NSString *clipTitle = _clipboardFeedback.length > 0 ? _clipboardFeedback : @"Clean Clipboard";
    NSButton *clipBtn = SpecularButtonPill(
        NSMakeRect(244, 348, 140, 26),
        clipTitle,
        (_clipboardFeedback.length > 0),
        (_clipboardFeedback.length > 0 ? nil : subtleFill),
        (_clipboardFeedback.length > 0 ? [NSColor whiteColor] : fg),
        11.0, self, @selector(cleanClipboard:), 0
    );
    clipBtn.toolTip = @"Scrub tracking params from URLs or pretty-print JSON on the clipboard";
    [cluster.bodyView addSubview:clipBtn];

    NSButton *prefsBtn = SpecularButtonPill(
        NSMakeRect(392, 348, 88, 26),
        _prefsVisible ? @"Done" : @"Prefs",
        _prefsVisible,
        (_prefsVisible ? nil : subtleFill),
        (_prefsVisible ? [NSColor whiteColor] : fg),
        11.0, self, @selector(togglePrefsLens:), 0
    );
    prefsBtn.toolTip = @"Toggle Glass Preferences Lens";
    [cluster.bodyView addSubview:prefsBtn];

    // Silicon & Media Hover Strip + 24-Sample CoreGraphics Wattage Sparkline
    NSView *stripBg = [[NSView alloc] initWithFrame:NSMakeRect(40, 300, 440, 36)];
    stripBg.wantsLayer = YES;
    stripBg.layer.cornerRadius = 11.0;
    stripBg.layer.backgroundColor = subtleFill.CGColor;
    [cluster.bodyView addSubview:stripBg];

    _stripLabel = SpecularText(
        NSMakeRect(12, 9, 326, 18),
        @"Probing silicon telemetry…",
        [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightMedium],
        fg,
        NSTextAlignmentLeft
    );
    [stripBg addSubview:_stripLabel];

    _sparklineView = [[SpecularWattageSparklineView alloc] initWithFrame:NSMakeRect(344, 5, 86, 26)];
    _sparklineView.strokeColor = dark
        ? [NSColor colorWithSRGBRed:0.35 green:0.84 blue:1.0 alpha:0.95]
        : [NSColor colorWithSRGBRed:0.10 green:0.46 blue:0.88 alpha:0.92];
    [stripBg addSubview:_sparklineView];

    if (_prefsVisible) {
        // ---- Compact Glass Preferences Lens ----
        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(40, 268, 440, 18),
            @"Preferences Lens  ·  Hotkey, Edge Bezel, Haptics & Login",
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold],
            mutedFg, NSTextAlignmentLeft
        )];

        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(40, 232, 120, 20),
            @"Double-Tap",
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
            fg, NSTextAlignmentLeft
        )];
        for (uint32_t i = 0; i < 4; i++) {
            uint8_t mbuf[64] = {0};
            uint32_t mlen = specular_cb_modifier_label(i + 1, mbuf, sizeof(mbuf));
            NSString *mlabel = mlen > 0
                ? [[NSString alloc] initWithBytes:mbuf length:mlen encoding:NSUTF8StringEncoding]
                : @"Ctrl";
            BOOL sel = (_hotkeyModifier == (i + 1));
            NSButton *mb = SpecularButtonPill(
                NSMakeRect(140 + i * 86.0, 226, 80, 28),
                mlabel, sel, nil, (sel ? [NSColor whiteColor] : fg),
                11.0, self, @selector(selectHotkeyModifier:), (NSInteger)(i + 1)
            );
            mb.toolTip = @"Select double-tap modifier to toggle HUD";
            [cluster.bodyView addSubview:mb];
        }

        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(40, 188, 120, 20),
            @"Stash Bezel",
            [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
            fg, NSTextAlignmentLeft
        )];
        NSButton *leftBtn = SpecularButtonPill(
            NSMakeRect(140, 182, 112, 28), @"Left Edge", (_stashEdge == 0), nil,
            (_stashEdge == 0 ? [NSColor whiteColor] : fg), 11.0, self, @selector(selectStashEdge:), 0
        );
        NSButton *rightBtn = SpecularButtonPill(
            NSMakeRect(260, 182, 112, 28), @"Right Edge", (_stashEdge == 1), nil,
            (_stashEdge == 1 ? [NSColor whiteColor] : fg), 11.0, self, @selector(selectStashEdge:), 1
        );
        leftBtn.toolTip = @"Anchor edge stash catcher on the left bezel";
        rightBtn.toolTip = @"Anchor edge stash catcher on the right bezel";
        [cluster.bodyView addSubview:leftBtn];
        [cluster.bodyView addSubview:rightBtn];

        NSButton *hapBtn = SpecularButtonPill(
            NSMakeRect(40, 134, 212, 32),
            _hapticsEnabled ? @"Haptics: On" : @"Haptics: Off",
            _hapticsEnabled, nil, (_hapticsEnabled ? [NSColor whiteColor] : fg),
            11.5, self, @selector(toggleHapticsPref:), 0
        );
        hapBtn.toolTip = @"Enable Force-Touch pinch-off haptic feedback";
        NSButton *loginBtn = SpecularButtonPill(
            NSMakeRect(268, 134, 212, 32),
            _launchAtLogin ? @"Launch at Login: On" : @"Launch at Login: Off",
            _launchAtLogin, nil, (_launchAtLogin ? [NSColor whiteColor] : fg),
            11.5, self, @selector(toggleLaunchAtLoginPref:), 0
        );
        loginBtn.toolTip = @"Register or unregister Specular with SMAppService";
        [cluster.bodyView addSubview:hapBtn];
        [cluster.bodyView addSubview:loginBtn];
    } else {
        // ---- Main Materials, Topology & Workspace Profiles ----
        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(40, 270, 440, 16),
            @"Materials",
            [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
            mutedFg, NSTextAlignmentLeft
        )];
        NSArray<NSString *> *mats = @[@"Refractive", @"Frosted", @"Nocturne", @"Daylight"];
        for (uint32_t m = 0; m < 4; m++) {
            [cluster.bodyView addSubview:SpecularButtonPill(
                NSMakeRect(40 + m * 112.0, 236, 104, 30),
                mats[m], (m == _materialId), nil, (m == _materialId ? [NSColor whiteColor] : fg),
                11.5, self, @selector(switchMaterial:), (NSInteger)m
            )];
        }

        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(40, 208, 440, 16),
            @"Window Topology",
            [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
            mutedFg, NSTextAlignmentLeft
        )];
        NSArray<NSString *> *topos = @[@"SplitColumns", @"QuadMatrix", @"GoldenFocus", @"CenterStage"];
        for (uint32_t t = 0; t < 4; t++) {
            NSButton *tb = SpecularButtonPill(
                NSMakeRect(40 + t * 112.0, 174, 104, 28),
                topos[t], NO, subtleFill, fg, 10.5, self, @selector(applyTopology:), (NSInteger)t
            );
            tb.toolTip = [NSString stringWithFormat:@"Tile visible windows using %@ layout", topos[t]];
            [cluster.bodyView addSubview:tb];
        }

        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(40, 146, 180, 16),
            @"Workspace Profiles",
            [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
            mutedFg, NSTextAlignmentLeft
        )];
        NSButton *saveProf = SpecularButtonPill(
            NSMakeRect(40, 114, 212, 28),
            @"Save Stage Profile",
            NO, subtleFill, fg, 11.0, self, @selector(saveStageProfileAction:), 0
        );
        saveProf.toolTip = @"Snapshot current window arrangement into a reusable workspace profile";
        NSButton *restoreProf = SpecularButtonPill(
            NSMakeRect(268, 114, 212, 28),
            @"Restore Stage",
            NO, subtleFill, fg, 11.0, self, @selector(restoreStageProfileAction:), 0
        );
        restoreProf.toolTip = @"Restore the most recently saved workspace stage profile";
        [cluster.bodyView addSubview:saveProf];
        [cluster.bodyView addSubview:restoreProf];
    }

    // Fused Lower Action Shelf
    NSButton *forgeBtn = SpecularButtonPill(
        NSMakeRect(60, 30, 152, 32), @"Inspect & Forge…", NO, nil, fg, 11.5, self, @selector(openForgePicker:), 0);
    forgeBtn.toolTip = @"Pick any file or CoreML bundle to open the Unified Forge fan";
    NSButton *goldenBtn = SpecularButtonPill(
        NSMakeRect(220, 30, 146, 32), @"Golden 62% Stage", NO, nil, fg, 11.5, self, @selector(tileGoldenPair:), 0);
    goldenBtn.toolTip = @"Tile front two windows at the 62% golden split";
    NSButton *quitBtn = SpecularButtonPill(
        NSMakeRect(374, 30, 86, 32), @"Quit", NO,
        [NSColor colorWithSRGBRed:0.86 green:0.22 blue:0.28 alpha:0.30],
        (dark ? [NSColor whiteColor] : fg), 11.5, self, @selector(quitApp:), 0);
    quitBtn.toolTip = @"Quit Specular";
    [cluster.bodyView addSubview:forgeBtn];
    [cluster.bodyView addSubview:goldenBtn];
    [cluster.bodyView addSubview:quitBtn];

    [self refreshSiliconStrip];
}

- (void)refreshHUDInPlace {
    if (_hudPanel.isVisible && [_hudPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
        SpecularFluidClusterView *cluster = (SpecularFluidClusterView *)_hudPanel.contentView;
        [cluster setMaterial:_materialId dark:(_materialId != 3)];
        [self populateHUDCluster:cluster];
        [cluster setNeedsDisplay:YES];
    }
    if (_overflowPanel.isVisible && [_overflowPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
        SpecularFluidClusterView *ov = (SpecularFluidClusterView *)_overflowPanel.contentView;
        [ov setMaterial:_materialId dark:(_materialId != 3)];
        [self buildOverflowCapsuleContent:ov];
        [ov setNeedsDisplay:YES];
    }
}

// ============================================================================
// Toggle Command HUD (Notch-Safe Anchor)
// ============================================================================

- (void)toggleCommandHUD:(id)sender {
    (void)sender;
    if (_hudPanel.isVisible) {
        [self stopSparklineUpdates];
        if (_hudRetracting) {
            return;
        }
        [_hudPanel orderOut:nil];
        return;
    }
    _hudRetracting = NO;
    NSScreen *scr = [NSScreen mainScreen];
    NSRect r = SpecularNotchSafeMenuAnchorRect(scr, kHUDWidth, kHUDHeight);
    if (!_hudPanel) {
        _hudPanel = SpecularMakeHUDPanel(r);
    } else {
        [_hudPanel setFrame:r display:NO];
    }
    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, kHUDWidth, kHUDHeight)
             material:_materialId
                 dark:(_materialId != 3)];
    cluster.cellPt = 2.5;
    cluster.blendK = 20.0;
    [self populateHUDCluster:cluster];
    _hudPanel.contentView = cluster;
    [_hudPanel orderFrontRegardless];
    [self startSparklineUpdates];
}

// ============================================================================
// Material, Topology, Profiles, Clipboard Scrubber & Preferences Actions
// ============================================================================

- (void)switchMaterial:(NSButton *)sender {
    _materialId = (uint32_t)sender.tag;
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [self persistPrefsAsync];
    SpecularUpdateEdgeAndDockMaterial(_materialId);
    [self refreshHUDInPlace];
}

- (void)togglePrefsLens:(id)sender {
    (void)sender;
    _prefsVisible = !_prefsVisible;
    if (_prefsVisible && !_launchAtLoginQueried) {
        _launchAtLoginQueried = YES;
        _launchAtLogin = SpecularQueryLaunchAtLoginEnabled();
    }
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [self refreshHUDInPlace];
}

- (void)selectHotkeyModifier:(NSButton *)sender {
    uint32_t m = (uint32_t)sender.tag;
    _hotkeyModifier = (m >= 1 && m <= 4) ? m : 1U;
    specular_cb_tap_cancel(_tapRaw, 5);
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [self persistPrefsAsync];
    [self refreshHUDInPlace];
}

- (void)selectStashEdge:(NSButton *)sender {
    _stashEdge = (uint32_t)(sender.tag == 0 ? 0 : 1);
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [self persistPrefsAsync];
    SpecularUpdateEdgeAndDockMaterial(_materialId);
    if (_overflowDocked && _overflowPanel.isVisible) {
        [_overflowPanel setFrame:[self overflowFrameForCurrentState] display:YES animate:YES];
    }
    [self refreshHUDInPlace];
}

- (void)toggleHapticsPref:(id)sender {
    (void)sender;
    _hapticsEnabled = !_hapticsEnabled;
    if (_hapticsEnabled) {
        SpecularTriggerPinchHaptic(YES);
    }
    [self persistPrefsAsync];
    [self refreshHUDInPlace];
}

- (void)toggleLaunchAtLoginPref:(id)sender {
    (void)sender;
    BOOL next = !_launchAtLogin;
    SpecularSetLaunchAtLoginEnabled(next);
    _launchAtLogin = next;
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [self persistPrefsAsync];
    [self refreshHUDInPlace];
}

- (void)applyTopology:(NSButton *)sender {
    uint32_t topoId = (uint32_t)MIN(MAX(sender.tag, 0), 3);
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [_hudPanel orderOut:nil];
    [self stopSparklineUpdates];
    SpecularTileTopologyNow(topoId, _materialId);
}

- (void)saveStageProfileAction:(id)sender {
    (void)sender;
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    SpecularSaveCurrentStageProfile(@"Stage", 2, _dataDir);
}

- (void)restoreStageProfileAction:(id)sender {
    (void)sender;
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [_hudPanel orderOut:nil];
    [self stopSparklineUpdates];
    SpecularRestoreStageProfile(@"", _materialId, _dataDir);
}

- (void)cleanClipboard:(id)sender {
    (void)sender;
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    NSString *raw = [pb stringForType:NSPasteboardTypeString];
    if (raw.length == 0) {
        _clipboardFeedback = @"Clipboard Empty";
        [self refreshHUDInPlace];
        return;
    }
    NSData *utf8 = [raw dataUsingEncoding:NSUTF8StringEncoding];
    size_t cap = MAX(utf8.length * 4 + 4096, (size_t)65536);
    uint8_t *buf = (uint8_t *)calloc(1, cap);
    if (!buf) {
        return;
    }
    uint32_t outLen = specular_cb_scrub_clipboard((const uint8_t *)utf8.bytes, utf8.length, buf, cap);
    NSString *cleaned = nil;
    if (outLen > 0 && outLen <= cap) {
        cleaned = [[NSString alloc] initWithBytes:buf length:outLen encoding:NSUTF8StringEncoding];
    }
    free(buf);
    if (cleaned.length > 0) {
        BOOL changed = ![cleaned isEqualToString:raw];
        [pb clearContents];
        [pb setString:cleaned forType:NSPasteboardTypeString];
        _clipboardFeedback = changed ? @"Cleaned ✓" : @"Already Clean";
    } else {
        _clipboardFeedback = @"No Change";
    }
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    [self refreshHUDInPlace];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) {
            s->_clipboardFeedback = nil;
            [s refreshHUDInPlace];
        }
    });
}

// ============================================================================
// Interactive Capillary Forge Action Fan & Model X-Ray Card
// ============================================================================

- (NSArray<NSDictionary<NSString *, NSString *> *> *)forgeOpsForPath:(NSString *)path {
    NSString *ext = path.pathExtension.lowercaseString;
    if ([@[@"png", @"jpg", @"jpeg", @"heic", @"webp", @"tiff"] containsObject:ext]) {
        return @[
            @{@"op": @"cutout",        @"label": @"Cutout BG"},
            @{@"op": @"privacy-faces", @"label": @"Blur Faces"},
            @{@"op": @"ocr",           @"label": @"Extract OCR"},
            @{@"op": @"scale-half",    @"label": @"Scale 50%"},
            @{@"op": @"sha256",        @"label": @"SHA-256"}
        ];
    }
    if ([@[@"mov", @"mp4", @"m4v"] containsObject:ext]) {
        return @[
            @{@"op": @"compress-10mb", @"label": @"Compress MB"},
            @{@"op": @"gif-15fps",     @"label": @"GIF 15 fps"},
            @{@"op": @"strip-audio",   @"label": @"Strip Audio"},
            @{@"op": @"speed-2x",      @"label": @"Speed 2×"},
            @{@"op": @"extract-m4a",   @"label": @"Extract M4A"},
            @{@"op": @"sha256",        @"label": @"SHA-256"}
        ];
    }
    if ([ext isEqualToString:@"pdf"]) {
        return @[
            @{@"op": @"burn-pii",     @"label": @"Burn PII"},
            @{@"op": @"stamp-sign",   @"label": @"Stamp Sign…"},
            @{@"op": @"compact-pdf",  @"label": @"Compact PDF"},
            @{@"op": @"extract-text", @"label": @"Extract Text"},
            @{@"op": @"encrypt-aes",  @"label": @"Encrypt AES"},
            @{@"op": @"sha256",       @"label": @"SHA-256"}
        ];
    }
    if ([@[@"gguf", @"safetensors", @"mlpackage", @"mlmodelc"] containsObject:ext]) {
        return @[
            @{@"op": @"inspect-weights", @"label": @"Model X-Ray"},
            @{@"op": @"sha256",          @"label": @"SHA-256"}
        ];
    }
    if ([ext isEqualToString:@"json"]) {
        return @[
            @{@"op": @"format-json", @"label": @"Format JSON"},
            @{@"op": @"sha256",      @"label": @"SHA-256"}
        ];
    }
    return @[
        @{@"op": @"sha256", @"label": @"SHA-256"}
    ];
}

- (void)openForgePicker:(id)sender {
    (void)sender;
    [_hudPanel orderOut:nil];
    [self stopSparklineUpdates];
    [NSApp activateIgnoringOtherApps:YES];
    NSOpenPanel *op = [NSOpenPanel openPanel];
    op.canChooseFiles = YES;
    op.canChooseDirectories = YES; // Allows selecting CoreML .mlpackage / .mlmodelc bundles
    op.prompt = @"Open Forge Fan";
    if ([op runModal] == NSModalResponseOK && op.URL.path.length > 0) {
        [self openForgeFanForPath:op.URL.path];
    }
}

- (void)openForgeFanForPath:(NSString *)path {
    _forgeTargetPath = [path copy];
    NSArray<NSDictionary<NSString *, NSString *> *> *ops = [self forgeOpsForPath:path];
    BOOL isVideo = [@[@"mov", @"mp4", @"m4v"] containsObject:path.pathExtension.lowercaseString];

    CGFloat w = 480.0;
    CGFloat rows = ceil((double)ops.count / 3.0);
    CGFloat h = 112.0 + rows * 40.0 + (isVideo ? 36.0 : 0.0);
    NSRect r = SpecularNotchSafeMenuAnchorRect([NSScreen mainScreen], w, h);
    if (!_forgePanel) {
        _forgePanel = SpecularMakeHUDPanel(r);
        _forgePanel.movableByWindowBackground = YES;
    } else {
        [_forgePanel setFrame:r display:NO];
    }

    BOOL dark = (_materialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(_materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    NSColor *subtleFill = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.14 : 0.07)];

    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, w, h)
             material:_materialId
                 dark:dark];
    cluster.cellPt = 2.5;
    cluster.blendK = 22.0;
    double boxes[10] = {
        w * 0.5, h - 18.0, 48.0, 10.0, 9.0,
        w * 0.5, (h - 26.0) * 0.5, w * 0.5 - 12.0, (h - 38.0) * 0.5, 24.0
    };
    double links[6] = {w * 0.5, h - 22.0, 12.0, w * 0.5, h - 42.0, 16.0};
    [cluster setStaticBoxes:boxes count:2 links:links linkCount:1];

    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(28, h - 62, w - 108, 22),
        [NSString stringWithFormat:@"Forge · %@", path.lastPathComponent],
        SpecularHeadingFont(14.0, NSFontWeightBold, tok.mono_headers != 0),
        fg, NSTextAlignmentLeft
    )];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(w - 76, h - 62, 50, 24), @"Close", NO, subtleFill, fg, 11.0,
        self, @selector(closeForgePanel:), 0
    )];

    CGFloat topY = h - 104.0;
    if (isVideo) {
        [cluster.bodyView addSubview:SpecularText(
            NSMakeRect(28, topY + 6, 98, 18),
            @"Target Size:",
            [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
            [fg colorWithAlphaComponent:0.80], NSTextAlignmentLeft
        )];
        NSArray<NSNumber *> *targets = @[@5, @10, @25];
        for (NSUInteger i = 0; i < targets.count; i++) {
            uint32_t mb = targets[i].unsignedIntValue;
            BOOL sel = (_videoTargetMB == mb);
            NSButton *tp = SpecularButtonPill(
                NSMakeRect(126 + i * 74.0, topY + 2, 66, 24),
                [NSString stringWithFormat:@"%u MB", mb],
                sel, (sel ? nil : subtleFill), (sel ? [NSColor whiteColor] : fg),
                11.0, self, @selector(selectVideoTargetMB:), (NSInteger)mb
            );
            [cluster.bodyView addSubview:tp];
        }
        topY -= 36.0;
    }

    for (NSUInteger i = 0; i < ops.count; i++) {
        NSUInteger col = i % 3;
        NSUInteger row = i / 3;
        CGFloat bx = 28.0 + col * 144.0;
        CGFloat by = topY - row * 40.0;
        NSDictionary<NSString *, NSString *> *spec = ops[i];
        NSButton *btn = SpecularButtonPill(
            NSMakeRect(bx, by, 136, 32),
            spec[@"label"], NO, subtleFill, fg, 11.5,
            self, @selector(invokeForgeOperation:), (NSInteger)i
        );
        btn.identifier = spec[@"op"];
        [cluster.bodyView addSubview:btn];
    }

    _forgePanel.contentView = cluster;
    [_forgePanel orderFrontRegardless];
    SpecularTriggerPinchHaptic(_hapticsEnabled);
}

- (void)closeForgePanel:(id)sender {
    (void)sender;
    [_forgePanel orderOut:nil];
}

- (void)selectVideoTargetMB:(NSButton *)sender {
    _videoTargetMB = (uint32_t)sender.tag;
    SpecularTriggerPinchHaptic(_hapticsEnabled);
    if (_forgeTargetPath.length > 0) {
        [self openForgeFanForPath:_forgeTargetPath];
    }
}

- (void)invokeForgeOperation:(NSButton *)sender {
    NSString *op = sender.identifier ?: @"";
    NSString *inPath = _forgeTargetPath;
    if (op.length == 0 || inPath.length == 0) {
        return;
    }
    if ([op isEqualToString:@"stamp-sign"]) {
        [self presentSignaturePadForPDF:inPath];
        return;
    }
    [_forgePanel orderOut:nil];
    [self executeForgeOperation:op onPath:inPath signaturePath:nil];
}

- (void)presentSignaturePadForPDF:(NSString *)pdfPath {
    _forgeTargetPath = [pdfPath copy];
    CGFloat w = 420.0;
    CGFloat h = 230.0;
    NSRect r = SpecularNotchSafeMenuAnchorRect([NSScreen mainScreen], w, h);
    if (!_signPanel) {
        _signPanel = SpecularMakeHUDPanel(r);
        _signPanel.movableByWindowBackground = YES;
    } else {
        [_signPanel setFrame:r display:NO];
    }
    BOOL dark = (_materialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(_materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, w, h)
             material:_materialId
                 dark:dark];
    double box[5] = {w * 0.5, h * 0.5, w * 0.5 - 10.0, h * 0.5 - 10.0, 24.0};
    [cluster setStaticBoxes:box count:1 links:NULL linkCount:0];

    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(24, h - 42, w - 48, 20),
        @"Draw Ink Signature · Stamp PDF",
        SpecularHeadingFont(13.0, NSFontWeightBold, tok.mono_headers != 0),
        fg, NSTextAlignmentLeft
    )];
    _signaturePad = [[SpecularSignaturePadView alloc] initWithFrame:NSMakeRect(24, 58, w - 48, 120)];
    [cluster.bodyView addSubview:_signaturePad];

    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(24, 18, 86, 28), @"Clear", NO, nil, fg, 11.0, self, @selector(clearSignaturePad:), 0
    )];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(w - 198, 18, 82, 28), @"Cancel", NO, nil, fg, 11.0, self, @selector(cancelSignaturePad:), 0
    )];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(w - 108, 18, 84, 28), @"Stamp PDF", YES, nil, [NSColor whiteColor], 11.0,
        self, @selector(confirmSignatureStamp:), 0
    )];
    _signPanel.contentView = cluster;
    [_signPanel orderFrontRegardless];
}

- (void)clearSignaturePad:(id)sender {
    (void)sender;
    [_signaturePad clearInk];
}

- (void)cancelSignaturePad:(id)sender {
    (void)sender;
    [_signPanel orderOut:nil];
}

- (void)confirmSignatureStamp:(id)sender {
    (void)sender;
    NSString *sigTmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"specular-sig-%d.png", getpid()]];
    if (_signaturePad.hasInk) {
        [_signaturePad exportPNGToPath:sigTmp];
    }
    [_signPanel orderOut:nil];
    [_forgePanel orderOut:nil];
    [self executeForgeOperation:@"stamp-sign" onPath:_forgeTargetPath signaturePath:sigTmp];
}

- (void)executeForgeOperation:(NSString *)op onPath:(NSString *)inPath signaturePath:(NSString *)sigPath {
    NSString *dir = [inPath stringByDeletingLastPathComponent];
    NSString *stem = [inPath.lastPathComponent stringByDeletingPathExtension];
    NSString *outFile = @"";
    NSArray<NSString *> *args = nil;
    BOOL isLocalScaleHalf = NO;

    if ([op isEqualToString:@"cutout"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:@"-cutout"], @"png");
        args = @[@"--worker", @"cutout", inPath, outFile];
    } else if ([op isEqualToString:@"privacy-faces"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:@"-faces"], @"png");
        args = @[@"--worker", @"privacy-faces", inPath, outFile];
    } else if ([op isEqualToString:@"scale-half"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:@"-50pct"], @"png");
        isLocalScaleHalf = YES;
    } else if ([op isEqualToString:@"ocr"]) {
        args = @[@"--worker", @"ocr", inPath];
    } else if ([op isEqualToString:@"burn-pii"] || [op isEqualToString:@"compact-pdf"] ||
               [op isEqualToString:@"encrypt-aes"] || [op isEqualToString:@"stamp-sign"]) {
        NSString *suffix = [op isEqualToString:@"burn-pii"] ? @"-redacted" :
                           [op isEqualToString:@"compact-pdf"] ? @"-compact" :
                           [op isEqualToString:@"encrypt-aes"] ? @"-vault" : @"-signed";
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:suffix], @"pdf");
        if (sigPath.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:sigPath]) {
            args = @[@"--worker", @"pdf-op", op, inPath, outFile, sigPath];
        } else {
            args = @[@"--worker", @"pdf-op", op, inPath, outFile];
        }
    } else if ([op isEqualToString:@"extract-text"]) {
        args = @[@"--worker", @"pdf-op", @"extract-text", inPath];
    } else if ([op isEqualToString:@"gif-15fps"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, stem, @"gif");
        args = @[@"--worker", @"video-op", @"gif-15fps", inPath, outFile];
    } else if ([op isEqualToString:@"extract-m4a"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, stem, @"m4a");
        args = @[@"--worker", @"video-op", @"extract-m4a", inPath, outFile];
    } else if ([op isEqualToString:@"strip-audio"] || [op isEqualToString:@"speed-2x"] || [op isEqualToString:@"compress-10mb"]) {
        NSString *suffix = [op isEqualToString:@"strip-audio"] ? @"-muted" :
                           [op isEqualToString:@"speed-2x"] ? @"-2x" :
                           [NSString stringWithFormat:@"-%umb", _videoTargetMB];
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:suffix], @"mp4");
        if ([op isEqualToString:@"compress-10mb"]) {
            args = @[@"--worker", @"video-op", op, inPath, outFile,
                     [NSString stringWithFormat:@"%u", _videoTargetMB]];
        } else {
            args = @[@"--worker", @"video-op", op, inPath, outFile];
        }
    } else if ([op isEqualToString:@"format-json"]) {
        outFile = SpecularCollisionSafeOutputPath(dir, [stem stringByAppendingString:@"-pretty"], @"json");
        args = @[@"--worker", @"format-json", inPath, outFile];
    } else if ([op isEqualToString:@"inspect-weights"]) {
        args = @[@"--worker", @"inspect-weights", inPath];
    } else {
        args = @[@"--worker", @"sha256", inPath];
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = NO;
        NSString *outputJson = @"";
        if (isLocalScaleHalf) {
            ok = SpecularScaleImageHalf(inPath, outFile);
        } else {
            int rc = -1;
            outputJson = SpecularRunCLIAndCapture(args, &rc);
            ok = (rc == 0);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (outFile.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:outFile]) {
                SpecularPresentUndoDroplet(op, inPath, outFile, self->_materialId);
                SpecularTriggerPinchHaptic(self->_hapticsEnabled);
                [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:outFile]]];
                return;
            }
            if (outputJson.length > 0) {
                if ([op isEqualToString:@"inspect-weights"]) {
                    [self showModelXRayCardForJson:outputJson path:inPath];
                } else {
                    [self showGlassResultCardWithTitle:op body:outputJson];
                }
            } else if (!ok) {
                [self showGlassResultCardWithTitle:@"Operation Failed" body:[NSString stringWithFormat:@"%@ did not produce output.", op]];
            }
        });
    });
}

- (void)showModelXRayCardForJson:(NSString *)jsonStr path:(NSString *)path {
    NSData *d = [jsonStr dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if (![obj isKindOfClass:[NSDictionary class]] || ![obj[@"ok"] boolValue]) {
        [self showGlassResultCardWithTitle:@"Model X-Ray" body:jsonStr];
        return;
    }
    NSString *fmt = obj[@"format"] ?: @"Unknown";
    NSString *arch = obj[@"architecture"] ?: (obj[@"manifest"] ?: @"n/a");
    NSString *dtype = obj[@"dominant_dtype"] ?: @"—";
    uint64_t tensors = [obj[@"tensors"] unsignedLongLongValue];
    uint64_t ctxLen = [obj[@"context_length"] unsignedLongLongValue];
    uint64_t fileBytes = [obj[@"file_bytes"] unsignedLongLongValue];
    uint64_t ramEst = [obj[@"ram_estimate_bytes"] unsignedLongLongValue];
    uint64_t freeRam = SpecularAvailableUnifiedMemoryBytes();

    NSString *fitBadge = @"Unknown RAM";
    if (ramEst > 0 && freeRam > 0) {
        if (ramEst < (uint64_t)(freeRam * 0.72)) {
            fitBadge = @"Fits Comfortably";
        } else if (ramEst <= freeRam) {
            fitBadge = @"Tight Fit";
        } else {
            fitBadge = @"Exceeds Free RAM";
        }
    }

    NSMutableString *body = [NSMutableString string];
    [body appendFormat:@"File: %@\n", path.lastPathComponent];
    [body appendFormat:@"Format: %@    Arch / Manifest: %@\n", fmt, arch];
    [body appendFormat:@"Tensors: %llu    Dominant Dtype: %@\n", (unsigned long long)tensors, dtype];
    if (ctxLen > 0) {
        [body appendFormat:@"Context Length: %llu tokens\n", (unsigned long long)ctxLen];
    }
    if (fileBytes > 0) {
        [body appendFormat:@"On-Disk: %@    Est. Unified RAM: %@\n", SpecularFormatBytes(fileBytes), SpecularFormatBytes(ramEst)];
    }
    [body appendFormat:@"Available Unified RAM: %@  →  [%@]", SpecularFormatBytes(freeRam), fitBadge];

    [self showGlassResultCardWithTitle:@"Deep Model X-Ray" body:body];
}

- (void)showGlassResultCardWithTitle:(NSString *)title body:(NSString *)body {
    _lastResultText = [body copy];
    CGFloat w = 480.0;
    CGFloat h = 236.0;
    NSRect r = SpecularNotchSafeMenuAnchorRect([NSScreen mainScreen], w, h);
    if (!_resultPanel) {
        _resultPanel = SpecularMakeHUDPanel(r);
        _resultPanel.movableByWindowBackground = YES;
    } else {
        [_resultPanel setFrame:r display:NO];
    }
    BOOL dark = (_materialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(_materialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, w, h)
             material:_materialId
                 dark:dark];
    double box[5] = {w * 0.5, h * 0.5, w * 0.5 - 10.0, h * 0.5 - 10.0, 24.0};
    [cluster setStaticBoxes:box count:1 links:NULL linkCount:0];

    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(28, h - 46, w - 120, 22),
        title,
        SpecularHeadingFont(14.5, NSFontWeightBold, tok.mono_headers != 0),
        fg, NSTextAlignmentLeft
    )];
    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(w - 92, h - 46, 64, 24), @"Done", NO, nil, fg, 11.0,
        self, @selector(closeResultPanel:), 0
    )];

    NSTextField *bodyField = SpecularText(
        NSMakeRect(28, 60, w - 56, h - 118),
        body,
        [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular],
        fg, NSTextAlignmentLeft
    );
    bodyField.maximumNumberOfLines = 12;
    bodyField.lineBreakMode = NSLineBreakByWordWrapping;
    [cluster.bodyView addSubview:bodyField];

    [cluster.bodyView addSubview:SpecularButtonPill(
        NSMakeRect(28, 20, 112, 28), @"Copy Output", YES, nil, [NSColor whiteColor], 11.0,
        self, @selector(copyLastResult:), 0
    )];

    _resultPanel.contentView = cluster;
    [_resultPanel orderFrontRegardless];
    SpecularTriggerPinchHaptic(_hapticsEnabled);
}

- (void)copyLastResult:(id)sender {
    (void)sender;
    if (_lastResultText.length > 0) {
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        [pb setString:_lastResultText forType:NSPasteboardTypeString];
    }
    SpecularTriggerPinchHaptic(_hapticsEnabled);
}

- (void)closeResultPanel:(id)sender {
    (void)sender;
    [_resultPanel orderOut:nil];
}

// ============================================================================
// Standard Stage & Quit Actions
// ============================================================================

- (void)tileGoldenPair:(id)sender {
    (void)sender;
    [_hudPanel orderOut:nil];
    [self stopSparklineUpdates];
    SpecularTileTopologyNow(2, _materialId);
}

- (void)quitApp:(id)sender {
    (void)sender;
    [self stopSparklineUpdates];
    [NSApp terminate:nil];
}

@end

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
