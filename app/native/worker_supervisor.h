#ifndef SPECULAR_WORKER_SUPERVISOR_H
#define SPECULAR_WORKER_SUPERVISOR_H

#import <Foundation/Foundation.h>
#include <stdint.h>
#include <sys/types.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SpecularSupervisorProgressBlock)(NSString *stream, uint64_t totalBytes);

@interface SpecularSupervisorCancelToken : NSObject
- (void)cancel;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
@end

@interface SpecularSupervisorOptions : NSObject
@property (nonatomic, assign) NSTimeInterval timeoutSeconds;      // default 30.0
@property (nonatomic, assign) size_t maxStdoutBytes;              // default 1 MiB
@property (nonatomic, assign) size_t maxStderrBytes;              // default 1 MiB
@property (nonatomic, assign) BOOL requireJsonOk;                 // default NO
@property (nonatomic, strong, nullable) SpecularSupervisorCancelToken *cancelToken;
@property (nonatomic, copy, nullable) SpecularSupervisorProgressBlock progressBlock;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, NSString *> *environmentOverrides;
@end

@interface SpecularSupervisorResult : NSObject
@property (nonatomic, assign) BOOL ok;
@property (nonatomic, assign) int exitCode;
@property (nonatomic, assign) int signalNumber;
@property (nonatomic, assign) BOOL timedOut;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, assign) BOOL stdoutTruncated;
@property (nonatomic, assign) BOOL stderrTruncated;
@property (nonatomic, assign) BOOL jsonValid;
@property (nonatomic, assign) BOOL jsonOk;
@property (nonatomic, assign) uint64_t stdoutTotalBytes;
@property (nonatomic, assign) uint64_t stderrTotalBytes;
@property (nonatomic, assign) uint64_t wallMs;
@property (nonatomic, assign) uint64_t spawnMs;
@property (nonatomic, assign) uint64_t peakFootprintBytes;
@property (nonatomic, assign) uint64_t peakSimultaneousBytes;
@property (nonatomic, assign) pid_t childPid;
@property (nonatomic, copy) NSString *stdoutString;
@property (nonatomic, copy) NSString *stderrString;
@property (nonatomic, copy) NSString *errorReason;
@end

SpecularSupervisorResult *SpecularSupervisorRun(
    NSString *executablePath,
    NSArray<NSString *> *arguments,
    SpecularSupervisorOptions * _Nullable options
);

NSString *SpecularSupervisorRunCLI(
    NSString *executablePath,
    NSArray<NSString *> *arguments,
    NSTimeInterval timeoutSeconds,
    int * _Nullable outExitCode,
    NSString * _Nullable * _Nullable outError
);

NS_ASSUME_NONNULL_END

#endif
