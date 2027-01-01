#ifndef SPECULAR_WORKER_POOL_H
#define SPECULAR_WORKER_POOL_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// XPC protocol exported by org.macbrains.specular.worker.xpc.
@protocol SpecularWorkerXPCProtocol
- (void)runOperation:(NSString *)op
                arg1:(NSString *)arg1
                arg2:(NSString *)arg2
                arg3:(NSString *)arg3
               reply:(void (^)(BOOL ok, NSString *jsonResult))reply;
@end

#ifdef __cplusplus
extern "C" {
#endif

// Run a repeatable Vision/PDF/Media op ("ocr", "cutout", "redact-spans",
// "redact-selective", "strip-metadata", "resize-1280", "ping", "shutdown")
// through the warm worker pool (stdio-pool-daemon via posix_spawn, or XPC if
// SpecularWorkerPoolSetUseXPCService(YES) is enabled).
NSString *SpecularWorkerPoolRunJSON(NSString *op,
                                    NSString * _Nullable arg1,
                                    NSString * _Nullable arg2,
                                    NSString * _Nullable arg3,
                                    BOOL * _Nullable okOut);

// Returns 1 if a warm worker process is currently alive, 0 otherwise.
NSUInteger SpecularWorkerPoolAliveCount(void);

// Immediately shuts down and reaps any live warm worker process.
void SpecularWorkerPoolEvictNow(void);

// Optional overrides for testing / standalone CLI binaries.
void SpecularWorkerPoolSetWorkerBinaryPath(NSString * _Nullable path);
void SpecularWorkerPoolSetIdleTTL(double seconds);
void SpecularWorkerPoolSetUseXPCService(BOOL useXPC);

// Benchmark cold Vision OCR vs 4 warm repeat OCR calls, then wait past the
// idle TTL and verify warm_workers_alive_after_ttl == 0.
NSString *SpecularWorkerPoolBenchJSON(NSString *scratchDir);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif // SPECULAR_WORKER_POOL_H
