#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdint.h>
#include <unistd.h>

// ============================================================================
// B02: Unified Burst-Coalescing Context Event Coordinator
//   - AXObserver (focused window & title changes; degrades cleanly w/o AX trust)
//   - NSWorkspace (app activation, space change, launch, terminate, sleep/wake)
//   - CGDisplayRegisterReconfigurationCallback (display generation epoch)
//   - DISPATCH_VNODE directory watcher (WRITE | RENAME | DELETE for rotation)
//   - Single 16-50 ms one-shot coalescing timer (zero duplicate pollers/timers)
// ============================================================================

typedef void (^SpecularCoalescedEventBatchBlock)(NSArray<NSDictionary *> *events,
                                                 uint64_t displayGeneration,
                                                 uint64_t seqGapCount,
                                                 BOOL needsReconcile);

static const uint64_t kCoalesceMinMs = 16;
static const uint64_t kCoalesceMaxMs = 50;
static const uint64_t kCoalesceDefaultMs = 32;

@interface SpecularContextEvents : NSObject
@property (nonatomic, assign) uint64_t coalesceWindowMs;
@property (nonatomic, assign) uint64_t displayGeneration;
@property (nonatomic, assign) uint64_t seqGapCount;
@property (nonatomic, assign) BOOL needsReconcile;
@property (nonatomic, copy) SpecularCoalescedEventBatchBlock batchHandler;
+ (instancetype)shared;
- (void)startWithDirectories:(NSArray<NSString *> *)dirs
                    windowMs:(uint64_t)windowMs
                     handler:(SpecularCoalescedEventBatchBlock)handler;
- (void)stop;
- (void)revokeSource:(NSString *)bundleOrKey;
- (void)submitExternalEventKind:(NSString *)kind
                      targetKey:(NSString *)targetKey
                            seq:(uint64_t)seq
                        payload:(NSDictionary *)payload;
- (void)flushNowForTesting;
- (NSUInteger)pendingCount;
- (BOOL)hasActivePollTimers;
@end

static void SpecularDisplayReconfigCB(CGDirectDisplayID display,
                                      CGDisplayChangeSummaryFlags flags,
                                      void *userInfo);

static void SpecularAXObserverCB(AXObserverRef observer,
                                 AXUIElementRef element,
                                 CFStringRef notification,
                                 void *refcon);

@implementation SpecularContextEvents {
    dispatch_queue_t _queue;
    dispatch_source_t _flushTimer;
    BOOL _timerArmed;
    BOOL _running;
    BOOL _displayCbRegistered;

    uint64_t _nextSeq;
    uint64_t _expectedSeq;
    uint64_t _dirGeneration;

    NSMutableArray<NSDictionary *> *_pendingEvents;
    NSMutableDictionary<NSString *, NSNumber *> *_pendingIndexByKey;
    NSMutableSet<NSString *> *_revokedKeys;
    NSMutableArray<id> *_workspaceObservers;
    NSMutableDictionary<NSString *, dispatch_source_t> *_vnodeSources;
    NSMutableArray<NSString *> *_watchedDirs;

    AXObserverRef _axObserver;
    pid_t _axObservedPid;
}

+ (instancetype)shared {
    static SpecularContextEvents *sInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sInstance = [[SpecularContextEvents alloc] init];
    });
    return sInstance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("com.specular.context.events", DISPATCH_QUEUE_SERIAL);
        _coalesceWindowMs = kCoalesceDefaultMs;
        _displayGeneration = 1;
        _nextSeq = 1;
        _expectedSeq = 1;
        _dirGeneration = 1;
        _pendingEvents = [NSMutableArray array];
        _pendingIndexByKey = [NSMutableDictionary dictionary];
        _revokedKeys = [NSMutableSet set];
        _workspaceObservers = [NSMutableArray array];
        _vnodeSources = [NSMutableDictionary dictionary];
        _watchedDirs = [NSMutableArray array];
    }
    return self;
}

- (uint64_t)clampWindowMs:(uint64_t)ms {
    if (ms < kCoalesceMinMs) return kCoalesceMinMs;
    if (ms > kCoalesceMaxMs) return kCoalesceMaxMs;
    return ms;
}

- (uint64_t)nowMs {
    return (uint64_t)llround([[NSProcessInfo processInfo] systemUptime] * 1000.0);
}

- (void)armCoalesceTimerOnQueue {
    if (_timerArmed) {
        return;
    }
    if (!_flushTimer) {
        _flushTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
        __weak SpecularContextEvents *weakSelf = self;
        dispatch_source_set_event_handler(_flushTimer, ^{
            @autoreleasepool {
                [weakSelf flushOnQueue];
            }
        });
        dispatch_resume(_flushTimer);
    }
    _timerArmed = YES;
    uint64_t delayNs = [self clampWindowMs:_coalesceWindowMs] * NSEC_PER_MSEC;
    // One-shot timer: fires once after the burst window and disarms (0 idle wakeups)
    dispatch_source_set_timer(_flushTimer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)delayNs),
                              DISPATCH_TIME_FOREVER,
                              4 * NSEC_PER_MSEC);
}

- (void)flushOnQueue {
    _timerArmed = NO;
    if (_pendingEvents.count == 0) {
        return;
    }
    NSArray<NSDictionary *> *batch = [_pendingEvents copy];
    [_pendingEvents removeAllObjects];
    [_pendingIndexByKey removeAllObjects];

    uint64_t dgen = _displayGeneration;
    uint64_t gaps = _seqGapCount;
    BOOL reconcile = _needsReconcile;
    _needsReconcile = NO;

    SpecularCoalescedEventBatchBlock handler = _batchHandler;
    if (handler) {
        dispatch_async(dispatch_get_main_queue(), ^{
            handler(batch, dgen, gaps, reconcile);
        });
    }
}

- (void)enqueueOnQueueKind:(NSString *)kind
                 targetKey:(NSString *)targetKey
               explicitSeq:(uint64_t)explicitSeq
                   payload:(NSDictionary *)payload {
    NSString *key = targetKey ?: @"";
    if ([_revokedKeys containsObject:@"*"] || (key.length > 0 && [_revokedKeys containsObject:key.lowercaseString])) {
        return;
    }
    NSString *bundleId = [payload[@"bundle_id"] isKindOfClass:[NSString class]] ? payload[@"bundle_id"] : @"";
    if (bundleId.length > 0 && [_revokedKeys containsObject:bundleId.lowercaseString]) {
        return;
    }

    uint64_t seq = (explicitSeq > 0) ? explicitSeq : _nextSeq++;
    if (seq > _expectedSeq) {
        _seqGapCount += (seq - _expectedSeq);
        _needsReconcile = YES;
        _expectedSeq = seq + 1;
    } else if (seq == _expectedSeq) {
        _expectedSeq = seq + 1;
    } else {
        _needsReconcile = YES;
    }
    if (seq >= _nextSeq) {
        _nextSeq = seq + 1;
    }

    NSMutableDictionary *ev = [NSMutableDictionary dictionaryWithDictionary:payload ?: @{}];
    ev[@"kind"] = kind ?: @"unknown";
    ev[@"target_key"] = key;
    ev[@"seq"] = @(seq);
    ev[@"ts_ms"] = @([self nowMs]);
    ev[@"display_gen"] = @(_displayGeneration);
    ev[@"dir_gen"] = @(_dirGeneration);

    NSString *coalesceKey = [NSString stringWithFormat:@"%@|%@", ev[@"kind"], key];
    NSNumber *existingIdx = _pendingIndexByKey[coalesceKey];
    if (existingIdx != nil) {
        NSUInteger idx = existingIdx.unsignedIntegerValue;
        if (idx < _pendingEvents.count) {
            uint64_t oldSeq = [_pendingEvents[idx][@"seq"] unsignedLongLongValue];
            if (seq >= oldSeq) {
                _pendingEvents[idx] = [ev copy];
            }
            [self armCoalesceTimerOnQueue];
            return;
        }
    }

    _pendingIndexByKey[coalesceKey] = @(_pendingEvents.count);
    [_pendingEvents addObject:[ev copy]];
    [self armCoalesceTimerOnQueue];
}

- (void)watchDirectoryOnQueue:(NSString *)dirPath {
    if (dirPath.length == 0) {
        return;
    }
    dispatch_source_t old = _vnodeSources[dirPath];
    if (old) {
        [_vnodeSources removeObjectForKey:dirPath];
        dispatch_source_cancel(old);
    }
    int fd = open(dirPath.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) {
        return;
    }
    unsigned long mask = DISPATCH_VNODE_WRITE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE;
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, mask, _queue);
    if (!src) {
        close(fd);
        return;
    }
    _vnodeSources[dirPath] = src;
    __weak SpecularContextEvents *weakSelf = self;
    NSString *dirCopy = [dirPath copy];
    dispatch_source_set_event_handler(src, ^{
        @autoreleasepool {
            SpecularContextEvents *strongSelf = weakSelf;
            if (!strongSelf) return;
            unsigned long flags = dispatch_source_get_data(src);
            BOOL rotated = (flags & (DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE)) != 0;
            if (rotated) {
                strongSelf->_dirGeneration += 1;
                strongSelf->_needsReconcile = YES;
                [strongSelf watchDirectoryOnQueue:dirCopy];
            }
            [strongSelf enqueueOnQueueKind:@"directory_changed"
                                 targetKey:dirCopy
                               explicitSeq:0
                                   payload:@{@"path": dirCopy, @"rotated": @(rotated)}];
        }
    });
    int closeFd = fd;
    dispatch_source_set_cancel_handler(src, ^{
        if (closeFd >= 0) close(closeFd);
    });
    dispatch_resume(src);
}

- (void)rebindAXObserverForPid:(pid_t)pid {
    if (!AXIsProcessTrusted() || pid <= 0 || pid == getpid()) {
        return;
    }
    if (_axObservedPid == pid && _axObserver != NULL) {
        return;
    }
    if (_axObserver != NULL) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(_axObserver), kCFRunLoopCommonModes);
        CFRelease(_axObserver);
        _axObserver = NULL;
    }
    AXObserverRef obs = NULL;
    if (AXObserverCreate(pid, SpecularAXObserverCB, &obs) != kAXErrorSuccess || !obs) {
        return;
    }
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    if (appEl) {
        AXObserverAddNotification(obs, appEl, kAXFocusedWindowChangedNotification, (__bridge void *)self);
        AXObserverAddNotification(obs, appEl, kAXTitleChangedNotification, (__bridge void *)self);
        CFRelease(appEl);
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), kCFRunLoopCommonModes);
    _axObserver = obs;
    _axObservedPid = pid;
}

- (void)handleAXNotification:(NSString *)notifName {
    dispatch_async(_queue, ^{
        [self enqueueOnQueueKind:@"window_focused"
                       targetKey:[NSString stringWithFormat:@"pid:%d", self->_axObservedPid]
                     explicitSeq:0
                         payload:@{@"ax_notification": notifName ?: @""}];
    });
}

- (void)registerWorkspaceObservers {
    NSNotificationCenter *nc = [[NSWorkspace sharedWorkspace] notificationCenter];
    __weak SpecularContextEvents *weakSelf = self;

    void (^addObs)(NSNotificationName, NSString *) = ^(NSNotificationName name, NSString *kind) {
        id tok = [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            SpecularContextEvents *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
            NSString *bid = app.bundleIdentifier ?: @"";
            NSString *title = app.localizedName ?: @"";
            pid_t pid = app ? app.processIdentifier : 0;
            if ([kind isEqualToString:@"app_activated"] && pid > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [strongSelf rebindAXObserverForPid:pid];
                });
            }
            dispatch_async(strongSelf->_queue, ^{
                [strongSelf enqueueOnQueueKind:kind
                                     targetKey:bid.length > 0 ? bid : kind
                                   explicitSeq:0
                                       payload:@{@"bundle_id": bid, @"label": title, @"pid": @(pid)}];
            });
        }];
        [_workspaceObservers addObject:tok];
    };

    addObs(NSWorkspaceDidActivateApplicationNotification, @"app_activated");
    addObs(NSWorkspaceActiveSpaceDidChangeNotification, @"active_space_changed");
    addObs(NSWorkspaceDidLaunchApplicationNotification, @"app_launched");
    addObs(NSWorkspaceDidTerminateApplicationNotification, @"app_terminated");
    addObs(NSWorkspaceWillSleepNotification, @"system_sleep");
    addObs(NSWorkspaceDidWakeNotification, @"system_wake");
}

- (void)handleDisplayReconfiguration {
    dispatch_async(_queue, ^{
        self->_displayGeneration += 1;
        self->_needsReconcile = YES;
        [self enqueueOnQueueKind:@"display_reconfigured"
                       targetKey:@"display"
                     explicitSeq:0
                         payload:@{@"display_gen": @(self->_displayGeneration)}];
    });
}

- (void)startWithDirectories:(NSArray<NSString *> *)dirs
                    windowMs:(uint64_t)windowMs
                     handler:(SpecularCoalescedEventBatchBlock)handler {
    [self stop];
    dispatch_sync(_queue, ^{
        self->_running = YES;
        self->_coalesceWindowMs = [self clampWindowMs:windowMs > 0 ? windowMs : kCoalesceDefaultMs];
        self->_batchHandler = [handler copy];
        [self->_watchedDirs removeAllObjects];
        if (dirs) {
            [self->_watchedDirs addObjectsFromArray:dirs];
        }
        for (NSString *d in self->_watchedDirs) {
            [self watchDirectoryOnQueue:d];
        }
    });

    [self registerWorkspaceObservers];
    if (!_displayCbRegistered) {
        CGDisplayRegisterReconfigurationCallback(SpecularDisplayReconfigCB, (__bridge void *)self);
        _displayCbRegistered = YES;
    }
    NSRunningApplication *front = [NSWorkspace sharedWorkspace].frontmostApplication;
    if (front) {
        [self rebindAXObserverForPid:front.processIdentifier];
    }
}

- (void)stop {
    if (_displayCbRegistered) {
        CGDisplayRemoveReconfigurationCallback(SpecularDisplayReconfigCB, (__bridge void *)self);
        _displayCbRegistered = NO;
    }
    NSNotificationCenter *nc = [[NSWorkspace sharedWorkspace] notificationCenter];
    for (id tok in _workspaceObservers) {
        [nc removeObserver:tok];
    }
    [_workspaceObservers removeAllObjects];

    if (_axObserver != NULL) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(_axObserver), kCFRunLoopCommonModes);
        CFRelease(_axObserver);
        _axObserver = NULL;
        _axObservedPid = 0;
    }

    dispatch_sync(_queue, ^{
        self->_running = NO;
        for (dispatch_source_t src in self->_vnodeSources.allValues) {
            dispatch_source_cancel(src);
        }
        [self->_vnodeSources removeAllObjects];
        if (self->_flushTimer) {
            dispatch_source_set_timer(self->_flushTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
            self->_timerArmed = NO;
        }
        [self->_pendingEvents removeAllObjects];
        [self->_pendingIndexByKey removeAllObjects];
    });
}

- (void)revokeSource:(NSString *)bundleOrKey {
    if (bundleOrKey.length == 0) return;
    NSString *low = bundleOrKey.lowercaseString;
    dispatch_async(_queue, ^{
        [self->_revokedKeys addObject:low];
        if ([low isEqualToString:@"*"]) {
            [self->_pendingEvents removeAllObjects];
            [self->_pendingIndexByKey removeAllObjects];
        } else {
            NSMutableArray<NSDictionary *> *keep = [NSMutableArray array];
            NSMutableDictionary<NSString *, NSNumber *> *newIdx = [NSMutableDictionary dictionary];
            for (NSDictionary *ev in self->_pendingEvents) {
                NSString *tk = [ev[@"target_key"] lowercaseString] ?: @"";
                NSString *bid = [ev[@"bundle_id"] lowercaseString] ?: @"";
                if ([tk isEqualToString:low] || [bid isEqualToString:low]) {
                    continue;
                }
                NSString *ck = [NSString stringWithFormat:@"%@|%@", ev[@"kind"] ?: @"", ev[@"target_key"] ?: @""];
                newIdx[ck] = @(keep.count);
                [keep addObject:ev];
            }
            self->_pendingEvents = keep;
            self->_pendingIndexByKey = newIdx;
        }
        self->_needsReconcile = YES;
    });
}

- (void)submitExternalEventKind:(NSString *)kind
                      targetKey:(NSString *)targetKey
                            seq:(uint64_t)seq
                        payload:(NSDictionary *)payload {
    dispatch_async(_queue, ^{
        [self enqueueOnQueueKind:kind targetKey:targetKey explicitSeq:seq payload:payload];
    });
}

- (void)flushNowForTesting {
    dispatch_sync(_queue, ^{
        [self flushOnQueue];
    });
}

- (NSUInteger)pendingCount {
    __block NSUInteger n = 0;
    dispatch_sync(_queue, ^{
        n = self->_pendingEvents.count;
    });
    return n;
}

- (BOOL)hasActivePollTimers {
    // Coalescing timer is strictly one-shot DISPATCH_TIME_FOREVER; zero periodic pollers exist.
    return NO;
}

@end

static void SpecularDisplayReconfigCB(CGDirectDisplayID display,
                                      CGDisplayChangeSummaryFlags flags,
                                      void *userInfo) {
    (void)display;
    if ((flags & kCGDisplayBeginConfigurationFlag) != 0) {
        return;
    }
    SpecularContextEvents *mgr = (__bridge SpecularContextEvents *)userInfo;
    [mgr handleDisplayReconfiguration];
}

static void SpecularAXObserverCB(AXObserverRef observer,
                                 AXUIElementRef element,
                                 CFStringRef notification,
                                 void *refcon) {
    (void)observer;
    (void)element;
    SpecularContextEvents *mgr = (__bridge SpecularContextEvents *)refcon;
    [mgr handleAXNotification:(__bridge NSString *)notification];
}

void SpecularStartContextEvents(NSArray<NSString *> *watchDirs,
                                uint64_t windowMs,
                                SpecularCoalescedEventBatchBlock handler) {
    [[SpecularContextEvents shared] startWithDirectories:watchDirs windowMs:windowMs handler:handler];
}

void SpecularStopContextEvents(void) {
    [[SpecularContextEvents shared] stop];
}

void SpecularRevokeContextSource(NSString *bundleOrKey) {
    [[SpecularContextEvents shared] revokeSource:bundleOrKey];
}
