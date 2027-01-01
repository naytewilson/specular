#import "specular_shared.h"

// ============================================================================
// Magnetic Window Stage, Draggable Seam Grip & Multi-Display Profiles
// ============================================================================

static const CGFloat kSeamGripWidthPt = 16.0;
static const double kSnapReleaseGapPt = 112.0;
static const double kTileGutterPt = 16.0;

// ============================================================================
// Internal Coordinate & AX Helpers
// ============================================================================

static CGFloat SpecularPrimaryScreenTopY(void) {
    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count > 0) {
        return NSMaxY(screens.firstObject.frame);
    }
    NSScreen *mainScr = [NSScreen mainScreen];
    return mainScr ? NSMaxY(mainScr.frame) : 0.0;
}

static CGRect SpecularAXStageFromVisibleFrame(NSRect vf) {
    CGFloat topY = SpecularPrimaryScreenTopY();
    double qTop = topY - NSMaxY(vf) + kTileGutterPt;
    double sx = vf.origin.x + kTileGutterPt;
    double sw = fmax(128.0, vf.size.width - (kTileGutterPt * 2.0));
    double sh = fmax(128.0, vf.size.height - (kTileGutterPt * 2.0));
    return CGRectMake(sx, qTop, sw, sh);
}

static NSRect SpecularAppKitRectFromAX(CGRect r) {
    CGFloat topY = SpecularPrimaryScreenTopY();
    CGFloat y = topY - (r.origin.y + r.size.height);
    return NSMakeRect(r.origin.x, y, r.size.width, r.size.height);
}

static NSScreen *SpecularScreenForAXRect(CGRect r) {
    NSRect appKitRect = SpecularAppKitRectFromAX(r);
    NSPoint center = NSMakePoint(NSMidX(appKitRect), NSMidY(appKitRect));
    for (NSScreen *scr in [NSScreen screens]) {
        if (NSPointInRect(center, scr.frame)) {
            return scr;
        }
    }
    return [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
}

static double SpecularRectGapDistance(CGRect a, CGRect b) {
    double dx = fmax(fmax(a.origin.x - (b.origin.x + b.size.width),
                          b.origin.x - (a.origin.x + a.size.width)), 0.0);
    double dy = fmax(fmax(a.origin.y - (b.origin.y + b.size.height),
                          b.origin.y - (a.origin.y + a.size.height)), 0.0);
    return hypot(dx, dy);
}

static BOOL SpecularAXCopyFrame(AXUIElementRef win, CGRect *outFrame) {
    if (!win || !outFrame) {
        return NO;
    }
    CFTypeRef posVal = NULL;
    CFTypeRef sizeVal = NULL;
    if (AXUIElementCopyAttributeValue(win, kAXPositionAttribute, &posVal) != kAXErrorSuccess || !posVal) {
        if (posVal) CFRelease(posVal);
        return NO;
    }
    if (AXUIElementCopyAttributeValue(win, kAXSizeAttribute, &sizeVal) != kAXErrorSuccess || !sizeVal) {
        CFRelease(posVal);
        if (sizeVal) CFRelease(sizeVal);
        return NO;
    }
    CGPoint pt = CGPointZero;
    CGSize sz = CGSizeZero;
    BOOL okPos = AXValueGetValue((AXValueRef)posVal, kAXValueTypeCGPoint, &pt);
    BOOL okSize = AXValueGetValue((AXValueRef)sizeVal, kAXValueTypeCGSize, &sz);
    CFRelease(posVal);
    CFRelease(sizeVal);
    if (!okPos || !okSize) {
        return NO;
    }
    *outFrame = CGRectMake(pt.x, pt.y, sz.width, sz.height);
    return YES;
}

static BOOL SpecularAXSetFrame(AXUIElementRef win, CGRect frame) {
    if (!win) {
        return NO;
    }
    CGPoint pt = frame.origin;
    CGSize sz = frame.size;
    AXValueRef pv = AXValueCreate(kAXValueTypeCGPoint, &pt);
    AXValueRef sv = AXValueCreate(kAXValueTypeCGSize, &sz);
    AXError ep = pv ? AXUIElementSetAttributeValue(win, kAXPositionAttribute, pv) : kAXErrorFailure;
    AXError es = sv ? AXUIElementSetAttributeValue(win, kAXSizeAttribute, sv) : kAXErrorFailure;
    if (pv) CFRelease(pv);
    if (sv) CFRelease(sv);
    return (ep == kAXErrorSuccess || es == kAXErrorSuccess);
}

static BOOL SpecularAXCopyMinimized(AXUIElementRef win, BOOL *outMin, AXError *outErr) {
    if (!win || !outMin) {
        if (outErr) *outErr = kAXErrorInvalidUIElement;
        return NO;
    }
    CFTypeRef val = NULL;
    AXError err = AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute, &val);
    if (outErr) *outErr = err;
    if (err != kAXErrorSuccess || !val) {
        if (val) CFRelease(val);
        return NO;
    }
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
        *outMin = CFBooleanGetValue((CFBooleanRef)val);
        CFRelease(val);
        return YES;
    }
    CFRelease(val);
    return NO;
}

static void SpecularAXSetMinimized(AXUIElementRef win, BOOL minimized) {
    if (!win) {
        return;
    }
    AXUIElementSetAttributeValue(win, kAXMinimizedAttribute, minimized ? kCFBooleanTrue : kCFBooleanFalse);
}

static AXUIElementRef SpecularAXCopyFocusedWindow(pid_t pid) {
    if (pid <= 0) {
        return NULL;
    }
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (!app) {
        return NULL;
    }
    CFTypeRef win = NULL;
    AXError err = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &win);
    CFRelease(app);
    if (err == kAXErrorSuccess && win) {
        return (AXUIElementRef)win;
    }
    if (win) {
        CFRelease(win);
    }
    return NULL;
}

static NSArray<NSDictionary *> *SpecularListStandardWindows(NSUInteger maxCount) {
    CFArrayRef wl = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seenPids = [NSMutableSet set];
    pid_t me = getpid();
    if (!wl) {
        return results;
    }
    for (NSDictionary *w in (__bridge_transfer NSArray *)wl) {
        if ([w[(id)kCGWindowLayer] intValue] != 0) {
            continue;
        }
        pid_t pid = (pid_t)[w[(id)kCGWindowOwnerPID] intValue];
        if (pid <= 0 || pid == me || [seenPids containsObject:@(pid)]) {
            continue;
        }
        NSDictionary *boundsDict = w[(id)kCGWindowBounds];
        CGRect rect = CGRectZero;
        if (!boundsDict || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)boundsDict, &rect)) {
            continue;
        }
        if (rect.size.width < 120.0 || rect.size.height < 80.0) {
            continue;
        }
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        NSString *bundleId = app.bundleIdentifier ?: @"";
        [seenPids addObject:@(pid)];
        [results addObject:@{
            @"pid": @(pid),
            @"bounds": [NSValue valueWithRect:NSRectFromCGRect(rect)],
            @"bundleId": bundleId
        }];
        if (maxCount > 0 && results.count >= maxCount) {
            break;
        }
    }
    return results;
}

static NSString *SpecularExecutablePath(void) {
    return [[NSBundle mainBundle] executablePath] ?: [NSProcessInfo processInfo].arguments.firstObject;
}

static NSString *SpecularSanitizeProfileId(NSString *title) {
    if (title.length == 0) {
        return @"stage-profile";
    }
    NSMutableString *out = [NSMutableString string];
    NSString *lower = title.lowercaseString;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"];
    for (NSUInteger i = 0; i < lower.length; i++) {
        unichar c = [lower characterAtIndex:i];
        if ([allowed characterIsMember:c]) {
            [out appendFormat:@"%C", c];
        } else if (c == ' ' || c == '_') {
            if (out.length > 0 && [out characterAtIndex:out.length - 1] != '-') {
                [out appendString:@"-"];
            }
        }
    }
    while (out.length > 0 && [out characterAtIndex:out.length - 1] == '-') {
        [out deleteCharactersInRange:NSMakeRange(out.length - 1, 1)];
    }
    return out.length > 0 ? out : @"stage-profile";
}

// ============================================================================
// Joined Window Pair State
// ============================================================================

@interface SpecularJoinedPair : NSObject
@property (nonatomic, assign) pid_t leftPid;
@property (nonatomic, assign) pid_t rightPid;
@property (nonatomic, assign) AXUIElementRef leftWin;
@property (nonatomic, assign) AXUIElementRef rightWin;
@property (nonatomic, assign) BOOL leftMinimized;
@property (nonatomic, assign) BOOL rightMinimized;
@property (nonatomic, assign) double weightLeft;
@property (nonatomic, assign) double weightRight;
@property (nonatomic, assign) CGRect stageRect;
@property (nonatomic, assign) uint32_t materialId;
@end

@implementation SpecularJoinedPair
- (void)dealloc {
    if (_leftWin) {
        CFRelease(_leftWin);
        _leftWin = NULL;
    }
    if (_rightWin) {
        CFRelease(_rightWin);
        _rightWin = NULL;
    }
}
@end

// ============================================================================
// Module-Scoped State
// ============================================================================

static __weak SpecularDaemonDelegate *g_stageDelegate = nil;
static NSString *g_stageDataDir = nil;
static NSString *g_lastProfileId = nil;
static id g_dragMonitor = nil;
static id g_screenObserver = nil;
static SpecularJoinedPair *g_joinedPair = nil;
static SpecularHUDPanel *g_gripPanel = nil;
static NSTimer *g_minimizeTimer = nil;
static uint64_t g_seamAnimToken = 0;

static BOOL g_dragActive = NO;
static pid_t g_draggedPid = 0;
static AXUIElementRef g_draggedWin = NULL;
static CGRect g_dragStartMovingFrame;

static void SpecularClearDragTracking(void) {
    g_dragActive = NO;
    g_draggedPid = 0;
    if (g_draggedWin) {
        CFRelease(g_draggedWin);
        g_draggedWin = NULL;
    }
    g_dragStartMovingFrame = CGRectZero;
}

static void SpecularHideSeamGrip(void) {
    if (g_gripPanel) {
        [g_gripPanel orderOut:nil];
    }
}

static void SpecularStopMinimizeTimer(void) {
    if (g_minimizeTimer) {
        [g_minimizeTimer invalidate];
        g_minimizeTimer = nil;
    }
}

static void SpecularUnjoinActivePair(void) {
    SpecularStopMinimizeTimer();
    SpecularHideSeamGrip();
    g_joinedPair = nil;
}

// ============================================================================
// Seam Liquid-Glass Overlay (120 Hz, 380 ms flash or capillary neck pull)
// ============================================================================

static void SpecularFlashSeamOverlay(NSRect seamRect,
                                     uint32_t materialId,
                                     double gapPt,
                                     BOOL isPullApart,
                                     BOOL horizontalSplit) {
    SpecularDaemonDelegate *del = g_stageDelegate;
    if (!del || seamRect.size.width < 8.0 || seamRect.size.height < 8.0) {
        return;
    }
    if (!del.seamPanel) {
        del.seamPanel = SpecularMakeHUDPanel(seamRect);
        del.seamPanel.ignoresMouseEvents = YES;
    } else {
        if ([del.seamPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
            [(SpecularFluidClusterView *)del.seamPanel.contentView stopDisplayLink];
        }
        [del.seamPanel setFrame:seamRect display:NO];
    }

    double neckVals[3] = {14.0, 12.0, 18.0};
    uint32_t connected = specular_cb_capillary_neck(
        fmax(0.0, gapPt), kSnapReleaseGapPt, 14.0, 12.0, 20.0, neckVals, 3
    );
    double neckRadius = (connected != 0) ? fmax(2.0, neckVals[0]) : 0.0;
    double blendK = (connected != 0 && neckVals[2] > 2.0) ? neckVals[2] : 18.0;

    SpecularFluidClusterView *seamView = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, seamRect.size.width, seamRect.size.height)
             material:materialId
                 dark:(materialId != 3)];
    seamView.cellPt = 3.0;
    seamView.blendK = blendK;

    double initOsc[5] = {isPullApart ? 0.85 : 1.0, 0.0, isPullApart ? 0.0 : 0.0, 320.0, 26.0};
    CGFloat w = seamRect.size.width;
    CGFloat h = seamRect.size.height;
    [seamView startSpringOscillators:initOsc count:1 builder:^(const double *oscValues, size_t oscCount,
                                                               double *boxesOut, size_t *boxCount,
                                                               double *linksOut, size_t *linkCount) {
        double p = (oscCount > 0) ? fmax(0.0, oscValues[0]) : 0.0;
        if (horizontalSplit) {
            double spread = 12.0 + (1.0 - p) * 16.0;
            double r = isPullApart ? fmax(0.0, neckRadius * p) : fmax(2.0, neckRadius * p);
            double boxes[10] = {
                w * 0.5, h * 0.5 - spread, w * 0.42, 8.0, 8.0,
                w * 0.5, h * 0.5 + spread, w * 0.42, 8.0, 8.0
            };
            double links[12] = {
                w * 0.32, h * 0.5 - spread, r, w * 0.32, h * 0.5 + spread, r,
                w * 0.68, h * 0.5 - spread, r, w * 0.68, h * 0.5 + spread, r
            };
            memcpy(boxesOut, boxes, sizeof(boxes));
            *boxCount = 2;
            memcpy(linksOut, links, sizeof(links));
            *linkCount = (p > 0.12 && r > 0.5) ? 2 : 0;
        } else {
            double spread = 14.0 + (1.0 - p) * 16.0;
            double r = isPullApart ? fmax(0.0, neckRadius * p) : fmax(2.0, neckRadius * p);
            double boxes[10] = {
                w * 0.5 - spread, h * 0.5, 8.0, h * 0.42, 8.0,
                w * 0.5 + spread, h * 0.5, 8.0, h * 0.42, 8.0
            };
            double links[12] = {
                w * 0.5 - spread, h * 0.32, r, w * 0.5 + spread, h * 0.32, r,
                w * 0.5 - spread, h * 0.68, r, w * 0.5 + spread, h * 0.68, r
            };
            memcpy(boxesOut, boxes, sizeof(boxes));
            *boxCount = 2;
            memcpy(linksOut, links, sizeof(links));
            *linkCount = (p > 0.12 && r > 0.5) ? 2 : 0;
        }
    }];

    del.seamPanel.contentView = seamView;
    [del.seamPanel orderFrontRegardless];
    uint64_t myToken = ++g_seamAnimToken;
    __weak SpecularDaemonDelegate *weakDel = del;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 380 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (myToken != g_seamAnimToken) {
            return;
        }
        __strong SpecularDaemonDelegate *s = weakDel;
        if (s && s.seamPanel) {
            if ([s.seamPanel.contentView isKindOfClass:[SpecularFluidClusterView class]]) {
                [(SpecularFluidClusterView *)s.seamPanel.contentView stopDisplayLink];
            }
            [s.seamPanel orderOut:nil];
        }
    });
}

// ============================================================================
// Draggable 16 pt Translucent Seam Grip Handle
// ============================================================================

@interface SpecularSeamGripView : NSView
@property (nonatomic, assign) double startScreenX;
@property (nonatomic, assign) double startWeightLeft;
@property (nonatomic, assign) double startWeightRight;
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, assign) BOOL hovering;
@end

static void SpecularPositionGripForFrames(CGRect leftAX, CGRect rightAX) {
    if (!g_joinedPair || !g_gripPanel) {
        return;
    }
    CGFloat gutterMidX = (CGRectGetMaxX(leftAX) + CGRectGetMinX(rightAX)) * 0.5;
    CGFloat topY = fmax(leftAX.origin.y, rightAX.origin.y);
    CGFloat botY = fmin(CGRectGetMaxY(leftAX), CGRectGetMaxY(rightAX));
    CGFloat sharedH = fmax(120.0, botY - topY);
    CGRect gripAX = CGRectMake(gutterMidX - (kSeamGripWidthPt * 0.5), topY, kSeamGripWidthPt, sharedH);
    NSRect gripAppKit = SpecularAppKitRectFromAX(gripAX);
    [g_gripPanel setFrame:gripAppKit display:YES];
    if (!g_gripPanel.isVisible) {
        [g_gripPanel orderFrontRegardless];
    }
}

@implementation SpecularSeamGripView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        NSTrackingArea *area = [[NSTrackingArea alloc]
            initWithRect:NSZeroRect
                 options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                   owner:self
                userInfo:nil];
        [self addTrackingArea:area];
    }
    return self;
}

- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:[NSCursor resizeLeftRightCursor]];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    _hovering = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    _hovering = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    SpecularJoinedPair *pair = g_joinedPair;
    if (!pair) {
        return;
    }
    _dragging = YES;
    _startScreenX = [NSEvent mouseLocation].x;
    _startWeightLeft = pair.weightLeft;
    _startWeightRight = pair.weightRight;
    [self setNeedsDisplay:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    (void)event;
    SpecularJoinedPair *pair = g_joinedPair;
    if (!_dragging || !pair || !AXIsProcessTrusted()) {
        return;
    }
    double curX = [NSEvent mouseLocation].x;
    double stageW = fmax(240.0, pair.stageRect.size.width);
    double delta = (curX - _startScreenX) / stageW;

    double sd[5] = {
        pair.stageRect.origin.x,
        pair.stageRect.origin.y,
        pair.stageRect.size.width,
        pair.stageRect.size.height,
        delta
    };
    double wIn[2] = {_startWeightLeft, _startWeightRight};
    double wOut[2] = {0.5, 0.5};
    double fOut[8] = {0};
    if (specular_cb_compute_tiles(sd, 5, 0, 0, wIn, 2, 2, wOut, 2, fOut, 8) == 2) {
        CGRect lf = CGRectMake(fOut[0], fOut[1], fOut[2], fOut[3]);
        CGRect rf = CGRectMake(fOut[4], fOut[5], fOut[6], fOut[7]);
        SpecularAXSetFrame(pair.leftWin, lf);
        SpecularAXSetFrame(pair.rightWin, rf);
        pair.weightLeft = wOut[0];
        pair.weightRight = wOut[1];
        SpecularPositionGripForFrames(lf, rf);
    }
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    if (_dragging) {
        _dragging = NO;
        SpecularTriggerPinchHaptic(YES);
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat pillW = _dragging ? 6.0 : (_hovering ? 5.0 : 4.0);
    CGFloat pillH = fmin(64.0, fmax(28.0, h * 0.25));
    NSRect pill = NSMakeRect((w - pillW) * 0.5, (h - pillH) * 0.5, pillW, pillH);

    // Subtle full-height translucent gutter rail when hovered or dragged
    if (_hovering || _dragging) {
        [[NSColor colorWithWhite:1.0 alpha:(_dragging ? 0.14 : 0.08)] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1.0, 4.0) xRadius:7.0 yRadius:7.0] fill];
    }

    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:pillW * 0.5 yRadius:pillW * 0.5];
    [[NSColor colorWithWhite:1.0 alpha:(_dragging ? 0.85 : (_hovering ? 0.65 : 0.36))] setFill];
    [path fill];
    [[NSColor colorWithWhite:0.0 alpha:0.22] setStroke];
    [path setLineWidth:0.75];
    [path stroke];
}

@end

static void SpecularEnsureGripPanel(CGRect leftAX, CGRect rightAX) {
    if (!g_gripPanel) {
        NSRect initial = NSMakeRect(0, 0, kSeamGripWidthPt, 160.0);
        g_gripPanel = SpecularMakeHUDPanel(initial);
        g_gripPanel.ignoresMouseEvents = NO;
        g_gripPanel.hasShadow = NO;
        g_gripPanel.level = NSFloatingWindowLevel;
        SpecularSeamGripView *view = [[SpecularSeamGripView alloc] initWithFrame:initial];
        g_gripPanel.contentView = view;
    }
    SpecularPositionGripForFrames(leftAX, rightAX);
}

// ============================================================================
// Group Minimize Mirroring (0% CPU when no pairs exist)
// ============================================================================

static void SpecularPollMinimizeState(void) {
    SpecularJoinedPair *pair = g_joinedPair;
    if (!pair || !AXIsProcessTrusted()) {
        SpecularUnjoinActivePair();
        return;
    }
    BOOL lMin = NO;
    BOOL rMin = NO;
    AXError lErr = kAXErrorSuccess;
    AXError rErr = kAXErrorSuccess;
    BOOL lOk = SpecularAXCopyMinimized(pair.leftWin, &lMin, &lErr);
    BOOL rOk = SpecularAXCopyMinimized(pair.rightWin, &rMin, &rErr);
    if (lErr == kAXErrorInvalidUIElement || rErr == kAXErrorInvalidUIElement) {
        SpecularUnjoinActivePair();
        return;
    }
    if (!lOk || !rOk) {
        return;
    }
    if (lMin != pair.leftMinimized && rMin == pair.rightMinimized) {
        SpecularAXSetMinimized(pair.rightWin, lMin);
        pair.leftMinimized = lMin;
        pair.rightMinimized = lMin;
    } else if (rMin != pair.rightMinimized && lMin == pair.leftMinimized) {
        SpecularAXSetMinimized(pair.leftWin, rMin);
        pair.leftMinimized = rMin;
        pair.rightMinimized = rMin;
    } else {
        pair.leftMinimized = lMin;
        pair.rightMinimized = rMin;
    }

    if (pair.leftMinimized || pair.rightMinimized) {
        SpecularHideSeamGrip();
    } else {
        CGRect lf = CGRectZero;
        CGRect rf = CGRectZero;
        if (SpecularAXCopyFrame(pair.leftWin, &lf) && SpecularAXCopyFrame(pair.rightWin, &rf)) {
            SpecularPositionGripForFrames(lf, rf);
        }
    }
}

static void SpecularRecordJoinedPair(pid_t pidA,
                                     AXUIElementRef winA,
                                     CGRect frameA,
                                     pid_t pidB,
                                     AXUIElementRef winB,
                                     CGRect frameB,
                                     CGRect stageRect,
                                     uint32_t materialId) {
    if (!winA || !winB) {
        return;
    }
    SpecularStopMinimizeTimer();

    BOOL aIsLeft = (frameA.origin.x <= frameB.origin.x);
    SpecularJoinedPair *pair = [[SpecularJoinedPair alloc] init];
    pair.leftPid = aIsLeft ? pidA : pidB;
    pair.rightPid = aIsLeft ? pidB : pidA;
    pair.leftWin = (AXUIElementRef)CFRetain(aIsLeft ? winA : winB);
    pair.rightWin = (AXUIElementRef)CFRetain(aIsLeft ? winB : winA);

    CGRect lf = aIsLeft ? frameA : frameB;
    CGRect rf = aIsLeft ? frameB : frameA;
    double totalW = fmax(1.0, lf.size.width + rf.size.width);
    pair.weightLeft = fmin(fmax(lf.size.width / totalW, 0.20), 0.80);
    pair.weightRight = 1.0 - pair.weightLeft;
    pair.stageRect = stageRect;
    pair.materialId = materialId;

    BOOL lm = NO;
    BOOL rm = NO;
    SpecularAXCopyMinimized(pair.leftWin, &lm, NULL);
    SpecularAXCopyMinimized(pair.rightWin, &rm, NULL);
    pair.leftMinimized = lm;
    pair.rightMinimized = rm;

    g_joinedPair = pair;
    SpecularEnsureGripPanel(lf, rf);

    g_minimizeTimer = [NSTimer scheduledTimerWithTimeInterval:0.35
                                                      repeats:YES
                                                        block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        SpecularPollMinimizeState();
    }];
    g_minimizeTimer.tolerance = 0.10;
}

// ============================================================================
// Magnetic Drag-to-Join Monitor
// ============================================================================

static void SpecularHandleLeftMouseDragged(void) {
    if (!AXIsProcessTrusted()) {
        return;
    }
    SpecularDaemonDelegate *del = g_stageDelegate;
    uint32_t materialId = del ? del.materialId : 0;

    if (!g_dragActive) {
        NSRunningApplication *front = [NSWorkspace sharedWorkspace].frontmostApplication;
        pid_t pid = front ? front.processIdentifier : 0;
        if (pid <= 0 || pid == getpid()) {
            return;
        }
        AXUIElementRef win = SpecularAXCopyFocusedWindow(pid);
        if (!win) {
            return;
        }
        CGRect f = CGRectZero;
        if (!SpecularAXCopyFrame(win, &f) || f.size.width < 120.0 || f.size.height < 80.0) {
            CFRelease(win);
            return;
        }
        g_dragActive = YES;
        g_draggedPid = pid;
        g_draggedWin = win; // retained
        g_dragStartMovingFrame = f;
        return;
    }

    if (!g_draggedWin) {
        return;
    }
    CGRect moving = CGRectZero;
    if (!SpecularAXCopyFrame(g_draggedWin, &moving)) {
        return;
    }
    // Skip stationary drags (e.g. selecting text inside a window)
    double movedDist = hypot(moving.origin.x - g_dragStartMovingFrame.origin.x,
                             moving.origin.y - g_dragStartMovingFrame.origin.y);
    if (movedDist < 6.0) {
        return;
    }

    SpecularJoinedPair *pair = g_joinedPair;
    BOOL draggingJoined = (pair && (g_draggedPid == pair.leftPid || g_draggedPid == pair.rightPid));
    if (draggingJoined) {
        AXUIElementRef anchorWin = (g_draggedPid == pair.leftPid) ? pair.rightWin : pair.leftWin;
        CGRect anchor = CGRectZero;
        if (!SpecularAXCopyFrame(anchorWin, &anchor)) {
            return;
        }
        NSScreen *scr = SpecularScreenForAXRect(moving);
        NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1512, 982);
        double boxes[10] = {
            moving.origin.x, moving.origin.y, moving.size.width, moving.size.height,
            anchor.origin.x, anchor.origin.y, anchor.size.width, anchor.size.height,
            vf.size.width, vf.size.height
        };
        uint32_t outLimit = 0;
        uint32_t state = specular_cb_snap_state(boxes, 10, 1, &outLimit);
        double gap = SpecularRectGapDistance(moving, anchor);

        if (state == 3) {
            // Pulled apart past 112 pt Schmitt-trigger hysteresis: stretch & snap seam cleanly
            CGRect lf = (moving.origin.x <= anchor.origin.x) ? moving : anchor;
            CGRect rf = (moving.origin.x <= anchor.origin.x) ? anchor : moving;
            double seamMidX = (CGRectGetMaxX(lf) + CGRectGetMinX(rf)) * 0.5;
            double seamTop = fmax(lf.origin.y, rf.origin.y);
            double seamH = fmax(120.0, fmin(CGRectGetMaxY(lf), CGRectGetMaxY(rf)) - seamTop);
            NSRect seamRect = SpecularAppKitRectFromAX(CGRectMake(seamMidX - 44.0, seamTop, 88.0, seamH));
            SpecularFlashSeamOverlay(seamRect, materialId, gap, YES, NO);
            SpecularUnjoinActivePair();
        } else if (gap > kTileGutterPt) {
            CGRect lf = (moving.origin.x <= anchor.origin.x) ? moving : anchor;
            CGRect rf = (moving.origin.x <= anchor.origin.x) ? anchor : moving;
            SpecularPositionGripForFrames(lf, rf);
        }
        return;
    }

    // Not currently joined: probe sibling on-screen standard windows for magnetic snap
    NSArray<NSDictionary *> *wins = SpecularListStandardWindows(6);
    CGRect bestAnchor = CGRectZero;
    pid_t bestPid = 0;
    double bestGap = 1e9;
    for (NSDictionary *entry in wins) {
        pid_t spid = (pid_t)[entry[@"pid"] intValue];
        if (spid == g_draggedPid) {
            continue;
        }
        CGRect srect = NSRectToCGRect([entry[@"bounds"] rectValue]);
        double gap = SpecularRectGapDistance(moving, srect);
        if (gap < bestGap) {
            bestGap = gap;
            bestAnchor = srect;
            bestPid = spid;
        }
    }
    if (bestPid <= 0) {
        return;
    }

    NSScreen *scr = SpecularScreenForAXRect(moving);
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1512, 982);
    double boxes[10] = {
        moving.origin.x, moving.origin.y, moving.size.width, moving.size.height,
        bestAnchor.origin.x, bestAnchor.origin.y, bestAnchor.size.width, bestAnchor.size.height,
        vf.size.width, vf.size.height
    };
    uint32_t outLimit = 0;
    uint32_t state = specular_cb_snap_state(boxes, 10, 0, &outLimit);
    if (state == 2) {
        AXUIElementRef siblingWin = SpecularAXCopyFocusedWindow(bestPid);
        if (!siblingWin) {
            return;
        }
        CGRect stageRect = SpecularAXStageFromVisibleFrame(vf);
        CGRect lf = (moving.origin.x <= bestAnchor.origin.x) ? moving : bestAnchor;
        CGRect rf = (moving.origin.x <= bestAnchor.origin.x) ? bestAnchor : moving;
        double seamMidX = (CGRectGetMaxX(lf) + CGRectGetMinX(rf)) * 0.5;
        double seamTop = fmax(lf.origin.y, rf.origin.y);
        double seamH = fmax(120.0, fmin(CGRectGetMaxY(lf), CGRectGetMaxY(rf)) - seamTop);
        NSRect seamRect = SpecularAppKitRectFromAX(CGRectMake(seamMidX - 36.0, seamTop, 72.0, seamH));

        SpecularFlashSeamOverlay(seamRect, materialId, bestGap, NO, NO);
        SpecularTriggerPinchHaptic(YES);
        SpecularRecordJoinedPair(g_draggedPid, g_draggedWin, moving,
                                 bestPid, siblingWin, bestAnchor,
                                 stageRect, materialId);
        CFRelease(siblingWin);
    }
}

// ============================================================================
// Public Entry Points (frozen in specular_shared.h)
// ============================================================================

void SpecularStartMagneticStageMonitor(SpecularDaemonDelegate *delegate, NSString *dataDir) {
    g_stageDelegate = delegate;
    g_stageDataDir = [dataDir copy];

    if (!g_dragMonitor) {
        NSEventMask mask = NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp;
        g_dragMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:^(NSEvent * _Nonnull ev) {
            if (atomic_load(&g_bypass_hooks) != 0) {
                return;
            }
            if (ev.type == NSEventTypeLeftMouseUp) {
                SpecularClearDragTracking();
                return;
            }
            if (ev.type == NSEventTypeLeftMouseDragged) {
                SpecularHandleLeftMouseDragged();
            }
        }];
    }

    if (!g_screenObserver) {
        g_screenObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:NSApplicationDidChangeScreenParametersNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
            (void)note;
            if (!AXIsProcessTrusted()) {
                return;
            }
            SpecularDaemonDelegate *del = g_stageDelegate;
            uint32_t matId = del ? del.materialId : 0;
            if (g_lastProfileId.length > 0 && g_stageDataDir.length > 0) {
                SpecularRestoreStageProfile(g_lastProfileId, matId, g_stageDataDir);
            } else if (g_joinedPair) {
                SpecularJoinedPair *pair = g_joinedPair;
                NSScreen *scr = [NSScreen mainScreen];
                if (!scr) {
                    return;
                }
                CGRect stageRect = SpecularAXStageFromVisibleFrame(scr.visibleFrame);
                double sd[5] = {stageRect.origin.x, stageRect.origin.y,
                                stageRect.size.width, stageRect.size.height, 0.0};
                double wIn[2] = {pair.weightLeft, pair.weightRight};
                double wOut[2] = {0.5, 0.5};
                double fOut[8] = {0};
                if (specular_cb_compute_tiles(sd, 5, 0, -1, wIn, 2, 2, wOut, 2, fOut, 8) == 2) {
                    CGRect lf = CGRectMake(fOut[0], fOut[1], fOut[2], fOut[3]);
                    CGRect rf = CGRectMake(fOut[4], fOut[5], fOut[6], fOut[7]);
                    SpecularAXSetFrame(pair.leftWin, lf);
                    SpecularAXSetFrame(pair.rightWin, rf);
                    pair.stageRect = stageRect;
                    SpecularPositionGripForFrames(lf, rf);
                }
            }
        }];
    }
}

void SpecularTileTopologyNow(uint32_t topologyId, uint32_t materialId) {
    if (!AXIsProcessTrusted()) {
        return;
    }
    NSArray<NSDictionary *> *wins = SpecularListStandardWindows(4);
    uint32_t count = (uint32_t)wins.count;
    if (count < 2) {
        return;
    }
    uint32_t topo = (topologyId <= 3) ? topologyId : 2;
    NSScreen *scr = [NSScreen mainScreen];
    if (!scr) {
        return;
    }
    CGRect stageRect = SpecularAXStageFromVisibleFrame(scr.visibleFrame);
    double sd[5] = {
        stageRect.origin.x, stageRect.origin.y,
        stageRect.size.width, stageRect.size.height, 0.0
    };
    double wIn[4] = {0.25, 0.25, 0.25, 0.25};
    if (topo == 2) {
        wIn[0] = 0.618;
        double rem = (1.0 - 0.618) / (double)(count - 1);
        for (uint32_t i = 1; i < count; i++) {
            wIn[i] = rem;
        }
    } else {
        for (uint32_t i = 0; i < count; i++) {
            wIn[i] = 1.0 / (double)count;
        }
    }
    double wOut[4] = {0};
    double fOut[16] = {0};
    uint32_t written = specular_cb_compute_tiles(sd, 5, topo, -1, wIn, count, count, wOut, count, fOut, 16);
    if (written < 2) {
        return;
    }

    AXUIElementRef placedWins[4] = {NULL, NULL, NULL, NULL};
    pid_t placedPids[4] = {0, 0, 0, 0};
    CGRect placedFrames[4];
    uint32_t applied = 0;

    for (uint32_t i = 0; i < written && i < count; i++) {
        pid_t pid = (pid_t)[wins[i][@"pid"] intValue];
        AXUIElementRef win = SpecularAXCopyFocusedWindow(pid);
        if (win) {
            CGRect f = CGRectMake(fOut[i * 4], fOut[i * 4 + 1], fOut[i * 4 + 2], fOut[i * 4 + 3]);
            SpecularAXSetFrame(win, f);
            placedWins[applied] = win;
            placedPids[applied] = pid;
            placedFrames[applied] = f;
            applied++;
        }
    }

    if (applied >= 2) {
        BOOL horizontalSplit = (topo == 1 && count == 2);
        NSRect seamRect;
        if (horizontalSplit) {
            CGFloat seamMidY = (CGRectGetMaxY(placedFrames[0]) + CGRectGetMinY(placedFrames[1])) * 0.5;
            seamRect = SpecularAppKitRectFromAX(
                CGRectMake(stageRect.origin.x, seamMidY - 36.0, stageRect.size.width, 72.0)
            );
        } else {
            CGFloat seamX = CGRectGetMaxX(placedFrames[0]) - 28.0;
            seamRect = SpecularAppKitRectFromAX(
                CGRectMake(seamX, stageRect.origin.y, 72.0, stageRect.size.height)
            );
        }
        SpecularFlashSeamOverlay(seamRect, materialId, kTileGutterPt, NO, horizontalSplit);

        if (applied == 2 && !horizontalSplit) {
            SpecularRecordJoinedPair(placedPids[0], placedWins[0], placedFrames[0],
                                     placedPids[1], placedWins[1], placedFrames[1],
                                     stageRect, materialId);
        }
    }

    for (uint32_t i = 0; i < applied; i++) {
        if (placedWins[i]) {
            CFRelease(placedWins[i]);
        }
    }
}

void SpecularSaveCurrentStageProfile(NSString *title, uint32_t topologyId, NSString *dataDir) {
    NSString *exe = SpecularExecutablePath();
    if (exe.length == 0) {
        return;
    }
    NSString *safeTitle = (title.length > 0) ? title : @"Stage Profile";
    NSString *profId = SpecularSanitizeProfileId(safeTitle);
    uint32_t topo = (topologyId <= 3) ? topologyId : 2;

    NSArray<NSDictionary *> *wins = SpecularListStandardWindows(4);
    NSMutableArray<NSString *> *bundleIds = [NSMutableArray array];
    for (NSDictionary *entry in wins) {
        NSString *bid = entry[@"bundleId"];
        if (bid.length > 0 && ![bundleIds containsObject:bid]) {
            [bundleIds addObject:bid];
        }
    }
    if (bundleIds.count == 0) {
        return;
    }
    NSString *bundlesCsv = [bundleIds componentsJoinedByString:@","];
    NSScreen *scr = [NSScreen mainScreen];
    NSRect vf = scr ? scr.visibleFrame : NSMakeRect(0, 0, 1512, 982);
    NSString *sw = [NSString stringWithFormat:@"%.0f", vf.size.width];
    NSString *sh = [NSString stringWithFormat:@"%.0f", vf.size.height];
    NSString *topoStr = [NSString stringWithFormat:@"%u", topo];
    NSString *dirCopy = [dataDir copy];

    g_lastProfileId = [profId copy];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTask *t = [[NSTask alloc] init];
        t.executableURL = [NSURL fileURLWithPath:exe];
        t.arguments = @[@"--state", @"profile-save", profId, safeTitle, topoStr, sw, sh, bundlesCsv];
        if (dirCopy.length > 0) {
            NSMutableDictionary *env = [NSProcessInfo processInfo].environment.mutableCopy;
            env[@"SPECULAR_DATA_DIR"] = dirCopy;
            t.environment = env;
        }
        [t launchAndReturnError:nil];
        [t waitUntilExit];
    });
}

static NSString *SpecularDisplayUUIDForScreen(NSScreen *scr) {
    if (!scr) {
        return @"";
    }
    NSNumber *num = scr.deviceDescription[@"NSScreenNumber"];
    CGDirectDisplayID did = num ? (CGDirectDisplayID)num.unsignedIntValue : kCGNullDirectDisplay;
    if (did != kCGNullDirectDisplay) {
        CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(did);
        if (uuid) {
            NSString *str = (__bridge_transfer NSString *)CFUUIDCreateString(kCFAllocatorDefault, uuid);
            CFRelease(uuid);
            if (str.length > 0) {
                return str;
            }
        }
        return [NSString stringWithFormat:@"display-%u", did];
    }
    return @"";
}

static NSDictionary *SpecularDisplayIdentityDict(NSScreen *scr) {
    if (!scr) {
        return @{};
    }
    NSNumber *num = scr.deviceDescription[@"NSScreenNumber"];
    CGDirectDisplayID did = num ? (CGDirectDisplayID)num.unsignedIntValue : kCGNullDirectDisplay;
    double scale = scr.backingScaleFactor > 0.0 ? scr.backingScaleFactor : 1.0;
    size_t pixW = (did != kCGNullDirectDisplay) ? CGDisplayPixelsWide(did) : (size_t)llround(scr.frame.size.width * scale);
    size_t pixH = (did != kCGNullDirectDisplay) ? CGDisplayPixelsHigh(did) : (size_t)llround(scr.frame.size.height * scale);
    NSString *uuid = SpecularDisplayUUIDForScreen(scr);
    return @{
        @"uuid": uuid ?: @"",
        @"display_id": @((uint32_t)did),
        @"pixel_w": @((uint64_t)pixW),
        @"pixel_h": @((uint64_t)pixH),
        @"backing_scale": @(scale),
        @"frame": @{
            @"x": @(scr.frame.origin.x),
            @"y": @(scr.frame.origin.y),
            @"w": @(scr.frame.size.width),
            @"h": @(scr.frame.size.height)
        },
        @"visible_frame": @{
            @"x": @(scr.visibleFrame.origin.x),
            @"y": @(scr.visibleFrame.origin.y),
            @"w": @(scr.visibleFrame.size.width),
            @"h": @(scr.visibleFrame.size.height)
        }
    };
}

static NSScreen *SpecularResolveScreenByUUID(NSString *uuid, BOOL *outRemapped) {
    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (uuid.length > 0) {
        for (NSScreen *scr in screens) {
            if ([SpecularDisplayUUIDForScreen(scr) isEqualToString:uuid]) {
                if (outRemapped) *outRemapped = NO;
                return scr;
            }
        }
    }
    if (outRemapped) *outRemapped = (uuid.length > 0);
    return [NSScreen mainScreen] ?: screens.firstObject;
}

static NSString *SpecularAXCopyWindowTitle(AXUIElementRef win) {
    if (!win) {
        return @"";
    }
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(win, kAXTitleAttribute, &val) != kAXErrorSuccess || !val) {
        if (val) CFRelease(val);
        return @"";
    }
    NSString *out = @"";
    if (CFGetTypeID(val) == CFStringGetTypeID()) {
        out = [(__bridge NSString *)val copy];
    }
    CFRelease(val);
    return out;
}

static void SpecularWriteRestoreJson(NSString *dataDir, NSString *filename, NSDictionary *payload) {
    if (dataDir.length == 0 || filename.length == 0 || !payload) {
        return;
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
    if (!json) {
        return;
    }
    NSString *path = [dataDir stringByAppendingPathComponent:filename];
    [json writeToFile:path options:NSDataWritingAtomic error:nil];
}

static NSArray<NSDictionary *> *SpecularDisplayIdentitiesArray(void) {
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray array];
    for (NSScreen *scr in [NSScreen screens]) {
        [arr addObject:SpecularDisplayIdentityDict(scr)];
    }
    return arr;
}

static void SpecularApplyProfileLayoutAcrossScreens(NSArray<NSString *> *bundleIds,
                                                    NSDictionary<NSString *, NSString *> *windowHints,
                                                    NSString *preferredDisplayUUID,
                                                    uint32_t topologyId,
                                                    uint32_t materialId,
                                                    NSString *dataDir,
                                                    NSString *profileId,
                                                    NSArray<NSString *> *missingAppsInput,
                                                    NSArray<NSString *> *unavailableDocsInput) {
    if (!AXIsProcessTrusted() || bundleIds.count == 0) {
        return;
    }
    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count == 0) {
        return;
    }
    BOOL remappedPreferred = NO;
    NSScreen *primaryTarget = SpecularResolveScreenByUUID(preferredDisplayUUID, &remappedPreferred);

    NSMutableArray<NSDictionary *> *targets = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *undoEntries = [NSMutableArray array];
    NSMutableArray<NSString *> *restoredApps = [NSMutableArray array];
    NSMutableArray<NSString *> *reusedWindows = [NSMutableArray array];
    NSMutableArray<NSString *> *missingApps = [NSMutableArray arrayWithArray:(missingAppsInput ?: @[])];
    NSMutableArray<NSString *> *unavailableDocs = [NSMutableArray arrayWithArray:(unavailableDocsInput ?: @[])];

    for (NSString *bid in bundleIds) {
        NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
        if (running.count == 0) {
            if (![missingApps containsObject:bid]) {
                [missingApps addObject:bid];
            }
            continue;
        }
        pid_t pid = running.firstObject.processIdentifier;
        AXUIElementRef win = NULL;
        NSString *hint = windowHints ? (windowHints[bid] ?: @"") : @"";

        // Match existing open windows first so duplicate app instances/windows are never spawned.
        if (hint.length > 0) {
            AXUIElementRef appRef = AXUIElementCreateApplication(pid);
            CFTypeRef winArr = NULL;
            if (appRef && AXUIElementCopyAttributeValue(appRef, kAXWindowsAttribute, &winArr) == kAXErrorSuccess && winArr) {
                if (CFGetTypeID(winArr) == CFArrayGetTypeID()) {
                    for (id item in (__bridge NSArray *)winArr) {
                        AXUIElementRef cand = (__bridge AXUIElementRef)item;
                        NSString *title = SpecularAXCopyWindowTitle(cand);
                        if (title.length > 0 && [title localizedCaseInsensitiveContainsString:hint]) {
                            win = (AXUIElementRef)CFRetain(cand);
                            [reusedWindows addObject:bid];
                            break;
                        }
                    }
                }
                CFRelease(winArr);
            }
            if (appRef) CFRelease(appRef);
        }
        if (!win) {
            win = SpecularAXCopyFocusedWindow(pid);
            if (win) {
                [reusedWindows addObject:bid];
            }
        }
        if (win) {
            CGRect oldFrame = CGRectZero;
            if (SpecularAXCopyFrame(win, &oldFrame)) {
                [undoEntries addObject:@{
                    @"bundle_id": bid,
                    @"pid": @(pid),
                    @"x": @(oldFrame.origin.x),
                    @"y": @(oldFrame.origin.y),
                    @"w": @(oldFrame.size.width),
                    @"h": @(oldFrame.size.height)
                }];
            }
            [targets addObject:@{@"pid": @(pid), @"bundle_id": bid, @"win": (__bridge_transfer id)win}];
            [restoredApps addObject:bid];
        } else if (![missingApps containsObject:bid]) {
            [missingApps addObject:bid];
        }
    }

    NSString *undoSnapshotId = [NSString stringWithFormat:@"undo-%llu", (unsigned long long)time(NULL)];
    SpecularWriteRestoreJson(dataDir, @"last-restore-undo.json", @{
        @"snapshot_id": undoSnapshotId,
        @"profile_id": profileId ?: @"",
        @"windows": undoEntries
    });

    if (targets.count == 0) {
        SpecularWriteRestoreJson(dataDir, @"last-restore-receipt.json", @{
            @"profile_id": profileId ?: @"",
            @"status": @"partial_empty",
            @"restored": restoredApps,
            @"reused_windows": reusedWindows,
            @"missing_apps": missingApps,
            @"unavailable_docs": unavailableDocs,
            @"remapped_displays": @(remappedPreferred ? 1 : 0),
            @"undo_snapshot_id": undoSnapshotId,
            @"displays": SpecularDisplayIdentitiesArray()
        });
        return;
    }

    // Partition targets across connected multi-DPI NSScreens (preferred UUID first when present).
    NSUInteger screenCount = screens.count;
    NSMutableArray<NSScreen *> *orderedScreens = [NSMutableArray arrayWithCapacity:screenCount];
    if (primaryTarget) {
        [orderedScreens addObject:primaryTarget];
    }
    for (NSScreen *scr in screens) {
        if (![orderedScreens containsObject:scr]) {
            [orderedScreens addObject:scr];
        }
    }
    NSMutableArray<NSMutableArray<NSDictionary *> *> *buckets = [NSMutableArray arrayWithCapacity:orderedScreens.count];
    for (NSUInteger s = 0; s < orderedScreens.count; s++) {
        [buckets addObject:[NSMutableArray array]];
    }
    for (NSUInteger i = 0; i < targets.count; i++) {
        [buckets[i % orderedScreens.count] addObject:targets[i]];
    }

    uint32_t topo = (topologyId <= 3) ? topologyId : 2;
    for (NSUInteger s = 0; s < orderedScreens.count; s++) {
        NSArray<NSDictionary *> *bucket = buckets[s];
        if (bucket.count == 0) {
            continue;
        }
        CGRect stageRect = SpecularAXStageFromVisibleFrame(orderedScreens[s].visibleFrame);
        uint32_t count = (uint32_t)MIN(bucket.count, (NSUInteger)4);
        if (count == 1) {
            AXUIElementRef win = (__bridge AXUIElementRef)bucket[0][@"win"];
            SpecularAXSetFrame(win, stageRect);
            continue;
        }
        double sd[5] = {
            stageRect.origin.x, stageRect.origin.y,
            stageRect.size.width, stageRect.size.height, 0.0
        };
        double wIn[4] = {0.25, 0.25, 0.25, 0.25};
        if (topo == 2) {
            wIn[0] = 0.618;
            double rem = (1.0 - 0.618) / (double)(count - 1);
            for (uint32_t i = 1; i < count; i++) {
                wIn[i] = rem;
            }
        } else {
            for (uint32_t i = 0; i < count; i++) {
                wIn[i] = 1.0 / (double)count;
            }
        }
        double wOut[4] = {0};
        double fOut[16] = {0};
        uint32_t written = specular_cb_compute_tiles(sd, 5, topo, -1, wIn, count, count, wOut, count, fOut, 16);
        for (uint32_t i = 0; i < written && i < count; i++) {
            AXUIElementRef win = (__bridge AXUIElementRef)bucket[i][@"win"];
            CGRect f = CGRectMake(fOut[i * 4], fOut[i * 4 + 1], fOut[i * 4 + 2], fOut[i * 4 + 3]);
            SpecularAXSetFrame(win, f);
        }
        if (written >= 2 && s == 0) {
            CGFloat seamX = fOut[0] + fOut[2] - 28.0;
            NSRect seamRect = SpecularAppKitRectFromAX(
                CGRectMake(seamX, stageRect.origin.y, 72.0, stageRect.size.height)
            );
            SpecularFlashSeamOverlay(seamRect, materialId, kTileGutterPt, NO, NO);
        }
    }

    NSString *status = (missingApps.count == 0 && unavailableDocs.count == 0) ? @"complete" : @"partial";
    SpecularWriteRestoreJson(dataDir, @"last-restore-receipt.json", @{
        @"profile_id": profileId ?: @"",
        @"status": status,
        @"restored": restoredApps,
        @"reused_windows": reusedWindows,
        @"missing_apps": missingApps,
        @"unavailable_docs": unavailableDocs,
        @"remapped_displays": @(remappedPreferred ? 1 : 0),
        @"undo_snapshot_id": undoSnapshotId,
        @"displays": SpecularDisplayIdentitiesArray()
    });
}

void SpecularRestoreStageProfile(NSString *profileId, uint32_t materialId, NSString *dataDir) {
    NSString *exe = SpecularExecutablePath();
    if (exe.length == 0) {
        return;
    }
    NSString *targetId = [profileId copy];
    NSString *dirCopy = [dataDir copy];
    if (targetId.length > 0) {
        g_lastProfileId = targetId;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTask *t = [[NSTask alloc] init];
        t.executableURL = [NSURL fileURLWithPath:exe];
        t.arguments = @[@"--state", @"profile-list"];
        if (dirCopy.length > 0) {
            NSMutableDictionary *env = [NSProcessInfo processInfo].environment.mutableCopy;
            env[@"SPECULAR_DATA_DIR"] = dirCopy;
            t.environment = env;
        }
        NSPipe *pipe = [NSPipe pipe];
        t.standardOutput = pipe;
        NSError *launchErr = nil;
        if (![t launchAndReturnError:&launchErr]) {
            return;
        }
        NSData *raw = [[pipe fileHandleForReading] readDataToEndOfFile];
        [t waitUntilExit];
        if (raw.length == 0) {
            return;
        }
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil];
        if (![root isKindOfClass:[NSDictionary class]]) {
            return;
        }
        NSArray *profiles = root[@"profiles"];
        if (![profiles isKindOfClass:[NSArray class]] || profiles.count == 0) {
            return;
        }
        NSDictionary *chosen = nil;
        for (id item in profiles) {
            if (![item isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            if (targetId.length == 0 || [item[@"id"] isEqualToString:targetId]) {
                chosen = (NSDictionary *)item;
                break;
            }
        }
        if (!chosen) {
            return;
        }
        uint32_t topo = [chosen[@"topology_id"] unsignedIntValue];
        NSString *preferredDisplayUUID = [chosen[@"display_uuid"] isKindOfClass:[NSString class]] ? chosen[@"display_uuid"] : @"";
        NSMutableArray<NSString *> *bundleIds = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSString *> *windowHints = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *unavailableDocs = [NSMutableArray array];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *cols = chosen[@"columns"];
        if ([cols isKindOfClass:[NSArray class]]) {
            for (NSDictionary *col in cols) {
                NSArray *panes = col[@"panes"];
                if (![panes isKindOfClass:[NSArray class]]) {
                    continue;
                }
                for (NSDictionary *pane in panes) {
                    NSString *bid = pane[@"bundle_id"];
                    if ([bid isKindOfClass:[NSString class]] && bid.length > 0 && ![bundleIds containsObject:bid]) {
                        [bundleIds addObject:bid];
                    }
                    NSString *hint = pane[@"window_hint"];
                    if ([bid isKindOfClass:[NSString class]] && [hint isKindOfClass:[NSString class]] && hint.length > 0) {
                        windowHints[bid] = hint;
                        if ([hint hasPrefix:@"/"] && ![fm fileExistsAtPath:hint]) {
                            [unavailableDocs addObject:hint];
                        }
                    }
                }
            }
        }
        if (bundleIds.count == 0) {
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            NSWorkspace *ws = [NSWorkspace sharedWorkspace];
            NSMutableArray<NSString *> *missingApps = [NSMutableArray array];
            BOOL launchedAny = NO;
            for (NSString *bid in bundleIds) {
                if ([NSRunningApplication runningApplicationsWithBundleIdentifier:bid].count == 0) {
                    NSURL *appURL = [ws URLForApplicationWithBundleIdentifier:bid];
                    if (appURL) {
                        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
                        cfg.activates = NO;
                        [ws openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
                        launchedAny = YES;
                    } else {
                        [missingApps addObject:bid];
                    }
                }
            }
            uint64_t delayMs = launchedAny ? 650 : 0;
            if (delayMs > 0) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delayMs * NSEC_PER_MSEC)),
                               dispatch_get_main_queue(), ^{
                    SpecularApplyProfileLayoutAcrossScreens(bundleIds, windowHints, preferredDisplayUUID, topo, materialId, dirCopy, targetId, missingApps, unavailableDocs);
                });
            } else {
                SpecularApplyProfileLayoutAcrossScreens(bundleIds, windowHints, preferredDisplayUUID, topo, materialId, dirCopy, targetId, missingApps, unavailableDocs);
            }
        });
    });
}
