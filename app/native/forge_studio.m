#import "forge_studio.h"

#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>

@interface ForgeStudioView ()
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *nodes;
@property (nonatomic, strong) NSImage *syntheticBeforeImage;
@property (nonatomic, strong) NSImage *syntheticAfterImage;
@end

@implementation ForgeStudioView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _nodes = [NSMutableArray array];
        [self configureDefaultScreenshotPreset];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)configureDefaultScreenshotPreset {
    _pipelineTitle = @"Screenshot -> Shelf";
    _dryRunMode = YES;
    _beforeBytes = 2480120;
    _afterBytes = 412680;
    _selfWriteSuppressed = YES;
    _duplicateSuppressed = YES;
    [_nodes removeAllObjects];
    NSArray<NSDictionary *> *seed = @[
        @{ @"id": @"screenshot",     @"label": @"Screenshot",     @"res": @"Light", @"port": @"Image",   @"progress": @(1.00), @"status": @"ready" },
        @{ @"id": @"ocr",            @"label": @"OCR Extract",    @"res": @"Media", @"port": @"Text",    @"progress": @(1.00), @"status": @"done" },
        @{ @"id": @"privacy_review", @"label": @"Privacy Review", @"res": @"Heavy", @"port": @"Image",   @"progress": @(0.72), @"status": @"running" },
        @{ @"id": @"optimize",       @"label": @"Optimize PNG",   @"res": @"Media", @"port": @"Image",   @"progress": @(0.00), @"status": @"queued" },
        @{ @"id": @"shelf_copy",     @"label": @"Shelf Copy",     @"res": @"Light", @"port": @"Receipt", @"progress": @(0.00), @"status": @"queued" }
    ];
    for (NSDictionary *item in seed) {
        [_nodes addObject:[item mutableCopy]];
    }
    [self setNeedsDisplay:YES];
}

- (void)loadBeforeImageFromPath:(NSString *)beforePath afterImageFromPath:(NSString *)afterPath {
    _beforeImagePath = [beforePath copy];
    _afterImagePath = [afterPath copy];
    _beforeImage = (beforePath.length > 0) ? [[NSImage alloc] initWithContentsOfFile:beforePath] : nil;
    _afterImage = (afterPath.length > 0) ? [[NSImage alloc] initWithContentsOfFile:afterPath] : nil;
    [self setNeedsDisplay:YES];
}

- (NSImage *)makeSyntheticPreviewImageClean:(BOOL)clean {
    NSSize sz = NSMakeSize(360, 220);
    NSImage *img = [[NSImage alloc] initWithSize:sz];
    [img lockFocus];
    NSRect bounds = NSMakeRect(0, 0, sz.width, sz.height);
    // Crisp dark slate backdrop with subtle tonal card
    NSGradient *bg = [[NSGradient alloc] initWithStartingColor:(clean ? fs_rgba(0x0B241EFF) : fs_rgba(0x1B2638FF))
                                                   endingColor:(clean ? fs_rgba(0x081814FF) : fs_rgba(0x101827FF))];
    [bg drawInRect:bounds angle:90.0];

    // Stylized document card inside preview
    NSRect doc = NSMakeRect(22, 20, sz.width - 44, sz.height - 40);
    NSBezierPath *dp = [NSBezierPath bezierPathWithRoundedRect:doc xRadius:10 yRadius:10];
    [fs_rgba(0xF8FAFCFF) setFill];
    [dp fill];
    [(clean ? fs_rgba(0x10B981AA) : fs_rgba(0x64748B66)) setStroke];
    dp.lineWidth = 1.5;
    [dp stroke];

    // Mini photo subject block (left side of document)
    NSRect photo = NSMakeRect(38, 92, 108, 90);
    NSBezierPath *pp = [NSBezierPath bezierPathWithRoundedRect:photo xRadius:7 yRadius:7];
    NSGradient *pg = [[NSGradient alloc] initWithStartingColor:fs_rgba(0x38BDF8FF) endingColor:fs_rgba(0x1D4ED8FF)];
    [pg drawInBezierPath:pp angle:135.0];
    // Simple stylized mountain/horizon silhouette
    NSBezierPath *mt = [NSBezierPath bezierPath];
    [mt moveToPoint:NSMakePoint(38, 106)];
    [mt lineToPoint:NSMakePoint(72, 146)];
    [mt lineToPoint:NSMakePoint(98, 122)];
    [mt lineToPoint:NSMakePoint(122, 152)];
    [mt lineToPoint:NSMakePoint(146, 114)];
    [mt lineToPoint:NSMakePoint(146, 92)];
    [mt lineToPoint:NSMakePoint(38, 92)];
    [mt closePath];
    [fs_rgba(0x0F172ACC) setFill];
    [mt fill];
    // Sun dot
    [fs_rgba(0xFDE047EE) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(114, 158, 16, 16)] fill];

    // Document text lines (right side)
    NSColor *lineCol = fs_rgba(0xCBD5E1FF);
    [lineCol setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(160, 166, 142, 10) xRadius:4 yRadius:4] fill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(160, 146, 120, 8) xRadius:4 yRadius:4] fill];
    // Sensitive line: amber/red highlight in Original, solid black redaction bar in Clean
    if (clean) {
        [fs_rgba(0x0F172AFF) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(160, 122, 138, 12) xRadius:2 yRadius:2] fill];
    } else {
        [fs_rgba(0xFEE2E2FF) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(160, 120, 138, 16) xRadius:3 yRadius:3] fill];
        [@"GPS 43.66, -70.26" drawAtPoint:NSMakePoint(165, 122) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: fs_rgba(0xB91C1CFF)
        }];
    }
    [lineCol setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(160, 100, 126, 8) xRadius:4 yRadius:4] fill];

    // Metadata footer bar inside card
    NSRect metaBar = NSMakeRect(38, 36, sz.width - 76, 36);
    [(clean ? fs_rgba(0xECFDF5FF) : fs_rgba(0xFFF7EDFF)) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:metaBar xRadius:6 yRadius:6] fill];
    NSString *badge = clean ? @"CLEAN · 0 EXIF · 0 GPS · 403 KB" : @"EXIF: iPhone · GPS · sRGB · 2.37 MB";
    [badge drawAtPoint:NSMakePoint(48, 46) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: (clean ? fs_rgba(0x047857FF) : fs_rgba(0xC2410CFF))
    }];

    [img unlockFocus];
    return img;
}

- (void)setProgress:(double)progress forStepIndex:(NSInteger)index status:(NSString *)status {
    if (index < 0 || index >= (NSInteger)_nodes.count) return;
    double p = progress;
    if (p < 0.0) p = 0.0;
    if (p > 1.0) p = 1.0;
    _nodes[index][@"progress"] = @(p);
    if (status) _nodes[index][@"status"] = status;
    [self setNeedsDisplay:YES];
}

static NSColor *fs_rgba(uint32_t hex) {
    CGFloat r = ((hex >> 24) & 0xFF) / 255.0;
    CGFloat g = ((hex >> 16) & 0xFF) / 255.0;
    CGFloat b = ((hex >> 8) & 0xFF) / 255.0;
    CGFloat a = (hex & 0xFF) / 255.0;
    return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:a];
}

- (void)drawPill:(NSRect)r text:(NSString *)text bg:(NSColor *)bg fg:(NSColor *)fg {
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:r.size.height * 0.5 yRadius:r.size.height * 0.5];
    [bg setFill];
    [p fill];
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: fg
    };
    NSSize sz = [text sizeWithAttributes:attrs];
    [text drawAtPoint:NSMakePoint(r.origin.x + (r.size.width - sz.width) * 0.5,
                                  r.origin.y + (r.size.height - sz.height) * 0.5 - 0.5)
       withAttributes:attrs];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect b = self.bounds;

    // Background dark obsidian surface
    [fs_rgba(0x0B0F17FF) setFill];
    NSRectFill(b);

    // Subtle top border card
    NSRect header = NSMakeRect(24, 20, b.size.width - 48, 56);
    NSBezierPath *hp = [NSBezierPath bezierPathWithRoundedRect:header xRadius:14 yRadius:14];
    [fs_rgba(0x131A26FF) setFill];
    [hp fill];
    [fs_rgba(0x273245FF) setStroke];
    hp.lineWidth = 1.0;
    [hp stroke];

    NSDictionary *titleAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fs_rgba(0xF1F5F9FF)
    };
    [@"Forge Studio" drawAtPoint:NSMakePoint(44, 34) withAttributes:titleAttrs];

    NSDictionary *subAttrs = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: fs_rgba(0x94A3B8FF)
    };
    [(_pipelineTitle ?: @"") drawAtPoint:NSMakePoint(180, 39) withAttributes:subAttrs];

    NSString *modeLabel = _dryRunMode ? @"Dry-Run" : @"Live Run";
    [self drawPill:NSMakeRect(b.size.width - 210, 35, 80, 26)
              text:modeLabel
                bg:fs_rgba(0x1E3A5FFF)
                fg:fs_rgba(0x7CC4FFFF)];
    [self drawPill:NSMakeRect(b.size.width - 120, 35, 80, 26)
              text:@"Run DAG"
                bg:fs_rgba(0x0EA5E9FF)
                fg:fs_rgba(0x082F49FF)];

    // DAG Pipeline Row
    CGFloat cardW = 166.0;
    CGFloat cardH = 128.0;
    CGFloat gap = 28.0;
    CGFloat startX = 24.0;
    CGFloat rowY = 104.0;

    for (NSInteger i = 0; i < (NSInteger)_nodes.count; i++) {
        NSDictionary *n = _nodes[i];
        CGFloat x = startX + i * (cardW + gap);
        NSRect card = NSMakeRect(x, rowY, cardW, cardH);

        // Connector line to next node
        if (i + 1 < (NSInteger)_nodes.count) {
            NSBezierPath *line = [NSBezierPath bezierPath];
            [line moveToPoint:NSMakePoint(x + cardW, rowY + cardH * 0.5)];
            [line lineToPoint:NSMakePoint(x + cardW + gap, rowY + cardH * 0.5)];
            [fs_rgba(0x38BDF8AA) setStroke];
            line.lineWidth = 2.0;
            [line stroke];
        }

        NSBezierPath *cp = [NSBezierPath bezierPathWithRoundedRect:card xRadius:14 yRadius:14];
        [fs_rgba(0x131A26FF) setFill];
        [cp fill];
        BOOL running = [n[@"status"] isEqualToString:@"running"];
        [(running ? fs_rgba(0x38BDF8FF) : fs_rgba(0x273245FF)) setStroke];
        cp.lineWidth = running ? 1.5 : 1.0;
        [cp stroke];

        NSString *idxStr = [NSString stringWithFormat:@"STEP %ld", (long)(i + 1)];
        [idxStr drawAtPoint:NSMakePoint(x + 14, rowY + 14) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: fs_rgba(0x64748BFF)
        }];

        [n[@"label"] drawAtPoint:NSMakePoint(x + 14, rowY + 34) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
        }];

        NSString *meta = [NSString stringWithFormat:@"%@  ·  %@", n[@"res"], n[@"port"]];
        [meta drawAtPoint:NSMakePoint(x + 14, rowY + 58) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: fs_rgba(0x94A3B8FF)
        }];

        // Progress bar
        NSRect track = NSMakeRect(x + 14, rowY + 86, cardW - 28, 7);
        NSBezierPath *tp = [NSBezierPath bezierPathWithRoundedRect:track xRadius:3.5 yRadius:3.5];
        [fs_rgba(0x1E293BFF) setFill];
        [tp fill];
        double prog = [n[@"progress"] doubleValue];
        if (prog > 0.01) {
            NSRect fillR = NSMakeRect(track.origin.x, track.origin.y, track.size.width * prog, track.size.height);
            NSBezierPath *fp = [NSBezierPath bezierPathWithRoundedRect:fillR xRadius:3.5 yRadius:3.5];
            [(prog >= 0.999 ? fs_rgba(0x10B981FF) : fs_rgba(0x38BDF8FF)) setFill];
            [fp fill];
        }

        [n[@"status"] drawAtPoint:NSMakePoint(x + 14, rowY + 100) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: fs_rgba(0x94A3B8FF)
        }];
    }

    // Bottom split panels: A/B Output Comparison & Loop-Safe Triggers
    CGFloat panelY = 262.0;
    CGFloat panelH = b.size.height - panelY - 24.0;
    CGFloat halfW = (b.size.width - 48.0 - 20.0) * 0.5;

    NSRect abRect = NSMakeRect(24, panelY, halfW, panelH);
    NSBezierPath *abP = [NSBezierPath bezierPathWithRoundedRect:abRect xRadius:14 yRadius:14];
    [fs_rgba(0x131A26FF) setFill];
    [abP fill];
    [fs_rgba(0x273245FF) setStroke];
    [abP stroke];

    [@"A/B Output Comparison" drawAtPoint:NSMakePoint(42, panelY + 16) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fs_rgba(0xF1F5F9FF)
    }];
    double savedPct = (_beforeBytes > 0) ? (100.0 * (1.0 - (double)_afterBytes / (double)_beforeBytes)) : 0.0;
    NSString *abStats = [NSString stringWithFormat:@"Before: %.2f MB   ->   After: %.2f MB   (%.1f%% smaller)",
                         (double)_beforeBytes / 1048576.0, (double)_afterBytes / 1048576.0, savedPct];
    [abStats drawAtPoint:NSMakePoint(42, panelY + 48) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: fs_rgba(0x34D399FF)
    }];

    // Visual A/B thumbnail cards (real NSImage when set, synthetic Retina preview fallback)
    if (!_beforeImage && _beforeImagePath.length > 0) {
        _beforeImage = [[NSImage alloc] initWithContentsOfFile:_beforeImagePath];
    }
    if (!_afterImage && _afterImagePath.length > 0) {
        _afterImage = [[NSImage alloc] initWithContentsOfFile:_afterImagePath];
    }
    NSImage *thumbA = _beforeImage ?: (_syntheticBeforeImage ?: (_syntheticBeforeImage = [self makeSyntheticPreviewImageClean:NO]));
    NSImage *thumbB = _afterImage ?: (_syntheticAfterImage ?: (_syntheticAfterImage = [self makeSyntheticPreviewImageClean:YES]));

    CGFloat swW = (halfW - 52) * 0.5;
    CGFloat swY = panelY + 80;
    CGFloat swH = panelH - 100;
    NSRect swA = NSMakeRect(42, swY, swW, swH);
    NSRect swB = NSMakeRect(42 + swW + 16, swY, swW, swH);

    NSArray<NSDictionary *> *cards = @[
        @{@"rect": [NSValue valueWithRect:swA], @"bg": fs_rgba(0x1E293BFF), @"border": fs_rgba(0x475569AA),
          @"title": @"A  Original (EXIF/GPS)", @"fg": fs_rgba(0xCBD5E1FF), @"img": thumbA},
        @{@"rect": [NSValue valueWithRect:swB], @"bg": fs_rgba(0x0F2922FF), @"border": fs_rgba(0x10B981AA),
          @"title": @"B  Clean (0 GPS keys)", @"fg": fs_rgba(0x34D399FF), @"img": thumbB}
    ];
    for (NSDictionary *c in cards) {
        NSRect r = [c[@"rect"] rectValue];
        NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10];
        [c[@"bg"] setFill];
        [bp fill];
        [c[@"border"] setStroke];
        bp.lineWidth = 1.0;
        [bp stroke];

        [c[@"title"] drawAtPoint:NSMakePoint(r.origin.x + 10, r.origin.y + 8) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: c[@"fg"]
        }];

        NSRect imgRect = NSMakeRect(r.origin.x + 10, r.origin.y + 28, r.size.width - 20, MAX(r.size.height - 38, 40));
        NSImage *img = c[@"img"];
        if (img) {
            [NSGraphicsContext saveGraphicsState];
            [[NSBezierPath bezierPathWithRoundedRect:imgRect xRadius:6 yRadius:6] addClip];
            [img drawInRect:imgRect
                   fromRect:NSZeroRect
                  operation:NSCompositingOperationSourceOver
                   fraction:1.0
             respectFlipped:YES
                      hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
            [NSGraphicsContext restoreGraphicsState];
        }
    }

    // Right panel: Automation Trigger Rules
    NSRect trRect = NSMakeRect(24 + halfW + 20, panelY, halfW, panelH);
    NSBezierPath *trP = [NSBezierPath bezierPathWithRoundedRect:trRect xRadius:14 yRadius:14];
    [fs_rgba(0x131A26FF) setFill];
    [trP fill];
    [fs_rgba(0x273245FF) setStroke];
    [trP stroke];

    [@"Automation Triggers (Loop-Safe)" drawAtPoint:NSMakePoint(trRect.origin.x + 18, panelY + 16) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fs_rgba(0xF1F5F9FF)
    }];
    NSString *swText = _selfWriteSuppressed ? @"Self-Write Guard: ON" : @"Self-Write Guard: OFF";
    NSString *ddText = _duplicateSuppressed ? @"Restart Dedup: ON" : @"Restart Dedup: OFF";
    [self drawPill:NSMakeRect(trRect.origin.x + 18, panelY + 52, 166, 26)
              text:swText
                bg:fs_rgba(0x064E3BFF)
                fg:fs_rgba(0x6EE7B7FF)];
    [self drawPill:NSMakeRect(trRect.origin.x + 196, panelY + 52, 152, 26)
              text:ddText
                bg:fs_rgba(0x1E3A5FFF)
                fg:fs_rgba(0x7CC4FFFF)];

    NSArray<NSString *> *rules = @[
        @"FolderWatch   ~/Desktop/ScreenShots  ->  screenshot-to-shelf",
        @"AirDrop       ~/Downloads/AirDrop    ->  pii-clean-room",
        @"OcrComplete   inline receipt digest  ->  archive-index"
    ];
    for (NSInteger r = 0; r < (NSInteger)rules.count; r++) {
        [rules[r] drawAtPoint:NSMakePoint(trRect.origin.x + 18, panelY + 98 + r * 30) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: fs_rgba(0xCBD5E1FF)
        }];
    }
}

- (BOOL)renderPNGToPath:(NSString *)outputPath {
    NSBitmapImageRep *rep = [self bitmapImageRepForCachingDisplayInRect:self.bounds];
    if (!rep) return NO;
    [self cacheDisplayInRect:self.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (!png) return NO;
    return [png writeToFile:outputPath atomically:YES];
}

@end
