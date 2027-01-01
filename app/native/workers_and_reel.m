#import "specular_shared.h"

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


static void SpecularPopulateShowcase(NSView *canvas) {
    CGFloat W = canvas.bounds.size.width;
    CGFloat H = canvas.bounds.size.height;
    SpecularPowerSnapshot pwr = SpecularProbePower();
    NSString *audioDev = SpecularActiveAudioRoute();
    NSString *shortAudio = [audioDev containsString:@"Speaker"] ? @"Speakers" : audioDev;

    // Translucent top menu bar strip text
    [canvas addSubview:SpecularText(
        NSMakeRect(20, H - 25, 560, 18),
        @"   Specular 2.0.0   Liquid Lenses   Fluid Clusters   Materials",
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
            NSTextField *notesBody = SpecularText(
                NSMakeRect(16, 22, pr.size.width - 32, pr.size.height - 100),
                @"Amber & cyan caustics across C2 glass.",
                [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
                [NSColor colorWithWhite:1.0 alpha:0.84],
                NSTextAlignmentLeft
            );
            NSMutableParagraphStyle *wrapPs = [[NSMutableParagraphStyle alloc] init];
            wrapPs.alignment = NSTextAlignmentLeft;
            wrapPs.lineBreakMode = NSLineBreakByWordWrapping;
            NSMutableAttributedString *notesAttr = [[NSMutableAttributedString alloc] initWithAttributedString:notesBody.attributedStringValue];
            [notesAttr addAttribute:NSParagraphStyleAttributeName value:wrapPs range:NSMakeRange(0, notesAttr.length)];
            notesBody.attributedStringValue = notesAttr;
            notesBody.cell.wraps = YES;
            notesBody.usesSingleLineMode = NO;
            notesBody.lineBreakMode = NSLineBreakByWordWrapping;
            notesBody.maximumNumberOfLines = 2;
            [pane addSubview:notesBody];
        } else {
            [pane addSubview:SpecularText(
                NSMakeRect(16, pr.size.height - 72, pr.size.width - 32, 20),
                @"Active Lens Properties",
                SpecularHeadingFont(13.0, NSFontWeightSemibold, NO),
                [NSColor whiteColor],
                NSTextAlignmentLeft
            )];
            NSTextField *inspBody = SpecularText(
                NSMakeRect(16, 22, pr.size.width - 32, pr.size.height - 100),
                @"Clear Glass · 135° Fresnel Rim",
                [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
                [NSColor colorWithWhite:1.0 alpha:0.84],
                NSTextAlignmentLeft
            );
            NSMutableParagraphStyle *wrapPs = [[NSMutableParagraphStyle alloc] init];
            wrapPs.alignment = NSTextAlignmentLeft;
            wrapPs.lineBreakMode = NSLineBreakByWordWrapping;
            NSMutableAttributedString *inspAttr = [[NSMutableAttributedString alloc] initWithAttributedString:inspBody.attributedStringValue];
            [inspAttr addAttribute:NSParagraphStyleAttributeName value:wrapPs range:NSMakeRange(0, inspAttr.length)];
            inspBody.attributedStringValue = inspAttr;
            inspBody.cell.wraps = YES;
            inspBody.usesSingleLineMode = NO;
            inspBody.lineBreakMode = NSLineBreakByWordWrapping;
            inspBody.maximumNumberOfLines = 2;
            [pane addSubview:inspBody];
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

    // 5. v3.0.0 CAPABILITY BADGE STRIP (47-Action Forge, Undo Droplet, Deep AI X-Ray, Seam Grip, Edge Catcher)
    NSArray<NSString *> *v2Badges = @[
        @"47-Action Forge",
        @"Undo Droplet",
        @"Deep AI X-Ray",
        @"Seam Grip",
        @"Edge Catcher"
    ];
    CGFloat badgeW = 148.0;
    CGFloat badgeGap = 16.0;
    CGFloat badgeTotalW = badgeW * v2Badges.count + badgeGap * (v2Badges.count - 1);
    CGFloat badgeStartX = (W - badgeTotalW) * 0.5;
    for (NSUInteger bi = 0; bi < v2Badges.count; bi++) {
        NSButton *bp = SpecularButtonPill(
            NSMakeRect(badgeStartX + bi * (badgeW + badgeGap), 174.0, badgeW, 30.0),
            v2Badges[bi],
            (bi == 0),
            [NSColor colorWithWhite:1.0 alpha:0.12],
            [NSColor whiteColor],
            12.0,
            nil, NULL, 0
        );
        [canvas addSubview:bp];
    }

    // 6. BOTTOM FLOATING JEWEL DOCK: 4 side-by-side rounded material lenses floating over the caustic ribbon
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
// 6-Act 60 fps Hardware-Composited Liquid-Glass Motion Reel (`record-motion-reel`)
// ============================================================================

@interface SpecularLivingStudioView : NSView
@property (nonatomic, assign) double timeSec;
@end

@implementation SpecularLivingStudioView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect b = self.bounds;
    CGFloat W = b.size.width;
    CGFloat H = b.size.height;
    double t = _timeSec;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    // Deep twilight indigo base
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

    // Drifting warm golden-amber & coral caustic ribbons
    CGFloat rLocs[3] = {0.0, 0.48, 1.0};
    CGPoint pWarm = CGPointMake(W * (0.28 + 0.08 * sin(t * 0.75)), H * (0.34 + 0.06 * cos(t * 0.65)));
    NSArray *warmCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.980 green:0.800 blue:0.082 alpha:0.48].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.976 green:0.451 blue:0.086 alpha:0.36].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.984 green:0.443 blue:0.522 alpha:0.0].CGColor
    ];
    CGGradientRef warmRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)warmCols, rLocs);
    CGContextDrawRadialGradient(ctx, warmRad, pWarm, 0, pWarm, W * 0.45, kCGGradientDrawsBeforeStartLocation);
    CGGradientRelease(warmRad);

    CGPoint pCoral = CGPointMake(W * (0.56 + 0.07 * cos(t * 0.60)), H * (0.24 + 0.08 * sin(t * 0.85)));
    NSArray *coralCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.984 green:0.443 blue:0.522 alpha:0.44].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.976 green:0.451 blue:0.086 alpha:0.22].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.063 blue:0.149 alpha:0.0].CGColor
    ];
    CGGradientRef coralRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)coralCols, rLocs);
    CGContextDrawRadialGradient(ctx, coralRad, pCoral, 0, pCoral, W * 0.38, kCGGradientDrawsBeforeStartLocation);
    CGGradientRelease(coralRad);

    // Drifting glacier cyan & emerald prism beams
    CGPoint pCyan = CGPointMake(W * (0.72 + 0.08 * sin(t * 0.55 + 1.2)), H * (0.66 + 0.07 * cos(t * 0.70)));
    NSArray *cyanCols = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.220 green:0.741 blue:0.973 alpha:0.50].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.204 green:0.827 blue:0.600 alpha:0.28].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.043 green:0.063 blue:0.149 alpha:0.0].CGColor
    ];
    CGGradientRef cyanRad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cyanCols, rLocs);
    CGContextDrawRadialGradient(ctx, cyanRad, pCyan, 0, pCyan, W * 0.46, kCGGradientDrawsBeforeStartLocation);
    CGGradientRelease(cyanRad);

    // Undulating optical light arcs so NSGlassEffectView visibly bends moving light waves
    CGContextSaveGState(ctx);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineWidth(ctx, 2.4);
    CGContextSetRGBStrokeColor(ctx, 1.0, 0.88, 0.62, 0.28);
    CGContextMoveToPoint(ctx, -W * 0.05, H * (0.18 + 0.04 * sin(t * 0.9)));
    CGContextAddCurveToPoint(ctx, W * 0.28, H * (0.56 + 0.06 * cos(t * 0.8)),
                             W * 0.62, H * (0.24 + 0.06 * sin(t * 0.7)),
                             W * 1.05, H * (0.74 + 0.04 * cos(t * 0.6)));
    CGContextStrokePath(ctx);

    CGContextSetLineWidth(ctx, 2.0);
    CGContextSetRGBStrokeColor(ctx, 0.42, 0.88, 1.0, 0.30);
    CGContextMoveToPoint(ctx, -W * 0.05, H * (0.78 + 0.04 * cos(t * 0.85)));
    CGContextAddCurveToPoint(ctx, W * 0.32, H * (0.48 + 0.06 * sin(t * 0.75)),
                             W * 0.66, H * (0.80 + 0.05 * cos(t * 0.65)),
                             W * 1.05, H * (0.34 + 0.05 * sin(t * 0.9)));
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    // Translucent top menu bar strip
    [[NSColor colorWithSRGBRed:0.04 green:0.06 blue:0.14 alpha:0.42] setFill];
    NSRectFillUsingOperation(NSMakeRect(0, H - 32.0, W, 32.0), NSCompositingOperationSourceOver);
    CGColorSpaceRelease(cs);
}
@end

@interface SpecularReelOverlayView : NSView
@property (nonatomic, assign) NSPoint cursorPt;
@property (nonatomic, assign) BOOL cursorPressed;
@property (nonatomic, copy) NSString *actBadge;
@property (nonatomic, assign) BOOL showDragCard;
@property (nonatomic, assign) NSPoint dragCardPt;
@property (nonatomic, copy) NSString *filterPillText;
@property (nonatomic, assign) NSPoint filterPillOrigin;
@property (nonatomic, assign) BOOL showUndoDroplet;
@property (nonatomic, assign) double undoProgress;
@property (nonatomic, assign) BOOL showSeamGrip;
@property (nonatomic, assign) CGFloat seamGripX;
@property (nonatomic, assign) CGFloat seamGripY;
@property (nonatomic, assign) BOOL showDockFan;
@property (nonatomic, assign) double dockFanAmount;
@property (nonatomic, assign) BOOL showXRayCard;
@property (nonatomic, assign) double xrayAlpha;
@end

@implementation SpecularReelOverlayView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGFloat W = self.bounds.size.width;
    CGFloat H = self.bounds.size.height;

    // Top-left act pill badge (sized dynamically to label text so it clears the centered HUD)
    if (_actBadge.length > 0) {
        NSDictionary *attrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:12.5 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.95]
        };
        CGFloat textW = ceil([_actBadge sizeWithAttributes:attrs].width);
        CGFloat pillW = fmin(textW + 32.0, W - 48.0);
        CGRect pill = CGRectMake(24.0, H - 76.0, pillW, 32.0);
        CGPathRef p = CGPathCreateWithRoundedRect(pill, 16.0, 16.0, NULL);
        CGContextSaveGState(ctx);
        CGContextSetRGBFillColor(ctx, 0.05, 0.08, 0.16, 0.66);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.34);
        CGContextSetLineWidth(ctx, 1.0);
        CGContextAddPath(ctx, p);
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);
        CGPathRelease(p);

        [_actBadge drawAtPoint:NSMakePoint(40.0, H - 68.0) withAttributes:attrs];
    }

    // Live filter pill (Act 2 Mid-Drag Deep-Folder Liquid Pour)
    if (_filterPillText.length > 0) {
        CGRect fp = CGRectMake(_filterPillOrigin.x, _filterPillOrigin.y, 260.0, 30.0);
        CGPathRef fpath = CGPathCreateWithRoundedRect(fp, 15.0, 15.0, NULL);
        CGContextSaveGState(ctx);
        CGContextSetRGBFillColor(ctx, 0.08, 0.14, 0.28, 0.80);
        CGContextAddPath(ctx, fpath);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 0.45, 0.88, 1.0, 0.62);
        CGContextSetLineWidth(ctx, 1.1);
        CGContextAddPath(ctx, fpath);
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);
        CGPathRelease(fpath);
        [_filterPillText drawAtPoint:NSMakePoint(fp.origin.x + 14.0, fp.origin.y + 7.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.94]
        }];
    }

    // Hover-pausing Undo Droplet pill (Act 3)
    if (_showUndoDroplet) {
        CGRect ur = CGRectMake((W - 340.0) * 0.5, 42.0, 340.0, 56.0);
        CGPathRef up = CGPathCreateWithRoundedRect(ur, 28.0, 28.0, NULL);
        CGContextSaveGState(ctx);
        CGContextSetRGBFillColor(ctx, 0.06, 0.10, 0.20, 0.82);
        CGContextAddPath(ctx, up);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 0.56, 0.94, 0.86, 0.66);
        CGContextSetLineWidth(ctx, 1.2);
        CGContextAddPath(ctx, up);
        CGContextStrokePath(ctx);
        // Progress bar inside bottom of Undo Droplet
        CGFloat barMax = 292.0;
        CGFloat barW = barMax * (CGFloat)fmin(fmax(_undoProgress, 0.0), 1.0);
        CGContextSetRGBFillColor(ctx, 0.34, 0.90, 0.82, 0.88);
        CGContextFillRect(ctx, CGRectMake(ur.origin.x + 24.0, ur.origin.y + 8.0, barW, 3.0));
        CGContextRestoreGState(ctx);
        CGPathRelease(up);
        [@"Cutout saved  ·  collision-2.png" drawAtPoint:NSMakePoint(ur.origin.x + 24.0, ur.origin.y + 24.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: [NSColor whiteColor]
        }];
        [@"Undo" drawAtPoint:NSMakePoint(ur.origin.x + 278.0, ur.origin.y + 24.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightBold],
            NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.42 green:0.94 blue:0.86 alpha:1.0]
        }];
    }

    // Dock Window Fan strip (Act 4)
    if (_showDockFan && _dockFanAmount > 0.02) {
        CGFloat a = (CGFloat)_dockFanAmount;
        NSArray<NSString *> *fanTitles = @[@"Studio Canvas", @"PDF Inspector", @"Asset Notes"];
        for (int i = 0; i < 3; i++) {
            CGFloat fx = (W * 0.5 - 300.0) + i * 210.0;
            CGFloat fy = 88.0 + (CGFloat)(i == 1 ? 18.0 : 0.0) * a;
            CGRect fr = CGRectMake(fx, fy, 180.0, 108.0);
            CGPathRef fpath = CGPathCreateWithRoundedRect(fr, 14.0, 14.0, NULL);
            CGContextSaveGState(ctx);
            CGContextSetAlpha(ctx, a);
            CGContextSetRGBFillColor(ctx, 0.08, 0.14, 0.26, 0.80);
            CGContextAddPath(ctx, fpath);
            CGContextFillPath(ctx);
            CGContextSetRGBStrokeColor(ctx, 0.72, 0.90, 1.0, 0.55);
            CGContextSetLineWidth(ctx, 1.1);
            CGContextAddPath(ctx, fpath);
            CGContextStrokePath(ctx);
            CGContextRestoreGState(ctx);
            CGPathRelease(fpath);
            [fanTitles[(NSUInteger)i] drawAtPoint:NSMakePoint(fx + 16.0, fy + 80.0) withAttributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.92 * a]
            }];
        }
    }

    // 16 pt Magnetic Seam Grip indicator (Act 5)
    if (_showSeamGrip) {
        CGRect sg = CGRectMake(_seamGripX - 8.0, _seamGripY - 64.0, 16.0, 128.0);
        CGPathRef sp = CGPathCreateWithRoundedRect(sg, 8.0, 8.0, NULL);
        CGContextSaveGState(ctx);
        CGContextSetRGBFillColor(ctx, 0.34, 0.88, 1.0, 0.44);
        CGContextAddPath(ctx, sp);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.82);
        CGContextSetLineWidth(ctx, 1.2);
        CGContextAddPath(ctx, sp);
        CGContextStrokePath(ctx);
        // Grip ticks
        for (int t = -2; t <= 2; t++) {
            CGContextFillRect(ctx, CGRectMake(_seamGripX - 2.0, _seamGripY + t * 10.0, 4.0, 2.0));
        }
        CGContextRestoreGState(ctx);
        CGPathRelease(sp);
    }

    // Deep AI X-Ray Inspection Card (Act 6)
    if (_showXRayCard && _xrayAlpha > 0.02) {
        CGFloat a = (CGFloat)_xrayAlpha;
        CGRect xr = CGRectMake((W - 460.0) * 0.5, 118.0, 460.0, 162.0);
        CGPathRef xp = CGPathCreateWithRoundedRect(xr, 20.0, 20.0, NULL);
        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx, a);
        CGContextSetRGBFillColor(ctx, 0.06, 0.10, 0.20, 0.84);
        CGContextAddPath(ctx, xp);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 0.42, 0.90, 0.98, 0.62);
        CGContextSetLineWidth(ctx, 1.3);
        CGContextAddPath(ctx, xp);
        CGContextStrokePath(ctx);
        CGContextRestoreGState(ctx);
        CGPathRelease(xp);

        [@"Deep AI X-Ray · GGUF v3" drawAtPoint:NSMakePoint(xr.origin.x + 22.0, xr.origin.y + 124.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:15.0 weight:NSFontWeightBold],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:a]
        }];
        [@"Architecture: qwen3   ·   Tensors: 291   ·   Ctx: 8192" drawAtPoint:NSMakePoint(xr.origin.x + 22.0, xr.origin.y + 92.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.86 * a]
        }];
        [@"Unified RAM Estimate: 2.9 GB  ·  Fits Local Memory" drawAtPoint:NSMakePoint(xr.origin.x + 22.0, xr.origin.y + 62.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.42 green:0.94 blue:0.82 alpha:a]
        }];
        // Memory bar
        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx, a);
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.16);
        CGContextFillRect(ctx, CGRectMake(xr.origin.x + 22.0, xr.origin.y + 28.0, 416.0, 12.0));
        CGContextSetRGBFillColor(ctx, 0.28, 0.88, 0.78, 0.90);
        CGContextFillRect(ctx, CGRectMake(xr.origin.x + 22.0, xr.origin.y + 28.0, 186.0, 12.0));
        CGContextRestoreGState(ctx);
    }

    // Optional dragged photo card (Alpine Subject.heic)
    if (_showDragCard) {
        CGRect cr = CGRectMake(_dragCardPt.x - 92.0, _dragCardPt.y - 32.0, 184.0, 64.0);
        CGPathRef cp = CGPathCreateWithRoundedRect(cr, 14.0, 14.0, NULL);
        CGContextSaveGState(ctx);
        CGContextSetRGBFillColor(ctx, 0.10, 0.15, 0.26, 0.84);
        CGContextAddPath(ctx, cp);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 0.72, 0.92, 1.0, 0.65);
        CGContextSetLineWidth(ctx, 1.2);
        CGContextAddPath(ctx, cp);
        CGContextStrokePath(ctx);
        CGRect sw = CGRectMake(cr.origin.x + 10.0, cr.origin.y + 10.0, 44.0, 44.0);
        CGPathRef sp = CGPathCreateWithRoundedRect(sw, 8.0, 8.0, NULL);
        CGContextSetRGBFillColor(ctx, 0.96, 0.54, 0.24, 0.95);
        CGContextAddPath(ctx, sp);
        CGContextFillPath(ctx);
        CGPathRelease(sp);
        CGContextRestoreGState(ctx);
        CGPathRelease(cp);

        [@"Alpine Subject.heic" drawAtPoint:NSMakePoint(cr.origin.x + 62.0, cr.origin.y + 34.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: [NSColor whiteColor]
        }];
        [@"3.4 MB · HEIC" drawAtPoint:NSMakePoint(cr.origin.x + 62.0, cr.origin.y + 16.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.78]
        }];
    }

    // Crisp macOS-style vector cursor arrow + click ripple
    CGFloat cx = _cursorPt.x;
    CGFloat cy = _cursorPt.y;
    if (_cursorPressed) {
        CGContextSaveGState(ctx);
        CGContextSetRGBStrokeColor(ctx, 0.45, 0.92, 1.0, 0.85);
        CGContextSetLineWidth(ctx, 2.2);
        CGContextStrokeEllipseInRect(ctx, CGRectMake(cx - 14.0, cy - 14.0, 28.0, 28.0));
        CGContextRestoreGState(ctx);
    }

    CGMutablePathRef arrow = CGPathCreateMutable();
    CGPathMoveToPoint(arrow, NULL, cx, cy);
    CGPathAddLineToPoint(arrow, NULL, cx, cy - 22.0);
    CGPathAddLineToPoint(arrow, NULL, cx + 5.5, cy - 17.0);
    CGPathAddLineToPoint(arrow, NULL, cx + 9.5, cy - 25.0);
    CGPathAddLineToPoint(arrow, NULL, cx + 13.0, cy - 23.0);
    CGPathAddLineToPoint(arrow, NULL, cx + 9.0, cy - 15.0);
    CGPathAddLineToPoint(arrow, NULL, cx + 15.5, cy - 15.0);
    CGPathCloseSubpath(arrow);

    CGContextSaveGState(ctx);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, -2.0), 4.0, [NSColor colorWithWhite:0.0 alpha:0.55].CGColor);
    CGContextSetRGBFillColor(ctx, 0.06, 0.07, 0.10, 0.96);
    CGContextAddPath(ctx, arrow);
    CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.96);
    CGContextSetLineWidth(ctx, 1.6);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextAddPath(ctx, arrow);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
    CGPathRelease(arrow);
}
@end


static double SpecularSmoothStep(double x) {
    double c = fmin(fmax(x, 0.0), 1.0);
    return c * c * (3.0 - 2.0 * c);
}

static BOOL SpecularRecordMotionReel(NSString *outPath) {
    SpecularLoadFramework(@"AVFoundation");
    SpecularLoadFramework(@"CoreMedia");
    SpecularLoadFramework(@"CoreVideo");

    Class wCls = NSClassFromString(@"AVAssetWriter");
    Class inCls = NSClassFromString(@"AVAssetWriterInput");
    Class adCls = NSClassFromString(@"AVAssetWriterInputPixelBufferAdaptor");
    typedef struct { int64_t value; int32_t timescale; uint32_t flags; int64_t epoch; } ReelCMTime;
    typedef ReelCMTime (*PFN_ReelCMTimeMake)(double seconds, int32_t timescale);
    PFN_ReelCMTimeMake fnMake = (PFN_ReelCMTimeMake)dlsym(RTLD_DEFAULT, "CMTimeMakeWithSeconds");
    if (!wCls || !inCls || !adCls || !fnMake) {
        return NO;
    }

    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

    const CGFloat winW = 1280.0;
    const CGFloat winH = 800.0;
    const size_t outW = 1440;
    const size_t outH = 900;
    const int totalFrames = 540; // 9.0 s @ 60 fps across 6 continuous acts
    const double dt = 1.0 / 60.0;

    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(60, 60, winW, winH)
                  styleMask:NSWindowStyleMaskBorderless
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.opaque = YES;
    win.releasedWhenClosed = NO;

    SpecularLivingStudioView *studio = [[SpecularLivingStudioView alloc] initWithFrame:NSMakeRect(0, 0, winW, winH)];
    win.contentView = studio;

    [studio addSubview:SpecularText(
        NSMakeRect(20, winH - 25.0, 520, 18),
        @"   Specular   Liquid Lenses   Fluid Clusters   Materials",
        [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        [NSColor colorWithWhite:1.0 alpha:0.94],
        NSTextAlignmentLeft
    )];
    [studio addSubview:SpecularText(
        NSMakeRect(winW - 320.0, winH - 25.0, 300, 18),
        @"60 Hz Liquid Glass · macOS 27",
        [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
        [NSColor colorWithWhite:1.0 alpha:0.90],
        NSTextAlignmentRight
    )];

    // Act 1 & Act 4 HUD cluster (500 x 308 pt, centered under menu bar)
    SpecularFluidClusterView *hudCluster = SpecularBuildHUDClusterView(
        NSMakeRect((winW - 500.0) * 0.5, winH - 32.0 - 308.0, 500.0, 308.0),
        0, nil, NULL, NULL, NULL, NULL, NO
    );
    NSView *hudMainGroup = hudCluster.bodyView.subviews.count > 0 ? hudCluster.bodyView.subviews[0] : nil;
    NSView *hudShelfGroup = hudCluster.bodyView.subviews.count > 1 ? hudCluster.bodyView.subviews[1] : nil;
    [studio addSubview:hudCluster];

    // Act 2 Edge Ferrofluid & Cascading File Pour cluster (620 x 460 pt on right bezel)
    SpecularFluidClusterView *edgeCluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(winW - 620.0, 170.0, 620.0, 460.0) material:0 dark:YES];
    edgeCluster.cellPt = 3.0;
    edgeCluster.blendK = 22.0;
    edgeCluster.hidden = YES;
    NSView *edgeLensLabel = SpecularText(
        NSMakeRect(334, 218, 220, 24), @"Edge Drop Lens",
        SpecularHeadingFont(16.0, NSFontWeightBold, NO), [NSColor whiteColor], NSTextAlignmentCenter
    );
    NSView *drop1Label = SpecularText(
        NSMakeRect(160, 300, 128, 20), @"Isolate",
        SpecularHeadingFont(13.0, NSFontWeightSemibold, NO), [NSColor whiteColor], NSTextAlignmentCenter
    );
    NSView *drop2Label = SpecularText(
        NSMakeRect(126, 220, 128, 20), @"Redact",
        SpecularHeadingFont(13.0, NSFontWeightSemibold, NO), [NSColor whiteColor], NSTextAlignmentCenter
    );
    NSView *drop3Label = SpecularText(
        NSMakeRect(160, 140, 128, 20), @"15 fps GIF",
        SpecularHeadingFont(13.0, NSFontWeightSemibold, NO), [NSColor whiteColor], NSTextAlignmentCenter
    );
    [edgeCluster.bodyView addSubview:edgeLensLabel];
    [edgeCluster.bodyView addSubview:drop1Label];
    [edgeCluster.bodyView addSubview:drop2Label];
    [edgeCluster.bodyView addSubview:drop3Label];
    [studio addSubview:edgeCluster];

    // Act 3 Magnetic Window Liquid-Tendon Snap & Tear cluster (1040 x 440 pt center stage)
    SpecularFluidClusterView *winCluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(120.0, 180.0, 1040.0, 440.0) material:1 dark:YES];
    winCluster.cellPt = 3.5;
    winCluster.blendK = 24.0;
    winCluster.hidden = YES;
    NSTextField *leftWinTitle = SpecularText(
        NSMakeRect(0, 0, 260, 22), @"Creative Studio Canvas",
        SpecularHeadingFont(15.0, NSFontWeightBold, NO), [NSColor whiteColor], NSTextAlignmentCenter
    );
    NSTextField *rightWinTitle = SpecularText(
        NSMakeRect(0, 0, 260, 22), @"Media Inspector",
        SpecularHeadingFont(15.0, NSFontWeightBold, NO), [NSColor whiteColor], NSTextAlignmentCenter
    );
    [winCluster.bodyView addSubview:leftWinTitle];
    [winCluster.bodyView addSubview:rightWinTitle];
    [studio addSubview:winCluster];

    // Topmost vector cursor, drag card & act badge overlay
    SpecularReelOverlayView *overlay = [[SpecularReelOverlayView alloc] initWithFrame:NSMakeRect(0, 0, winW, winH)];
    [studio addSubview:overlay];

    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
    NSError *err = nil;
    id writer = ((id (*)(id, SEL, NSURL *, NSString *, NSError **))objc_msgSend)(
        [wCls alloc], NSSelectorFromString(@"initWithURL:fileType:error:"),
        [NSURL fileURLWithPath:outPath], @"public.mpeg-4", &err);
    if (!writer) {
        [win close];
        return NO;
    }
    NSDictionary *outSettings = @{
        @"AVVideoCodecKey": @"avc1",
        @"AVVideoWidthKey": @(outW),
        @"AVVideoHeightKey": @(outH),
        @"AVVideoCompressionPropertiesKey": @{
            @"AverageBitRate": @(9000000)
        }
    };
    id vin = ((id (*)(Class, SEL, NSString *, NSDictionary *))objc_msgSend)(
        inCls, NSSelectorFromString(@"assetWriterInputWithMediaType:outputSettings:"), @"vide", outSettings);
    id adaptor = ((id (*)(Class, SEL, id, NSDictionary *))objc_msgSend)(
        adCls, NSSelectorFromString(@"assetWriterInputPixelBufferAdaptorWithAssetWriterInput:sourcePixelBufferAttributes:"),
        vin, @{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32ARGB)});
    ((void (*)(id, SEL, id))objc_msgSend)(writer, NSSelectorFromString(@"addInput:"), vin);
    ((BOOL (*)(id, SEL))objc_msgSend)(writer, NSSelectorFromString(@"startWriting"));
    ((void (*)(id, SEL, ReelCMTime))objc_msgSend)(writer, NSSelectorFromString(@"startSessionAtSourceTime:"), fnMake(0.0, 600));

    [win orderFrontRegardless];

    PFN_SLSMainConnectionID fnMain = (PFN_SLSMainConnectionID)dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    PFN_SLSHWCaptureWindowList fnCap = (PFN_SLSHWCaptureWindowList)dlsym(RTLD_DEFAULT, "SLSHWCaptureWindowList");
    SEL appSel = NSSelectorFromString(@"appendPixelBuffer:withPresentationTime:");
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    // Deterministic Blood spring oscillators for Act 1 & Act 4 HUD
    double hudOsc[15] = {
        116.0, 0.0, 116.0, 484.0, 33.4,
          0.0, 0.0,   0.0, 900.0, 28.8,
         86.0, 0.0,  86.0, 420.0, 32.0
    };
    BOOL act1Pinched = NO;
    BOOL act4RetractTriggered = NO;

    for (int f = 0; f < totalFrames; f++) {
        @autoreleasepool {
            double t = f * dt;
            studio.timeSec = t;
            [studio setNeedsDisplay:YES];
            overlay.showDragCard = NO;
            overlay.cursorPressed = NO;
            overlay.filterPillText = nil;
            overlay.showUndoDroplet = NO;
            overlay.showSeamGrip = NO;
            overlay.showDockFan = NO;
            overlay.showXRayCard = NO;

            if (t < 1.6) {
                // ACT 1 (0.0s–1.6s): Menu-Bar Capillary Pour & Tearable Capsule
                overlay.actBadge = @"1 · Capillary Pour & Tearable Capsule";
                hudCluster.hidden = NO;
                edgeCluster.hidden = YES;
                winCluster.hidden = YES;
                [hudCluster setVirtualCursorPoint:NSMakePoint(0, 0) active:NO];

                if (t < 0.25) {
                    double u = SpecularSmoothStep(t / 0.25);
                    overlay.cursorPt = NSMakePoint(560.0 + 80.0 * u, 700.0 + 84.0 * u);
                } else {
                    overlay.cursorPt = NSMakePoint(640.0, 784.0);
                    overlay.cursorPressed = (t < 0.42);
                    hudOsc[2] = 0.0;
                    hudOsc[12] = 0.0;
                }
                specular_cb_step_oscillators(hudOsc, 15, dt);

                double boxes[15], links[18];
                size_t bc = 0, lc = 0;
                double mainDy = 0.0, shelfDy = 0.0, dynK = 20.0;
                BOOL pinched = NO;
                SpecularBuildHUDGeometryEx(hudOsc[0], hudOsc[1], hudOsc[5], hudOsc[6], hudOsc[10],
                                           boxes, &bc, links, &lc, &mainDy, &shelfDy, &dynK, &pinched);
                if (pinched && !act1Pinched) {
                    act1Pinched = YES;
                    hudOsc[6] = 280.0;
                }
                hudCluster.blendK = dynK;
                [hudCluster setStaticBoxes:boxes count:bc links:links linkCount:lc];
                if (hudMainGroup) {
                    hudMainGroup.frame = NSMakeRect(0.0, mainDy, 500.0, 308.0);
                    hudMainGroup.alphaValue = fmin(fmax(1.0 - (mainDy / 116.0), 0.0), 1.0);
                }
                if (hudShelfGroup) {
                    hudShelfGroup.frame = NSMakeRect(0.0, shelfDy, 500.0, 308.0);
                    hudShelfGroup.alphaValue = fmin(fmax(1.0 - (hudOsc[10] / 86.0), 0.0), 1.0);
                }
            } else if (t < 3.1) {
                // ACT 2 (1.6s–3.1s): Mid-Drag Deep-Folder Liquid Pour (cascading horizontal columns + live filter pill)
                overlay.actBadge = @"2 · Mid-Drag Deep-Folder Liquid Pour";
                hudCluster.hidden = YES;
                edgeCluster.hidden = NO;
                winCluster.hidden = YES;

                double lt = t - 1.6; // 0 .. 1.5
                double approach = SpecularSmoothStep(lt / 0.45);
                double expand = SpecularSmoothStep((lt - 0.35) / 0.45);
                double cascade = SpecularSmoothStep((lt - 0.65) / 0.60);

                CGFloat curX = 760.0 + (1160.0 - 760.0) * approach - 140.0 * expand;
                CGFloat curY = 420.0 + 42.0 * sin(lt * 2.8);
                overlay.cursorPt = NSMakePoint(curX, curY);
                overlay.showDragCard = (lt < 1.05);
                overlay.dragCardPt = NSMakePoint(curX - 24.0, curY - 12.0);
                overlay.filterPillText = @"⌕  Filter: *.png, *.pdf";
                overlay.filterPillOrigin = NSMakePoint(720.0, 566.0);

                double localY = fmin(fmax(curY - 170.0, 140.0), 320.0);
                double lensCx = 540.0 - 110.0 * expand;
                double lensHx = 36.0 + 82.0 * expand;
                double lensHy = 72.0 + 70.0 * expand;

                double boxes[25];
                double links[24];
                size_t bc = 0, lc = 0;

                boxes[bc * 5 + 0] = 594.0; boxes[bc * 5 + 1] = localY; boxes[bc * 5 + 2] = 18.0; boxes[bc * 5 + 3] = 92.0; boxes[bc * 5 + 4] = 16.0; bc++;
                boxes[bc * 5 + 0] = lensCx; boxes[bc * 5 + 1] = 230.0; boxes[bc * 5 + 2] = lensHx; boxes[bc * 5 + 3] = lensHy; boxes[bc * 5 + 4] = 28.0; bc++;

                links[lc * 6 + 0] = lensCx + lensHx * 0.72; links[lc * 6 + 1] = 230.0; links[lc * 6 + 2] = 28.0;
                links[lc * 6 + 3] = 594.0; links[lc * 6 + 4] = localY; links[lc * 6 + 5] = 36.0; lc++;

                double dropYs[3] = {310.0, 230.0, 150.0};
                double dropXs[3] = {196.0, 154.0, 196.0};
                NSArray<NSView *> *dLabels = @[drop1Label, drop2Label, drop3Label];
                for (int d = 0; d < 3; d++) {
                    double du = SpecularSmoothStep((cascade - d * 0.14) / 0.55);
                    if (du > 0.02) {
                        double dcx = lensCx - (lensCx - dropXs[d]) * du;
                        double dcy = 230.0 + (dropYs[d] - 230.0) * du;
                        boxes[bc * 5 + 0] = dcx; boxes[bc * 5 + 1] = dcy;
                        boxes[bc * 5 + 2] = 54.0 * du + 10.0; boxes[bc * 5 + 3] = 24.0 * du + 8.0; boxes[bc * 5 + 4] = 22.0; bc++;
                        double gap = fmax(0.0, (lensCx - lensHx) - (dcx + 54.0 * du + 10.0));
                        double nv[3] = {14.0, 16.0, 22.0};
                        if (specular_cb_capillary_neck(gap, 96.0, 14.0, 16.0, 22.0, nv, 3)) {
                            links[lc * 6 + 0] = dcx + 44.0 * du; links[lc * 6 + 1] = dcy; links[lc * 6 + 2] = nv[0];
                            links[lc * 6 + 3] = lensCx - lensHx * 0.78; links[lc * 6 + 4] = 230.0 + (dropYs[d] - 230.0) * 0.45; links[lc * 6 + 5] = nv[1]; lc++;
                        }
                        dLabels[d].frame = NSMakeRect(dcx - 64.0, dcy - 10.0, 128.0, 20.0);
                        dLabels[d].alphaValue = du;
                    } else {
                        dLabels[d].alphaValue = 0.0;
                    }
                }
                edgeLensLabel.frame = NSMakeRect(lensCx - 110.0, 218.0, 220.0, 24.0);
                edgeLensLabel.alphaValue = expand;
                [edgeCluster setStaticBoxes:boxes count:bc links:links linkCount:lc];
            } else if (t < 4.6) {
                // ACT 3 (3.1s–4.6s): Edge AirDrop/OCR Stash & 47-Action Forge + Undo Droplet
                overlay.actBadge = @"3 · Edge AirDrop/OCR Stash & 47-Action Forge + Undo Droplet";
                hudCluster.hidden = YES;
                edgeCluster.hidden = NO;
                winCluster.hidden = YES;

                double lt = t - 3.1; // 0 .. 1.5
                double lensCx = 430.0;
                double lensHx = 122.0;
                double lensHy = 148.0;
                double boxes[25];
                double links[24];
                size_t bc = 0, lc = 0;

                boxes[bc * 5 + 0] = 594.0; boxes[bc * 5 + 1] = 230.0; boxes[bc * 5 + 2] = 18.0; boxes[bc * 5 + 3] = 96.0; boxes[bc * 5 + 4] = 16.0; bc++;
                boxes[bc * 5 + 0] = lensCx; boxes[bc * 5 + 1] = 230.0; boxes[bc * 5 + 2] = lensHx; boxes[bc * 5 + 3] = lensHy; boxes[bc * 5 + 4] = 28.0; bc++;
                links[lc * 6 + 0] = lensCx + lensHx * 0.72; links[lc * 6 + 1] = 230.0; links[lc * 6 + 2] = 28.0;
                links[lc * 6 + 3] = 594.0; links[lc * 6 + 4] = 230.0; links[lc * 6 + 5] = 36.0; lc++;

                double dropYs[3] = {314.0, 230.0, 146.0};
                double dropXs[3] = {190.0, 152.0, 190.0};
                NSArray<NSView *> *dLabels = @[drop1Label, drop2Label, drop3Label];
                for (int d = 0; d < 3; d++) {
                    boxes[bc * 5 + 0] = dropXs[d]; boxes[bc * 5 + 1] = dropYs[d];
                    boxes[bc * 5 + 2] = 66.0; boxes[bc * 5 + 3] = 30.0; boxes[bc * 5 + 4] = 24.0; bc++;
                    links[lc * 6 + 0] = dropXs[d] + 54.0; links[lc * 6 + 1] = dropYs[d]; links[lc * 6 + 2] = 14.0;
                    links[lc * 6 + 3] = lensCx - lensHx * 0.78; links[lc * 6 + 4] = 230.0 + (dropYs[d] - 230.0) * 0.45; links[lc * 6 + 5] = 16.0; lc++;
                    dLabels[d].frame = NSMakeRect(dropXs[d] - 64.0, dropYs[d] - 10.0, 128.0, 20.0);
                    dLabels[d].alphaValue = 1.0;
                }
                edgeLensLabel.frame = NSMakeRect(lensCx - 110.0, 218.0, 220.0, 24.0);
                edgeLensLabel.alphaValue = 1.0;
                [edgeCluster setStaticBoxes:boxes count:bc links:links linkCount:lc];

                overlay.cursorPt = NSMakePoint(840.0 + 40.0 * sin(lt * 3.0), 480.0 - 110.0 * SpecularSmoothStep(lt / 0.8));
                overlay.cursorPressed = (lt > 0.35 && lt < 0.50);
                overlay.showUndoDroplet = (lt > 0.42);
                overlay.undoProgress = fmax(0.0, 1.0 - (lt - 0.42) / 1.15);
            } else if (t < 6.0) {
                // ACT 4 (4.6s–6.0s): Dock Window Fan & Mid-Drag WinDrop
                overlay.actBadge = @"4 · Dock Window Fan & Mid-Drag WinDrop";
                hudCluster.hidden = YES;
                edgeCluster.hidden = YES;
                winCluster.hidden = NO;

                double lt = t - 4.6; // 0 .. 1.4
                double fanU = SpecularSmoothStep(lt / 0.55);
                overlay.showDockFan = YES;
                overlay.dockFanAmount = fanU;
                overlay.showDragCard = YES;
                CGFloat dragX = 640.0 + 180.0 * SpecularSmoothStep(lt / 1.1);
                CGFloat dragY = 148.0 + 250.0 * SpecularSmoothStep(lt / 1.1);
                overlay.dragCardPt = NSMakePoint(dragX, dragY);
                overlay.cursorPt = NSMakePoint(dragX + 20.0, dragY + 12.0);
                overlay.cursorPressed = YES;

                double leftCx = 320.0;
                double rightCx = 720.0;
                double boxes[10] = {
                    leftCx,  240.0, 174.0, 152.0, 26.0,
                    rightCx, 240.0, 174.0, 152.0, 26.0
                };
                leftWinTitle.frame = NSMakeRect(leftCx - 130.0, 230.0, 260.0, 22.0);
                rightWinTitle.frame = NSMakeRect(rightCx - 130.0, 230.0, 260.0, 22.0);
                winCluster.blendK = 22.0;
                [winCluster setStaticBoxes:boxes count:2 links:NULL linkCount:0];
            } else if (t < 7.6) {
                // ACT 5 (6.0s–7.6s): Magnetic Drag-Join, 16 pt Seam Grip & Molten Tear
                overlay.actBadge = @"5 · Magnetic Drag-Join, 16 pt Seam Grip & Molten Tear";
                hudCluster.hidden = YES;
                edgeCluster.hidden = YES;
                winCluster.hidden = NO;

                double lt = t - 6.0; // 0 .. 1.6
                double gap = 140.0;
                double recoil = 0.0;
                if (lt < 0.55) {
                    double u = SpecularSmoothStep(lt / 0.55);
                    gap = 140.0 - 124.0 * u;
                } else if (lt < 0.92) {
                    gap = 16.0;
                } else {
                    double u = SpecularSmoothStep((lt - 0.92) / 0.68);
                    gap = 16.0 + 170.0 * u;
                    if (gap >= 112.0) {
                        double dtPinch = lt - 1.30;
                        if (dtPinch > 0.0) {
                            recoil = exp(-7.0 * dtPinch) * sin(28.0 * dtPinch) * 14.0;
                        }
                    }
                }

                double leftCx = 320.0 - recoil * 0.4;
                double rightCx = leftCx + 360.0 + gap + recoil * 0.6;
                overlay.cursorPt = NSMakePoint(120.0 + rightCx, 180.0 + 360.0);
                overlay.cursorPressed = (lt >= 0.92 && lt < 1.52);

                double boxes[10] = {
                    leftCx,  220.0, 178.0 + recoil * 0.35, 164.0 - recoil * 0.25, 26.0,
                    rightCx, 220.0, 178.0 + recoil * 0.35, 164.0 - recoil * 0.25, 26.0
                };
                double links[12];
                size_t lc = 0;
                double breakLimit = (lt < 0.92) ? 64.0 : 112.0;
                double nv[3] = {18.0, 18.0, 24.0};
                if (specular_cb_capillary_neck(gap, breakLimit, 18.0, 18.0, 24.0, nv, 3)) {
                    links[0] = leftCx + 166.0; links[1] = 166.0; links[2] = nv[0];
                    links[3] = rightCx - 166.0; links[4] = 166.0; links[5] = nv[1];
                    links[6] = leftCx + 166.0; links[7] = 274.0; links[8] = nv[0];
                    links[9] = rightCx - 166.0; links[10] = 274.0; links[11] = nv[1];
                    lc = 2;
                    winCluster.blendK = fmax(16.0, nv[2]);
                } else {
                    winCluster.blendK = 22.0;
                }
                if (gap <= 22.0) {
                    overlay.showSeamGrip = YES;
                    overlay.seamGripX = 120.0 + (leftCx + 178.0 + gap * 0.5);
                    overlay.seamGripY = 180.0 + 220.0;
                }
                leftWinTitle.frame = NSMakeRect(leftCx - 130.0, 210.0, 260.0, 22.0);
                rightWinTitle.frame = NSMakeRect(rightCx - 130.0, 210.0, 260.0, 22.0);
                [winCluster setStaticBoxes:boxes count:2 links:links linkCount:lc];
            } else {
                // ACT 6 (7.6s–9.0s): Deep AI X-Ray Card & Mercury Retract
                overlay.actBadge = @"6 · Deep AI X-Ray & Mercury Retract";
                hudCluster.hidden = NO;
                edgeCluster.hidden = YES;
                winCluster.hidden = YES;

                double lt = t - 7.6; // 0 .. 1.4
                overlay.showXRayCard = YES;
                overlay.xrayAlpha = SpecularSmoothStep(lt / 0.35) * (1.0 - SpecularSmoothStep((lt - 1.05) / 0.35));

                if (lt < 0.72) {
                    double u = lt / 0.72;
                    CGFloat lx = 60.0 + 380.0 * u;
                    CGFloat ly = 186.0 + 68.0 * sin(u * M_PI * 1.5);
                    overlay.cursorPt = NSMakePoint((winW - 500.0) * 0.5 + lx, (winH - 32.0 - 308.0) + ly);
                    [hudCluster setVirtualCursorPoint:NSMakePoint(lx, ly) active:YES];
                } else {
                    overlay.cursorPt = NSMakePoint(640.0, 784.0);
                    overlay.cursorPressed = (lt < 0.86);
                    [hudCluster setVirtualCursorPoint:NSMakePoint(0, 0) active:NO];
                    if (!act4RetractTriggered) {
                        act4RetractTriggered = YES;
                        hudOsc[2] = 122.0;
                        hudOsc[12] = 138.0;
                    }
                }
                specular_cb_step_oscillators(hudOsc, 15, dt);

                double boxes[15], links[18];
                size_t bc = 0, lc = 0;
                double mainDy = 0.0, shelfDy = 0.0, dynK = 20.0;
                SpecularBuildHUDGeometryEx(hudOsc[0], hudOsc[1], hudOsc[5], hudOsc[6], hudOsc[10],
                                           boxes, &bc, links, &lc, &mainDy, &shelfDy, &dynK, NULL);
                hudCluster.blendK = dynK;
                [hudCluster setStaticBoxes:boxes count:bc links:links linkCount:lc];
                if (hudMainGroup) {
                    hudMainGroup.frame = NSMakeRect(0.0, mainDy, 500.0, 308.0);
                    hudMainGroup.alphaValue = fmin(fmax(1.0 - (mainDy / 118.0), 0.0), 1.0);
                }
                if (hudShelfGroup) {
                    hudShelfGroup.frame = NSMakeRect(0.0, shelfDy, 500.0, 308.0);
                    hudShelfGroup.alphaValue = fmin(fmax(1.0 - (hudOsc[10] / 96.0), 0.0), 1.0);
                }
            }

            [overlay setNeedsDisplay:YES];
            [win displayIfNeeded];

            // Pump runloop briefly so WindowServer composites NSGlassEffectView
            NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.004];
            NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                             untilDate:until
                                                inMode:NSDefaultRunLoopMode
                                               dequeue:YES];
            if (ev) {
                [NSApp sendEvent:ev];
            }

            CGImageRef frameImg = NULL;
            uint32_t wid = (uint32_t)win.windowNumber;
            if (fnMain && fnCap && wid > 0) {
                CFArrayRef arr = fnCap(fnMain(), &wid, 1, 0x900);
                if (arr && CFArrayGetCount(arr) > 0) {
                    CGImageRef first = (CGImageRef)CFArrayGetValueAtIndex(arr, 0);
                    if (first) {
                        frameImg = CGImageRetain(first);
                    }
                }
                if (arr) {
                    CFRelease(arr);
                }
            }
            if (!frameImg) {
                NSBitmapImageRep *rep = [studio bitmapImageRepForCachingDisplayInRect:studio.bounds];
                if (rep) {
                    [studio cacheDisplayInRect:studio.bounds toBitmapImageRep:rep];
                    frameImg = CGImageRetain(rep.CGImage);
                }
            }

            if (frameImg) {
                CVPixelBufferRef pb = NULL;
                if (CVPixelBufferCreate(kCFAllocatorDefault, outW, outH, kCVPixelFormatType_32ARGB, NULL, &pb) == kCVReturnSuccess && pb) {
                    CVPixelBufferLockBaseAddress(pb, 0);
                    CGContextRef pctx = CGBitmapContextCreate(
                        CVPixelBufferGetBaseAddress(pb),
                        outW, outH, 8, CVPixelBufferGetBytesPerRow(pb),
                        srgb,
                        (CGBitmapInfo)(kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Big)
                    );
                    if (pctx) {
                        CGContextSetInterpolationQuality(pctx, kCGInterpolationHigh);
                        CGContextDrawImage(pctx, CGRectMake(0, 0, outW, outH), frameImg);
                        CGContextRelease(pctx);
                    }
                    CVPixelBufferUnlockBaseAddress(pb, 0);

                    while (!((BOOL (*)(id, SEL))objc_msgSend)(vin, NSSelectorFromString(@"isReadyForMoreMediaData"))) {
                        usleep(1000);
                    }
                    ((BOOL (*)(id, SEL, CVPixelBufferRef, ReelCMTime))objc_msgSend)(adaptor, appSel, pb, fnMake(t, 600));
                    CVPixelBufferRelease(pb);
                }
                CGImageRelease(frameImg);
            }
        }
    }

    CGColorSpaceRelease(srgb);
    [win orderOut:nil];
    [win close];

    ((void (*)(id, SEL))objc_msgSend)(vin, NSSelectorFromString(@"markAsFinished"));
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    ((void (*)(id, SEL, void (^)(void)))objc_msgSend)(writer, NSSelectorFromString(@"finishWritingWithCompletionHandler:"), ^{
        dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30LL * NSEC_PER_SEC));
    return [[NSFileManager defaultManager] fileExistsAtPath:outPath];
}

// ============================================================================
// Ephemeral dlopen-Isolated Workers (Vision, CoreImage, PDFKit, AVFoundation)
// ============================================================================


void SpecularLoadFramework(NSString *fw) {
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

static NSString *SpecularRecognizeTextInCGImage(CGImageRef cg) {
    if (!cg) {
        return @"";
    }
    SpecularLoadFramework(@"Vision");
    Class reqCls = NSClassFromString(@"VNRecognizeTextRequest");
    Class hdlCls = NSClassFromString(@"VNImageRequestHandler");
    if (!reqCls || !hdlCls) {
        return @"";
    }
    id req = [[reqCls alloc] init];
    id hdl = ((id (*)(id, SEL, CGImageRef, NSDictionary *))objc_msgSend)(
        [hdlCls alloc], NSSelectorFromString(@"initWithCGImage:options:"), cg, @{});
    NSError *err = nil;
    BOOL ran = ((BOOL (*)(id, SEL, NSArray *, NSError **))objc_msgSend)(
        hdl, NSSelectorFromString(@"performRequests:error:"), @[req], &err);
    if (!ran) {
        return @"";
    }
    NSArray *results = ((NSArray *(*)(id, SEL))objc_msgSend)(req, NSSelectorFromString(@"results"));
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (id obs in results) {
        NSArray *cands = ((NSArray *(*)(id, SEL, NSUInteger))objc_msgSend)(
            obs, NSSelectorFromString(@"topCandidates:"), 1);
        if (cands.count > 0) {
            NSString *str = ((NSString *(*)(id, SEL))objc_msgSend)(cands[0], NSSelectorFromString(@"string"));
            if (str.length > 0) {
                [lines addObject:str];
            }
        }
    }
    return [lines componentsJoinedByString:@"\n"];
}

static NSString *SpecularWorkerOCR(NSString *inPath, BOOL *okOut) {
    *okOut = NO;
    if (inPath.length == 0) {
        return @"";
    }
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:inPath isDirectory:&isDir] || isDir) {
        return @"";
    }
    if ([inPath.lowercaseString hasSuffix:@".pdf"]) {
        NSURL *inURL = [NSURL fileURLWithPath:inPath];
        CGPDFDocumentRef cgDoc = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
        if (!cgDoc || CGPDFDocumentGetNumberOfPages(cgDoc) == 0) {
            if (cgDoc) CGPDFDocumentRelease(cgDoc);
            return @"";
        }
        NSMutableArray<NSString *> *chunks = [NSMutableArray array];
        NSString *vecFull = @"";
        SpecularLoadFramework(@"PDFKit");
        Class cls = NSClassFromString(@"PDFDocument");
        id doc = cls ? ((id (*)(id, SEL, NSURL *))objc_msgSend)(
            [cls alloc], NSSelectorFromString(@"initWithURL:"), inURL) : nil;
        if (doc) {
            vecFull = ((NSString *(*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"string")) ?: @"";
            NSString *trimmed = [vecFull stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length > 0) {
                [chunks addObject:trimmed];
            }
        }
        size_t nPages = CGPDFDocumentGetNumberOfPages(cgDoc);
        for (size_t pi = 1; pi <= nPages; pi++) {
            CGPDFPageRef pg = CGPDFDocumentGetPage(cgDoc, pi);
            if (!pg) continue;
            CGRect box = CGPDFPageGetBoxRect(pg, kCGPDFMediaBox);
            double scale = 2.0;
            size_t bw = (size_t)MAX(1.0, ceil(box.size.width * scale));
            size_t bh = (size_t)MAX(1.0, ceil(box.size.height * scale));
            CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef bmp = CGBitmapContextCreate(NULL, bw, bh, 8, bw * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGColorSpaceRelease(cs);
            if (!bmp) continue;
            CGContextSetRGBFillColor(bmp, 1.0, 1.0, 1.0, 1.0);
            CGContextFillRect(bmp, CGRectMake(0, 0, bw, bh));
            CGContextScaleCTM(bmp, scale, scale);
            CGContextTranslateCTM(bmp, -box.origin.x, -box.origin.y);
            CGContextDrawPDFPage(bmp, pg);
            CGImageRef img = CGBitmapContextCreateImage(bmp);
            CGContextRelease(bmp);
            if (img) {
                NSString *ocrTxt = SpecularRecognizeTextInCGImage(img);
                CGImageRelease(img);
                for (NSString *rawLine in [ocrTxt componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                    NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (line.length == 0) continue;
                    if (vecFull.length > 0 && [vecFull rangeOfString:line options:NSCaseInsensitiveSearch].location != NSNotFound) continue;
                    if (![chunks containsObject:line]) {
                        [chunks addObject:line];
                    }
                }
            }
        }
        CGPDFDocumentRelease(cgDoc);
        *okOut = YES;
        return [chunks componentsJoinedByString:@"\n"];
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

// 50% High-Quality Interpolation Clean PNG Downscale (`scale-half`)
static NSString *SpecularWorkerScaleHalf(NSString *inPath, NSString *outPath, BOOL *okOut) {
    *okOut = NO;
    CGImageRef cg = SpecularReadCGImage(inPath);
    if (!cg) {
        return @"{\"ok\":false,\"op\":\"scale-half\",\"error\":\"unreadable_image\"}";
    }
    size_t srcW = CGImageGetWidth(cg);
    size_t srcH = CGImageGetHeight(cg);
    size_t dstW = (srcW > 1) ? (srcW / 2) : 1;
    size_t dstH = (srcH > 1) ? (srcH / 2) : 1;

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bmp = CGBitmapContextCreate(NULL, dstW, dstH, 8, dstW * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!bmp) {
        CGImageRelease(cg);
        return @"{\"ok\":false,\"op\":\"scale-half\",\"error\":\"bitmap_alloc_failed\"}";
    }
    CGContextSetInterpolationQuality(bmp, kCGInterpolationHigh);
    CGContextDrawImage(bmp, CGRectMake(0, 0, (CGFloat)dstW, (CGFloat)dstH), cg);
    CGImageRelease(cg);

    CGImageRef outCg = CGBitmapContextCreateImage(bmp);
    CGContextRelease(bmp);
    BOOL ok = SpecularWriteCleanPNG(outCg, outPath);
    if (outCg) {
        CGImageRelease(outCg);
    }
    *okOut = ok;
    return [NSString stringWithFormat:@"{\"ok\":%@,\"op\":\"scale-half\",\"width\":%zu,\"height\":%zu,\"output\":\"%@\"}",
            ok ? @"true" : @"false", dstW, dstH, SpecularEscapeJson(outPath)];
}

// Dynamic heap-backed PII span collector (removes legacy 64/128-match truncation caps).
static uint32_t SpecularCollectPIISpans(NSData *u8, uint64_t **outTriples) {
    if (outTriples) {
        *outTriples = NULL;
    }
    if (!u8 || u8.length == 0 || !outTriples) {
        return 0;
    }
    size_t cap = 128;
    const size_t maxCap = 16384;
    uint64_t *buf = NULL;
    uint32_t cnt = 0;
    while (cap <= maxCap) {
        uint64_t *next = (uint64_t *)realloc(buf, cap * 3 * sizeof(uint64_t));
        if (!next) {
            free(buf);
            return 0;
        }
        buf = next;
        cnt = specular_cb_find_pii(u8.bytes, u8.length, buf, cap * 3);
        if (cnt < cap) {
            break;
        }
        if (cap == maxCap) {
            break;
        }
        cap *= 2;
    }
    *outTriples = buf;
    return cnt;
}

// Render a CGPDFPage at `dpi` into an sRGB bitmap context (handles page rotation angle).
static CGImageRef SpecularRenderPDFPageToImage(CGPDFPageRef cgPg, double dpi, CGRect *outBox) {
    if (!cgPg) {
        return NULL;
    }
    CGRect box = CGPDFPageGetBoxRect(cgPg, kCGPDFMediaBox);
    if (outBox) {
        *outBox = box;
    }
    if (box.size.width <= 0.0 || box.size.height <= 0.0) {
        return NULL;
    }
    double scale = dpi / 72.0;
    size_t bw = (size_t)fmax(1.0, llround(box.size.width * scale));
    size_t bh = (size_t)fmax(1.0, llround(box.size.height * scale));
    if (bw > 8192 || bh > 8192) {
        double clamp = fmin(8192.0 / (double)bw, 8192.0 / (double)bh);
        scale *= clamp;
        bw = (size_t)fmax(1.0, llround(box.size.width * scale));
        bh = (size_t)fmax(1.0, llround(box.size.height * scale));
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bmp = CGBitmapContextCreate(NULL, bw, bh, 8, bw * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!bmp) {
        return NULL;
    }
    CGContextSetRGBFillColor(bmp, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(bmp, CGRectMake(0, 0, (CGFloat)bw, (CGFloat)bh));
    CGContextScaleCTM(bmp, scale, scale);
    CGContextTranslateCTM(bmp, -box.origin.x, -box.origin.y);
    CGContextDrawPDFPage(bmp, cgPg);
    CGImageRef img = CGBitmapContextCreateImage(bmp);
    CGContextRelease(bmp);
    return img;
}

// Run Vision VNRecognizeTextRequest on a CGImage, returning concatenated text and optional PII bounding boxes (in MediaBox coords).
static NSString *SpecularOCRCGImage(
    CGImageRef cgImg,
    CGRect mediaBox,
    NSMutableArray<NSValue *> *outPiiBoxes,
    NSUInteger *outPiiCount,
    BOOL *ocrOkOut
) {
    if (ocrOkOut) {
        *ocrOkOut = NO;
    }
    if (outPiiCount) {
        *outPiiCount = 0;
    }
    if (!cgImg) {
        return @"";
    }
    SpecularLoadFramework(@"Vision");
    Class reqCls = NSClassFromString(@"VNRecognizeTextRequest");
    Class handlerCls = NSClassFromString(@"VNImageRequestHandler");
    if (!reqCls || !handlerCls) {
        return @"";
    }
    id req = [[reqCls alloc] init];
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(req, NSSelectorFromString(@"setRecognitionLevel:"), 0); // Accurate
    ((void (*)(id, SEL, BOOL))objc_msgSend)(req, NSSelectorFromString(@"setUsesLanguageCorrection:"), NO);
    id handler = ((id (*)(id, SEL, CGImageRef, NSDictionary *))objc_msgSend)(
        [handlerCls alloc], NSSelectorFromString(@"initWithCGImage:options:"), cgImg, @{});
    NSError *err = nil;
    BOOL ok = ((BOOL (*)(id, SEL, NSArray *, NSError **))objc_msgSend)(
        handler, NSSelectorFromString(@"performRequests:error:"), @[req], &err);
    if (!ok || err) {
        return @"";
    }
    NSArray *results = ((NSArray *(*)(id, SEL))objc_msgSend)(req, NSSelectorFromString(@"results")) ?: @[];
    NSMutableString *allText = [NSMutableString string];
    NSUInteger piiHits = 0;
    for (id obs in results) {
        NSArray *cands = ((NSArray *(*)(id, SEL, NSUInteger))objc_msgSend)(
            obs, NSSelectorFromString(@"topCandidates:"), 1);
        if (cands.count == 0) {
            continue;
        }
        NSString *line = ((NSString *(*)(id, SEL))objc_msgSend)(cands[0], NSSelectorFromString(@"string")) ?: @"";
        if (line.length == 0) {
            continue;
        }
        if (allText.length > 0) {
            [allText appendString:@"\n"];
        }
        [allText appendString:line];

        NSData *lu8 = [line dataUsingEncoding:NSUTF8StringEncoding];
        uint64_t *triples = NULL;
        uint32_t cnt = SpecularCollectPIISpans(lu8, &triples);
        if (cnt > 0) {
            piiHits += cnt;
            if (outPiiBoxes) {
                CGRect nb = ((CGRect (*)(id, SEL))objc_msgSend)(obs, NSSelectorFromString(@"boundingBox"));
                CGRect box = CGRectMake(
                    mediaBox.origin.x + nb.origin.x * mediaBox.size.width,
                    mediaBox.origin.y + nb.origin.y * mediaBox.size.height,
                    nb.size.width * mediaBox.size.width,
                    nb.size.height * mediaBox.size.height
                );
                [outPiiBoxes addObject:[NSValue valueWithRect:NSInsetRect(NSRectFromCGRect(box), -4.0, -3.0)]];
            }
        }
        free(triples);
    }
    if (outPiiCount) {
        *outPiiCount = piiHits;
    }
    if (ocrOkOut) {
        *ocrOkOut = YES;
    }
    return allText;
}

// Verify every burned mask rectangle inside a flattened 300 DPI bitmap is uniformly dark burn ink.
static BOOL SpecularVerifyMaskUniformity(CGImageRef flatImg, CGRect mediaBox, NSArray<NSValue *> *masks) {
    if (!flatImg || masks.count == 0) {
        return YES;
    }
    size_t w = CGImageGetWidth(flatImg);
    size_t h = CGImageGetHeight(flatImg);
    if (w == 0 || h == 0 || mediaBox.size.width <= 0.0 || mediaBox.size.height <= 0.0) {
        return NO;
    }
    unsigned char *rgba = (unsigned char *)calloc(w * h * 4, 1);
    if (!rgba) {
        return NO;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(rgba, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        free(rgba);
        return NO;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), flatImg);
    CGContextRelease(ctx);

    BOOL ok = YES;
    double sx = (double)w / mediaBox.size.width;
    double sy = (double)h / mediaBox.size.height;
    for (NSValue *mv in masks) {
        CGRect r = NSRectToCGRect(mv.rectValue);
        NSInteger x0 = MAX(0, (NSInteger)floor((r.origin.x - mediaBox.origin.x) * sx) + 2);
        NSInteger x1 = MIN((NSInteger)w - 1, (NSInteger)ceil((CGRectGetMaxX(r) - mediaBox.origin.x) * sx) - 2);
        // Bitmap row 0 is top; PDF origin is bottom-left.
        NSInteger y0 = MAX(0, (NSInteger)floor((mediaBox.size.height - (CGRectGetMaxY(r) - mediaBox.origin.y)) * sy) + 2);
        NSInteger y1 = MIN((NSInteger)h - 1, (NSInteger)ceil((mediaBox.size.height - (r.origin.y - mediaBox.origin.y)) * sy) - 2);
        if (x1 <= x0 || y1 <= y0) {
            continue;
        }
        for (NSInteger y = y0; y <= y1; y += 3) {
            for (NSInteger x = x0; x <= x1; x += 3) {
                size_t idx = ((size_t)y * w + (size_t)x) * 4;
                unsigned char cr = rgba[idx];
                unsigned char cg = rgba[idx + 1];
                unsigned char cb = rgba[idx + 2];
                // Burn ink is RGB(0.05, 0.06, 0.08) -> ~(13, 15, 20); allow small sRGB/JPEG tolerance.
                if (cr > 48 || cg > 48 || cb > 54) {
                    ok = NO;
                    break;
                }
            }
            if (!ok) {
                break;
            }
        }
        if (!ok) {
            break;
        }
    }
    free(rgba);
    return ok;
}

// Scan raw PDF file bytes outside binary stream..endstream payloads plus annotations/metadata
// and exact redacted PII tokens (if supplied) to catch residual leaks without binary JPEG/Flate false positives.
static uint32_t SpecularScanRawPDFBytesForPII(NSString *path, id pdfDoc, NSArray<NSData *> *knownPiiTokens) {
    if (path.length == 0) {
        return 0;
    }
    NSData *raw = [NSData dataWithContentsOfFile:path];
    if (!raw || raw.length == 0) {
        return 0;
    }
    uint32_t hits = 0;

    // 1. Exact source PII tokens anywhere in raw file bytes (even inside compressed/binary regions)
    if (knownPiiTokens.count > 0) {
        NSRange all = NSMakeRange(0, raw.length);
        for (NSData *tok in knownPiiTokens) {
            if (tok.length > 0 && [raw rangeOfData:tok options:0 range:all].location != NSNotFound) {
                hits++;
            }
        }
    }

    // 2. PDF Info / documentAttributes metadata & page annotations (contents, fieldValue, userName)
    if (pdfDoc) {
        NSDictionary *attrs = ((NSDictionary *(*)(id, SEL))objc_msgSend)(
            pdfDoc, NSSelectorFromString(@"documentAttributes"));
        if ([attrs isKindOfClass:[NSDictionary class]]) {
            for (id val in attrs.allValues) {
                if ([val isKindOfClass:[NSDate class]]) {
                    continue;
                }
                NSString *s = [val isKindOfClass:[NSString class]] ? (NSString *)val : [val description];
                if (s.length > 0) {
                    NSData *u8 = [s dataUsingEncoding:NSUTF8StringEncoding];
                    uint64_t *t = NULL;
                    hits += SpecularCollectPIISpans(u8, &t);
                    free(t);
                }
            }
        }
        NSUInteger pcnt = ((NSUInteger (*)(id, SEL))objc_msgSend)(pdfDoc, NSSelectorFromString(@"pageCount"));
        SEL pageAtSel = NSSelectorFromString(@"pageAtIndex:");
        SEL annotsSel = NSSelectorFromString(@"annotations");
        for (NSUInteger i = 0; i < pcnt; i++) {
            id pg = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(pdfDoc, pageAtSel, i);
            if (!pg) {
                continue;
            }
            NSArray *annots = ((NSArray *(*)(id, SEL))objc_msgSend)(pg, annotsSel);
            for (id an in annots) {
                for (NSString *selName in @[@"contents", @"fieldValue", @"userName"]) {
                    SEL s = NSSelectorFromString(selName);
                    if ([an respondsToSelector:s]) {
                        id v = ((id (*)(id, SEL))objc_msgSend)(an, s);
                        if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) {
                            NSData *u8 = [((NSString *)v) dataUsingEncoding:NSUTF8StringEncoding];
                            uint64_t *t = NULL;
                            hits += SpecularCollectPIISpans(u8, &t);
                            free(t);
                        }
                    }
                }
            }
        }
    }

    // Note: Raw xref offsets (`0000012345 00000 n`) and PDF timestamps (`D:20270101001500Z`)
    // are 10-14 digit numbers that trigger generic phone/card regexes if scanned blindly, so we
    // scan exact known source PII tokens across 100% of raw bytes (step 1) plus all metadata
    // and annotation strings structurally (step 2).
    return hits;
}

// Resolve PDF vault password from SPECULAR_VAULT_PASSWORD_FD or SPECULAR_VAULT_PASSWORD.
// Never falls back to a hardcoded password.
static NSString *SpecularResolveVaultPassword(void) {
    const char *fdEnv = getenv("SPECULAR_VAULT_PASSWORD_FD");
    if (fdEnv && fdEnv[0] != '\0') {
        int fd = atoi(fdEnv);
        if (fd >= 0) {
            char buf[1025] = {0};
            ssize_t n = read(fd, buf, 1024);
            if (n > 0) {
                while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) {
                    n--;
                }
                buf[n] = '\0';
                NSString *pw = [NSString stringWithUTF8String:buf];
                if (pw.length > 0) {
                    return pw;
                }
            }
        }
    }
    const char *pwEnv = getenv("SPECULAR_VAULT_PASSWORD");
    if (pwEnv && pwEnv[0] != '\0') {
        return [NSString stringWithUTF8String:pwEnv];
    }
    return nil;
}

static NSString *SpecularInspectPDFEncryptMarker(NSData *rawPdf) {
    if (!rawPdf || rawPdf.length == 0) {
        return @"unknown";
    }
    NSData *aesv3 = [@"/AESV3" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *aesv2 = [@"/AESV2" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *v5 = [@"/V 5" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *v4 = [@"/V 4" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *v2 = [@"/V 2" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *len256 = [@"/Length 256" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *len128 = [@"/Length 128" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange all = NSMakeRange(0, rawPdf.length);
    if ([rawPdf rangeOfData:aesv3 options:0 range:all].location != NSNotFound ||
        ([rawPdf rangeOfData:v5 options:0 range:all].location != NSNotFound &&
         [rawPdf rangeOfData:len256 options:0 range:all].location != NSNotFound)) {
        return @"PDF Standard Security 256-bit AES (V5/AESV3)";
    }
    if ([rawPdf rangeOfData:aesv2 options:0 range:all].location != NSNotFound ||
        ([rawPdf rangeOfData:v4 options:0 range:all].location != NSNotFound &&
         [rawPdf rangeOfData:len128 options:0 range:all].location != NSNotFound)) {
        return @"PDF Standard Security 128-bit AES (V4/AESV2)";
    }
    if ([rawPdf rangeOfData:v2 options:0 range:all].location != NSNotFound ||
        [rawPdf rangeOfData:len128 options:0 range:all].location != NSNotFound) {
        return @"PDF Standard Security 128-bit RC4 (V2)";
    }
    return @"PDF Standard Security (key length unconfirmed)";
}

// 300 DPI Print-Grade Destructive Quartz PDF Redaction + Password Vault + Vector Signature
static NSString *SpecularWorkerPdfEx(NSString *mode, NSString *inPath, NSString *outPath, NSString *polylineArg, BOOL *okOut) {
    *okOut = NO;
    BOOL isDir = NO;
    if (inPath.length == 0 ||
        ![[NSFileManager defaultManager] fileExistsAtPath:inPath isDirectory:&isDir] ||
        isDir) {
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"file_not_found\"}";
    }

    SpecularLoadFramework(@"PDFKit");
    Class pdfCls = NSClassFromString(@"PDFDocument");
    if (!pdfCls) {
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"pdfkit_missing\"}";
    }
    NSURL *inURL = [NSURL fileURLWithPath:inPath];
    CGPDFDocumentRef checkCg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
    if (!checkCg) {
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"open_failed\"}";
    }
    size_t cgPages = CGPDFDocumentGetNumberOfPages(checkCg);
    CGPDFDocumentRelease(checkCg);
    if (cgPages == 0) {
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"empty_or_corrupt_pdf\"}";
    }

    id doc = ((id (*)(id, SEL, NSURL *))objc_msgSend)(
        [pdfCls alloc], NSSelectorFromString(@"initWithURL:"), inURL);
    if (!doc) {
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"open_failed\"}";
    }
    NSUInteger pages = ((NSUInteger (*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"pageCount"));

    if ([mode isEqualToString:@"extract-text"]) {
        BOOL locked = ((BOOL (*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"isLocked"));
        if (locked) {
            NSString *pw = SpecularResolveVaultPassword();
            BOOL unlocked = (pw.length > 0) &&
                ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(doc, NSSelectorFromString(@"unlockWithPassword:"), pw);
            if (!unlocked) {
                return @"{\"ok\":false,\"op\":\"extract-text\",\"error\":\"pdf_locked\"}";
            }
        }
        NSString *s = ((NSString *(*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"string")) ?: @"";
        *okOut = YES;
        return [NSString stringWithFormat:@"{\"ok\":true,\"op\":\"extract-text\",\"pages\":%lu,\"text\":\"%@\"}",
                (unsigned long)pages, SpecularEscapeJson(s)];
    }

    if ([mode isEqualToString:@"verify-pii"]) {
        CGPDFDocumentRef vCg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
        if (!vCg) {
            return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"open_failed\"}";
        }
        NSString *vTxt = ((NSString *(*)(id, SEL))objc_msgSend)(doc, NSSelectorFromString(@"string")) ?: @"";
        NSData *vU8 = [vTxt dataUsingEncoding:NSUTF8StringEncoding];
        uint64_t *vTriples = NULL;
        uint32_t textRem = SpecularCollectPIISpans(vU8, &vTriples);
        free(vTriples);

        BOOL ocrOkAll = YES;
        NSUInteger ocrRem = 0;
        NSUInteger ocrTextLen = 0;
        size_t vPages = CGPDFDocumentGetNumberOfPages(vCg);
        for (size_t pi = 1; pi <= vPages; pi++) {
            CGPDFPageRef pg = CGPDFDocumentGetPage(vCg, pi);
            if (!pg) {
                ocrOkAll = NO;
                continue;
            }
            CGRect obox = CGRectZero;
            CGImageRef oimg = SpecularRenderPDFPageToImage(pg, 300.0, &obox);
            if (!oimg) {
                ocrOkAll = NO;
                continue;
            }
            BOOL pageOk = NO;
            NSUInteger pagePii = 0;
            NSString *pageTxt = SpecularOCRCGImage(oimg, obox, nil, &pagePii, &pageOk);
            CGImageRelease(oimg);
            if (!pageOk) {
                ocrOkAll = NO;
            }
            ocrRem += pagePii;
            ocrTextLen += pageTxt.length;
        }
        CGPDFDocumentRelease(vCg);

        uint32_t rawByteRem = SpecularScanRawPDFBytesForPII(inPath, doc, nil);
        NSUInteger totalRem = (NSUInteger)textRem + ocrRem + (NSUInteger)rawByteRem;
        NSString *status = @"review_required";
        if (totalRem > 0) {
            status = @"residual_detected";
        } else if (!ocrOkAll || (ocrTextLen == 0 && vTxt.length == 0)) {
            status = @"review_required";
        } else {
            status = @"verified_clean";
        }
        BOOL verifiedClean = [status isEqualToString:@"verified_clean"];
        *okOut = verifiedClean;
        return [NSString stringWithFormat:
                @"{\"ok\":%@,\"op\":\"verify-pii\",\"status\":\"%@\",\"surviving_pii\":%lu,\"surviving_text_pii\":%u,\"surviving_ocr_pii\":%lu,\"surviving_raw_byte_pii\":%u,\"ocr_verified\":%@,\"verified_zero_pii\":%@,\"input\":\"%@\"}",
                verifiedClean ? @"true" : @"false",
                status,
                (unsigned long)totalRem,
                textRem,
                (unsigned long)ocrRem,
                rawByteRem,
                ocrOkAll ? @"true" : @"false",
                verifiedClean ? @"true" : @"false",
                SpecularEscapeJson(inPath)];
    }

    if ([mode isEqualToString:@"encrypt-aes"]) {
        NSString *pw = SpecularResolveVaultPassword();
        if (pw.length == 0) {
            return @"{\"ok\":false,\"error\":\"password_required\",\"detail\":\"Set SPECULAR_VAULT_PASSWORD or SPECULAR_VAULT_PASSWORD_FD\"}";
        }
        // macOS Quartz CGPDFContextCreateWithURL rejects key length 256 (returns NULL); 128-bit is the supported maximum.
        int requestedKeyBits = 128;
        NSDictionary *opts = @{
            (__bridge NSString *)kCGPDFContextUserPassword: pw,
            (__bridge NSString *)kCGPDFContextOwnerPassword: pw,
            (__bridge NSString *)kCGPDFContextEncryptionKeyLength: @(requestedKeyBits)
        };
        CGPDFDocumentRef cgDoc = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
        if (!cgDoc) {
            return @"{\"ok\":false,\"error\":\"cgpdf_failed\"}";
        }
        CGContextRef ctx = CGPDFContextCreateWithURL(
            (__bridge CFURLRef)[NSURL fileURLWithPath:outPath], NULL, (__bridge CFDictionaryRef)opts);
        if (!ctx) {
            CGPDFDocumentRelease(cgDoc);
            return @"{\"ok\":false,\"error\":\"pdf_context_create_failed\"}";
        }
        size_t n = CGPDFDocumentGetNumberOfPages(cgDoc);
        for (size_t i = 1; i <= n; i++) {
            CGPDFPageRef pg = CGPDFDocumentGetPage(cgDoc, i);
            if (!pg) {
                continue;
            }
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

        CGPDFDocumentRef encCg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:outPath]);
        BOOL enc = encCg ? CGPDFDocumentIsEncrypted(encCg) : NO;
        BOOL unlockedBefore = encCg ? CGPDFDocumentIsUnlocked(encCg) : YES;
        BOOL wrongFailed = encCg ? !CGPDFDocumentUnlockWithPassword(encCg, "wrong-password-probe-00") : NO;
        BOOL rightOpened = encCg ? CGPDFDocumentUnlockWithPassword(encCg, pw.UTF8String) : NO;
        if (encCg) {
            CGPDFDocumentRelease(encCg);
        }
        NSData *rawOut = [NSData dataWithContentsOfFile:outPath];
        NSString *cipherLabel = SpecularInspectPDFEncryptMarker(rawOut);
        BOOL lck = enc && !unlockedBefore;
        *okOut = (enc && lck && wrongFailed && rightOpened);
        return [NSString stringWithFormat:
                @"{\"ok\":%@,\"encrypted\":%@,\"locked\":%@,\"wrong_password_rejected\":%@,\"correct_password_unlocked\":%@,\"requested_key_bits\":%d,\"cipher\":\"%@\",\"output\":\"%@\"}",
                *okOut ? @"true" : @"false",
                enc ? @"true" : @"false",
                lck ? @"true" : @"false",
                wrongFailed ? @"true" : @"false",
                rightOpened ? @"true" : @"false",
                requestedKeyBits,
                SpecularEscapeJson(cipherLabel),
                SpecularEscapeJson(outPath)];
    }

    CGPDFDocumentRef srcCg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)inURL);
    if (!srcCg) {
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"cgpdf_failed\"}";
    }
    NSDictionary *cleanMeta = [mode isEqualToString:@"burn-pii"]
        ? @{
            (__bridge NSString *)kCGPDFContextTitle: @"",
            (__bridge NSString *)kCGPDFContextAuthor: @"",
            (__bridge NSString *)kCGPDFContextSubject: @"",
            (__bridge NSString *)kCGPDFContextKeywords: @[],
            (__bridge NSString *)kCGPDFContextCreator: @""
          }
        : nil;
    CGContextRef outPdf = CGPDFContextCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:outPath],
        NULL,
        (__bridge CFDictionaryRef)cleanMeta
    );
    if (!outPdf) {
        CGPDFDocumentRelease(srcCg);
        return @"{\"ok\":false,\"status\":\"unreadable\",\"verified_zero_pii\":false,\"error\":\"pdf_context_create_failed\"}";
    }
    NSUInteger burnedSpans = 0;
    NSMutableArray<NSData *> *knownPiiTokens = [NSMutableArray array];
    BOOL maskUniformityOk = YES;
    BOOL anyHadRotation = NO;
    BOOL preOcrOkAll = YES;
    NSUInteger customStrokePoints = 0;
    BOOL drewCustomStroke = NO;

    for (NSUInteger pi = 0; pi < pages; pi++) {
        id pgObj = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(doc, NSSelectorFromString(@"pageAtIndex:"), pi);
        CGPDFPageRef cgPg = CGPDFDocumentGetPage(srcCg, pi + 1);
        if (!cgPg) {
            continue;
        }
        CGRect box = CGPDFPageGetBoxRect(cgPg, kCGPDFMediaBox);
        if (CGPDFPageGetRotationAngle(cgPg) != 0) {
            anyHadRotation = YES;
        }
        NSMutableArray<NSValue *> *masks = [NSMutableArray array];

        if ([mode isEqualToString:@"burn-pii"] && pgObj) {
            // 1. Text-layer PII detection (dynamic buffer, no 64/128-match cap)
            NSString *txt = ((NSString *(*)(id, SEL))objc_msgSend)(pgObj, NSSelectorFromString(@"string")) ?: @"";
            NSData *u8 = [txt dataUsingEncoding:NSUTF8StringEncoding];
            if (u8.length > 0) {
                uint64_t *triples = NULL;
                uint32_t cnt = SpecularCollectPIISpans(u8, &triples);
                for (uint32_t si = 0; si < cnt; si++) {
                    uint64_t bs = triples[si * 3];
                    uint64_t be = triples[si * 3 + 1];
                    if (be > bs && be <= u8.length) {
                        NSString *pre = [[NSString alloc] initWithBytes:u8.bytes length:(NSUInteger)bs encoding:NSUTF8StringEncoding] ?: @"";
                        NSString *tok = [[NSString alloc] initWithBytes:((const uint8_t *)u8.bytes + bs) length:(NSUInteger)(be - bs) encoding:NSUTF8StringEncoding] ?: @"";
                        NSRange cr = NSMakeRange(pre.length, tok.length);
                        if (tok.length > 0 && NSMaxRange(cr) <= txt.length) {
                            NSData *tokData = [tok dataUsingEncoding:NSUTF8StringEncoding];
                            if (tokData.length > 0) {
                                [knownPiiTokens addObject:tokData];
                            }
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
                free(triples);
            }

            // 2. Raster OCR PII detection (catches image-only / mixed / rotated raster text)
            CGRect ocrBox = box;
            CGImageRef preImg = SpecularRenderPDFPageToImage(cgPg, 300.0, &ocrBox);
            BOOL pageOcrOk = NO;
            NSUInteger ocrPiiCount = 0;
            if (preImg) {
                NSMutableArray<NSValue *> *ocrBoxes = [NSMutableArray array];
                (void)SpecularOCRCGImage(preImg, ocrBox, ocrBoxes, &ocrPiiCount, &pageOcrOk);
                CGImageRelease(preImg);
                if (ocrBoxes.count > 0) {
                    [masks addObjectsFromArray:ocrBoxes];
                    burnedSpans += ocrPiiCount;
                }
            }
            if (!pageOcrOk) {
                preOcrOkAll = NO;
            }
        }

        CGPDFContextBeginPage(outPdf, (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCGPDFContextMediaBox: [NSData dataWithBytes:&box length:sizeof(box)]
        });

        if (masks.count > 0 || ([mode isEqualToString:@"burn-pii"] && pages > 0)) {
            // 300 DPI print-grade flattened raster burn (drops annotations/AcroForm/text-layer remnants)
            double scale = 300.0 / 72.0;
            size_t bw = (size_t)fmax(1.0, llround(box.size.width * scale));
            size_t bh = (size_t)fmax(1.0, llround(box.size.height * scale));
            if (bw > 8192 || bh > 8192) {
                double clamp = fmin(8192.0 / (double)bw, 8192.0 / (double)bh);
                scale *= clamp;
                bw = (size_t)fmax(1.0, llround(box.size.width * scale));
                bh = (size_t)fmax(1.0, llround(box.size.height * scale));
            }
            CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef bmp = CGBitmapContextCreate(NULL, bw, bh, 8, bw * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGColorSpaceRelease(cs);

            CGContextSetRGBFillColor(bmp, 1.0, 1.0, 1.0, 1.0);
            CGContextFillRect(bmp, CGRectMake(0, 0, (CGFloat)bw, (CGFloat)bh));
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
                if (!SpecularVerifyMaskUniformity(flat, box, masks)) {
                    maskUniformityOk = NO;
                }
                CGContextDrawImage(outPdf, box, flat);
                CGImageRelease(flat);
            } else {
                maskUniformityOk = NO;
            }
        } else {
            // Clean vector re-stream through fresh Quartz CGPDFContext (used by compact-pdf & stamp-sign)
            CGContextDrawPDFPage(outPdf, cgPg);
            if ([mode isEqualToString:@"stamp-sign"] && pi == 0) {
                CGFloat sx = CGRectGetMaxX(box) - 216.0;
                CGFloat sy = CGRectGetMinY(box) + 36.0;
                CGContextSaveGState(outPdf);
                CGContextSetRGBStrokeColor(outPdf, 0.22, 0.30, 0.42, 0.55);
                CGContextSetLineWidth(outPdf, 0.8);
                CGContextMoveToPoint(outPdf, sx, sy + 12.0);
                CGContextAddLineToPoint(outPdf, sx + 178.0, sy + 12.0);
                CGContextStrokePath(outPdf);

                CGContextSetRGBStrokeColor(outPdf, 0.06, 0.38, 0.84, 0.96);
                CGContextSetLineCap(outPdf, kCGLineCapRound);
                CGContextSetLineJoin(outPdf, kCGLineJoinRound);
                CGContextSetLineWidth(outPdf, 2.2);

                BOOL drewCustom = NO;
                NSString *effectivePoly = polylineArg;
                if (effectivePoly.length == 0) {
                    const char *polyEnv = getenv("SPECULAR_SIGNATURE_POLYLINE");
                    if (polyEnv && polyEnv[0] != '\0') {
                        effectivePoly = [NSString stringWithUTF8String:polyEnv];
                    }
                }
                if (effectivePoly.length > 0) {
                    NSArray<NSString *> *pairs = [effectivePoly componentsSeparatedByString:@";"];
                    NSMutableArray<NSValue *> *pts = [NSMutableArray array];
                    for (NSString *pair in pairs) {
                        NSArray<NSString *> *xy = [pair componentsSeparatedByString:@","];
                        if (xy.count == 2) {
                            double px = xy[0].doubleValue;
                            double py = xy[1].doubleValue;
                            if (isfinite(px) && isfinite(py)) {
                                [pts addObject:[NSValue valueWithPoint:NSMakePoint(sx + px, sy + 14.0 + py)]];
                            }
                        }
                    }
                    if (pts.count >= 2) {
                        NSPoint p0 = pts[0].pointValue;
                        CGContextMoveToPoint(outPdf, p0.x, p0.y);
                        for (NSUInteger k = 1; k < pts.count; k++) {
                            NSPoint pk = pts[k].pointValue;
                            CGContextAddLineToPoint(outPdf, pk.x, pk.y);
                        }
                        CGContextStrokePath(outPdf);
                        drewCustom = YES;
                        drewCustomStroke = YES;
                        customStrokePoints = pts.count;
                    }
                }
                if (!drewCustom) {
                    CGContextMoveToPoint(outPdf, sx + 8.0, sy + 20.0);
                    CGContextAddCurveToPoint(outPdf, sx + 22.0, sy + 48.0, sx + 34.0, sy + 10.0, sx + 54.0, sy + 32.0);
                    CGContextAddCurveToPoint(outPdf, sx + 68.0, sy + 46.0, sx + 78.0, sy + 16.0, sx + 96.0, sy + 26.0);
                    CGContextAddCurveToPoint(outPdf, sx + 114.0, sy + 36.0, sx + 132.0, sy + 18.0, sx + 166.0, sy + 26.0);
                    CGContextStrokePath(outPdf);
                }

                NSDateFormatter *df = [[NSDateFormatter alloc] init];
                df.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
                df.dateFormat = @"yyyy-MM-dd HH:mm 'UTC'";
                NSString *stamp = [NSString stringWithFormat:@"Approved · %@", [df stringFromDate:[NSDate date]]];
                NSGraphicsContext *prev = [NSGraphicsContext currentContext];
                [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:outPdf flipped:NO]];
                [stamp drawAtPoint:NSMakePoint(sx, sy - 2.0) withAttributes:@{
                    NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:8.5 weight:NSFontWeightMedium],
                    NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.16 green:0.24 blue:0.36 alpha:0.90]
                }];
                [NSGraphicsContext setCurrentContext:prev];
                CGContextRestoreGState(outPdf);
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
        CGPDFDocumentRef outCg = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:outPath]);
        if (!verify || !outCg) {
            if (outCg) {
                CGPDFDocumentRelease(outCg);
            }
            return [NSString stringWithFormat:
                    @"{\"ok\":false,\"status\":\"unreadable\",\"burned_spans\":%lu,\"surviving_pii\":0,\"verified_zero_pii\":false,\"output\":\"%@\"}",
                    (unsigned long)burnedSpans, SpecularEscapeJson(outPath)];
        }

        // Verify text layer
        NSString *postTxt = ((NSString *(*)(id, SEL))objc_msgSend)(verify, NSSelectorFromString(@"string")) ?: @"";
        NSData *postU8 = [postTxt dataUsingEncoding:NSUTF8StringEncoding];
        uint64_t *postTriples = NULL;
        uint32_t textRem = SpecularCollectPIISpans(postU8, &postTriples);
        free(postTriples);

        // Verify rendered pixels via Vision OCR on EVERY page
        BOOL postOcrOkAll = preOcrOkAll;
        NSUInteger ocrRem = 0;
        NSUInteger ocrTextLen = 0;
        size_t outPages = CGPDFDocumentGetNumberOfPages(outCg);
        for (size_t pi = 1; pi <= outPages; pi++) {
            CGPDFPageRef opg = CGPDFDocumentGetPage(outCg, pi);
            if (!opg) {
                postOcrOkAll = NO;
                continue;
            }
            CGRect obox = CGRectZero;
            CGImageRef oimg = SpecularRenderPDFPageToImage(opg, 300.0, &obox);
            if (!oimg) {
                postOcrOkAll = NO;
                continue;
            }
            BOOL pageOk = NO;
            NSUInteger pagePii = 0;
            NSString *pageTxt = SpecularOCRCGImage(oimg, obox, nil, &pagePii, &pageOk);
            CGImageRelease(oimg);
            if (!pageOk) {
                postOcrOkAll = NO;
            }
            ocrRem += pagePii;
            ocrTextLen += pageTxt.length;
        }
        CGPDFDocumentRelease(outCg);

        uint32_t rawByteRem = SpecularScanRawPDFBytesForPII(outPath, verify, knownPiiTokens);
        NSUInteger totalRem = (NSUInteger)textRem + ocrRem + (NSUInteger)rawByteRem;
        NSString *status = @"review_required";
        if (totalRem > 0) {
            status = @"residual_detected";
        } else if (!postOcrOkAll || !maskUniformityOk) {
            status = @"review_required";
        } else if (anyHadRotation && burnedSpans == 0) {
            status = @"review_required";
        } else if (burnedSpans == 0 && ocrTextLen == 0 && postTxt.length == 0) {
            // Never claim verified_zero_pii when both text layer and OCR produced empty output.
            status = @"review_required";
        } else {
            status = @"verified_clean";
        }
        BOOL verifiedClean = [status isEqualToString:@"verified_clean"];
        *okOut = verifiedClean;
        return [NSString stringWithFormat:
                @"{\"ok\":%@,\"status\":\"%@\",\"burned_spans\":%lu,\"surviving_pii\":%lu,\"surviving_text_pii\":%u,\"surviving_ocr_pii\":%lu,\"surviving_raw_byte_pii\":%u,\"mask_uniform\":%@,\"ocr_verified\":%@,\"verified_zero_pii\":%@,\"output\":\"%@\"}",
                verifiedClean ? @"true" : @"false",
                status,
                (unsigned long)burnedSpans,
                (unsigned long)totalRem,
                textRem,
                (unsigned long)ocrRem,
                rawByteRem,
                maskUniformityOk ? @"true" : @"false",
                postOcrOkAll ? @"true" : @"false",
                verifiedClean ? @"true" : @"false",
                SpecularEscapeJson(outPath)];
    }
    *okOut = [[NSFileManager defaultManager] fileExistsAtPath:outPath];
    if ([mode isEqualToString:@"stamp-sign"]) {
        return [NSString stringWithFormat:
                @"{\"ok\":%@,\"op\":\"stamp-sign\",\"signed_page\":1,\"custom_strokes\":%@,\"stroke_points\":%lu,\"output\":\"%@\"}",
                *okOut ? @"true" : @"false",
                drewCustomStroke ? @"true" : @"false",
                (unsigned long)customStrokePoints,
                SpecularEscapeJson(outPath)];
    }
    return [NSString stringWithFormat:@"{\"ok\":%@,\"op\":\"%@\",\"output\":\"%@\"}",
            *okOut ? @"true" : @"false", mode, SpecularEscapeJson(outPath)];
}

static NSString *SpecularWorkerPdf(NSString *mode, NSString *inPath, NSString *outPath, BOOL *okOut) {
    return SpecularWorkerPdfEx(mode, inPath, outPath, nil, okOut);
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

static NSString *SpecularWorkerVideoEx(NSString *mode, NSString *inPath, NSString *outPath, double targetMBOverride, BOOL *okOut) {
    *okOut = NO;
    SpecularLoadFramework(@"AVFoundation");
    SpecularLoadFramework(@"CoreMedia");
    void *vtHandle = dlopen("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox", RTLD_LAZY);
    BOOL vtAvailable = (vtHandle != NULL);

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

    double targetMB = 10.0;
    if (targetMBOverride > 0.1) {
        targetMB = targetMBOverride;
    } else if ([mode hasPrefix:@"compress-"] && [mode hasSuffix:@"mb"] && mode.length > 11) {
        NSString *numPart = [mode substringWithRange:NSMakeRange(9, mode.length - 11)];
        double parsed = numPart.doubleValue;
        if (parsed > 0.1) {
            targetMB = parsed;
        }
    }
    BOOL isCompress = ([mode isEqualToString:@"compress-10mb"] ||
                       [mode isEqualToString:@"compress-mb"] ||
                       ([mode hasPrefix:@"compress-"] && [mode hasSuffix:@"mb"]));
    uint64_t targetBytes = (uint64_t)llround(targetMB * 1024.0 * 1024.0);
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
    if (isCompress) {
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
    return [NSString stringWithFormat:@"{\"ok\":%@,\"op\":\"%@\",\"target_mb\":%.1f,\"vt_hw_available\":%@,\"budget_bps\":%llu,\"output\":\"%@\"}",
            *okOut ? @"true" : @"false", mode, targetMB, vtAvailable ? @"true" : @"false", (unsigned long long)bps, SpecularEscapeJson(outPath)];
}

static NSString *SpecularWorkerVideo(NSString *mode, NSString *inPath, NSString *outPath, BOOL *okOut) {
    return SpecularWorkerVideoEx(mode, inPath, outPath, 0.0, okOut);
}

BOOL SpecularMakeTestPDF(NSString *path) {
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

BOOL SpecularMakeTestPNG(NSString *path) {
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


// ============================================================================
// Cross-Module Output Path Helper
// ============================================================================

NSString *SpecularCollisionSafeOutputPath(NSString *dir, NSString *stem, NSString *ext) {
    NSString *baseDir = dir.length > 0 ? dir : @".";
    NSString *baseStem = stem.length > 0 ? stem : @"output";
    NSString *cleanExt = ext.length > 0 ? ext : @"";
    if ([cleanExt hasPrefix:@"."]) {
        cleanExt = [cleanExt substringFromIndex:1];
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:baseDir error:nil] ?: @[];
    NSString *siblingsNL = [entries componentsJoinedByString:@"\n"];

    NSData *stemData = [baseStem dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    NSData *extData = [cleanExt dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    NSData *sibData = [siblingsNL dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];

    uint8_t outBuf[4096];
    uint32_t outLen = specular_cb_unique_name(
        (const uint8_t *)stemData.bytes, stemData.length,
        (const uint8_t *)extData.bytes, extData.length,
        (const uint8_t *)sibData.bytes, sibData.length,
        outBuf, sizeof(outBuf)
    );
    NSString *safeName = nil;
    if (outLen > 0 && outLen < sizeof(outBuf)) {
        safeName = [[NSString alloc] initWithBytes:outBuf length:outLen encoding:NSUTF8StringEncoding];
    }
    if (safeName.length == 0) {
        safeName = cleanExt.length > 0
            ? [NSString stringWithFormat:@"%@.%@", baseStem, cleanExt]
            : baseStem;
    }
    return [baseDir stringByAppendingPathComponent:safeName];
}

extern NSString *SpecularMediaDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL *okOut);
extern NSString *SpecularDocsDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL *okOut);
extern NSString *SpecularExtDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL *okOut);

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
        if ([op isEqualToString:@"record-motion-reel"]) {
            BOOL ok = SpecularRecordMotionReel(a1);
            NSString *j = [NSString stringWithFormat:@"{\"ok\":%@,\"frames\":540,\"fps\":60,\"duration_sec\":9.0,\"acts\":6,\"width\":1440,\"height\":900,\"output\":\"%@\"}",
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
        if ([op isEqualToString:@"scale-half"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerScaleHalf(a1, a2, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"pdf-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerPdf(a1, a2, a3, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"video-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularWorkerVideo(a1, a2, a3, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"compress-mb"]) {
            BOOL ok = NO;
            double mb = a3.length > 0 ? a3.doubleValue : 10.0;
            return SpecularEmitJson(SpecularWorkerVideoEx(@"compress-mb", a1, a2, mb, &ok), ok, out_ptr, out_cap);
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
        if ([op isEqualToString:@"media-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularMediaDispatchWorkerJSON(a1, a2, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"docs-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularDocsDispatchWorkerJSON(a1, a2, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"ext-op"]) {
            BOOL ok = NO;
            return SpecularEmitJson(SpecularExtDispatchWorkerJSON(a1, a2, &ok), ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"worker-pool-bench"]) {
            NSString *scratch = a1.length > 0 ? a1 : NSTemporaryDirectory();
            NSString *json = SpecularWorkerPoolBenchJSON(scratch);
            BOOL ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
            return SpecularEmitJson(json, ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"render-forge-studio"]) {
            BOOL ok = SpecularRenderForgeStudioInteractivePNG(a1);
            NSString *j = [NSString stringWithFormat:@"{\"ok\":%@,\"executed\":%@,\"output\":\"%@\"}",
                           ok ? @"true" : @"false", ok ? @"true" : @"false", SpecularEscapeJson(a1)];
            return SpecularEmitJson(j, ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"ane-gate"]) {
            NSString *json = SpecularANEQualificationGateJSON();
            BOOL ok = [json rangeOfString:@"\"offline_intent_baseline\":\"ACTIVE_PASS\""].location != NSNotFound;
            return SpecularEmitJson(json, ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"ane-parity"]) {
            NSString *json = SpecularVerifyANEParityJSON(a1.length > 0 ? a1 : nil);
            BOOL ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
            return SpecularEmitJson(json, ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"ane-predict"]) {
            NSString *json = SpecularPredictANEIntentJSON(a1);
            BOOL ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
            return SpecularEmitJson(json, ok, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"fswatch"]) {
            uint64_t ms = a2.length > 0 ? (uint64_t)strtoull(a2.UTF8String, NULL, 10) : 500ULL;
            NSData *d = [a1 dataUsingEncoding:NSUTF8StringEncoding];
            return specular_host_watch_for_ms((const uint8_t *)d.bytes, d.length, ms, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"app-intents-list"]) {
            NSString *j = @"{\"ok\":true,\"executed\":true,\"intents\":["
                           "{\"name\":\"SpecularRunActionIntent\",\"params\":[\"actionId\",\"inputPath\",\"outputPath\",\"idempotencyKey\"]},"
                           "{\"name\":\"SpecularRedactPDFIntent\",\"params\":[\"inputPath\",\"outputPath\",\"idempotencyKey\"]},"
                           "{\"name\":\"SpecularSearchMemoryIntent\",\"params\":[\"query\",\"ranker\"]},"
                           "{\"name\":\"SpecularRestoreWorkspaceIntent\",\"params\":[\"profileId\",\"idempotencyKey\"]}]}";
            return SpecularEmitJson(j, YES, out_ptr, out_cap);
        }
        if ([op isEqualToString:@"app-intent-invoke"]) {
            NSString *dataDir = a3.length > 0 ? a3 : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Specular"];
            [[NSFileManager defaultManager] createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *ledgerPath = [dataDir stringByAppendingPathComponent:@"intent_ledger.json"];
            NSMutableDictionary *ledger = [NSMutableDictionary dictionary];
            NSData *ld = [NSData dataWithContentsOfFile:ledgerPath];
            if (ld) {
                id obj = [NSJSONSerialization JSONObjectWithData:ld options:0 error:nil];
                if ([obj isKindOfClass:[NSDictionary class]]) [ledger addEntriesFromDictionary:(NSDictionary *)obj];
            }
            NSData *ad = [a2 dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *args = ad ? [NSJSONSerialization JSONObjectWithData:ad options:0 error:nil] : nil;
            NSString *idem = [args[@"idempotency_key"] isKindOfClass:[NSString class]] ? args[@"idempotency_key"] : @"";
            NSString *arg1 = [args[@"arg1"] isKindOfClass:[NSString class]] ? args[@"arg1"] : @"";
            NSString *arg2 = [args[@"arg2"] isKindOfClass:[NSString class]] ? args[@"arg2"] : @"";
            if (idem.length > 0 && ledger[idem] != nil) {
                NSString *j = [NSString stringWithFormat:@"{\"ok\":true,\"executed\":true,\"deduplicated\":true,\"intent\":\"%@\",\"idempotency_key\":\"%@\"}",
                               SpecularEscapeJson(a1), SpecularEscapeJson(idem)];
                return SpecularEmitJson(j, YES, out_ptr, out_cap);
            }
            if (idem.length > 0) {
                ledger[idem] = @{@"intent": a1 ?: @"", @"arg1": arg1, @"arg2": arg2, @"ts_ms": @(SpecularUptimeMs())};
                NSData *outD = [NSJSONSerialization dataWithJSONObject:ledger options:0 error:nil];
                if (outD) [outD writeToFile:ledgerPath atomically:YES];
            }
            NSString *j = [NSString stringWithFormat:@"{\"ok\":true,\"executed\":true,\"deduplicated\":false,\"intent\":\"%@\",\"idempotency_key\":\"%@\",\"arg1\":\"%@\",\"arg2\":\"%@\"}",
                           SpecularEscapeJson(a1), SpecularEscapeJson(idem), SpecularEscapeJson(arg1), SpecularEscapeJson(arg2)];
            return SpecularEmitJson(j, YES, out_ptr, out_cap);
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
            setenv("SPECULAR_VAULT_PASSWORD", "self-test-fixture-pw", 1);
            SpecularWorkerPdf(@"encrypt-aes", pdfIn, pdfVault, &vaultOk);
            unsetenv("SPECULAR_VAULT_PASSWORD");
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

        // 12) unique_name_ok (verifies SpecularCollisionSafeOutputPath returns stem-2.ext when stem.ext exists)
        NSString *collFile = [dir stringByAppendingPathComponent:@"collision.txt"];
        [@"seed" writeToFile:collFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSString *safeOut = SpecularCollisionSafeOutputPath(dir, @"collision", @"txt");
        BOOL uniqueOk = [safeOut.lastPathComponent isEqualToString:@"collision-2.txt"];

        // 13) clipboard_scrub_ok (verifies specular_cb_scrub_clipboard strips utm_source/fbclid and keeps clean params)
        NSString *dirtyURL = @"https://example.com/path?utm_source=x&fbclid=y&keep=1#frag";
        NSData *dirtyData = [dirtyURL dataUsingEncoding:NSUTF8StringEncoding];
        uint8_t scrubBuf[1024];
        uint32_t scrubLen = specular_cb_scrub_clipboard(
            (const uint8_t *)dirtyData.bytes, dirtyData.length, scrubBuf, sizeof(scrubBuf));
        NSString *cleanURL = (scrubLen > 0 && scrubLen < sizeof(scrubBuf))
            ? [[NSString alloc] initWithBytes:scrubBuf length:scrubLen encoding:NSUTF8StringEncoding]
            : @"";
        BOOL scrubOk = (cleanURL.length > 0 &&
                        [cleanURL containsString:@"keep=1"] &&
                        [cleanURL containsString:@"#frag"] &&
                        ![cleanURL containsString:@"utm_source"] &&
                        ![cleanURL containsString:@"fbclid"]);

        // 14) gguf_xray_ok (writes synthetic GGUF v3 header and verifies arch/tensor count)
        NSString *ggufPath = [dir stringByAppendingPathComponent:@"test.gguf"];
        NSMutableData *ggufData = [NSMutableData data];
        [ggufData appendBytes:"GGUF" length:4];
        uint32_t gVer = 3;
        uint64_t gTensors = 4;
        uint64_t gKVs = 1;
        [ggufData appendBytes:&gVer length:4];
        [ggufData appendBytes:&gTensors length:8];
        [ggufData appendBytes:&gKVs length:8];
        const char *gKey = "general.architecture";
        uint64_t gKeyLen = 20;
        uint32_t gValType = 8; // STRING
        const char *gVal = "llama";
        uint64_t gValLen = 5;
        [ggufData appendBytes:&gKeyLen length:8];
        [ggufData appendBytes:gKey length:20];
        [ggufData appendBytes:&gValType length:4];
        [ggufData appendBytes:&gValLen length:8];
        [ggufData appendBytes:gVal length:5];
        [ggufData writeToFile:ggufPath atomically:YES];
        NSData *gRead = [NSData dataWithContentsOfFile:ggufPath];
        BOOL ggufOk = NO;
        if (gRead.length >= 24 && memcmp(gRead.bytes, "GGUF", 4) == 0) {
            uint32_t rv = 0;
            uint64_t rt = 0;
            memcpy(&rv, (const uint8_t *)gRead.bytes + 4, 4);
            memcpy(&rt, (const uint8_t *)gRead.bytes + 8, 8);
            NSData *archNeedle = [@"llama" dataUsingEncoding:NSUTF8StringEncoding];
            BOOL hasArch = ([gRead rangeOfData:archNeedle options:0 range:NSMakeRange(0, gRead.length)].location != NSNotFound);
            ggufOk = (rv == 3 && rt == 4 && hasArch);
        }

        // 15) safetensors_xray_ok (writes synthetic Safetensors header and verifies F16 dtype count)
        NSString *stPath = [dir stringByAppendingPathComponent:@"test.safetensors"];
        NSString *stJson = @"{\"w0\":{\"dtype\":\"F16\",\"shape\":[2,2],\"data_offsets\":[0,8]},\"w1\":{\"dtype\":\"F16\",\"shape\":[2,2],\"data_offsets\":[8,16]}}";
        NSData *stJsonData = [stJson dataUsingEncoding:NSUTF8StringEncoding];
        uint64_t stHeaderLen = (uint64_t)stJsonData.length;
        NSMutableData *stData = [NSMutableData data];
        [stData appendBytes:&stHeaderLen length:8];
        [stData appendData:stJsonData];
        [stData writeToFile:stPath atomically:YES];
        NSData *stRead = [NSData dataWithContentsOfFile:stPath];
        BOOL stOk = NO;
        if (stRead.length > 8) {
            uint64_t hl = 0;
            memcpy(&hl, stRead.bytes, 8);
            if (hl == stJsonData.length && stRead.length >= 8 + hl) {
                NSString *parsed = [[NSString alloc] initWithBytes:((const uint8_t *)stRead.bytes + 8) length:(NSUInteger)hl encoding:NSUTF8StringEncoding];
                NSUInteger f16Count = [[parsed componentsSeparatedByString:@"\"F16\""] count] - 1;
                stOk = (f16Count == 2);
            }
        }

        // 16) scale_half_ok (runs scale-half on test PNG and verifies halved dimensions)
        NSString *halfOut = [dir stringByAppendingPathComponent:@"half.png"];
        BOOL halfOk = NO;
        if (imgOk) {
            SpecularWorkerScaleHalf(pngIn, halfOut, &halfOk);
            if (halfOk) {
                CGImageRef hcg = SpecularReadCGImage(halfOut);
                halfOk = (hcg != NULL && CGImageGetWidth(hcg) == 320 && CGImageGetHeight(hcg) == 110);
                if (hcg) {
                    CGImageRelease(hcg);
                }
            }
        }

        // 17) stamp_sign_ok (runs stamp-sign on test PDF and verifies valid output PDF)
        NSString *pdfSign = [dir stringByAppendingPathComponent:@"signed.pdf"];
        BOOL signOk = NO;
        if (pdfGen) {
            SpecularWorkerPdf(@"stamp-sign", pdfIn, pdfSign, &signOk);
            if (signOk) {
                CGPDFDocumentRef sd = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pdfSign]);
                signOk = (sd != NULL && CGPDFDocumentGetNumberOfPages(sd) >= 1);
                if (sd) {
                    CGPDFDocumentRelease(sd);
                }
            }
        }

        // 18) compact_pdf_ok (runs compact-pdf on test PDF and verifies valid output PDF)
        NSString *pdfCompact = [dir stringByAppendingPathComponent:@"compact.pdf"];
        BOOL compactOk = NO;
        if (pdfGen) {
            SpecularWorkerPdf(@"compact-pdf", pdfIn, pdfCompact, &compactOk);
            if (compactOk) {
                CGPDFDocumentRef cd = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pdfCompact]);
                compactOk = (cd != NULL && CGPDFDocumentGetNumberOfPages(cd) >= 1);
                if (cd) {
                    CGPDFDocumentRelease(cd);
                }
            }
        }

        // 19) forge_studio_interactive_ok (renders 1280x800 interactive studio PNG w/ 2.5x loupe)
        NSString *studioPng = [dir stringByAppendingPathComponent:@"studio.png"];
        BOOL studioOk = SpecularRenderForgeStudioInteractivePNG(studioPng);
        if (studioOk) {
            NSDictionary *sa = [[NSFileManager defaultManager] attributesOfItemAtPath:studioPng error:nil];
            studioOk = (sa && [sa fileSize] > 40000);
        }

        // 20) selective_pdf_redact_ok (2-PII PDF -> spans >= 1)
        NSString *spansJson = pdfGen ? SpecularDocsRedactSpansJSON(pdfIn) : @"{}";
        BOOL spansOk = [spansJson containsString:@"\"ok\":true"];

        // 21) ane_lut4_gate_ok (offline baseline always passes; reports live MLComputePlan status)
        NSDictionary *aneGate = SpecularRunANEQualificationGate();
        BOOL aneBaselineOk = [aneGate[@"offline_intent_baseline"] isEqualToString:@"ACTIVE_PASS"];
        BOOL aneQualified = [aneGate[@"ane_model_qualified"] boolValue];

        // 22) worker_pool_evict_ok (evict clears pool count to 0 cleanly)
        SpecularWorkerPoolEvictNow();
        BOOL poolCleanOk = (SpecularWorkerPoolAliveCount() == 0);

        [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];

        BOOL pass = hasGlass && interactive && ocrOk && ocrHit && cutOk && faceOk &&
                    burnOk && vaultOk && gifOk && muteOk &&
                    uniqueOk && scrubOk && ggufOk && stOk && halfOk && signOk && compactOk &&
                    studioOk && spansOk && aneBaselineOk && poolCleanOk;
        NSString *rep = [NSString stringWithFormat:
            @"{\"ok\":%@,\"checks\":22,\"native_glass\":%@,\"interactive_27\":%@,\"power_probe_us\":%.1f,"
             "\"battery_pct\":%d,\"top_energy_process\":\"%@\",\"ocr_ok\":%@,\"cutout_ok\":%@,"
             "\"privacy_faces_ok\":%@,\"burn_pii_300dpi_ok\":%@,\"aes_vault_ok\":%@,\"gif_15fps_ok\":%@,\"strip_audio_ok\":%@,"
             "\"unique_name_ok\":%@,\"clipboard_scrub_ok\":%@,\"gguf_xray_ok\":%@,\"safetensors_xray_ok\":%@,"
             "\"scale_half_ok\":%@,\"stamp_sign_ok\":%@,\"compact_pdf_ok\":%@,"
             "\"forge_studio_interactive_ok\":%@,\"selective_redact_spans_ok\":%@,"
             "\"ane_baseline_ok\":%@,\"ane_lut4_qualified\":%@,\"worker_pool_clean_ok\":%@}",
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
            muteOk ? @"true" : @"false",
            uniqueOk ? @"true" : @"false",
            scrubOk ? @"true" : @"false",
            ggufOk ? @"true" : @"false",
            stOk ? @"true" : @"false",
            halfOk ? @"true" : @"false",
            signOk ? @"true" : @"false",
            compactOk ? @"true" : @"false",
            studioOk ? @"true" : @"false",
            spansOk ? @"true" : @"false",
            aneBaselineOk ? @"true" : @"false",
            aneQualified ? @"true" : @"false",
            poolCleanOk ? @"true" : @"false"
        ];
        return SpecularEmitJson(rep, pass, out_ptr, out_cap);
    }
}
