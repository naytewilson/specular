#import "specular_shared.h"
#import "interaction_a11y.h"

#include <fcntl.h>

// ============================================================================
// Constants & Shared Module State
// ============================================================================

static const NSTimeInterval kEdgeHoverRevealMs = 320.0;
static const NSTimeInterval kPourHoverRevealMs = 220.0;
static const NSTimeInterval kDockFanHoverMs = 180.0;
static const NSTimeInterval kDockRaiseHoverMs = 320.0;
static const NSUInteger kMaxStashShelfItems = 12;
static const NSUInteger kMaxRouteColumns = 3;
static const NSUInteger kMaxDockFanCards = 8;

static __weak SpecularDaemonDelegate *g_edgeDelegate = nil;
static NSString *g_edgeDataDir = nil;
static id g_edgeMonitor = nil;
static id g_termObserver = nil;
static uint32_t g_edgeMaterialId = 0;

// Edge stash panel state
static uint64_t g_edgeHoverStartMs = 0;
static BOOL g_edgeVisible = NO;
static double g_edgeCursorY = 0.0;
static NSMutableArray<NSDictionary *> *g_stashItems = nil;
static NSString *g_stashQuery = @"";
static _Atomic uint64_t g_stashSearchGen = 0;

// W1B vnode watchers
static dispatch_queue_t g_vnodeQueue = nil;
static NSMutableArray *g_vnodeWatchers = nil;

// W2A mid-drag liquid pour router state
static NSInteger g_lastDragChangeCount = -1;
static NSArray<NSString *> *g_activeDragPaths = nil;
static uint64_t g_dragBezelHoverMs = 0;
static BOOL g_pourVisible = NO;
static SpecularHUDPanel *g_pourPanel = nil;
static NSMutableArray<NSString *> *g_routeColumns = nil;
static NSString *g_routeFilterQuery = @"";

// W2B dock window fan state
static uint64_t g_dockHoverStartMs = 0;
static BOOL g_dockFanVisible = NO;
static SpecularHUDPanel *g_dockFanPanel = nil;
static uint64_t g_dockCardHoverId = 0;
static uint64_t g_dockCardHoverMs = 0;

// ============================================================================
// Executable & Async Subprocess Helpers
// ============================================================================

static NSString *SpecularExePath(void) {
    NSString *exe = [[NSBundle mainBundle] executablePath];
    if (exe.length > 0) {
        return exe;
    }
    return [NSProcessInfo processInfo].arguments.firstObject ?: @"";
}

static uint64_t SpecularNowEpochSec(void) {
    time_t now = time(NULL);
    return (now > 0) ? (uint64_t)now : 1ULL;
}

static NSData *SpecularRunSelfTaskSync(NSArray<NSString *> *args, BOOL captureStdout, int *outStatus) {
    NSString *exe = SpecularExePath();
    if (exe.length == 0 || args.count == 0) {
        if (outStatus) {
            *outStatus = -1;
        }
        return nil;
    }
    SpecularSupervisorOptions *opts = [[SpecularSupervisorOptions alloc] init];
    opts.timeoutSeconds = 30.0;
    if (g_edgeDataDir.length > 0) {
        opts.environmentOverrides = @{@"SPECULAR_DATA_DIR": g_edgeDataDir};
    }
    SpecularSupervisorResult *res = SpecularSupervisorRun(exe, args, opts);
    if (outStatus) {
        *outStatus = res ? res.exitCode : -1;
    }
    if (captureStdout && res && res.stdoutString.length > 0) {
        return [res.stdoutString dataUsingEncoding:NSUTF8StringEncoding];
    }
    return nil;
}

static void SpecularRunSelfTaskAsync(NSArray<NSString *> *args,
                                     void (^completion)(NSData *output, int status)) {
    NSArray<NSString *> *argsCopy = [args copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            int status = -1;
            NSData *data = SpecularRunSelfTaskSync(argsCopy, completion != nil, &status);
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(data, status);
                });
            }
        }
    });
}

static NSString *SpecularResolveCaptureDir(void) {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.apple.screencapture"];
    NSString *custom = [defaults stringForKey:@"location"];
    if (custom.length > 0) {
        NSString *expanded = [custom stringByExpandingTildeInPath];
        BOOL isDir = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:expanded isDirectory:&isDir] && isDir) {
            return expanded;
        }
    }
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"];
}

static uint32_t SpecularReadDockOrientation(void) {
    NSUserDefaults *dock = [[NSUserDefaults alloc] initWithSuiteName:@"com.apple.dock"];
    NSString *orient = [dock stringForKey:@"orientation"].lowercaseString;
    if ([orient isEqualToString:@"left"]) {
        return 1;
    }
    if ([orient isEqualToString:@"right"]) {
        return 2;
    }
    return 0;
}

static NSArray<NSString *> *SpecularReadActiveDragFilePaths(NSInteger *outChangeCount) {
    NSPasteboard *dragPB = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    if (!dragPB) {
        return @[];
    }
    NSInteger cc = dragPB.changeCount;
    if (outChangeCount) {
        *outChangeCount = cc;
    }
    if (cc == g_lastDragChangeCount && g_activeDragPaths) {
        return g_activeDragPaths;
    }
    g_lastDragChangeCount = cc;
    NSArray<NSURL *> *urls = [dragPB readObjectsForClasses:@[[NSURL class]]
                                                   options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:urls.count];
    for (NSURL *u in urls) {
        if (u.isFileURL && u.path.length > 0) {
            [paths addObject:u.path];
        }
    }
    g_activeDragPaths = [paths copy];
    return g_activeDragPaths;
}

static NSImage *SpecularLoadBoundedThumbnail(NSString *path, CGFloat maxPx) {
    if (path.length == 0) {
        return nil;
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (src) {
        NSDictionary *opts = @{
            (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @((int)maxPx)
        };
        CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
        CFRelease(src);
        if (thumb) {
            NSImage *img = [[NSImage alloc] initWithCGImage:thumb size:NSMakeSize(maxPx, maxPx)];
            CGImageRelease(thumb);
            return img;
        }
    }
    return [[NSWorkspace sharedWorkspace] iconForFile:path];
}

// Forward declarations
static void SpecularHideEdgeCatcher(SpecularDaemonDelegate *delegate);
static void SpecularRefreshEdgeShelfContents(void);
static void SpecularShowLiquidPourRouter(SpecularDaemonDelegate *delegate, NSPoint anchorPt, NSScreen *scr);
static void SpecularHideLiquidPourRouter(void);
static void SpecularRefreshLiquidPourUI(void);
static void SpecularShowDockFan(SpecularDaemonDelegate *delegate, NSScreen *scr, uint32_t dockOrient);
static void SpecularHideDockFan(void);

// ============================================================================
// Screen-Edge Ferrofluid Catcher & Drag-Drop Cluster
// ============================================================================

@implementation SpecularEdgeDropClusterView
- (instancetype)initWithFrame:(NSRect)frame material:(uint32_t)presetId dark:(BOOL)dark {
    self = [super initWithFrame:frame material:presetId dark:dark];
    if (self) {
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    [self setVirtualCursorPoint:pt active:YES];
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSPoint pt = [self convertPoint:sender.draggingLocation fromView:nil];
    [self setVirtualCursorPoint:pt active:YES];
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self setVirtualCursorPoint:NSMakePoint(0, 0) active:NO];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.count > 0 && urls.firstObject.path.length > 0) {
        NSString *p = urls.firstObject.path;
        if (self.onFileDropped) {
            self.onFileDropped(p);
        } else {
            SpecularDispatchFileWorker(p);
        }
        return YES;
    }
    return NO;
}
@end

// ============================================================================
// W1B: Zero-Polling DISPATCH_VNODE_WRITE Directory Watcher
// ============================================================================

@interface SpecularVnodeWatcher : NSObject
@property (nonatomic, copy) NSString *dirPath;
@property (nonatomic, assign) int fd;
@property (nonatomic, strong) dispatch_source_t source;
@property (nonatomic, strong) NSMutableSet<NSString *> *knownFiles;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlightFiles;
- (instancetype)initWithDirectory:(NSString *)dirPath queue:(dispatch_queue_t)queue;
- (void)stop;
@end

@implementation SpecularVnodeWatcher

static BOOL SpecularShouldSkipFilename(NSString *name) {
    if (name.length == 0 || [name hasPrefix:@"."]) {
        return YES;
    }
    NSString *ext = name.pathExtension.lowercaseString;
    return [ext isEqualToString:@"download"] ||
           [ext isEqualToString:@"crdownload"] ||
           [ext isEqualToString:@"part"] ||
           [ext isEqualToString:@"tmp"];
}

static BOOL SpecularIsOCRReadableExt(NSString *ext) {
    NSString *low = ext.lowercaseString;
    return [low isEqualToString:@"png"] ||
           [low isEqualToString:@"jpg"] ||
           [low isEqualToString:@"jpeg"] ||
           [low isEqualToString:@"heic"] ||
           [low isEqualToString:@"tiff"] ||
           [low isEqualToString:@"tif"] ||
           [low isEqualToString:@"webp"] ||
           [low isEqualToString:@"pdf"];
}

static NSString *SpecularExtractOCRText(NSData *jsonData) {
    if (jsonData.length == 0) {
        return @"";
    }
    id obj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        id txt = ((NSDictionary *)obj)[@"text"];
        if ([txt isKindOfClass:[NSString class]]) {
            NSString *clean = [(NSString *)txt stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            if (clean.length > 2048) {
                clean = [clean substringToIndex:2048];
            }
            return clean;
        }
    }
    return @"";
}

- (void)processCandidatePath:(NSString *)fullPath
                        name:(NSString *)name
                     retries:(NSInteger)retries
                       queue:(dispatch_queue_t)queue {
    struct stat st;
    if (lstat(fullPath.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) {
        [self.inFlightFiles removeObject:name];
        return;
    }
    if (st.st_size == 0 && retries > 0) {
        __weak SpecularVnodeWatcher *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)), queue, ^{
            [weakSelf processCandidatePath:fullPath name:name retries:(retries - 1) queue:queue];
        });
        return;
    }

    char qbuf[1024];
    memset(qbuf, 0, sizeof(qbuf));
    ssize_t xlen = getxattr(fullPath.fileSystemRepresentation,
                            "com.apple.quarantine",
                            qbuf,
                            sizeof(qbuf) - 1,
                            0,
                            XATTR_NOFOLLOW);
    uint64_t airdropEpoch = 0;
    BOOL isAirDrop = NO;
    if (xlen > 0) {
        if (specular_cb_airdrop_epoch((const uint8_t *)qbuf, (size_t)xlen, &airdropEpoch) == 1) {
            isAirDrop = YES;
        }
    }

    const char *nameUTF8 = name.UTF8String;
    BOOL isCapture = NO;
    if (nameUTF8 && nameUTF8[0] != '\0') {
        isCapture = (specular_cb_is_capture_file((const uint8_t *)nameUTF8, strlen(nameUTF8)) == 1);
    }

    if (!isAirDrop && !isCapture) {
        [self.inFlightFiles removeObject:name];
        return;
    }

    NSString *origin = isAirDrop ? @"airdrop" : @"capture";
    uint64_t addedSec = (isAirDrop && airdropEpoch > 0) ? airdropEpoch : SpecularNowEpochSec();
    NSString *label = name;
    __weak SpecularVnodeWatcher *weakSelf = self;

    void (^persistEntry)(NSString *) = ^(NSString *ocrText) {
        NSArray<NSString *> *addArgs = @[
            @"--state", @"stash-add",
            fullPath,
            label,
            origin,
            [NSString stringWithFormat:@"%llu", (unsigned long long)addedSec],
            ocrText ?: @""
        ];
        SpecularRunSelfTaskAsync(addArgs, ^(__unused NSData *outData, __unused int status) {
            NSDictionary *entry = @{
                @"id": fullPath,
                @"path": fullPath,
                @"label": label,
                @"origin": origin,
                @"ocr_corpus": ocrText ?: @"",
                @"added_sec": @(addedSec)
            };
            if (!g_stashItems) {
                g_stashItems = [NSMutableArray array];
            }
            NSUInteger existingIdx = [g_stashItems indexOfObjectPassingTest:^BOOL(NSDictionary *d, __unused NSUInteger idx, __unused BOOL *stop) {
                return [d[@"path"] isEqualToString:fullPath];
            }];
            if (existingIdx != NSNotFound) {
                [g_stashItems replaceObjectAtIndex:existingIdx withObject:entry];
            } else {
                [g_stashItems insertObject:entry atIndex:0];
            }
            if (g_edgeVisible) {
                SpecularRefreshEdgeShelfContents();
            }
            dispatch_async(queue, ^{
                [weakSelf.inFlightFiles removeObject:name];
            });
        });
    };

    if (SpecularIsOCRReadableExt(name.pathExtension)) {
        SpecularRunSelfTaskAsync(@[@"--worker", @"ocr", fullPath], ^(NSData *outData, int status) {
            NSString *txt = (status == 0) ? SpecularExtractOCRText(outData) : @"";
            persistEntry(txt);
        });
    } else {
        persistEntry(@"");
    }
}

- (void)handleDirectoryWriteOnQueue:(dispatch_queue_t)queue {
    NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.dirPath error:nil];
    if (!entries) {
        return;
    }
    NSSet<NSString *> *current = [NSSet setWithArray:entries];
    for (NSString *name in entries) {
        if ([self.knownFiles containsObject:name] || [self.inFlightFiles containsObject:name]) {
            continue;
        }
        if (SpecularShouldSkipFilename(name)) {
            [self.knownFiles addObject:name];
            continue;
        }
        [self.knownFiles addObject:name];
        [self.inFlightFiles addObject:name];
        NSString *fullPath = [self.dirPath stringByAppendingPathComponent:name];
        [self processCandidatePath:fullPath name:name retries:2 queue:queue];
    }
    // Prune removed filenames so future re-creations with the same name are noticed
    NSMutableSet<NSString *> *stale = [NSMutableSet set];
    for (NSString *oldName in self.knownFiles) {
        if (![current containsObject:oldName]) {
            [stale addObject:oldName];
        }
    }
    for (NSString *oldName in stale) {
        [self.knownFiles removeObject:oldName];
    }
}

- (instancetype)initWithDirectory:(NSString *)dirPath queue:(dispatch_queue_t)queue {
    self = [super init];
    if (self) {
        _dirPath = [dirPath copy];
        _fd = -1;
        _knownFiles = [NSMutableSet set];
        _inFlightFiles = [NSMutableSet set];

        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:_dirPath isDirectory:&isDir] || !isDir) {
            return nil;
        }
        NSArray<NSString *> *seed = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:_dirPath error:nil];
        if (seed) {
            [_knownFiles addObjectsFromArray:seed];
        }
        int fd = open(_dirPath.fileSystemRepresentation, O_EVTONLY);
        if (fd < 0) {
            return nil;
        }
        _fd = fd;

        dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,
                                                       (uintptr_t)fd,
                                                       DISPATCH_VNODE_WRITE,
                                                       queue);
        if (!src) {
            close(fd);
            _fd = -1;
            return nil;
        }
        _source = src;
        __weak SpecularVnodeWatcher *weakSelf = self;
        dispatch_source_set_event_handler(src, ^{
            @autoreleasepool {
                [weakSelf handleDirectoryWriteOnQueue:queue];
            }
        });
        int closeFd = fd;
        dispatch_source_set_cancel_handler(src, ^{
            if (closeFd >= 0) {
                close(closeFd);
            }
        });
        dispatch_resume(src);
    }
    return self;
}

- (void)stop {
    if (_source) {
        dispatch_source_t s = _source;
        _source = nil;
        _fd = -1; // closed by cancel handler
        dispatch_source_cancel(s);
    } else if (_fd >= 0) {
        close(_fd);
        _fd = -1;
    }
}

- (void)dealloc {
    [self stop];
}

@end

// ============================================================================
// W1B Edge Panel Controller (Search Field + Thumbnail Shelf Actions)
// ============================================================================

@interface SpecularEdgeUIController : NSObject <NSSearchFieldDelegate>
@property (nonatomic, weak) NSSearchField *searchField;
@property (nonatomic, weak) NSView *shelfContainer;
- (void)searchChanged:(NSSearchField *)sender;
- (void)openStashItem:(NSButton *)sender;
- (void)searchRouteChanged:(NSSearchField *)sender;
- (void)selectRouteFolder:(NSButton *)sender;
- (void)createNewFolderClicked:(NSButton *)sender;
- (void)cancelPourClicked:(id)sender;
@end

static SpecularEdgeUIController *g_uiController = nil;

static SpecularEdgeUIController *SpecularSharedUIController(void) {
    if (!g_uiController) {
        g_uiController = [[SpecularEdgeUIController alloc] init];
    }
    return g_uiController;
}

static void SpecularQueryStashAsync(NSString *query) {
    uint64_t gen = atomic_fetch_add(&g_stashSearchGen, 1) + 1;
    NSString *q = query ?: @"";
    SpecularRunSelfTaskAsync(@[@"--state", @"stash-search", q], ^(NSData *data, int status) {
        if (atomic_load(&g_stashSearchGen) != gen) {
            return;
        }
        if (status == 0 && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSArray class]]) {
                g_stashItems = [(NSArray *)obj mutableCopy];
                if (g_edgeVisible) {
                    SpecularRefreshEdgeShelfContents();
                }
            }
        }
    });
}

static void SpecularRefreshEdgeShelfContents(void) {
    if (!g_edgeDelegate) {
        return;
    }
    if (g_edgeDelegate.edgePanel.contentView) {
        SpecularApplyA11yMetadata(g_edgeDelegate.edgePanel.contentView,
                                  NSAccessibilityGroupRole,
                                  @"Spatial Edge Shelf",
                                  [NSString stringWithFormat:@"%lu items", (unsigned long)g_stashItems.count],
                                  @"Use Tab and Arrow keys to browse drop stacks and collections, Escape to dismiss.");
    }
    SpecularDaemonDelegate *del = g_edgeDelegate;
    NSView *container = SpecularSharedUIController().shelfContainer;
    if (!del || !container || !g_edgeVisible) {
        return;
    }
    for (NSView *sub in [container.subviews copy]) {
        [sub removeFromSuperview];
    }
    BOOL dark = (g_edgeMaterialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(g_edgeMaterialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    NSColor *subFg = [fg colorWithAlphaComponent:0.74];

    NSUInteger count = g_stashItems.count;
    if (count == 0) {
        [container addSubview:SpecularText(
            NSMakeRect(4, container.bounds.size.height - 28.0, container.bounds.size.width - 8.0, 20.0),
            g_stashQuery.length > 0 ? @"No matching AirDrop or captures" : @"Waiting for AirDrop or screenshots...",
            [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular],
            subFg,
            NSTextAlignmentLeft
        )];
        return;
    }

    NSUInteger showCount = MIN(count, (NSUInteger)3);
    if (showCount > kMaxStashShelfItems) {
        showCount = kMaxStashShelfItems;
    }
    CGFloat rowH = 38.0;
    CGFloat yTop = container.bounds.size.height;
    for (NSUInteger i = 0; i < showCount; i++) {
        NSDictionary *item = g_stashItems[i];
        NSString *path = [item[@"path"] isKindOfClass:[NSString class]] ? item[@"path"] : @"";
        NSString *label = [item[@"label"] isKindOfClass:[NSString class]] ? item[@"label"] : path.lastPathComponent;
        NSString *origin = [item[@"origin"] isKindOfClass:[NSString class]] ? item[@"origin"] : @"capture";
        CGFloat y = yTop - (i + 1) * (rowH + 4.0);
        if (y < 0) {
            break;
        }
        NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, y, container.bounds.size.width, rowH)];
        row.wantsLayer = YES;
        row.layer.cornerRadius = 9.0;
        row.layer.backgroundColor = [fg colorWithAlphaComponent:0.08].CGColor;

        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(5, 5, 28, 28)];
        iv.imageScaling = NSImageScaleProportionallyUpOrDown;
        iv.wantsLayer = YES;
        iv.layer.cornerRadius = 5.0;
        iv.layer.masksToBounds = YES;
        [row addSubview:iv];

        __weak NSImageView *weakIV = iv;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSImage *thumb = SpecularLoadBoundedThumbnail(path, 56.0);
            dispatch_async(dispatch_get_main_queue(), ^{
                weakIV.image = thumb;
            });
        });

        [row addSubview:SpecularText(
            NSMakeRect(38, 17, row.bounds.size.width - 96.0, 15.0),
            label ?: @"",
            [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
            fg,
            NSTextAlignmentLeft
        )];
        [row addSubview:SpecularText(
            NSMakeRect(38, 4, row.bounds.size.width - 96.0, 13.0),
            [origin isEqualToString:@"airdrop"] ? @"AirDrop" : @"Capture",
            [NSFont systemFontOfSize:9.5 weight:NSFontWeightMedium],
            subFg,
            NSTextAlignmentLeft
        )];

        NSButton *revealBtn = [[NSButton alloc] initWithFrame:NSMakeRect(row.bounds.size.width - 52.0, 8.0, 46.0, 22.0)];
        revealBtn.title = @"Show";
        revealBtn.bezelStyle = NSBezelStyleRounded;
        revealBtn.controlSize = NSControlSizeMini;
        revealBtn.tag = (NSInteger)i;
        revealBtn.target = SpecularSharedUIController();
        revealBtn.action = @selector(openStashItem:);
        [row addSubview:revealBtn];
        [container addSubview:row];
    }
}

static void SpecularHideEdgeCatcher(SpecularDaemonDelegate *delegate) {
    if (!g_edgeVisible) {
        return;
    }
    g_edgeVisible = NO;
    if (!delegate) {
        return;
    }
    if ([delegate.edgePanel.contentView isKindOfClass:[SpecularEdgeDropClusterView class]]) {
        SpecularEdgeDropClusterView *ev = (SpecularEdgeDropClusterView *)delegate.edgePanel.contentView;
        double targets[1] = {164.0};
        __weak SpecularDaemonDelegate *weakDel = delegate;
        [ev retargetOscillators:targets count:1 completion:^{
            __strong SpecularDaemonDelegate *s = weakDel;
            if (s && !g_edgeVisible) {
                [s.edgePanel orderOut:nil];
            }
        }];
    } else {
        [delegate.edgePanel orderOut:nil];
    }
}

static void SpecularShowEdgeCatcherAtY(SpecularDaemonDelegate *delegate, CGFloat mouseY, NSRect sf) {
    if (!delegate) {
        return;
    }
    g_edgeVisible = YES;
    g_edgeHoverStartMs = 0;
    CGFloat panelW = 340.0;
    CGFloat panelH = 440.0;
    CGFloat y = fmin(fmax(mouseY - panelH * 0.5, NSMinY(sf) + 40.0), NSMaxY(sf) - panelH - 40.0);
    NSRect r = NSMakeRect(NSMaxX(sf) - panelW, y, panelW, panelH);
    if (!delegate.edgePanel) {
        delegate.edgePanel = SpecularMakeHUDPanel(r);
    } else {
        [delegate.edgePanel setFrame:r display:NO];
    }

    uint32_t matId = delegate.materialId;
    g_edgeMaterialId = matId;
    BOOL dark = (matId != 3);
    SpecularEdgeDropClusterView *edgeView = [[SpecularEdgeDropClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, panelW, panelH)
             material:matId
                 dark:dark];
    edgeView.cellPt = 2.5;
    edgeView.blendK = 24.0;
    __weak SpecularDaemonDelegate *weakDel = delegate;
    edgeView.onFileDropped = ^(NSString *path) {
        SpecularDispatchFileWorker(path);
        SpecularHideEdgeCatcher(weakDel);
    };

    SpecularMaterialTokens tok = SpecularQueryMaterial(matId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);
    NSView *shelfBody = [[NSView alloc] initWithFrame:edgeView.bodyView.bounds];
    [edgeView.bodyView addSubview:shelfBody];

    [shelfBody addSubview:SpecularText(
        NSMakeRect(76, 376, 224, 24),
        @"Edge Drop Lens",
        SpecularHeadingFont(16.5, NSFontWeightBold, tok.mono_headers != 0),
        fg,
        NSTextAlignmentLeft
    )];
    [shelfBody addSubview:SpecularText(
        NSMakeRect(76, 356, 224, 16),
        @"Drop file or filter captured items",
        [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular],
        [fg colorWithAlphaComponent:0.80],
        NSTextAlignmentLeft
    )];

    NSArray<NSString *> *badges = @[@"Isolate Subject", @"300 DPI Redact", @"15 fps GIF"];
    for (NSUInteger i = 0; i < badges.count; i++) {
        [shelfBody addSubview:SpecularButtonPill(
            NSMakeRect(76, 304.0 - i * 40.0, 212, 32),
            badges[i], (i == 0), nil, (i == 0 ? [NSColor whiteColor] : fg),
            11.5, nil, NULL, 0
        )];
    }

    // Live NSSearchField filter for AirDrop & Screenshot OCR shelf
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(76, 178, 212, 24)];
    search.placeholderString = @"Search OCR / AirDrop...";
    search.controlSize = NSControlSizeSmall;
    search.font = [NSFont systemFontOfSize:11.0];
    search.stringValue = g_stashQuery ?: @"";
    search.target = SpecularSharedUIController();
    search.action = @selector(searchChanged:);
    search.delegate = SpecularSharedUIController();
    [shelfBody addSubview:search];

    NSView *shelfContainer = [[NSView alloc] initWithFrame:NSMakeRect(76, 40, 212, 130)];
    [shelfBody addSubview:shelfContainer];

    SpecularSharedUIController().searchField = search;
    SpecularSharedUIController().shelfContainer = shelfContainer;
    SpecularRefreshEdgeShelfContents();
    SpecularQueryStashAsync(g_stashQuery ?: @"");

    double initOsc[5] = {150.0, 0.0, 0.0, 520.0, 36.0};
    __weak SpecularEdgeDropClusterView *weakEdge = edgeView;
    [edgeView startSpringOscillators:initOsc count:1 builder:^(const double *oscValues, size_t oscCount,
                                                               double *boxesOut, size_t *boxCount,
                                                               double *linksOut, size_t *linkCount) {
        double pullX = (oscCount > 0) ? oscValues[0] : 0.0;
        double lensCx = 186.0 + pullX;
        double boxes[10] = {
            lensCx, 220.0, 128.0, 190.0, 28.0,
            334.0,  220.0,  16.0, 110.0, 14.0
        };
        double links[6] = {
            lensCx + 104.0, 220.0, 34.0, 336.0, 220.0, 44.0
        };
        memcpy(boxesOut, boxes, sizeof(boxes));
        *boxCount = 2;
        memcpy(linksOut, links, sizeof(links));
        *linkCount = 1;
        SpecularEdgeDropClusterView *ev = weakEdge;
        if (ev) {
            shelfBody.frame = NSMakeRect(pullX, 0.0, ev.bounds.size.width, ev.bounds.size.height);
            shelfBody.alphaValue = fmin(fmax(1.0 - (pullX / 150.0), 0.0), 1.0);
        }
    }];

    delegate.edgePanel.contentView = edgeView;
    [delegate.edgePanel orderFrontRegardless];
}

// ============================================================================
// W2A: Mid-Drag Cascading Deep-Folder "Liquid Pour" Router
// ============================================================================

@interface SpecularRouteFolderDropView : NSView <NSDraggingDestination>
@property (nonatomic, copy) NSString *targetDir;
@property (nonatomic, assign) BOOL hovered;
@end

static NSString *SpecularInferContentType(NSString *path) {
    NSString *ext = path.pathExtension.lowercaseString;
    if (ext.length == 0) {
        return @"file";
    }
    UTType *ut = [UTType typeWithFilenameExtension:ext];
    return ut.identifier ?: ext;
}

static void SpecularExecuteSafeRouteDrop(NSArray<NSString *> *srcPaths, NSString *targetDir, BOOL copyMode) {
    if (srcPaths.count == 0 || targetDir.length == 0) {
        return;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:targetDir isDirectory:&isDir] || !isDir) {
        return;
    }
    uint64_t nowSec = SpecularNowEpochSec();
    for (NSString *src in srcPaths) {
        if (src.length == 0 || ![fm fileExistsAtPath:src]) {
            continue;
        }
        NSString *name = src.lastPathComponent;
        NSString *ext = name.pathExtension;
        NSString *stem = (ext.length > 0) ? [name stringByDeletingPathExtension] : name;
        NSString *dst = SpecularCollisionSafeOutputPath(targetDir, stem, ext);
        NSError *err = nil;
        BOOL ok = NO;
        if (copyMode) {
            ok = [fm copyItemAtPath:src toPath:dst error:&err];
        } else {
            ok = [fm moveItemAtPath:src toPath:dst error:&err];
        }
        if (ok) {
            NSString *title = copyMode ? @"Copied" : @"Moved";
            SpecularPresentUndoDroplet(title, src, dst, g_edgeMaterialId);
            NSString *ctype = SpecularInferContentType(src);
            SpecularRunSelfTaskAsync(@[
                @"--state", @"record-route",
                ctype,
                name,
                targetDir,
                [NSString stringWithFormat:@"%llu", (unsigned long long)nowSec]
            ], nil);
        }
    }
    SpecularHideLiquidPourRouter();
}

@implementation SpecularRouteFolderDropView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8.0;
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    _hovered = YES;
    self.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.28].CGColor;
    BOOL copy = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
    (void)sender;
    return copy ? NSDragOperationCopy : NSDragOperationMove;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    _hovered = NO;
    self.layer.backgroundColor = [NSColor.whiteColor colorWithAlphaComponent:0.08].CGColor;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    _hovered = NO;
    self.layer.backgroundColor = [NSColor.whiteColor colorWithAlphaComponent:0.08].CGColor;
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSURL *u in urls) {
        if (u.isFileURL && u.path.length > 0) {
            [paths addObject:u.path];
        }
    }
    if (paths.count == 0 && g_activeDragPaths.count > 0) {
        [paths addObjectsFromArray:g_activeDragPaths];
    }
    BOOL copy = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
    SpecularExecuteSafeRouteDrop(paths, self.targetDir, copy);
    return (paths.count > 0);
}
@end

static NSArray<NSString *> *SpecularLoadRankedRouteRoots(NSString *query) {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];

    if (g_edgeDataDir.length > 0) {
        NSString *routesPath = [g_edgeDataDir stringByAppendingPathComponent:@"routes.json"];
        NSData *data = [NSData dataWithContentsOfFile:routesPath];
        if (data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSArray *items = ((NSDictionary *)obj)[@"items"];
                if ([items isKindOfClass:[NSArray class]]) {
                    NSArray *sorted = [items sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                        uint64_t ua = [a[@"uses"] unsignedLongLongValue];
                        uint64_t ub = [b[@"uses"] unsignedLongLongValue];
                        if (ua != ub) {
                            return (ua > ub) ? NSOrderedAscending : NSOrderedDescending;
                        }
                        uint64_t ta = [a[@"updated_sec"] unsignedLongLongValue];
                        uint64_t tb = [b[@"updated_sec"] unsignedLongLongValue];
                        if (ta == tb) {
                            return NSOrderedSame;
                        }
                        return (ta > tb) ? NSOrderedAscending : NSOrderedDescending;
                    }];
                    for (NSDictionary *row in sorted) {
                        NSString *dir = [row[@"target_dir"] isKindOfClass:[NSString class]] ? row[@"target_dir"] : @"";
                        BOOL isDir = NO;
                        if (dir.length > 0 && ![seen containsObject:dir] &&
                            [fm fileExistsAtPath:dir isDirectory:&isDir] && isDir) {
                            [seen addObject:dir];
                            [candidates addObject:dir];
                        }
                    }
                }
            }
        }
    }

    NSArray<NSString *> *fallbacks = @[
        [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"],
        [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"],
        [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"]
    ];
    for (NSString *fb in fallbacks) {
        BOOL isDir = NO;
        if (![seen containsObject:fb] && [fm fileExistsAtPath:fb isDirectory:&isDir] && isDir) {
            [seen addObject:fb];
            [candidates addObject:fb];
        }
    }

    NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return candidates;
    }
    const char *qUTF8 = trimmed.UTF8String;
    size_t qLen = qUTF8 ? strlen(qUTF8) : 0;
    NSMutableArray<NSDictionary *> *scored = [NSMutableArray array];
    for (NSString *dir in candidates) {
        const char *tUTF8 = dir.lastPathComponent.UTF8String;
        size_t tLen = tUTF8 ? strlen(tUTF8) : 0;
        int64_t sc = specular_cb_score_path((const uint8_t *)qUTF8, qLen, (const uint8_t *)tUTF8, tLen);
        if (sc >= 0) {
            [scored addObject:@{@"dir": dir, @"score": @(sc)}];
        }
    }
    [scored sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        int64_t sa = [a[@"score"] longLongValue];
        int64_t sb = [b[@"score"] longLongValue];
        if (sa == sb) {
            return NSOrderedSame;
        }
        return (sa > sb) ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:scored.count];
    for (NSDictionary *row in scored) {
        [out addObject:row[@"dir"]];
    }
    return out;
}

static NSArray<NSString *> *SpecularSubfoldersOf(NSString *dirPath, NSString *query) {
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dirPath error:nil];
    if (!items) {
        return @[];
    }
    NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    const char *qUTF8 = trimmed.UTF8String;
    size_t qLen = (trimmed.length > 0 && qUTF8) ? strlen(qUTF8) : 0;
    NSMutableArray<NSDictionary *> *scored = [NSMutableArray array];
    for (NSString *name in items) {
        if ([name hasPrefix:@"."]) {
            continue;
        }
        NSString *full = [dirPath stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:full isDirectory:&isDir] || !isDir) {
            continue;
        }
        int64_t sc = 0;
        if (qLen > 0) {
            const char *tUTF8 = name.UTF8String;
            size_t tLen = tUTF8 ? strlen(tUTF8) : 0;
            sc = specular_cb_score_path((const uint8_t *)qUTF8, qLen, (const uint8_t *)tUTF8, tLen);
            if (sc < 0) {
                continue;
            }
        }
        [scored addObject:@{@"dir": full, @"score": @(sc)}];
    }
    [scored sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        int64_t sa = [a[@"score"] longLongValue];
        int64_t sb = [b[@"score"] longLongValue];
        if (sa != sb) {
            return (sa > sb) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a[@"dir"] localizedCaseInsensitiveCompare:b[@"dir"]];
    }];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:scored.count];
    for (NSDictionary *row in scored) {
        [out addObject:row[@"dir"]];
    }
    return out;
}

static void SpecularHideLiquidPourRouter(void) {
    if (!g_pourVisible) {
        return;
    }
    g_pourVisible = NO;
    g_dragBezelHoverMs = 0;
    if (g_pourPanel) {
        [g_pourPanel orderOut:nil];
        g_pourPanel.contentView = nil;
    }
}

static void SpecularRefreshLiquidPourUI(void) {
    if (!g_pourVisible || !g_pourPanel) {
        return;
    }
    NSUInteger colCount = MAX((NSUInteger)1, MIN(kMaxRouteColumns, g_routeColumns.count + 1));
    CGFloat colW = 196.0;
    CGFloat colGap = 12.0;
    CGFloat panelW = colCount * colW + (colCount - 1) * colGap + 32.0;
    CGFloat panelH = 316.0;

    NSRect oldF = g_pourPanel.frame;
    CGFloat newX = NSMaxX(oldF) - panelW;
    NSScreen *scr = [NSScreen mainScreen];
    if (scr) {
        newX = fmax(NSMinX(scr.visibleFrame) + 8.0, fmin(newX, NSMaxX(scr.visibleFrame) - panelW - 8.0));
    }
    [g_pourPanel setFrame:NSMakeRect(newX, oldF.origin.y, panelW, panelH) display:YES];

    BOOL dark = (g_edgeMaterialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(g_edgeMaterialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);

    SpecularFluidClusterView *cluster = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, panelW, panelH)
             material:g_edgeMaterialId
                 dark:dark];
    cluster.cellPt = 3.0;
    cluster.blendK = 22.0;

    // Static merged cluster geometry across active cascading columns
    double boxes[5 * 12];
    double links[6 * 12];
    size_t bc = 0;
    size_t lc = 0;
    for (NSUInteger c = 0; c < colCount; c++) {
        double cx = 16.0 + c * (colW + colGap) + colW * 0.5;
        double cy = panelH * 0.5;
        boxes[bc * 5 + 0] = cx;
        boxes[bc * 5 + 1] = cy;
        boxes[bc * 5 + 2] = colW * 0.5 - 2.0;
        boxes[bc * 5 + 3] = panelH * 0.5 - 8.0;
        boxes[bc * 5 + 4] = 20.0;
        bc++;
        if (c > 0) {
            double prevCx = 16.0 + (c - 1) * (colW + colGap) + colW * 0.5;
            links[lc * 6 + 0] = prevCx + colW * 0.5 - 8.0;
            links[lc * 6 + 1] = cy;
            links[lc * 6 + 2] = 18.0;
            links[lc * 6 + 3] = cx - colW * 0.5 + 8.0;
            links[lc * 6 + 4] = cy;
            links[lc * 6 + 5] = 18.0;
            lc++;
        }
    }
    [cluster setStaticBoxes:boxes count:bc links:links linkCount:lc];

    // Header + filter + close
    [cluster.bodyView addSubview:SpecularText(
        NSMakeRect(22, panelH - 34, 150, 20),
        @"Folder Router",
        SpecularHeadingFont(13.5, NSFontWeightBold, tok.mono_headers != 0),
        fg,
        NSTextAlignmentLeft
    )];

    NSSearchField *filter = [[NSSearchField alloc] initWithFrame:NSMakeRect(22, panelH - 64, panelW - 96.0, 22)];
    filter.placeholderString = @"Filter folders...";
    filter.controlSize = NSControlSizeSmall;
    filter.font = [NSFont systemFontOfSize:10.5];
    filter.stringValue = g_routeFilterQuery ?: @"";
    filter.target = SpecularSharedUIController();
    filter.action = @selector(searchRouteChanged:);
    [cluster.bodyView addSubview:filter];

    NSButton *closeBtn = [[NSButton alloc] initWithFrame:NSMakeRect(panelW - 64.0, panelH - 64.0, 44.0, 22.0)];
    closeBtn.title = @"Done";
    closeBtn.bezelStyle = NSBezelStyleRounded;
    closeBtn.controlSize = NSControlSizeMini;
    closeBtn.target = SpecularSharedUIController();
    closeBtn.action = @selector(cancelPourClicked:);
    [cluster.bodyView addSubview:closeBtn];

    for (NSUInteger c = 0; c < colCount; c++) {
        CGFloat x = 16.0 + c * (colW + colGap);
        NSString *activeParent = (c == 0) ? nil : g_routeColumns[c - 1];
        NSArray<NSString *> *dirs = (c == 0)
            ? SpecularLoadRankedRouteRoots(g_routeFilterQuery ?: @"")
            : SpecularSubfoldersOf(activeParent, g_routeFilterQuery ?: @"");
        NSUInteger maxRows = MIN(dirs.count, (NSUInteger)6);
        for (NSUInteger r = 0; r < maxRows; r++) {
            NSString *dir = dirs[r];
            CGFloat ry = panelH - 102.0 - r * 30.0;
            SpecularRouteFolderDropView *row = [[SpecularRouteFolderDropView alloc]
                initWithFrame:NSMakeRect(x + 6.0, ry, colW - 12.0, 26.0)];
            row.targetDir = dir;
            BOOL isSelected = (c < g_routeColumns.count && [g_routeColumns[c] isEqualToString:dir]);
            row.layer.backgroundColor = (isSelected
                ? [NSColor.controlAccentColor colorWithAlphaComponent:0.26]
                : [fg colorWithAlphaComponent:0.08]).CGColor;

            NSButton *btn = [[NSButton alloc] initWithFrame:NSMakeRect(4, 2, row.bounds.size.width - 8.0, 22)];
            btn.title = [NSString stringWithFormat:@"%@", dir.lastPathComponent ?: dir];
            btn.bordered = NO;
            btn.alignment = NSTextAlignmentLeft;
            btn.font = [NSFont systemFontOfSize:11.0 weight:isSelected ? NSFontWeightSemibold : NSFontWeightRegular];
            btn.contentTintColor = fg;
            btn.tag = (NSInteger)(c * 1000 + r);
            btn.target = SpecularSharedUIController();
            btn.action = @selector(selectRouteFolder:);
            btn.identifier = dir;
            [row addSubview:btn];
            [cluster.bodyView addSubview:row];
        }

        if (activeParent.length > 0) {
            NSButton *newBtn = [[NSButton alloc] initWithFrame:NSMakeRect(x + 8.0, 14.0, colW - 16.0, 22.0)];
            newBtn.title = @"+ New Folder";
            newBtn.bezelStyle = NSBezelStyleRounded;
            newBtn.controlSize = NSControlSizeMini;
            newBtn.identifier = activeParent;
            newBtn.target = SpecularSharedUIController();
            newBtn.action = @selector(createNewFolderClicked:);
            [cluster.bodyView addSubview:newBtn];
        }
    }

    g_pourPanel.contentView = cluster;
    [g_pourPanel orderFrontRegardless];
}

static void SpecularShowLiquidPourRouter(SpecularDaemonDelegate *delegate, NSPoint anchorPt, NSScreen *scr) {
    if (!delegate || !scr) {
        return;
    }
    if (!g_routeColumns) {
        g_routeColumns = [NSMutableArray array];
    }
    g_pourVisible = YES;
    g_dragBezelHoverMs = 0;
    CGFloat initW = 228.0;
    CGFloat initH = 316.0;
    NSRect sf = scr.visibleFrame;
    CGFloat y = fmin(fmax(anchorPt.y - initH * 0.5, NSMinY(sf) + 16.0), NSMaxY(sf) - initH - 16.0);
    CGFloat x = (anchorPt.x < NSMidX(sf)) ? (NSMinX(sf) + 12.0) : (NSMaxX(sf) - initW - 12.0);
    NSRect r = NSMakeRect(x, y, initW, initH);
    if (!g_pourPanel) {
        g_pourPanel = SpecularMakeHUDPanel(r);
    } else {
        [g_pourPanel setFrame:r display:NO];
    }
    SpecularApplyA11yMetadata(g_pourPanel.contentView,
                              NSAccessibilityGroupRole,
                              @"Deep Folder Pour Router",
                              @"Active",
                              @"Use Tab and Arrow keys to pick destination folder, Return to transfer, Escape to cancel.");
    SpecularRefreshLiquidPourUI();
}

// ============================================================================
// W2B: Dock Window Fan & Mid-Drag WinDrop
// ============================================================================

@interface SpecularDockFanCardView : NSView
@property (nonatomic, assign) uint32_t windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, assign) CGRect windowBounds;
@property (nonatomic, assign) CGImageRef capturedImage;
@property (nonatomic, strong) NSImageView *thumbView;
@end

@implementation SpecularDockFanCardView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 10.0;
        self.layer.backgroundColor = [NSColor.blackColor colorWithAlphaComponent:0.28].CGColor;
        _thumbView = [[NSImageView alloc] initWithFrame:NSMakeRect(4, 18, frame.size.width - 8.0, frame.size.height - 22.0)];
        _thumbView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _thumbView.wantsLayer = YES;
        _thumbView.layer.cornerRadius = 6.0;
        _thumbView.layer.masksToBounds = YES;
        [self addSubview:_thumbView];
    }
    return self;
}

- (void)setCapturedImage:(CGImageRef)img {
    if (_capturedImage == img) {
        return;
    }
    if (_capturedImage) {
        CGImageRelease(_capturedImage);
        _capturedImage = NULL;
    }
    if (img) {
        _capturedImage = CGImageRetain(img);
        _thumbView.image = [[NSImage alloc] initWithCGImage:_capturedImage
                                                       size:NSMakeSize(CGImageGetWidth(_capturedImage),
                                                                       CGImageGetHeight(_capturedImage))];
    } else {
        _thumbView.image = nil;
    }
}

- (void)releaseResidentImage {
    self.capturedImage = NULL;
}

- (void)dealloc {
    if (_capturedImage) {
        CGImageRelease(_capturedImage);
        _capturedImage = NULL;
    }
}
@end

static void SpecularRaiseWindowViaAX(pid_t pid, CGRect targetBounds) {
    if (pid <= 1) {
        return;
    }
    AXUIElementRef appRef = AXUIElementCreateApplication(pid);
    if (!appRef) {
        return;
    }
    CFTypeRef winsVal = NULL;
    if (AXUIElementCopyAttributeValue(appRef, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
        if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
            CFArrayRef wins = (CFArrayRef)winsVal;
            CFIndex count = CFArrayGetCount(wins);
            AXUIElementRef bestWin = NULL;
            double bestDelta = 1e12;
            for (CFIndex i = 0; i < count; i++) {
                AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(wins, i);
                if (!w) {
                    continue;
                }
                CFTypeRef posVal = NULL;
                CGPoint p = CGPointZero;
                if (AXUIElementCopyAttributeValue(w, kAXPositionAttribute, &posVal) == kAXErrorSuccess && posVal) {
                    AXValueGetValue((AXValueRef)posVal, kAXValueCGPointType, &p);
                    CFRelease(posVal);
                }
                double dx = fabs(p.x - targetBounds.origin.x);
                double dy = fabs(p.y - targetBounds.origin.y);
                if (dx + dy < bestDelta) {
                    bestDelta = dx + dy;
                    bestWin = w;
                }
            }
            if (bestWin) {
                AXUIElementPerformAction(bestWin, kAXRaiseAction);
            } else if (count > 0) {
                AXUIElementRef first = (AXUIElementRef)CFArrayGetValueAtIndex(wins, 0);
                if (first) {
                    AXUIElementPerformAction(first, kAXRaiseAction);
                }
            }
        }
        CFRelease(winsVal);
    }
    CFRelease(appRef);
    NSRunningApplication *ra = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    [ra activateWithOptions:0];
}

static void SpecularHideDockFan(void) {
    if (!g_dockFanVisible) {
        return;
    }
    g_dockFanVisible = NO;
    g_dockCardHoverId = 0;
    g_dockCardHoverMs = 0;
    if (g_dockFanPanel) {
        NSView *cv = g_dockFanPanel.contentView;
        if ([cv isKindOfClass:[SpecularFluidClusterView class]]) {
            SpecularFluidClusterView *fv = (SpecularFluidClusterView *)cv;
            for (NSView *sub in fv.bodyView.subviews) {
                if ([sub isKindOfClass:[SpecularDockFanCardView class]]) {
                    [(SpecularDockFanCardView *)sub releaseResidentImage];
                }
            }
            [fv stopDisplayLink];
        }
        [g_dockFanPanel orderOut:nil];
        g_dockFanPanel.contentView = nil;
    }
}

static void SpecularShowDockFan(SpecularDaemonDelegate *delegate, NSScreen *scr, uint32_t dockOrient) {
    if (!delegate || !scr) {
        return;
    }
    CFArrayRef infoArr = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (!infoArr) {
        return;
    }
    pid_t selfPid = getpid();
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    CFIndex total = CFArrayGetCount(infoArr);
    for (CFIndex i = 0; i < total && candidates.count < kMaxDockFanCards; i++) {
        NSDictionary *win = (__bridge NSDictionary *)CFArrayGetValueAtIndex(infoArr, i);
        if (![win isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        int layer = [win[(__bridge NSString *)kCGWindowLayer] intValue];
        if (layer != 0) {
            continue;
        }
        pid_t ownerPid = [win[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        if (ownerPid <= 1 || ownerPid == selfPid) {
            continue;
        }
        NSString *ownerName = win[(__bridge NSString *)kCGWindowOwnerName] ?: @"";
        if ([ownerName isEqualToString:@"Dock"] || [ownerName isEqualToString:@"Window Server"]) {
            continue;
        }
        NSDictionary *boundsDict = win[(__bridge NSString *)kCGWindowBounds];
        CGRect wb = CGRectZero;
        if (boundsDict) {
            CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)boundsDict, &wb);
        }
        if (wb.size.width < 80.0 || wb.size.height < 60.0) {
            continue;
        }
        uint32_t wid = [win[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
        if (wid == 0) {
            continue;
        }
        [candidates addObject:win];
    }
    CFRelease(infoArr);

    if (candidates.count == 0) {
        return;
    }

    PFN_SLSMainConnectionID fnMain = (PFN_SLSMainConnectionID)dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    PFN_SLSHWCaptureWindowList fnCap = (PFN_SLSHWCaptureWindowList)dlsym(RTLD_DEFAULT, "SLSHWCaptureWindowList");
    SLSConnectionID cid = fnMain ? fnMain() : 0;

    NSUInteger n = candidates.count;
    CGFloat cardW = 140.0;
    CGFloat cardH = 104.0;
    CGFloat gap = 12.0;
    CGFloat panelW = n * cardW + (n - 1) * gap + 36.0;
    CGFloat panelH = cardH + 44.0;

    NSRect sf = scr.frame;
    CGFloat px = NSMidX(sf) - panelW * 0.5;
    CGFloat py = NSMinY(sf) + 104.0;
    if (dockOrient == 1) {
        px = NSMinX(sf) + 104.0;
        py = NSMidY(sf) - panelH * 0.5;
    } else if (dockOrient == 2) {
        px = NSMaxX(sf) - panelW - 104.0;
        py = NSMidY(sf) - panelH * 0.5;
    }
    NSRect panelRect = NSMakeRect(px, py, panelW, panelH);
    if (!g_dockFanPanel) {
        g_dockFanPanel = SpecularMakeHUDPanel(panelRect);
    } else {
        [g_dockFanPanel setFrame:panelRect display:NO];
    }

    BOOL dark = (g_edgeMaterialId != 3);
    SpecularMaterialTokens tok = SpecularQueryMaterial(g_edgeMaterialId, dark);
    NSColor *fg = SpecularSRGBA(tok.text_rgba);

    SpecularFluidClusterView *fanView = [[SpecularFluidClusterView alloc]
        initWithFrame:NSMakeRect(0, 0, panelW, panelH)
             material:g_edgeMaterialId
                 dark:dark];
    fanView.cellPt = 3.0;
    fanView.blendK = 20.0;

    double boxes[5 * 12];
    double links[6 * 12];
    size_t bc = 0;
    size_t lc = 0;
    for (NSUInteger i = 0; i < n; i++) {
        NSDictionary *win = candidates[i];
        uint32_t wid = [win[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
        pid_t ownerPid = [win[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        NSString *title = win[(__bridge NSString *)kCGWindowName];
        if (title.length == 0) {
            title = win[(__bridge NSString *)kCGWindowOwnerName] ?: @"Window";
        }
        NSDictionary *boundsDict = win[(__bridge NSString *)kCGWindowBounds];
        CGRect wb = CGRectZero;
        if (boundsDict) {
            CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)boundsDict, &wb);
        }

        CGFloat arcNorm = (n > 1) ? ((CGFloat)i / (CGFloat)(n - 1)) * 2.0 - 1.0 : 0.0;
        CGFloat arcLift = (1.0 - arcNorm * arcNorm) * 14.0;
        CGFloat cx = 18.0 + i * (cardW + gap) + cardW * 0.5;
        CGFloat cy = 22.0 + cardH * 0.5 + arcLift;

        if (bc < 12) {
            boxes[bc * 5 + 0] = cx;
            boxes[bc * 5 + 1] = cy;
            boxes[bc * 5 + 2] = cardW * 0.5 - 2.0;
            boxes[bc * 5 + 3] = cardH * 0.5 - 2.0;
            boxes[bc * 5 + 4] = 12.0;
            bc++;
            if (i > 0 && lc < 12) {
                links[lc * 6 + 0] = cx - cardW * 0.5 - gap * 0.5;
                links[lc * 6 + 1] = cy - 4.0;
                links[lc * 6 + 2] = 10.0;
                links[lc * 6 + 3] = cx - cardW * 0.5 + 8.0;
                links[lc * 6 + 4] = cy - 4.0;
                links[lc * 6 + 5] = 10.0;
                lc++;
            }
        }

        SpecularDockFanCardView *card = [[SpecularDockFanCardView alloc]
            initWithFrame:NSMakeRect(cx - cardW * 0.5, cy - cardH * 0.5, cardW, cardH)];
        card.windowID = wid;
        card.ownerPID = ownerPid;
        card.windowBounds = wb;

        if (fnCap && cid != 0) {
            CFArrayRef capArr = fnCap(cid, &wid, 1, 0x900);
            if (capArr && CFArrayGetCount(capArr) > 0) {
                CGImageRef cg = (CGImageRef)CFArrayGetValueAtIndex(capArr, 0);
                if (cg) {
                    card.capturedImage = cg;
                }
            }
            if (capArr) {
                CFRelease(capArr);
            }
        }
        [card addSubview:SpecularText(
            NSMakeRect(6, 2, cardW - 12.0, 14.0),
            title,
            [NSFont systemFontOfSize:9.5 weight:NSFontWeightMedium],
            fg,
            NSTextAlignmentCenter
        )];
        [fanView.bodyView addSubview:card];
    }

    [fanView setStaticBoxes:boxes count:bc links:links linkCount:lc];
    g_dockFanPanel.contentView = fanView;
    [g_dockFanPanel orderFrontRegardless];
    g_dockFanVisible = YES;
    g_dockHoverStartMs = 0;
}

// ============================================================================
// UI Controller Actions
// ============================================================================

@implementation SpecularEdgeUIController

- (void)searchChanged:(NSSearchField *)sender {
    g_stashQuery = sender.stringValue ?: @"";
    SpecularQueryStashAsync(g_stashQuery);
}

- (void)controlTextDidChange:(NSNotification *)obj {
    if (obj.object == self.searchField) {
        g_stashQuery = self.searchField.stringValue ?: @"";
        SpecularQueryStashAsync(g_stashQuery);
    }
}

- (void)openStashItem:(NSButton *)sender {
    NSInteger idx = sender.tag;
    if (idx < 0 || (NSUInteger)idx >= g_stashItems.count) {
        return;
    }
    NSString *path = g_stashItems[(NSUInteger)idx][@"path"];
    if (path.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
    }
}

- (void)searchRouteChanged:(NSSearchField *)sender {
    g_routeFilterQuery = sender.stringValue ?: @"";
    SpecularRefreshLiquidPourUI();
}

- (void)selectRouteFolder:(NSButton *)sender {
    NSString *dir = sender.identifier;
    if (dir.length == 0) {
        return;
    }
    NSInteger col = sender.tag / 1000;
    if (!g_routeColumns) {
        g_routeColumns = [NSMutableArray array];
    }
    if ((NSUInteger)col < g_routeColumns.count) {
        [g_routeColumns removeObjectsInRange:NSMakeRange((NSUInteger)col, g_routeColumns.count - (NSUInteger)col)];
    }
    [g_routeColumns addObject:dir];
    if (g_routeColumns.count >= kMaxRouteColumns) {
        [g_routeColumns removeObjectAtIndex:0];
    }
    SpecularRefreshLiquidPourUI();
}

- (void)createNewFolderClicked:(NSButton *)sender {
    NSString *parent = sender.identifier;
    if (parent.length == 0) {
        return;
    }
    NSString *target = SpecularCollisionSafeOutputPath(parent, @"New Folder", @"");
    NSError *err = nil;
    if ([[NSFileManager defaultManager] createDirectoryAtPath:target
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:&err]) {
        if (!g_routeColumns) {
            g_routeColumns = [NSMutableArray array];
        }
        [g_routeColumns addObject:target];
        if (g_routeColumns.count >= kMaxRouteColumns) {
            [g_routeColumns removeObjectAtIndex:0];
        }
        SpecularRefreshLiquidPourUI();
    }
}

- (void)cancelPourClicked:(id)sender {
    (void)sender;
    SpecularHideLiquidPourRouter();
}

@end

// ============================================================================
// Global Mouse / Drag Router & Lifecycle
// ============================================================================

static void SpecularHandleDockFanHover(NSPoint mousePt, uint64_t nowMs) {
    if (!g_dockFanVisible || !g_dockFanPanel) {
        return;
    }
    NSView *cv = g_dockFanPanel.contentView;
    if (![cv isKindOfClass:[SpecularFluidClusterView class]]) {
        return;
    }
    NSRect pf = g_dockFanPanel.frame;
    if (!NSPointInRect(mousePt, NSInsetRect(pf, -24.0, -48.0))) {
        SpecularHideDockFan();
        return;
    }
    NSPoint local = NSMakePoint(mousePt.x - pf.origin.x, mousePt.y - pf.origin.y);
    SpecularFluidClusterView *fv = (SpecularFluidClusterView *)cv;
    for (NSView *sub in fv.bodyView.subviews) {
        if (![sub isKindOfClass:[SpecularDockFanCardView class]]) {
            continue;
        }
        SpecularDockFanCardView *card = (SpecularDockFanCardView *)sub;
        if (NSPointInRect(local, card.frame)) {
            if (g_dockCardHoverId != card.windowID) {
                g_dockCardHoverId = card.windowID;
                g_dockCardHoverMs = nowMs;
            } else if (nowMs - g_dockCardHoverMs >= (uint64_t)kDockRaiseHoverMs) {
                pid_t pid = card.ownerPID;
                CGRect wb = card.windowBounds;
                SpecularHideDockFan();
                SpecularRaiseWindowViaAX(pid, wb);
            }
            return;
        }
    }
    g_dockCardHoverId = 0;
    g_dockCardHoverMs = 0;
}

static void SpecularUpdateEdgeCatcherForMouse(SpecularDaemonDelegate *delegate, NSPoint mousePt, BOOL isDrag) {
    NSScreen *scr = [NSScreen mainScreen];
    if (!scr || !delegate) {
        return;
    }
    NSRect sf = scr.frame;
    CGFloat distRight = NSMaxX(sf) - mousePt.x;
    CGFloat distLeft = mousePt.x - NSMinX(sf);
    uint64_t nowMs = SpecularUptimeMs();

    // W2A/W2B drag routing
    BOOL carryingFiles = NO;
    if (isDrag) {
        NSArray<NSString *> *dragPaths = SpecularReadActiveDragFilePaths(NULL);
        carryingFiles = (dragPaths.count > 0);
        uint32_t dockOrient = SpecularReadDockOrientation();
        double geom[6] = {
            mousePt.x, mousePt.y,
            sf.origin.x, sf.origin.y,
            sf.size.width, sf.size.height
        };
        uint32_t routed = specular_cb_route_module(0, carryingFiles ? 1 : 0, dockOrient, geom, 6);

        // W2B: Dock band window fan during active drag
        if (g_dockFanVisible) {
            SpecularHandleDockFanHover(mousePt, nowMs);
        } else if (routed == 4 && carryingFiles) {
            if (g_dockHoverStartMs == 0) {
                g_dockHoverStartMs = nowMs;
            } else if (nowMs - g_dockHoverStartMs >= (uint64_t)kDockFanHoverMs) {
                SpecularShowDockFan(delegate, scr, dockOrient);
            }
        } else {
            g_dockHoverStartMs = 0;
        }

        // W2A: Bezel pause opens cascading Liquid Pour folder router
        if (carryingFiles && !g_pourVisible && (distRight <= 8.0 || distLeft <= 8.0)) {
            if (g_dragBezelHoverMs == 0) {
                g_dragBezelHoverMs = nowMs;
            } else if (nowMs - g_dragBezelHoverMs >= (uint64_t)kPourHoverRevealMs) {
                SpecularShowLiquidPourRouter(delegate, mousePt, scr);
            }
        } else if (!carryingFiles) {
            g_dragBezelHoverMs = 0;
        }
    } else {
        g_dragBezelHoverMs = 0;
        g_dockHoverStartMs = 0;
        if (g_dockFanVisible) {
            SpecularHideDockFan();
        }
    }

    // W1B edge drop / OCR shelf (skip auto-open while carrying files so Liquid Pour router owns bezel drags)
    if (!g_edgeVisible) {
        if (distRight <= 8.0 && !g_pourVisible && !carryingFiles) {
            if (g_edgeHoverStartMs == 0) {
                g_edgeHoverStartMs = nowMs;
            }
            if (isDrag || (nowMs - g_edgeHoverStartMs >= (uint64_t)kEdgeHoverRevealMs)) {
                SpecularShowEdgeCatcherAtY(delegate, mousePt.y, sf);
            }
        } else {
            g_edgeHoverStartMs = 0;
        }
        return;
    }

    // Track cursor Y smoothly while visible; retract cleanly when cursor leaves the 340 pt shelf
    if (distRight > 356.0) {
        SpecularHideEdgeCatcher(delegate);
        return;
    }
    g_edgeCursorY = mousePt.y;
    if ([delegate.edgePanel.contentView isKindOfClass:[SpecularEdgeDropClusterView class]]) {
        SpecularEdgeDropClusterView *ev = (SpecularEdgeDropClusterView *)delegate.edgePanel.contentView;
        NSPoint local = NSMakePoint(mousePt.x - delegate.edgePanel.frame.origin.x,
                                    mousePt.y - delegate.edgePanel.frame.origin.y);
        [ev setVirtualCursorPoint:local active:YES];
    }
}

static void SpecularStopEdgeAndDockWatchers(void) {
    if (g_vnodeWatchers) {
        for (SpecularVnodeWatcher *w in g_vnodeWatchers) {
            [w stop];
        }
        [g_vnodeWatchers removeAllObjects];
    }
    if (g_edgeMonitor) {
        [NSEvent removeMonitor:g_edgeMonitor];
        g_edgeMonitor = nil;
    }
    SpecularHideDockFan();
    SpecularHideLiquidPourRouter();
}

void SpecularStartEdgeAndDockControllers(SpecularDaemonDelegate *delegate, NSString *dataDir) {
    g_edgeDelegate = delegate;
    g_edgeDataDir = [dataDir copy];
    if (delegate) {
        g_edgeMaterialId = delegate.materialId;
    }
    if (!g_stashItems) {
        g_stashItems = [NSMutableArray array];
    }
    if (!g_vnodeQueue) {
        g_vnodeQueue = dispatch_queue_create("com.specular.vnode.watcher", DISPATCH_QUEUE_SERIAL);
    }
    if (!g_vnodeWatchers) {
        g_vnodeWatchers = [NSMutableArray array];
    }

    // Reset existing watchers if re-initialized
    for (SpecularVnodeWatcher *w in g_vnodeWatchers) {
        [w stop];
    }
    [g_vnodeWatchers removeAllObjects];

    NSMutableOrderedSet<NSString *> *watchDirs = [NSMutableOrderedSet orderedSet];
    const char *envWatch = getenv("SPECULAR_WATCH_DIRS");
    if (envWatch && envWatch[0] != '\0') {
        NSString *raw = [NSString stringWithUTF8String:envWatch];
        for (NSString *part in [raw componentsSeparatedByString:@":"]) {
            NSString *trimmed = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length > 0) {
                [watchDirs addObject:trimmed];
            }
        }
    } else {
        NSString *downloadsDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
        NSString *captureDir = SpecularResolveCaptureDir();
        if (downloadsDir.length > 0) {
            [watchDirs addObject:downloadsDir];
        }
        if (captureDir.length > 0) {
            [watchDirs addObject:captureDir];
        }
    }
    for (NSString *dir in watchDirs) {
        SpecularVnodeWatcher *watcher = [[SpecularVnodeWatcher alloc] initWithDirectory:dir queue:g_vnodeQueue];
        if (watcher) {
            [g_vnodeWatchers addObject:watcher];
        }
    }

    if (!g_termObserver) {
        g_termObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:NSApplicationWillTerminateNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(__unused NSNotification *note) {
                        SpecularStopEdgeAndDockWatchers();
                    }];
    }

    if (!g_edgeMonitor) {
        NSEventMask edgeMask = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp;
        g_edgeMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:edgeMask handler:^(NSEvent * _Nonnull ev) {
            if (atomic_load(&g_bypass_hooks) != 0) {
                return;
            }
            SpecularDaemonDelegate *del = g_edgeDelegate;
            if (!del) {
                return;
            }
            if (ev.type == NSEventTypeLeftMouseUp) {
                g_dragBezelHoverMs = 0;
                g_dockHoverStartMs = 0;
                if (g_dockFanVisible) {
                    SpecularHideDockFan();
                }
                return;
            }
            BOOL isDrag = (ev.type == NSEventTypeLeftMouseDragged);
            SpecularUpdateEdgeCatcherForMouse(del, [NSEvent mouseLocation], isDrag);
        }];
    }
}

void SpecularUpdateEdgeAndDockMaterial(uint32_t materialId) {
    g_edgeMaterialId = materialId;
    SpecularDaemonDelegate *del = g_edgeDelegate;
    if (del && del.edgePanel.isVisible && [del.edgePanel.contentView isKindOfClass:[SpecularEdgeDropClusterView class]]) {
        SpecularEdgeDropClusterView *ev = (SpecularEdgeDropClusterView *)del.edgePanel.contentView;
        [ev setMaterial:materialId dark:(materialId != 3)];
        [ev setNeedsDisplay:YES];
        SpecularRefreshEdgeShelfContents();
    }
    if (g_pourVisible) {
        SpecularRefreshLiquidPourUI();
    }
}
