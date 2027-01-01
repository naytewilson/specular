#import "prism_and_silicon.h"
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <QuartzCore/QuartzCore.h>
#import <ifaddrs.h>
#import <mach/mach.h>
#import <mach/processor_info.h>
#import <net/if.h>
#import <sys/mount.h>
#import <sys/sysctl.h>

@implementation SpecularPrismAction
@end

@implementation SpecularPrismOperationProgress
@end

static NSTextField *PSLabel(NSRect frame, NSString *text, CGFloat size, NSFontWeight weight, NSColor *color, NSTextAlignment align) {
    NSTextField *tf = [NSTextField labelWithString:(text ?: @"")];
    tf.frame = frame;
    tf.font = [NSFont systemFontOfSize:size weight:weight];
    tf.textColor = color ?: [NSColor whiteColor];
    tf.alignment = align;
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    return tf;
}

static NSView *PSGlassCard(NSRect frame, NSColor *fill, NSColor *border, CGFloat radius) {
    NSView *v = [[NSView alloc] initWithFrame:frame];
    v.wantsLayer = YES;
    v.layer.backgroundColor = fill.CGColor;
    v.layer.cornerRadius = radius;
    v.layer.borderWidth = 1.0;
    v.layer.borderColor = border.CGColor;
    return v;
}

@implementation SpecularPrismController {
    NSArray<SpecularPrismAction *> *_actions;
    SpecularPrismSurface _activeSurface;
    SpecularA11yFocusRing *_focusRing;
    SpecularPrismOperationProgress *_inFlight;
    double _lastSearchMs;
}

- (instancetype)initWithActions:(NSArray<SpecularPrismAction *> *)actions {
    self = [super init];
    if (self) {
        _activeSurface = SpecularPrismSurfaceHUD;
        _inFlight = [[SpecularPrismOperationProgress alloc] init];
        _focusRing = [[SpecularA11yFocusRing alloc] initWithItemIds:@[]];
        [self setActions:actions];
    }
    return self;
}

- (void)setActions:(NSArray<SpecularPrismAction *> *)actions {
    _actions = [actions copy] ?: @[];
    [_focusRing resetWithItemIds:[self actionIdsForCurrentSurface]];
}

- (void)switchToSurface:(SpecularPrismSurface)surface {
    // Switching surface preserves exact action set and in-flight operation progress.
    _activeSurface = surface;
    [_focusRing resetWithItemIds:[self actionIdsForCurrentSurface]];
}

- (NSArray<NSString *> *)actionIdsForCurrentSurface {
    NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithCapacity:_actions.count];
    for (SpecularPrismAction *a in _actions) {
        if (a.actionId.length > 0) {
            [ids addObject:a.actionId];
        }
    }
    return ids;
}

- (NSArray<SpecularPrismAction *> *)filterActionsForQuery:(NSString *)query {
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    NSString *q = [(query ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    NSArray<SpecularPrismAction *> *res = nil;
    if (q.length == 0) {
        res = _actions;
    } else {
        NSMutableArray<SpecularPrismAction *> *hits = [NSMutableArray array];
        for (SpecularPrismAction *a in _actions) {
            NSString *title = (a.title ?: @"").lowercaseString;
            NSString *cat = (a.category ?: @"").lowercaseString;
            NSString *aid = (a.actionId ?: @"").lowercaseString;
            if ([title containsString:q] || [cat containsString:q] || [aid containsString:q]) {
                [hits addObject:a];
            }
        }
        res = hits;
    }
    uint64_t dtNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0;
    _lastSearchMs = (double)dtNs / 1000000.0;
    NSMutableArray<NSString *> *hitIds = [NSMutableArray arrayWithCapacity:res.count];
    for (SpecularPrismAction *a in res) {
        [hitIds addObject:a.actionId ?: @""];
    }
    [_focusRing resetWithItemIds:hitIds];
    return res;
}

- (NSString *)activateByPointerAtIndex:(NSUInteger)index {
    if (index >= _actions.count) {
        return nil;
    }
    return _actions[index].actionId;
}

- (NSString *)activateByKeyboardAction:(SpecularA11yKeyAction)keyAction {
    return [_focusRing handleKeyAction:keyAction];
}

- (void)updateInFlightOperation:(NSString *)opId label:(NSString *)label fraction:(double)fraction active:(BOOL)active {
    _inFlight.operationId = opId ?: @"";
    _inFlight.label = label ?: @"";
    _inFlight.fraction = fmin(fmax(fraction, 0.0), 1.0);
    _inFlight.active = active;
}

- (NSView *)renderCommandLensViewWithFrame:(NSRect)frame query:(NSString *)query {
    NSView *root = PSGlassCard(
        frame,
        [NSColor colorWithSRGBRed:0.06 green:0.09 blue:0.15 alpha:0.96],
        [NSColor colorWithSRGBRed:0.55 green:0.80 blue:1.0 alpha:0.35],
        20.0
    );
    SpecularApplyA11yMetadata(root, NSAccessibilityGroupRole, @"Prism Command Lens", query ?: @"", @"Keyboard and pointer command launcher");

    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;

    // Header
    [root addSubview:PSLabel(NSMakeRect(24, h - 42, 260, 22), @"Prism Command Lens", 15.0, NSFontWeightSemibold, [NSColor whiteColor], NSTextAlignmentLeft)];
    NSString *badge = [NSString stringWithFormat:@"%.2f ms", _lastSearchMs];
    [root addSubview:PSLabel(NSMakeRect(w - 130, h - 40, 106, 18), badge, 11.0, NSFontWeightMedium, [NSColor colorWithSRGBRed:0.45 green:0.85 blue:1.0 alpha:0.92], NSTextAlignmentRight)];

    // Search bar
    NSView *searchBar = PSGlassCard(
        NSMakeRect(20, h - 90, w - 40, 38),
        [NSColor colorWithWhite:1.0 alpha:0.09],
        [NSColor colorWithWhite:1.0 alpha:0.22],
        12.0
    );
    NSString *qDisplay = (query.length > 0) ? query : @"Search actions, files, apps, windows, memory...";
    NSColor *qColor = (query.length > 0) ? [NSColor whiteColor] : [NSColor colorWithWhite:1.0 alpha:0.50];
    [searchBar addSubview:PSLabel(NSMakeRect(14, 9, w - 68, 20), qDisplay, 13.0, NSFontWeightRegular, qColor, NSTextAlignmentLeft)];
    [root addSubview:searchBar];

    // Results list
    NSArray<SpecularPrismAction *> *hits = [self filterActionsForQuery:query];
    NSUInteger showCount = MIN(hits.count, (NSUInteger)6);
    CGFloat rowY = h - 140;
    for (NSUInteger i = 0; i < showCount; i++) {
        SpecularPrismAction *a = hits[i];
        BOOL selected = (i == 0);
        NSView *row = PSGlassCard(
            NSMakeRect(20, rowY, w - 40, 42),
            selected ? [NSColor colorWithSRGBRed:0.12 green:0.48 blue:0.88 alpha:0.48] : [NSColor colorWithWhite:1.0 alpha:0.05],
            selected ? [NSColor colorWithSRGBRed:0.45 green:0.82 blue:1.0 alpha:0.65] : [NSColor colorWithWhite:1.0 alpha:0.10],
            10.0
        );
        [row addSubview:PSLabel(NSMakeRect(14, 11, w - 210, 20), a.title, 13.0, NSFontWeightMedium, [NSColor whiteColor], NSTextAlignmentLeft)];
        [row addSubview:PSLabel(NSMakeRect(w - 200, 12, 86, 16), (a.category ?: @"action").uppercaseString, 10.0, NSFontWeightSemibold, [NSColor colorWithWhite:1.0 alpha:0.60], NSTextAlignmentRight)];
        [row addSubview:PSLabel(NSMakeRect(w - 110, 12, 60, 16), a.shortcutHint ?: @"", 11.0, NSFontWeightMedium, [NSColor colorWithSRGBRed:0.68 green:0.90 blue:1.0 alpha:0.90], NSTextAlignmentRight)];
        SpecularApplyA11yMetadata(row, NSAccessibilityButtonRole, a.title, a.actionId, @"Press Return to activate");
        [root addSubview:row];
        rowY -= 48;
    }

    // Persistent in-flight operation footer
    if (_inFlight.active) {
        NSView *foot = PSGlassCard(
            NSMakeRect(20, 18, w - 40, 34),
            [NSColor colorWithSRGBRed:0.08 green:0.20 blue:0.32 alpha:0.88],
            [NSColor colorWithSRGBRed:0.35 green:0.78 blue:1.0 alpha:0.40],
            10.0
        );
        NSString *pTxt = [NSString stringWithFormat:@"%@  ·  %.0f%%", _inFlight.label, _inFlight.fraction * 100.0];
        [foot addSubview:PSLabel(NSMakeRect(12, 8, w - 180, 18), pTxt, 11.5, NSFontWeightMedium, [NSColor colorWithSRGBRed:0.80 green:0.94 blue:1.0 alpha:1.0], NSTextAlignmentLeft)];
        NSView *track = PSGlassCard(NSMakeRect(w - 164, 13, 110, 8), [NSColor colorWithWhite:1.0 alpha:0.16], [NSColor clearColor], 4.0);
        NSView *fill = PSGlassCard(NSMakeRect(0, 0, fmax(6.0, 110.0 * _inFlight.fraction), 8), [NSColor colorWithSRGBRed:0.28 green:0.80 blue:1.0 alpha:1.0], [NSColor clearColor], 4.0);
        [track addSubview:fill];
        [foot addSubview:track];
        [root addSubview:foot];
    }
    return root;
}

- (NSView *)renderSpatialShelfViewWithFrame:(NSRect)frame collections:(NSArray<NSDictionary *> *)collections {
    NSView *root = PSGlassCard(
        frame,
        [NSColor colorWithSRGBRed:0.07 green:0.10 blue:0.16 alpha:0.96],
        [NSColor colorWithSRGBRed:0.70 green:0.88 blue:1.0 alpha:0.32],
        20.0
    );
    SpecularApplyA11yMetadata(root, NSAccessibilityGroupRole, @"Spatial Shelf", @"", @"Drop stacks and persistent collections");
    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;

    [root addSubview:PSLabel(NSMakeRect(22, h - 40, w - 44, 22), @"Spatial Shelf  ·  Stacks & Collections", 15.0, NSFontWeightSemibold, [NSColor whiteColor], NSTextAlignmentLeft)];

    CGFloat cardY = h - 102;
    NSUInteger n = MIN(collections.count, (NSUInteger)5);
    for (NSUInteger i = 0; i < n; i++) {
        NSDictionary *col = collections[i];
        NSView *card = PSGlassCard(
            NSMakeRect(18, cardY, w - 36, 52),
            [NSColor colorWithWhite:1.0 alpha:0.07],
            [NSColor colorWithWhite:1.0 alpha:0.16],
            12.0
        );
        NSString *name = col[@"name"] ?: @"Collection";
        NSString *dest = col[@"target_dir"] ?: @"";
        NSNumber *cnt = col[@"count"] ?: @0;
        NSString *meta = [NSString stringWithFormat:@"%@ item(s)  ·  %@", cnt, dest];
        [card addSubview:PSLabel(NSMakeRect(14, 26, w - 120, 18), name, 13.0, NSFontWeightSemibold, [NSColor whiteColor], NSTextAlignmentLeft)];
        [card addSubview:PSLabel(NSMakeRect(14, 8, w - 90, 15), meta, 11.0, NSFontWeightRegular, [NSColor colorWithWhite:1.0 alpha:0.68], NSTextAlignmentLeft)];
        [card addSubview:PSLabel(NSMakeRect(w - 110, 16, 62, 18), @"Pour →", 11.5, NSFontWeightSemibold, [NSColor colorWithSRGBRed:0.38 green:0.84 blue:1.0 alpha:1.0], NSTextAlignmentRight)];
        SpecularApplyA11yMetadata(card, NSAccessibilityGroupRole, name, meta, @"Press Return to route files");
        [root addSubview:card];
        cardY -= 60;
    }

    NSView *undoBar = PSGlassCard(
        NSMakeRect(18, 16, w - 36, 38),
        [NSColor colorWithSRGBRed:0.10 green:0.24 blue:0.30 alpha:0.90],
        [NSColor colorWithSRGBRed:0.42 green:0.88 blue:0.78 alpha:0.45],
        12.0
    );
    [undoBar addSubview:PSLabel(NSMakeRect(14, 10, w - 150, 18), @"Undo droplet paused on hover  ·  version-checked", 11.5, NSFontWeightMedium, [NSColor colorWithWhite:1.0 alpha:0.90], NSTextAlignmentLeft)];
    [undoBar addSubview:PSLabel(NSMakeRect(w - 112, 10, 62, 18), @"Undo", 12.0, NSFontWeightSemibold, [NSColor colorWithSRGBRed:0.45 green:0.95 blue:0.82 alpha:1.0], NSTextAlignmentRight)];
    [root addSubview:undoBar];
    return root;
}

@end

// ============================================================================
// G04: On-Demand Silicon Lens Telemetry
// ============================================================================

@implementation SpecularSiliconSnapshot
- (NSDictionary *)toDictionary {
    return @{
        @"cpu_percent": @(self.cpuPercent),
        @"gpu_status": self.gpuStatus ?: @"unavailable",
        @"memory_pressure_level": @(self.memoryPressureLevel),
        @"mem_used_bytes": @(self.memUsedBytes),
        @"mem_total_bytes": @(self.memTotalBytes),
        @"disk_free_bytes": @(self.diskFreeBytes),
        @"disk_total_bytes": @(self.diskTotalBytes),
        @"thermal_state": self.thermalState ?: @"nominal",
        @"audio_device": self.audioDevice ?: @"System Output",
        @"net_rx_delta_bytes": @(self.netRxDeltaBytes),
        @"net_tx_delta_bytes": @(self.netTxDeltaBytes),
        @"sampled_live": @(self.sampledLive)
    };
}
@end

@implementation SpecularSiliconLensController {
    BOOL _visible;
    NSTimer *_timer;
    SpecularSiliconSnapshot *_latestSnapshot;
    uint64_t _prevCpuTotal;
    uint64_t _prevCpuIdle;
    uint64_t _prevNetRx;
    uint64_t _prevNetTx;
    BOOL _hasNetBaseline;
}

- (void)dealloc {
    [self hideAndStop];
}

- (BOOL)timerActive {
    return (_timer != nil && _timer.isValid);
}

- (void)showOnDemand {
    _visible = YES;
    [self sampleNow];
    if (!_timer) {
        __weak SpecularSiliconLensController *weakSelf = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            SpecularSiliconLensController *s = weakSelf;
            if (!s || !s->_visible) {
                [s hideAndStop];
                return;
            }
            [s sampleNow];
        }];
        _timer.tolerance = 0.2;
    }
}

- (void)hideAndStop {
    _visible = NO;
    if (_timer) {
        [_timer invalidate];
        _timer = nil;
    }
}

static NSString *SpecularThermalLabel(NSProcessInfoThermalState st) {
    switch (st) {
        case NSProcessInfoThermalStateNominal: return @"nominal";
        case NSProcessInfoThermalStateFair: return @"fair";
        case NSProcessInfoThermalStateSerious: return @"serious";
        case NSProcessInfoThermalStateCritical: return @"critical";
        default: return @"nominal";
    }
}

static NSString *SpecularProbeAudioName(void) {
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 sz = sizeof(dev);
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, &dev) != noErr || dev == kAudioObjectUnknown) {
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

static NSString *SpecularProbeGpuStatus(void) {
    io_iterator_t iter = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) != KERN_SUCCESS || iter == IO_OBJECT_NULL) {
        return @"unavailable";
    }
    NSString *result = @"unavailable";
    io_service_t svc = IOIteratorNext(iter);
    if (svc != IO_OBJECT_NULL) {
        CFMutableDictionaryRef props = NULL;
        if (IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
            NSDictionary *d = (__bridge_transfer NSDictionary *)props;
            NSDictionary *perf = d[@"PerformanceStatistics"];
            NSNumber *util = perf[@"Device Utilization %"] ?: perf[@"Renderer Utilization %"];
            if (util) {
                result = [NSString stringWithFormat:@"%d%%", util.intValue];
            }
        }
        IOObjectRelease(svc);
    }
    IOObjectRelease(iter);
    return result;
}

- (SpecularSiliconSnapshot *)sampleNow {
    SpecularSiliconSnapshot *snap = [[SpecularSiliconSnapshot alloc] init];
    snap.sampledLive = YES;

    // 1. CPU via host_processor_info
    natural_t cpuCount = 0;
    processor_info_array_t cpuInfo = NULL;
    mach_msg_type_number_t cpuInfoCount = 0;
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &cpuInfo, &cpuInfoCount) == KERN_SUCCESS && cpuInfo) {
        uint64_t total = 0, idle = 0;
        for (natural_t i = 0; i < cpuCount; i++) {
            uint64_t u = (uint64_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_USER];
            uint64_t s = (uint64_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_SYSTEM];
            uint64_t n = (uint64_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_NICE];
            uint64_t idl = (uint64_t)cpuInfo[i * CPU_STATE_MAX + CPU_STATE_IDLE];
            total += u + s + n + idl;
            idle += idl;
        }
        vm_deallocate(mach_task_self(), (vm_address_t)cpuInfo, cpuInfoCount * sizeof(integer_t));
        if (_prevCpuTotal > 0 && total > _prevCpuTotal) {
            uint64_t dtTotal = total - _prevCpuTotal;
            uint64_t dtIdle = (idle >= _prevCpuIdle) ? (idle - _prevCpuIdle) : 0;
            snap.cpuPercent = (dtTotal > 0) ? (100.0 * (double)(dtTotal - dtIdle) / (double)dtTotal) : 0.0;
        } else {
            snap.cpuPercent = (total > 0) ? (100.0 * (double)(total - idle) / (double)total) : 0.0;
        }
        _prevCpuTotal = total;
        _prevCpuIdle = idle;
    }

    // 2. GPU via IOKit IOAccelerator (explicit "unavailable" if absent)
    snap.gpuStatus = SpecularProbeGpuStatus();

    // 3. Memory pressure & totals
    int pressure = 1;
    size_t psz = sizeof(pressure);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &psz, NULL, 0) == 0) {
        snap.memoryPressureLevel = pressure;
    } else {
        snap.memoryPressureLevel = 1;
    }
    uint64_t totalMem = 0;
    size_t msz = sizeof(totalMem);
    if (sysctlbyname("hw.memsize", &totalMem, &msz, NULL, 0) == 0) {
        snap.memTotalBytes = totalMem;
    }
    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);
    vm_statistics64_data_t vmStat;
    mach_msg_type_number_t vmCount = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vmStat, &vmCount) == KERN_SUCCESS) {
        uint64_t usedPages = (uint64_t)vmStat.active_count + (uint64_t)vmStat.wire_count + (uint64_t)vmStat.compressor_page_count;
        snap.memUsedBytes = usedPages * (uint64_t)pageSize;
    }

    // 4. Storage via statfs
    struct statfs fs;
    if (statfs("/", &fs) == 0) {
        snap.diskFreeBytes = (uint64_t)fs.f_bavail * (uint64_t)fs.f_bsize;
        snap.diskTotalBytes = (uint64_t)fs.f_blocks * (uint64_t)fs.f_bsize;
    }

    // 5. Thermal & audio
    snap.thermalState = SpecularThermalLabel([NSProcessInfo processInfo].thermalState);
    snap.audioDevice = SpecularProbeAudioName();

    // 6. Network deltas via getifaddrs
    struct ifaddrs *ifap = NULL;
    uint64_t rx = 0, tx = 0;
    if (getifaddrs(&ifap) == 0 && ifap) {
        for (struct ifaddrs *p = ifap; p != NULL; p = p->ifa_next) {
            if (!p->ifa_addr || p->ifa_addr->sa_family != AF_LINK || !p->ifa_data) {
                continue;
            }
            if ((p->ifa_flags & IFF_LOOPBACK) != 0) {
                continue;
            }
            struct if_data *d = (struct if_data *)p->ifa_data;
            rx += (uint64_t)d->ifi_ibytes;
            tx += (uint64_t)d->ifi_obytes;
        }
        freeifaddrs(ifap);
    }
    if (_hasNetBaseline) {
        snap.netRxDeltaBytes = (rx >= _prevNetRx) ? (rx - _prevNetRx) : 0;
        snap.netTxDeltaBytes = (tx >= _prevNetTx) ? (tx - _prevNetTx) : 0;
    } else {
        snap.netRxDeltaBytes = 0;
        snap.netTxDeltaBytes = 0;
        _hasNetBaseline = YES;
    }
    _prevNetRx = rx;
    _prevNetTx = tx;

    _latestSnapshot = snap;
    return snap;
}

- (NSView *)renderSiliconLensViewWithFrame:(NSRect)frame {
    SpecularSiliconSnapshot *s = _latestSnapshot ?: [self sampleNow];
    NSView *root = PSGlassCard(
        frame,
        [NSColor colorWithSRGBRed:0.05 green:0.08 blue:0.13 alpha:0.96],
        [NSColor colorWithSRGBRed:0.42 green:0.86 blue:0.98 alpha:0.35],
        20.0
    );
    SpecularApplyA11yMetadata(root, NSAccessibilityGroupRole, @"Silicon Lens", s.thermalState, @"On-demand hardware telemetry");

    CGFloat w = frame.size.width;
    CGFloat h = frame.size.height;
    [root addSubview:PSLabel(NSMakeRect(22, h - 42, 260, 22), @"Silicon Lens  ·  On-Demand", 15.0, NSFontWeightSemibold, [NSColor whiteColor], NSTextAlignmentLeft)];
    NSString *liveTag = _visible ? @"LIVE (VISIBLE)" : @"PAUSED (0 TIMERS)";
    NSColor *liveColor = _visible ? [NSColor colorWithSRGBRed:0.38 green:0.95 blue:0.72 alpha:1.0] : [NSColor colorWithWhite:1.0 alpha:0.65];
    [root addSubview:PSLabel(NSMakeRect(w - 170, h - 40, 148, 18), liveTag, 11.0, NSFontWeightSemibold, liveColor, NSTextAlignmentRight)];

    double memUsedGB = (double)s.memUsedBytes / (1024.0 * 1024.0 * 1024.0);
    double memTotGB = (double)s.memTotalBytes / (1024.0 * 1024.0 * 1024.0);
    double diskFreeGB = (double)s.diskFreeBytes / (1024.0 * 1024.0 * 1024.0);
    double diskTotGB = (double)s.diskTotalBytes / (1024.0 * 1024.0 * 1024.0);
    NSString *pLabel = (s.memoryPressureLevel >= 4) ? @"CRITICAL" : ((s.memoryPressureLevel >= 2) ? @"WARN" : @"NORMAL");

    NSString *netSummary = [NSString stringWithFormat:@"RX Δ %llu B   ·   TX Δ %llu B", s.netRxDeltaBytes, s.netTxDeltaBytes];
    NSArray<NSArray<NSString *> *> *tiles = @[
        @[@"CPU LOAD", [NSString stringWithFormat:@"%.1f%%", s.cpuPercent], @"host_processor_info"],
        @[@"GPU UTIL", s.gpuStatus ?: @"unavailable", @"IOAccelerator"],
        @[@"MEMORY", [NSString stringWithFormat:@"%.1f / %.1f GB", memUsedGB, memTotGB], [NSString stringWithFormat:@"Pressure: %@", pLabel]],
        @[@"STORAGE", [NSString stringWithFormat:@"%.0f GB free", diskFreeGB], [NSString stringWithFormat:@"of %.0f GB (statfs)", diskTotGB]],
        @[@"THERMAL", (s.thermalState ?: @"nominal").uppercaseString, @"NSProcessInfo"],
        @[@"AUDIO ROUTE", s.audioDevice ?: @"System Output", @"CoreAudio default output"]
    ];

    CGFloat pad = 18.0;
    CGFloat gap = 10.0;
    CGFloat colW = (w - pad * 2.0 - gap) * 0.5;
    CGFloat headerBottom = h - 54.0;
    CGFloat netBarH = 54.0;
    CGFloat gridAvailH = MAX(headerBottom - pad - netBarH - gap, 120.0);
    CGFloat rowH = floor((gridAvailH - gap * 2.0) / 3.0);
    if (rowH > 68.0) {
        rowH = 68.0;
    }

    for (NSUInteger i = 0; i < tiles.count; i++) {
        NSUInteger r = i / 2;
        NSUInteger c = i % 2;
        CGFloat x = pad + (CGFloat)c * (colW + gap);
        CGFloat y = headerBottom - (CGFloat)(r + 1) * rowH - (CGFloat)r * gap;
        NSView *tile = PSGlassCard(
            NSMakeRect(x, y, colW, rowH),
            [NSColor colorWithWhite:1.0 alpha:0.06],
            [NSColor colorWithWhite:1.0 alpha:0.14],
            12.0
        );
        [tile addSubview:PSLabel(NSMakeRect(12, rowH - 20, colW - 24, 14), tiles[i][0], 9.5, NSFontWeightSemibold, [NSColor colorWithWhite:1.0 alpha:0.60], NSTextAlignmentLeft)];
        [tile addSubview:PSLabel(NSMakeRect(12, rowH - 40, colW - 24, 20), tiles[i][1], 14.0, NSFontWeightSemibold, [NSColor whiteColor], NSTextAlignmentLeft)];
        [tile addSubview:PSLabel(NSMakeRect(12, 6, colW - 24, 13), tiles[i][2], 9.5, NSFontWeightRegular, [NSColor colorWithSRGBRed:0.55 green:0.84 blue:1.0 alpha:0.85], NSTextAlignmentLeft)];
        [root addSubview:tile];
    }

    // Separate full-width NETWORK I/O card (decoupled from AUDIO ROUTE)
    CGFloat netY = headerBottom - 3.0 * rowH - 3.0 * gap - netBarH;
    NSView *netTile = PSGlassCard(
        NSMakeRect(pad, netY, w - pad * 2.0, netBarH),
        [NSColor colorWithWhite:1.0 alpha:0.06],
        [NSColor colorWithSRGBRed:0.38 green:0.88 blue:0.78 alpha:0.28],
        12.0
    );
    [netTile addSubview:PSLabel(NSMakeRect(12, netBarH - 20, 140, 14), @"NETWORK I/O", 9.5, NSFontWeightSemibold, [NSColor colorWithWhite:1.0 alpha:0.60], NSTextAlignmentLeft)];
    [netTile addSubview:PSLabel(NSMakeRect(w - pad * 2.0 - 150, netBarH - 20, 138, 14), @"getifaddrs (non-loopback)", 9.0, NSFontWeightRegular, [NSColor colorWithWhite:1.0 alpha:0.52], NSTextAlignmentRight)];
    [netTile addSubview:PSLabel(NSMakeRect(12, 10, w - pad * 2.0 - 24, 20), netSummary, 13.5, NSFontWeightSemibold, [NSColor colorWithSRGBRed:0.55 green:0.95 blue:0.82 alpha:1.0], NSTextAlignmentLeft)];
    [root addSubview:netTile];
    return root;
}

@end
