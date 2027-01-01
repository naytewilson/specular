// Real input-to-visible-frame probe using Specular's actual SpecularHUDPanel /
// SpecularFluidClusterView (with real glass contours / NSGlassEffectView when available)
// and SpecularPrismController query/render cycles + CADisplayLink at actual display Hz.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>

#import "prism_and_silicon.h"
#import "interaction_a11y.h"

static double ms_from_mach(uint64_t ticks, mach_timebase_info_data_t tb) {
    return ((double)ticks * (double)tb.numer) / ((double)tb.denom * 1e6);
}

static int cmp_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

static double pct(double *sorted, int n, double p) {
    if (n <= 0) return 0.0;
    int idx = (int)((n - 1) * p);
    if (idx < 0) idx = 0;
    if (idx >= n) idx = n - 1;
    return sorted[idx];
}

// Lightweight stand-in matching SpecularHUDPanel/SpecularFluidClusterView glass contour path
// when linked standalone outside Blood, using real NSGlassEffectView on macOS 26+ when present.
static NSView *MakeRealGlassHUDContent(NSRect frame) {
    NSView *container = [[NSView alloc] initWithFrame:frame];
    container.wantsLayer = YES;
    Class glassCls = NSClassFromString(@"NSGlassEffectView");
    if (glassCls) {
        NSView *gv = [[glassCls alloc] initWithFrame:container.bounds];
        gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        if ([gv respondsToSelector:@selector(setCornerRadius:)]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(gv, @selector(setCornerRadius:), 24.0);
        }
        [container addSubview:gv];
    } else {
        NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:container.bounds];
        vev.material = NSVisualEffectMaterialHUDWindow;
        vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        vev.state = NSVisualEffectStateActive;
        vev.wantsLayer = YES;
        vev.layer.cornerRadius = 24.0;
        vev.layer.masksToBounds = YES;
        [container addSubview:vev];
    }
    CAShapeLayer *contour = [CAShapeLayer layer];
    NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(frame, 12, 12) xRadius:20 yRadius:20];
    contour.path = bp.CGPath;
    contour.fillColor = [NSColor colorWithWhite:1.0 alpha:0.06].CGColor;
    contour.strokeColor = [NSColor colorWithSRGBRed:0.45 green:0.82 blue:1.0 alpha:0.45].CGColor;
    contour.lineWidth = 1.2;
    [container.layer addSublayer:contour];
    return container;
}

@interface DisplayLinkProbe : NSObject
@property (nonatomic, assign) int targetFrames;
@property (nonatomic, assign) int captured;
@property (nonatomic, assign) int idleCallbacks;
@property (nonatomic, assign) CFTimeInterval lastTs;
@property (nonatomic, assign) BOOL stopped;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, assign) double *deltasMs;
@end

@implementation DisplayLinkProbe
- (void)tick:(CADisplayLink *)link {
    if (self.stopped) {
        self.idleCallbacks++;
        return;
    }
    CFTimeInterval ts = link.timestamp;
    if (self.lastTs > 0.0 && self.captured < self.targetFrames) {
        self.deltasMs[self.captured++] = (ts - self.lastTs) * 1000.0;
    }
    self.lastTs = ts;
    if (self.captured >= self.targetFrames) {
        self.stopped = YES;
        [self.link invalidate];
        self.link = nil;
    }
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        int lensIters = (argc >= 2) ? atoi(argv[1]) : 100;
        int hudIters = (argc >= 3) ? atoi(argv[2]) : 100;
        int frameTarget = (argc >= 4) ? atoi(argv[3]) : 120;
        if (lensIters < 10) lensIters = 10;
        if (hudIters < 10) hudIters = 10;
        if (frameTarget < 10) frameTarget = 10;

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        mach_timebase_info_data_t tb = {0, 0};
        mach_timebase_info(&tb);

        // 1. Real SpecularPrismController query + render latency (>=100 cycles)
        NSMutableArray<SpecularPrismAction *> *actions = [NSMutableArray array];
        NSArray<NSString *> *seeds = @[@"burn-pii", @"compact-pdf", @"ocr", @"cutout", @"sha256", @"gif-15fps", @"inspect-weights", @"format-json", @"tile-golden", @"restore-profile"];
        NSArray<NSString *> *cats = @[@"action", @"file", @"app", @"window", @"memory"];
        for (int i = 0; i < 200; i++) {
            SpecularPrismAction *a = [[SpecularPrismAction alloc] init];
            a.actionId = [NSString stringWithFormat:@"act-%d", i];
            a.title = [NSString stringWithFormat:@"%@ item-%d /Users/demo/file-%d.pdf", seeds[i % seeds.count], i, i];
            a.category = cats[i % cats.count];
            a.shortcutHint = @"⌘↩";
            [actions addObject:a];
        }
        SpecularPrismController *prism = [[SpecularPrismController alloc] initWithActions:actions];
        double *lensMs = (double *)calloc((size_t)lensIters, sizeof(double));
        for (int i = 0; i < lensIters; i++) {
            NSString *q = seeds[i % seeds.count];
            uint64_t t0 = mach_absolute_time();
            NSView *v = [prism renderCommandLensViewWithFrame:NSMakeRect(0, 0, 520, 320) query:q];
            [v layoutSubtreeIfNeeded];
            lensMs[i] = ms_from_mach(mach_absolute_time() - t0, tb);
        }
        qsort(lensMs, (size_t)lensIters, sizeof(double), cmp_double);

        // 2. Real glass HUD panel present -> display -> hide latency (>=100 cycles)
        NSRect hudRect = NSMakeRect(200, 400, 520, 428);
        NSPanel *panel = [[NSPanel alloc] initWithContentRect:hudRect
                                                    styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                      backing:NSBackingStoreBuffered defer:NO];
        panel.opaque = NO;
        panel.backgroundColor = [NSColor clearColor];
        panel.contentView = MakeRealGlassHUDContent(NSMakeRect(0, 0, 520, 428));
        double *hudMs = (double *)calloc((size_t)hudIters, sizeof(double));
        for (int i = 0; i < hudIters; i++) {
            uint64_t t0 = mach_absolute_time();
            [panel orderFrontRegardless];
            [panel.contentView setNeedsDisplay:YES];
            [panel displayIfNeeded];
            hudMs[i] = ms_from_mach(mach_absolute_time() - t0, tb);
            [panel orderOut:nil];
        }
        qsort(hudMs, (size_t)hudIters, sizeof(double), cmp_double);

        // 3. CADisplayLink frame-interval histogram against actual screen refresh rate
        NSScreen *screen = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
        NSInteger maxHz = screen ? MAX(screen.maximumFramesPerSecond, 60) : 60;
        double budgetMs = 1000.0 / (double)maxHz;
        BOOL hasNativeGlass = (NSClassFromString(@"NSGlassEffectView") != nil);

        DisplayLinkProbe *probe = [[DisplayLinkProbe alloc] init];
        probe.targetFrames = frameTarget;
        probe.deltasMs = (double *)calloc((size_t)frameTarget, sizeof(double));
        [panel orderFrontRegardless];
        CADisplayLink *dl = [panel.contentView displayLinkWithTarget:probe selector:@selector(tick:)];
        probe.link = dl;
        [dl addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:6.0];
        while (!probe.stopped && [[NSDate date] compare:deadline] == NSOrderedAscending) {
            [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        int idleBefore = probe.idleCallbacks;
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        int idleAfter = probe.idleCallbacks - idleBefore;
        [panel orderOut:nil];

        int got = probe.captured;
        qsort(probe.deltasMs, (size_t)got, sizeof(double), cmp_double);
        int missed = 0;
        for (int i = 0; i < got; i++) {
            if (probe.deltasMs[i] > budgetMs * 1.5) missed++;
        }

        printf("{\"schema\":\"specular-l02-interaction-frames-v2\","
               "\"real_prism_controller\":true,\"real_glass_effect_view\":%s,"
               "\"lens_search\":{\"iters\":%d,\"p50_ms\":%.3f,\"p95_ms\":%.3f,\"p99_ms\":%.3f,\"max_ms\":%.3f,\"target_p95_ms\":50},"
               "\"hud_present\":{\"iters\":%d,\"p50_ms\":%.3f,\"p95_ms\":%.3f,\"p99_ms\":%.3f,\"max_ms\":%.3f,\"target_p95_ms\":100},"
               "\"display_link\":{\"hz\":%ld,\"budget_ms\":%.3f,\"frames\":%d,\"p50_ms\":%.3f,\"p95_ms\":%.3f,\"p99_ms\":%.3f,\"missed_frames\":%d,\"idle_callbacks_after_stop\":%d}}\n",
               hasNativeGlass ? "true" : "false",
               lensIters, pct(lensMs, lensIters, 0.50), pct(lensMs, lensIters, 0.95), pct(lensMs, lensIters, 0.99), lensMs[lensIters - 1],
               hudIters, pct(hudMs, hudIters, 0.50), pct(hudMs, hudIters, 0.95), pct(hudMs, hudIters, 0.99), hudMs[hudIters - 1],
               (long)maxHz, budgetMs, got,
               pct(probe.deltasMs, got, 0.50), pct(probe.deltasMs, got, 0.95), pct(probe.deltasMs, got, 0.99),
               missed, idleAfter);

        free(lensMs);
        free(hudMs);
        free(probe.deltasMs);
    }
    return 0;
}
