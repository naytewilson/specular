#import "forge_studio.h"

#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>

static NSColor *fs_rgba(uint32_t hex) {
    CGFloat r = ((hex >> 24) & 0xFF) / 255.0;
    CGFloat g = ((hex >> 16) & 0xFF) / 255.0;
    CGFloat b = ((hex >> 8) & 0xFF) / 255.0;
    CGFloat a = (hex & 0xFF) / 255.0;
    return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:a];
}

typedef NS_ENUM(NSInteger, FSDragMode) {
    FSDragModeNone = 0,
    FSDragModeNode = 1,
    FSDragModeWire = 2,
    FSDragModeSplit = 3,
    FSDragModeLoupe = 4
};

@interface ForgeStudioView ()
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *nodes;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *edges; // @{@"from": @i, @"to": @j}
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *spans;
@property (nonatomic, strong) NSImage *syntheticBeforeImage;
@property (nonatomic, strong) NSImage *syntheticAfterImage;

// Drag interaction state
@property (nonatomic, assign) FSDragMode dragMode;
@property (nonatomic, assign) NSInteger dragNodeIndex;
@property (nonatomic, assign) NSPoint dragOffset;
@property (nonatomic, assign) NSPoint wireCursorPoint;
@property (nonatomic, assign) BOOL cycleFlashActive;
@property (nonatomic, assign) NSInteger flashFromIndex;
@property (nonatomic, assign) NSInteger flashToIndex;
@end

@implementation ForgeStudioView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _nodes = [NSMutableArray array];
        _edges = [NSMutableArray array];
        _spans = [NSMutableArray array];
        _splitRatio = 0.50;
        _loupeEnabled = YES;
        _loupePoint = NSMakePoint(0.56, 0.52);
        _loupeZoom = 2.5;
        _focusedNodeIndex = 2;
        _focusedSpanIndex = 0;
        _dragMode = FSDragModeNone;
        _dragNodeIndex = -1;
        _flashFromIndex = -1;
        _flashToIndex = -1;
        [self configureDefaultScreenshotPreset];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (void)configureDefaultScreenshotPreset {
    _pipelineTitle = @"Screenshot -> PII Clean -> Shelf";
    _dryRunMode = YES;
    _beforeBytes = 2480120;
    _afterBytes = 412680;
    _selfWriteSuppressed = YES;
    _duplicateSuppressed = YES;
    _splitRatio = 0.50;
    _loupeEnabled = YES;
    _loupePoint = NSMakePoint(0.56, 0.52);
    _loupeZoom = 2.5;
    _focusedNodeIndex = 2;
    _focusedSpanIndex = 0;
    _lastCycleError = nil;
    _cycleFlashActive = NO;

    [_nodes removeAllObjects];
    [_edges removeAllObjects];
    [_spans removeAllObjects];

    NSArray<NSDictionary *> *seed = @[
        @{ @"id": @"screenshot",     @"label": @"Screenshot",     @"res": @"Light", @"inPort": @"Trigger", @"outPort": @"Image",   @"progress": @(1.00), @"status": @"ready",   @"x": @(34.0),  @"y": @(114.0) },
        @{ @"id": @"ocr",            @"label": @"OCR Extract",    @"res": @"Media", @"inPort": @"Image",   @"outPort": @"Text",    @"progress": @(1.00), @"status": @"done",    @"x": @(276.0), @"y": @(96.0)  },
        @{ @"id": @"privacy_review", @"label": @"Privacy Review", @"res": @"Heavy", @"inPort": @"Text",    @"outPort": @"Image",   @"progress": @(0.72), @"status": @"running", @"x": @(518.0), @"y": @(124.0) },
        @{ @"id": @"optimize",       @"label": @"Optimize PNG",   @"res": @"Media", @"inPort": @"Image",   @"outPort": @"Image",   @"progress": @(0.40), @"status": @"queued",  @"x": @(760.0), @"y": @(98.0)  },
        @{ @"id": @"shelf_copy",     @"label": @"Shelf Copy",     @"res": @"Light", @"inPort": @"Image",   @"outPort": @"Receipt", @"progress": @(0.00), @"status": @"queued",  @"x": @(1002.0),@"y": @(116.0) }
    ];
    for (NSDictionary *item in seed) {
        [_nodes addObject:[item mutableCopy]];
    }

    [_edges addObjectsFromArray:@[
        @{ @"from": @(0), @"to": @(1) },
        @{ @"from": @(1), @"to": @(2) },
        @{ @"from": @(2), @"to": @(3) },
        @{ @"from": @(3), @"to": @(4) }
    ]];

    // Default interactive PDF redaction spans: 2 selected, 1 excluded
    NSArray<NSDictionary *> *seedSpans = @[
        @{ @"span_id": @(0), @"category": @"email", @"redacted_preview": @"j***@***.org", @"selected": @(YES), @"nx": @(0.44), @"ny": @(0.28), @"nw": @(0.44), @"nh": @(0.11) },
        @{ @"span_id": @(1), @"category": @"coord", @"redacted_preview": @"[coord ***]",  @"selected": @(YES), @"nx": @(0.44), @"ny": @(0.45), @"nw": @(0.44), @"nh": @(0.11) },
        @{ @"span_id": @(2), @"category": @"phone", @"redacted_preview": @"***-***-0142", @"selected": @(NO),  @"nx": @(0.44), @"ny": @(0.62), @"nw": @(0.44), @"nh": @(0.11) }
    ];
    for (NSDictionary *sp in seedSpans) {
        [_spans addObject:[sp mutableCopy]];
    }

    _syntheticBeforeImage = nil;
    _syntheticAfterImage = nil;
    [self setNeedsDisplay:YES];
}

- (void)loadBeforeImageFromPath:(NSString *)beforePath afterImageFromPath:(NSString *)afterPath {
    _beforeImagePath = [beforePath copy];
    _afterImagePath = [afterPath copy];
    _beforeImage = (beforePath.length > 0) ? [[NSImage alloc] initWithContentsOfFile:beforePath] : nil;
    _afterImage = (afterPath.length > 0) ? [[NSImage alloc] initWithContentsOfFile:afterPath] : nil;
    [self setNeedsDisplay:YES];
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

// =============================================================================
// Interactive Spans & DAG Graph Helpers
// =============================================================================

- (NSArray<NSDictionary *> *)redactionSpans {
    NSMutableArray<NSDictionary *> *copy = [NSMutableArray arrayWithCapacity:_spans.count];
    for (NSMutableDictionary *d in _spans) {
        [copy addObject:[d copy]];
    }
    return copy;
}

- (void)setRedactionSpans:(NSArray<NSDictionary *> *)spans {
    [_spans removeAllObjects];
    for (NSDictionary *sp in spans) {
        [_spans addObject:[sp mutableCopy]];
    }
    _syntheticAfterImage = nil;
    [self setNeedsDisplay:YES];
}

- (void)toggleRedactionSpanAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_spans.count) return;
    BOOL cur = [_spans[index][@"selected"] boolValue];
    _spans[index][@"selected"] = @(!cur);
    _focusedSpanIndex = index;
    _syntheticAfterImage = nil;
    [self setNeedsDisplay:YES];
}

- (BOOL)_portsCompatibleFrom:(NSInteger)fromIdx to:(NSInteger)toIdx {
    if (fromIdx < 0 || fromIdx >= (NSInteger)_nodes.count) return NO;
    if (toIdx < 0 || toIdx >= (NSInteger)_nodes.count) return NO;
    NSString *outPort = _nodes[fromIdx][@"outPort"] ?: @"";
    NSString *inPort = _nodes[toIdx][@"inPort"] ?: @"";
    if ([outPort isEqualToString:@"Any"] || [inPort isEqualToString:@"Any"]) return YES;
    return [outPort isEqualToString:inPort];
}

- (BOOL)_hasPathFrom:(NSInteger)src to:(NSInteger)dst visited:(NSMutableSet<NSNumber *> *)visited {
    if (src == dst) return YES;
    if ([visited containsObject:@(src)]) return NO;
    [visited addObject:@(src)];
    for (NSDictionary *e in _edges) {
        NSInteger f = [e[@"from"] integerValue];
        NSInteger t = [e[@"to"] integerValue];
        if (f == src && [self _hasPathFrom:t to:dst visited:visited]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)addEdgeFromNode:(NSInteger)fromIdx toNode:(NSInteger)toIdx error:(NSString **)errOut {
    if (fromIdx < 0 || fromIdx >= (NSInteger)_nodes.count ||
        toIdx < 0 || toIdx >= (NSInteger)_nodes.count) {
        if (errOut) *errOut = @"node_index_out_of_bounds";
        return NO;
    }
    if (fromIdx == toIdx) {
        _lastCycleError = @"Cycle rejected: self-loop blocked";
        _cycleFlashActive = YES;
        _flashFromIndex = fromIdx;
        _flashToIndex = toIdx;
        if (errOut) *errOut = _lastCycleError;
        [self setNeedsDisplay:YES];
        return NO;
    }
    for (NSDictionary *e in _edges) {
        if ([e[@"from"] integerValue] == fromIdx && [e[@"to"] integerValue] == toIdx) {
            if (errOut) *errOut = @"edge_already_exists";
            return NO;
        }
    }
    if (![self _portsCompatibleFrom:fromIdx to:toIdx]) {
        NSString *outP = _nodes[fromIdx][@"outPort"] ?: @"?";
        NSString *inP = _nodes[toIdx][@"inPort"] ?: @"?";
        _lastCycleError = [NSString stringWithFormat:@"Port mismatch: %@ -> %@", outP, inP];
        _cycleFlashActive = YES;
        _flashFromIndex = fromIdx;
        _flashToIndex = toIdx;
        if (errOut) *errOut = _lastCycleError;
        [self setNeedsDisplay:YES];
        return NO;
    }
    // DFS cycle check: adding fromIdx -> toIdx creates a cycle iff toIdx can already reach fromIdx.
    NSMutableSet<NSNumber *> *visited = [NSMutableSet set];
    if ([self _hasPathFrom:toIdx to:fromIdx visited:visited]) {
        _lastCycleError = @"Cycle rejected (DFS): would loop DAG";
        _cycleFlashActive = YES;
        _flashFromIndex = fromIdx;
        _flashToIndex = toIdx;
        if (errOut) *errOut = _lastCycleError;
        [self setNeedsDisplay:YES];
        return NO;
    }

    [_edges addObject:@{ @"from": @(fromIdx), @"to": @(toIdx) }];
    _lastCycleError = nil;
    _cycleFlashActive = NO;
    [self setNeedsDisplay:YES];
    return YES;
}

// =============================================================================
// Layout Geometry Helpers
// =============================================================================

- (NSRect)_nodeRectAtIndex:(NSInteger)i {
    NSDictionary *n = _nodes[i];
    CGFloat x = [n[@"x"] doubleValue];
    CGFloat y = [n[@"y"] doubleValue];
    return NSMakeRect(x, y, 206.0, 126.0);
}

- (NSPoint)_outSocketForNode:(NSInteger)i {
    NSRect r = [self _nodeRectAtIndex:i];
    return NSMakePoint(NSMaxX(r), NSMidY(r));
}

- (NSPoint)_inSocketForNode:(NSInteger)i {
    NSRect r = [self _nodeRectAtIndex:i];
    return NSMakePoint(NSMinX(r), NSMidY(r));
}

- (NSRect)_abPanelRect {
    NSRect b = self.bounds;
    CGFloat panelY = 290.0;
    CGFloat panelH = b.size.height - panelY - 24.0;
    CGFloat leftW = floor((b.size.width - 48.0 - 20.0) * 0.62);
    return NSMakeRect(24.0, panelY, leftW, panelH);
}

- (NSRect)_previewCanvasRect {
    NSRect ab = [self _abPanelRect];
    return NSMakeRect(ab.origin.x + 18.0, ab.origin.y + 72.0, ab.size.width - 36.0, MAX(120.0, ab.size.height - 92.0));
}

- (NSRect)_spanPillRectAtIndex:(NSInteger)idx {
    NSRect ab = [self _abPanelRect];
    CGFloat x = ab.origin.x + ab.size.width + 20.0 + 18.0;
    CGFloat y = ab.origin.y + 228.0 + idx * 42.0;
    CGFloat w = (self.bounds.size.width - 24.0) - x - 18.0;
    return NSMakeRect(x, y, MAX(140.0, w), 34.0);
}

- (NSRect)_spanOverlayRectAtIndex:(NSInteger)idx inCanvas:(NSRect)canvas {
    NSDictionary *sp = _spans[idx];
    CGFloat nx = [sp[@"nx"] doubleValue];
    CGFloat ny = [sp[@"ny"] doubleValue];
    CGFloat nw = [sp[@"nw"] doubleValue];
    CGFloat nh = [sp[@"nh"] doubleValue];
    return NSMakeRect(canvas.origin.x + nx * canvas.size.width,
                      canvas.origin.y + ny * canvas.size.height,
                      nw * canvas.size.width,
                      nh * canvas.size.height);
}

// =============================================================================
// Mouse & Keyboard Interaction
// =============================================================================

- (void)mouseDown:(NSEvent *)event {
    [[self window] makeFirstResponder:self];
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];

    // 1. Check split-curtain handle hit
    NSRect canvas = [self _previewCanvasRect];
    if (NSPointInRect(p, canvas)) {
        CGFloat splitX = canvas.origin.x + canvas.size.width * _splitRatio;
        if (fabs(p.x - splitX) <= 14.0) {
            _dragMode = FSDragModeSplit;
            return;
        }
        // Check loupe lens drag
        if (_loupeEnabled) {
            NSPoint lp = NSMakePoint(canvas.origin.x + _loupePoint.x * canvas.size.width,
                                     canvas.origin.y + _loupePoint.y * canvas.size.height);
            CGFloat dist = hypot(p.x - lp.x, p.y - lp.y);
            if (dist <= 62.0) {
                _dragMode = FSDragModeLoupe;
                return;
            }
        }
        // Check redaction span overlay clicks inside preview
        for (NSInteger i = 0; i < (NSInteger)_spans.count; i++) {
            NSRect sr = [self _spanOverlayRectAtIndex:i inCanvas:canvas];
            if (NSPointInRect(p, sr)) {
                [self toggleRedactionSpanAtIndex:i];
                return;
            }
        }
    }

    // 2. Check right-hand span pill toggles
    for (NSInteger i = 0; i < (NSInteger)_spans.count; i++) {
        if (NSPointInRect(p, [self _spanPillRectAtIndex:i])) {
            [self toggleRedactionSpanAtIndex:i];
            return;
        }
    }

    // 3. Check output port socket (drag-to-wire)
    for (NSInteger i = 0; i < (NSInteger)_nodes.count; i++) {
        NSPoint outPt = [self _outSocketForNode:i];
        if (hypot(p.x - outPt.x, p.y - outPt.y) <= 14.0) {
            _dragMode = FSDragModeWire;
            _dragNodeIndex = i;
            _wireCursorPoint = p;
            _cycleFlashActive = NO;
            [self setNeedsDisplay:YES];
            return;
        }
    }

    // 4. Check node body drag
    for (NSInteger i = (NSInteger)_nodes.count - 1; i >= 0; i--) {
        NSRect nr = [self _nodeRectAtIndex:i];
        if (NSPointInRect(p, nr)) {
            _dragMode = FSDragModeNode;
            _dragNodeIndex = i;
            _focusedNodeIndex = i;
            _dragOffset = NSMakePoint(p.x - nr.origin.x, p.y - nr.origin.y);
            [self setNeedsDisplay:YES];
            return;
        }
    }
}

- (void)mouseDragged:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (_dragMode == FSDragModeNode && _dragNodeIndex >= 0 && _dragNodeIndex < (NSInteger)_nodes.count) {
        CGFloat nx = p.x - _dragOffset.x;
        CGFloat ny = p.y - _dragOffset.y;
        nx = MAX(12.0, MIN(self.bounds.size.width - 218.0, nx));
        ny = MAX(86.0, MIN(266.0 - 126.0, ny));
        _nodes[_dragNodeIndex][@"x"] = @(nx);
        _nodes[_dragNodeIndex][@"y"] = @(ny);
        [self setNeedsDisplay:YES];
    } else if (_dragMode == FSDragModeWire) {
        _wireCursorPoint = p;
        [self setNeedsDisplay:YES];
    } else if (_dragMode == FSDragModeSplit) {
        NSRect canvas = [self _previewCanvasRect];
        CGFloat ratio = (p.x - canvas.origin.x) / MAX(1.0, canvas.size.width);
        _splitRatio = MAX(0.05, MIN(0.95, ratio));
        [self setNeedsDisplay:YES];
    } else if (_dragMode == FSDragModeLoupe) {
        NSRect canvas = [self _previewCanvasRect];
        CGFloat lx = (p.x - canvas.origin.x) / MAX(1.0, canvas.size.width);
        CGFloat ly = (p.y - canvas.origin.y) / MAX(1.0, canvas.size.height);
        _loupePoint = NSMakePoint(MAX(0.08, MIN(0.92, lx)), MAX(0.10, MIN(0.90, ly)));
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseUp:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (_dragMode == FSDragModeWire && _dragNodeIndex >= 0) {
        for (NSInteger i = 0; i < (NSInteger)_nodes.count; i++) {
            NSPoint inPt = [self _inSocketForNode:i];
            NSRect nr = [self _nodeRectAtIndex:i];
            if (hypot(p.x - inPt.x, p.y - inPt.y) <= 18.0 || NSPointInRect(p, nr)) {
                [self addEdgeFromNode:_dragNodeIndex toNode:i error:nil];
                break;
            }
        }
    }
    _dragMode = FSDragModeNone;
    _dragNodeIndex = -1;
    [self setNeedsDisplay:YES];
}

- (void)keyDown:(NSEvent *)event {
    NSString *chars = event.charactersIgnoringModifiers;
    NSEventModifierFlags mods = event.modifierFlags;

    // Cmd+R invokes optional onRunDAG callback
    if ((mods & NSEventModifierFlagCommand) && [[chars lowercaseString] isEqualToString:@"r"]) {
        if (_onRunDAG) _onRunDAG();
        return;
    }

    unichar key = (chars.length > 0) ? [chars characterAtIndex:0] : 0;
    CGFloat nudge = (mods & NSEventModifierFlagShift) ? 24.0 : 8.0;

    if (key == '\t') {
        if (_nodes.count > 0) {
            _focusedNodeIndex = (_focusedNodeIndex + 1) % (NSInteger)_nodes.count;
        }
        if (_spans.count > 0) {
            _focusedSpanIndex = (_focusedSpanIndex + 1) % (NSInteger)_spans.count;
        }
        [self setNeedsDisplay:YES];
    } else if (key == ' ') {
        if (_focusedSpanIndex >= 0 && _focusedSpanIndex < (NSInteger)_spans.count) {
            [self toggleRedactionSpanAtIndex:_focusedSpanIndex];
        } else {
            _dryRunMode = !_dryRunMode;
            [self setNeedsDisplay:YES];
        }
    } else if (key == NSLeftArrowFunctionKey || key == NSRightArrowFunctionKey ||
               key == NSUpArrowFunctionKey || key == NSDownArrowFunctionKey) {
        if (_focusedNodeIndex >= 0 && _focusedNodeIndex < (NSInteger)_nodes.count) {
            CGFloat x = [_nodes[_focusedNodeIndex][@"x"] doubleValue];
            CGFloat y = [_nodes[_focusedNodeIndex][@"y"] doubleValue];
            if (key == NSLeftArrowFunctionKey) x -= nudge;
            if (key == NSRightArrowFunctionKey) x += nudge;
            if (key == NSUpArrowFunctionKey) y -= nudge;
            if (key == NSDownArrowFunctionKey) y += nudge;
            x = MAX(12.0, MIN(self.bounds.size.width - 218.0, x));
            y = MAX(86.0, MIN(266.0 - 126.0, y));
            _nodes[_focusedNodeIndex][@"x"] = @(x);
            _nodes[_focusedNodeIndex][@"y"] = @(y);
            [self setNeedsDisplay:YES];
        }
    } else {
        [super keyDown:event];
    }
}

// =============================================================================
// Synthetic High-Contrast Document Preview Images (for Split-Curtain & Loupe)
// =============================================================================

- (NSImage *)makeSyntheticPreviewImageClean:(BOOL)clean {
    NSSize sz = NSMakeSize(720, 420);
    NSImage *img = [[NSImage alloc] initWithSize:sz];
    [img lockFocus];

    // Flipped drawing inside lockFocus uses bottom-left origin; draw carefully.
    NSRect bounds = NSMakeRect(0, 0, sz.width, sz.height);
    NSGradient *bg = [[NSGradient alloc] initWithStartingColor:(clean ? fs_rgba(0x091F1BFF) : fs_rgba(0x162032FF))
                                                   endingColor:(clean ? fs_rgba(0x051310FF) : fs_rgba(0x0C1320FF))];
    [bg drawInRect:bounds angle:90.0];

    // Subtle blueprint grid
    [fs_rgba(clean ? 0x10B98114 : 0x38BDF814) setStroke];
    NSBezierPath *grid = [NSBezierPath bezierPath];
    for (CGFloat gx = 0; gx < sz.width; gx += 36.0) {
        [grid moveToPoint:NSMakePoint(gx, 0)];
        [grid lineToPoint:NSMakePoint(gx, sz.height)];
    }
    for (CGFloat gy = 0; gy < sz.height; gy += 36.0) {
        [grid moveToPoint:NSMakePoint(0, gy)];
        [grid lineToPoint:NSMakePoint(sz.width, gy)];
    }
    [grid stroke];

    // White document sheet
    NSRect doc = NSMakeRect(38, 36, sz.width - 76, sz.height - 72);
    NSBezierPath *dp = [NSBezierPath bezierPathWithRoundedRect:doc xRadius:14 yRadius:14];
    [fs_rgba(0xF8FAFCFF) setFill];
    [dp fill];
    [(clean ? fs_rgba(0x10B981CC) : fs_rgba(0x64748B88)) setStroke];
    dp.lineWidth = 2.0;
    [dp stroke];

    // Header band inside document
    [fs_rgba(0x0F172AFF) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(66, 318, 260, 22) xRadius:5 yRadius:5] fill];
    [@"CLIENT INTAKE · CONFIDENTIAL" drawAtPoint:NSMakePoint(78, 322) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: fs_rgba(0xE2E8F0FF)
    }];

    // Mini photo subject block (left side of document)
    NSRect photo = NSMakeRect(66, 118, 210, 174);
    NSBezierPath *pp = [NSBezierPath bezierPathWithRoundedRect:photo xRadius:10 yRadius:10];
    NSGradient *pg = [[NSGradient alloc] initWithStartingColor:fs_rgba(0x38BDF8FF) endingColor:fs_rgba(0x1D4ED8FF)];
    [pg drawInBezierPath:pp angle:135.0];
    NSBezierPath *mt = [NSBezierPath bezierPath];
    [mt moveToPoint:NSMakePoint(66, 146)];
    [mt lineToPoint:NSMakePoint(128, 228)];
    [mt lineToPoint:NSMakePoint(176, 180)];
    [mt lineToPoint:NSMakePoint(224, 240)];
    [mt lineToPoint:NSMakePoint(276, 166)];
    [mt lineToPoint:NSMakePoint(276, 118)];
    [mt lineToPoint:NSMakePoint(66, 118)];
    [mt closePath];
    [fs_rgba(0x0F172AD8) setFill];
    [mt fill];
    [fs_rgba(0xFDE047F0) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(216, 248, 28, 28)] fill];

    // Document lines & interactive redaction spans (right side of document)
    NSArray<NSString *> *rawTexts = @[
        @"jane.doe@acme.org",
        @"GPS 43.6612, -70.2553",
        @"+1 (207) 555-0142"
    ];
    CGFloat ys[3] = { 256, 188, 120 };
    for (NSInteger i = 0; i < 3; i++) {
        BOOL sel = (i < (NSInteger)_spans.count) ? [_spans[i][@"selected"] boolValue] : YES;
        NSRect bar = NSMakeRect(306, ys[i], 340, 44);
        if (clean && sel) {
            // Solid burned black redaction box
            [fs_rgba(0x020617FF) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:5 yRadius:5] fill];
            [fs_rgba(0xF43F5EAA) setStroke];
            NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:bar xRadius:5 yRadius:5];
            bp.lineWidth = 1.5;
            [bp stroke];
            [@"BURNED · 0 OCR RESIDUAL" drawAtPoint:NSMakePoint(bar.origin.x + 14, bar.origin.y + 15) withAttributes:@{
                NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: fs_rgba(0x94A3B8FF)
            }];
        } else {
            // Crisp original text (or preserved excluded span on Clean side!)
            [fs_rgba(sel ? 0xFEE2E2FF : 0xFEF3C7FF) setFill];
            NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:bar xRadius:5 yRadius:5];
            [bp fill];
            [fs_rgba(sel ? 0xEF4444AA : 0xF59E0BCC) setStroke];
            bp.lineWidth = 1.5;
            [bp stroke];
            [rawTexts[i] drawAtPoint:NSMakePoint(bar.origin.x + 14, bar.origin.y + 13) withAttributes:@{
                NSFontAttributeName: [NSFont monospacedSystemFontOfSize:14 weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: fs_rgba(sel ? 0x991B1BFF : 0x92400EFF)
            }];
        }
    }

    // Footer metadata bar
    NSRect metaBar = NSMakeRect(66, 56, sz.width - 132, 42);
    [(clean ? fs_rgba(0xECFDF5FF) : fs_rgba(0xFFF7EDFF)) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:metaBar xRadius:8 yRadius:8] fill];
    NSString *badge = clean
        ? @"CLEAN · 0 EXIF · 0 GPS · 2 BURNED · 1 KEPT · 403 KB"
        : @"RAW · EXIF: iPhone · GPS · sRGB · 2.37 MB";
    [badge drawAtPoint:NSMakePoint(84, 70) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: (clean ? fs_rgba(0x047857FF) : fs_rgba(0xC2410CFF))
    }];

    [img unlockFocus];
    return img;
}

// =============================================================================
// Drawing Helpers
// =============================================================================

- (void)drawPill:(NSRect)r text:(NSString *)text bg:(NSColor *)bg fg:(NSColor *)fg font:(NSFont *)font {
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:r.size.height * 0.5 yRadius:r.size.height * 0.5];
    [bg setFill];
    [p fill];
    NSDictionary *attrs = @{
        NSFontAttributeName: font ?: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: fg
    };
    NSSize sz = [text sizeWithAttributes:attrs];
    [text drawAtPoint:NSMakePoint(r.origin.x + (r.size.width - sz.width) * 0.5,
                                  r.origin.y + (r.size.height - sz.height) * 0.5 - 0.5)
       withAttributes:attrs];
}

- (void)drawBezierWireFrom:(NSPoint)p0 to:(NSPoint)p1 color:(NSColor *)color dashed:(BOOL)dashed glow:(BOOL)glow {
    CGFloat dx = MAX(42.0, fabs(p1.x - p0.x) * 0.52);
    NSPoint c1 = NSMakePoint(p0.x + dx, p0.y);
    NSPoint c2 = NSMakePoint(p1.x - dx, p1.y);

    NSBezierPath *wire = [NSBezierPath bezierPath];
    [wire moveToPoint:p0];
    [wire curveToPoint:p1 controlPoint1:c1 controlPoint2:c2];

    if (glow) {
        NSBezierPath *g = [wire copy];
        g.lineWidth = 6.5;
        [[color colorWithAlphaComponent:0.20] setStroke];
        [g stroke];
    }

    if (dashed) {
        CGFloat pattern[2] = { 6.0, 4.0 };
        [wire setLineDash:pattern count:2 phase:0.0];
    }
    wire.lineWidth = 2.4;
    wire.lineCapStyle = NSLineCapStyleRound;
    [color setStroke];
    [wire stroke];

    // Directional arrowhead at p1
    NSBezierPath *arrow = [NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(p1.x - 8.0, p1.y - 4.5)];
    [arrow lineToPoint:p1];
    [arrow lineToPoint:NSMakePoint(p1.x - 8.0, p1.y + 4.5)];
    arrow.lineWidth = 2.0;
    [color setStroke];
    [arrow stroke];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect b = self.bounds;

    // Dark obsidian canvas
    [fs_rgba(0x0B0F17FF) setFill];
    NSRectFill(b);

    // Subtle canvas dot grid behind DAG area
    [fs_rgba(0x1E293B88) setFill];
    for (CGFloat gx = 32; gx < b.size.width - 20; gx += 28) {
        for (CGFloat gy = 90; gy < 276; gy += 28) {
            NSRectFill(NSMakeRect(gx, gy, 1.5, 1.5));
        }
    }

    // Header Card
    NSRect header = NSMakeRect(24, 18, b.size.width - 48, 56);
    NSBezierPath *hp = [NSBezierPath bezierPathWithRoundedRect:header xRadius:14 yRadius:14];
    [fs_rgba(0x131A26FF) setFill];
    [hp fill];
    [fs_rgba(0x273245FF) setStroke];
    hp.lineWidth = 1.0;
    [hp stroke];

    [@"Forge Studio" drawAtPoint:NSMakePoint(44, 33) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:19 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
    }];
    [(_pipelineTitle ?: @"") drawAtPoint:NSMakePoint(180, 38) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: fs_rgba(0x94A3B8FF)
    }];

    // Status pills in header
    [self drawPill:NSMakeRect(b.size.width - 432, 33, 126, 26)
              text:@"XPC Pool · 4.0s TTL"
                bg:fs_rgba(0x064E3BFF)
                fg:fs_rgba(0x6EE7B7FF)
              font:[NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightSemibold]];
    [self drawPill:NSMakeRect(b.size.width - 294, 33, 86, 26)
              text:_dryRunMode ? @"Dry-Run" : @"Live Run"
                bg:fs_rgba(0x1E3A5FFF)
                fg:fs_rgba(0x7CC4FFFF)
              font:[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold]];
    [self drawPill:NSMakeRect(b.size.width - 196, 33, 152, 26)
              text:@"Run DAG  ⌘R"
                bg:fs_rgba(0x0EA5E9FF)
                fg:fs_rgba(0x082F49FF)
              font:[NSFont systemFontOfSize:11.5 weight:NSFontWeightBold]];

    // Cubic Bezier port wires
    for (NSDictionary *e in _edges) {
        NSInteger f = [e[@"from"] integerValue];
        NSInteger t = [e[@"to"] integerValue];
        if (f < 0 || f >= (NSInteger)_nodes.count || t < 0 || t >= (NSInteger)_nodes.count) continue;
        NSPoint p0 = [self _outSocketForNode:f];
        NSPoint p1 = [self _inSocketForNode:t];
        BOOL active = [_nodes[t][@"status"] isEqualToString:@"running"] || [_nodes[f][@"status"] isEqualToString:@"done"];
        [self drawBezierWireFrom:p0 to:p1 color:(active ? fs_rgba(0x38BDF8FF) : fs_rgba(0x64748BCC)) dashed:NO glow:active];
    }

    // Active drag-to-wire rubberband
    if (_dragMode == FSDragModeWire && _dragNodeIndex >= 0 && _dragNodeIndex < (NSInteger)_nodes.count) {
        [self drawBezierWireFrom:[self _outSocketForNode:_dragNodeIndex]
                              to:_wireCursorPoint
                           color:fs_rgba(0xFBBF24FF)
                          dashed:YES
                            glow:YES];
    }

    // Cycle/mismatch rejection red flash wire
    if (_cycleFlashActive && _flashFromIndex >= 0 && _flashToIndex >= 0 &&
        _flashFromIndex < (NSInteger)_nodes.count && _flashToIndex < (NSInteger)_nodes.count) {
        [self drawBezierWireFrom:[self _outSocketForNode:_flashFromIndex]
                              to:[self _inSocketForNode:_flashToIndex]
                           color:fs_rgba(0xF43F5EFF)
                          dashed:YES
                            glow:YES];
    }

    // Draggable DAG Nodes with input/output port sockets
    for (NSInteger i = 0; i < (NSInteger)_nodes.count; i++) {
        NSDictionary *n = _nodes[i];
        NSRect card = [self _nodeRectAtIndex:i];
        BOOL running = [n[@"status"] isEqualToString:@"running"];
        BOOL focused = (i == _focusedNodeIndex);

        NSBezierPath *cp = [NSBezierPath bezierPathWithRoundedRect:card xRadius:14 yRadius:14];
        [fs_rgba(0x131A26FF) setFill];
        [cp fill];

        NSColor *borderCol = running ? fs_rgba(0x38BDF8FF) : (focused ? fs_rgba(0x7CC4FFFF) : fs_rgba(0x273245FF));
        [borderCol setStroke];
        cp.lineWidth = (running || focused) ? 2.0 : 1.0;
        [cp stroke];

        NSString *idxStr = [NSString stringWithFormat:@"NODE %ld  ·  %@", (long)(i + 1), [n[@"res"] uppercaseString]];
        [idxStr drawAtPoint:NSMakePoint(card.origin.x + 14, card.origin.y + 12) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: fs_rgba(0x64748BFF)
        }];
        [n[@"label"] drawAtPoint:NSMakePoint(card.origin.x + 14, card.origin.y + 32) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:14.5 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
        }];
        NSString *ports = [NSString stringWithFormat:@"in: %@  ->  out: %@", n[@"inPort"], n[@"outPort"]];
        [ports drawAtPoint:NSMakePoint(card.origin.x + 14, card.origin.y + 56) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: fs_rgba(0x94A3B8FF)
        }];

        // Progress bar
        NSRect track = NSMakeRect(card.origin.x + 14, card.origin.y + 84, card.size.width - 28, 7);
        [fs_rgba(0x1E293BFF) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:track xRadius:3.5 yRadius:3.5] fill];
        double prog = [n[@"progress"] doubleValue];
        if (prog > 0.01) {
            NSRect fillR = NSMakeRect(track.origin.x, track.origin.y, track.size.width * prog, track.size.height);
            [(prog >= 0.999 ? fs_rgba(0x10B981FF) : fs_rgba(0x38BDF8FF)) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:fillR xRadius:3.5 yRadius:3.5] fill];
        }

        [n[@"status"] drawAtPoint:NSMakePoint(card.origin.x + 14, card.origin.y + 99) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: running ? fs_rgba(0x38BDF8FF) : (prog >= 0.999 ? fs_rgba(0x34D399FF) : fs_rgba(0x94A3B8FF))
        }];

        // Input & output port sockets
        NSPoint inPt = [self _inSocketForNode:i];
        NSPoint outPt = [self _outSocketForNode:i];
        NSBezierPath *inSock = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(inPt.x - 6, inPt.y - 6, 12, 12)];
        [fs_rgba(0x0B0F17FF) setFill]; [inSock fill];
        [fs_rgba(0x64748BFF) setStroke]; inSock.lineWidth = 2.0; [inSock stroke];

        NSBezierPath *outSock = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(outPt.x - 6, outPt.y - 6, 12, 12)];
        [fs_rgba(0x0B0F17FF) setFill]; [outSock fill];
        [fs_rgba(0x38BDF8FF) setStroke]; outSock.lineWidth = 2.0; [outSock stroke];
    }

    // Cycle error badge (if active)
    if (_lastCycleError.length > 0) {
        [self drawPill:NSMakeRect(24, 258, 300, 24)
                  text:_lastCycleError
                    bg:fs_rgba(0x4C0519FF)
                    fg:fs_rgba(0xFDA4AFFF)
                  font:[NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightSemibold]];
    } else {
        [@"Drag nodes · Drag ports to wire · Tab/Arrows/Space · ⌘R run" drawAtPoint:NSMakePoint(30, 263) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: fs_rgba(0x64748BFF)
        }];
    }

    // =========================================================================
    // Bottom Left Panel: Interactive Split-Curtain A/B Comparison + 2.5x Loupe
    // =========================================================================
    NSRect abRect = [self _abPanelRect];
    NSBezierPath *abP = [NSBezierPath bezierPathWithRoundedRect:abRect xRadius:14 yRadius:14];
    [fs_rgba(0x131A26FF) setFill];
    [abP fill];
    [fs_rgba(0x273245FF) setStroke];
    abP.lineWidth = 1.0;
    [abP stroke];

    [@"A/B Split-Curtain & 2.5× Loupe" drawAtPoint:NSMakePoint(abRect.origin.x + 18, abRect.origin.y + 16) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
    }];

    double savedPct = (_beforeBytes > 0) ? (100.0 * (1.0 - (double)_afterBytes / (double)_beforeBytes)) : 0.0;
    NSString *abStats = [NSString stringWithFormat:@"%.2f MB → %.2f MB (%.1f%% smaller)  ·  Split %.0f%%",
                         (double)_beforeBytes / 1048576.0, (double)_afterBytes / 1048576.0, savedPct, _splitRatio * 100.0];
    [abStats drawAtPoint:NSMakePoint(abRect.origin.x + 18, abRect.origin.y + 42) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: fs_rgba(0x34D399FF)
    }];

    if (!_beforeImage && _beforeImagePath.length > 0) {
        _beforeImage = [[NSImage alloc] initWithContentsOfFile:_beforeImagePath];
    }
    if (!_afterImage && _afterImagePath.length > 0) {
        _afterImage = [[NSImage alloc] initWithContentsOfFile:_afterImagePath];
    }
    NSImage *imgA = _beforeImage ?: (_syntheticBeforeImage ?: (_syntheticBeforeImage = [self makeSyntheticPreviewImageClean:NO]));
    NSImage *imgB = _afterImage ?: (_syntheticAfterImage ?: (_syntheticAfterImage = [self makeSyntheticPreviewImageClean:YES]));

    NSRect canvas = [self _previewCanvasRect];
    CGFloat splitX = canvas.origin.x + canvas.size.width * _splitRatio;

    // Draw rounded clipped A/B split curtain
    [NSGraphicsContext saveGraphicsState];
    NSBezierPath *clipAll = [NSBezierPath bezierPathWithRoundedRect:canvas xRadius:10 yRadius:10];
    [clipAll addClip];

    // Left half: Original (A)
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(canvas.origin.x, canvas.origin.y, splitX - canvas.origin.x, canvas.size.height));
    [imgA drawInRect:canvas fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    [NSGraphicsContext restoreGraphicsState];

    // Right half: Clean/Redacted (B)
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(splitX, canvas.origin.y, NSMaxX(canvas) - splitX, canvas.size.height));
    [imgB drawInRect:canvas fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    [NSGraphicsContext restoreGraphicsState];

    // Split curtain divider line & knob
    NSBezierPath *div = [NSBezierPath bezierPath];
    [div moveToPoint:NSMakePoint(splitX, canvas.origin.y)];
    [div lineToPoint:NSMakePoint(splitX, NSMaxY(canvas))];
    [fs_rgba(0x38BDF8EE) setStroke];
    div.lineWidth = 2.5;
    [div stroke];

    NSRect knob = NSMakeRect(splitX - 15, NSMidY(canvas) - 15, 30, 30);
    NSBezierPath *kp = [NSBezierPath bezierPathWithOvalInRect:knob];
    [fs_rgba(0x0B0F17EE) setFill]; [kp fill];
    [fs_rgba(0x38BDF8FF) setStroke]; kp.lineWidth = 2.0; [kp stroke];
    [@"◂▸" drawAtPoint:NSMakePoint(splitX - 9, NSMidY(canvas) - 7) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: fs_rgba(0xE0F2FEFF)
    }];

    // Labels for A / B halves
    [self drawPill:NSMakeRect(canvas.origin.x + 12, canvas.origin.y + 12, 134, 22)
              text:@"A  Original (PII)"
                bg:fs_rgba(0x0F172AD8)
                fg:fs_rgba(0xFCA5A5FF)
              font:[NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightBold]];
    [self drawPill:NSMakeRect(NSMaxX(canvas) - 150, canvas.origin.y + 12, 138, 22)
              text:@"B  Redacted (Clean)"
                bg:fs_rgba(0x064E3BD8)
                fg:fs_rgba(0x6EE7B7FF)
              font:[NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightBold]];

    // Live 2.5x circular magnified glass loupe
    if (_loupeEnabled) {
        CGFloat zoom = (_loupeZoom >= 1.2) ? _loupeZoom : 2.5;
        CGFloat radius = 64.0;
        NSPoint center = NSMakePoint(canvas.origin.x + _loupePoint.x * canvas.size.width,
                                     canvas.origin.y + _loupePoint.y * canvas.size.height);
        NSRect loupeRect = NSMakeRect(center.x - radius, center.y - radius, radius * 2.0, radius * 2.0);
        NSRect zoomedCanvas = NSMakeRect(
            center.x - (center.x - canvas.origin.x) * zoom,
            center.y - (center.y - canvas.origin.y) * zoom,
            canvas.size.width * zoom,
            canvas.size.height * zoom
        );
        CGFloat zoomedSplitX = center.x + (splitX - center.x) * zoom;

        [NSGraphicsContext saveGraphicsState];
        NSBezierPath *lensClip = [NSBezierPath bezierPathWithOvalInRect:loupeRect];
        [lensClip addClip];
        [fs_rgba(0x020617FF) setFill];
        NSRectFill(loupeRect);

        // Magnified A half
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSMakeRect(loupeRect.origin.x, loupeRect.origin.y, MAX(0.0, zoomedSplitX - loupeRect.origin.x), loupeRect.size.height));
        [imgA drawInRect:zoomedCanvas fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
        [NSGraphicsContext restoreGraphicsState];

        // Magnified B half
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSMakeRect(zoomedSplitX, loupeRect.origin.y, MAX(0.0, NSMaxX(loupeRect) - zoomedSplitX), loupeRect.size.height));
        [imgB drawInRect:zoomedCanvas fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
        [NSGraphicsContext restoreGraphicsState];

        // Magnified split seam
        if (zoomedSplitX > loupeRect.origin.x && zoomedSplitX < NSMaxX(loupeRect)) {
            NSBezierPath *lseam = [NSBezierPath bezierPath];
            [lseam moveToPoint:NSMakePoint(zoomedSplitX, loupeRect.origin.y)];
            [lseam lineToPoint:NSMakePoint(zoomedSplitX, NSMaxY(loupeRect))];
            [fs_rgba(0x38BDF8CC) setStroke];
            lseam.lineWidth = 2.0;
            [lseam stroke];
        }

        // Subtle glass refraction ring inside lens
        NSBezierPath *innerRim = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(loupeRect, 2.5, 2.5)];
        [fs_rgba(0xFFFFFF44) setStroke];
        innerRim.lineWidth = 2.0;
        [innerRim stroke];
        [NSGraphicsContext restoreGraphicsState];

        // Outer metallic chrome + cyan glow rim
        NSBezierPath *outerGlow = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(loupeRect, -2.0, -2.0)];
        [fs_rgba(0x38BDF844) setStroke];
        outerGlow.lineWidth = 6.0;
        [outerGlow stroke];

        NSBezierPath *outerRim = [NSBezierPath bezierPathWithOvalInRect:loupeRect];
        [fs_rgba(0xE0F2FEFF) setStroke];
        outerRim.lineWidth = 2.5;
        [outerRim stroke];

        [self drawPill:NSMakeRect(center.x - 32, NSMaxY(loupeRect) - 12, 64, 20)
                  text:[NSString stringWithFormat:@"%.1f×", zoom]
                    bg:fs_rgba(0x0284C7FF)
                    fg:fs_rgba(0xF8FAFCFF)
                  font:[NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightBold]];
    }

    [NSGraphicsContext restoreGraphicsState];
    [fs_rgba(0x334155FF) setStroke];
    clipAll.lineWidth = 1.0;
    [clipAll stroke];

    // =========================================================================
    // Bottom Right Panel: Loop-Safe Triggers + Clickable PDF Redaction Spans
    // =========================================================================
    CGFloat rightX = NSMaxX(abRect) + 20.0;
    CGFloat rightW = (b.size.width - 24.0) - rightX;
    NSRect trRect = NSMakeRect(rightX, abRect.origin.y, rightW, abRect.size.height);
    NSBezierPath *trP = [NSBezierPath bezierPathWithRoundedRect:trRect xRadius:14 yRadius:14];
    [fs_rgba(0x131A26FF) setFill];
    [trP fill];
    [fs_rgba(0x273245FF) setStroke];
    trP.lineWidth = 1.0;
    [trP stroke];

    [@"Automation Triggers (Loop-Safe)" drawAtPoint:NSMakePoint(rightX + 18, trRect.origin.y + 16) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
    }];
    [self drawPill:NSMakeRect(rightX + 18, trRect.origin.y + 50, 168, 25)
              text:_selfWriteSuppressed ? @"Self-Write Guard: ON" : @"Self-Write Guard: OFF"
                bg:fs_rgba(0x064E3BFF)
                fg:fs_rgba(0x6EE7B7FF)
              font:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]];
    [self drawPill:NSMakeRect(rightX + 196, trRect.origin.y + 50, 152, 25)
              text:_duplicateSuppressed ? @"Restart Dedup: ON" : @"Restart Dedup: OFF"
                bg:fs_rgba(0x1E3A5FFF)
                fg:fs_rgba(0x7CC4FFFF)
              font:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]];

    NSArray<NSString *> *rules = @[
        @"FolderWatch  ~/Desktop/Shots   → screenshot-to-shelf",
        @"AirDrop      ~/Downloads/Drop  → pii-clean-room",
        @"OcrComplete  inline digest     → archive-index"
    ];
    for (NSInteger r = 0; r < (NSInteger)rules.count; r++) {
        [rules[r] drawAtPoint:NSMakePoint(rightX + 18, trRect.origin.y + 92 + r * 26) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: fs_rgba(0xCBD5E1FF)
        }];
    }

    // Divider line before Interactive PDF Redaction Spans
    NSBezierPath *sep = [NSBezierPath bezierPath];
    [sep moveToPoint:NSMakePoint(rightX + 18, trRect.origin.y + 182)];
    [sep lineToPoint:NSMakePoint(NSMaxX(trRect) - 18, trRect.origin.y + 182)];
    [fs_rgba(0x273245FF) setStroke];
    [sep stroke];

    NSInteger selCount = 0;
    for (NSDictionary *sp in _spans) {
        if ([sp[@"selected"] boolValue]) selCount++;
    }
    NSString *spanTitle = [NSString stringWithFormat:@"PDF Redaction Spans (%ld burned · %ld kept)",
                           (long)selCount, (long)(_spans.count - selCount)];
    [spanTitle drawAtPoint:NSMakePoint(rightX + 18, trRect.origin.y + 196) withAttributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
    }];

    for (NSInteger i = 0; i < (NSInteger)_spans.count; i++) {
        NSDictionary *sp = _spans[i];
        BOOL sel = [sp[@"selected"] boolValue];
        NSRect pr = [self _spanPillRectAtIndex:i];
        NSBezierPath *pp = [NSBezierPath bezierPathWithRoundedRect:pr xRadius:8 yRadius:8];
        [(sel ? fs_rgba(0x4C0519CC) : fs_rgba(0x451A03CC)) setFill];
        [pp fill];
        [(sel ? fs_rgba(0xF43F5EFF) : fs_rgba(0xF59E0BFF)) setStroke];
        pp.lineWidth = (i == _focusedSpanIndex) ? 2.0 : 1.0;
        [pp stroke];

        NSString *badgeTxt = sel ? @"BURN" : @"KEEP";
        [self drawPill:NSMakeRect(pr.origin.x + 8, pr.origin.y + 7, 50, 20)
                  text:badgeTxt
                    bg:(sel ? fs_rgba(0xF43F5EFF) : fs_rgba(0xF59E0BFF))
                    fg:fs_rgba(0x0B0F17FF)
                  font:[NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightBold]];

        NSString *label = [NSString stringWithFormat:@"#%ld  %@  ·  %@",
                           (long)[sp[@"span_id"] integerValue],
                           sp[@"category"] ?: @"pii",
                           sp[@"redacted_preview"] ?: @"***"];
        [label drawAtPoint:NSMakePoint(pr.origin.x + 68, pr.origin.y + 9) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: fs_rgba(0xF8FAFCFF)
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

BOOL SpecularRenderForgeStudioInteractivePNG(NSString *outPath) {
    if (!outPath || outPath.length == 0) return NO;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSRect frame = NSMakeRect(0, 0, 1280, 800);
        ForgeStudioView *view = [[ForgeStudioView alloc] initWithFrame:frame];
        [view configureDefaultScreenshotPreset];
        view.splitRatio = 0.52;
        view.loupeEnabled = YES;
        view.loupePoint = NSMakePoint(0.56, 0.34);
        view.loupeZoom = 2.5;
        return [view renderPNGToPath:outPath];
    }
}
