#import "worker_supervisor.h"

#import <Foundation/Foundation.h>

static NSString *SpecularExtensionsDir(NSString *dataDir) {
    NSString *base = dataDir.length > 0 ? dataDir : NSHomeDirectory();
    return [base stringByAppendingPathComponent:@"extensions"];
}

static NSString *SpecularRevokedFilePath(NSString *dataDir) {
    return [SpecularExtensionsDir(dataDir) stringByAppendingPathComponent:@"revoked.json"];
}

static NSSet<NSString *> *SpecularLoadRevokedSet(NSString *dataDir) {
    NSData *d = [NSData dataWithContentsOfFile:SpecularRevokedFilePath(dataDir)];
    if (!d) return [NSSet set];
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if ([obj isKindOfClass:[NSArray class]]) {
        return [NSSet setWithArray:(NSArray *)obj];
    }
    return [NSSet set];
}

static BOOL SpecularSaveRevokedSet(NSString *dataDir, NSSet<NSString *> *revoked) {
    NSString *dir = SpecularExtensionsDir(dataDir);
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *sorted = [[revoked allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSData *d = [NSJSONSerialization dataWithJSONObject:sorted options:0 error:nil];
    if (!d) return NO;
    return [d writeToFile:SpecularRevokedFilePath(dataDir) options:NSDataWritingAtomic error:nil];
}

static NSSet<NSString *> *SpecularAllowedCapabilities(void) {
    return [NSSet setWithArray:@[
        @"files.read",
        @"files.write",
        @"clipboard.read",
        @"clipboard.write",
        @"process.ui_notify",
        @"state.read_public",
        @"network.none"
    ]];
}

NSArray<NSDictionary *> *SpecularExtList(NSString *dataDir, NSString *route) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *extDir = SpecularExtensionsDir(dataDir);
    NSSet<NSString *> *revoked = SpecularLoadRevokedSet(dataDir);
    NSSet<NSString *> *allowedCaps = SpecularAllowedCapabilities();
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:extDir error:nil] ?: @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];

    for (NSString *name in entries) {
        NSString *mPath = [[extDir stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"manifest.json"];
        NSData *d = [NSData dataWithContentsOfFile:mPath];
        if (!d) continue;
        NSDictionary *m = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if (![m isKindOfClass:[NSDictionary class]]) continue;
        NSString *extId = m[@"id"];
        NSNumber *sdk = m[@"sdk_version"];
        if (![extId isKindOfClass:[NSString class]] || extId.length == 0) continue;
        if (![sdk isKindOfClass:[NSNumber class]] || sdk.intValue != 1) continue;
        if ([revoked containsObject:extId]) continue;

        BOOL capsOk = YES;
        NSArray *caps = m[@"capabilities"];
        if ([caps isKindOfClass:[NSArray class]]) {
            for (id c in caps) {
                if (![c isKindOfClass:[NSString class]] || ![allowedCaps containsObject:c]) {
                    capsOk = NO;
                    break;
                }
            }
        }
        if (!capsOk) continue;

        [out addObject:@{
            @"id": extId,
            @"sdk_version": sdk,
            @"route": route ?: @"cli",
            @"entrypoint": m[@"entrypoint"] ?: @"",
            @"dir": [extDir stringByAppendingPathComponent:name],
            @"actions": [m[@"actions"] isKindOfClass:[NSArray class]] ? m[@"actions"] : @[],
            @"timeout_ms": m[@"timeout_ms"] ?: @(10000)
        }];
    }
    return out;
}

BOOL SpecularExtRevoke(NSString *dataDir, NSString *extId) {
    if (extId.length == 0) return NO;
    NSMutableSet<NSString *> *revoked = [SpecularLoadRevokedSet(dataDir) mutableCopy];
    [revoked addObject:extId];
    return SpecularSaveRevokedSet(dataDir, revoked);
}

NSDictionary *SpecularExtRun(
    NSString *dataDir,
    NSString *route,
    NSString *extId,
    NSString *actionId,
    NSString *payloadJson
) {
    NSSet<NSString *> *revoked = SpecularLoadRevokedSet(dataDir);
    if ([revoked containsObject:extId]) {
        return @{@"ok": @NO, @"error_code": @"extension_revoked", @"route": route ?: @"cli"};
    }
    NSArray<NSDictionary *> *list = SpecularExtList(dataDir, route);
    NSDictionary *target = nil;
    for (NSDictionary *item in list) {
        if ([item[@"id"] isEqualToString:extId]) {
            target = item;
            break;
        }
    }
    if (!target) {
        return @{@"ok": @NO, @"error_code": @"extension_not_found", @"route": route ?: @"cli"};
    }
    NSString *epRel = target[@"entrypoint"] ?: @"";
    NSString *epPath = [target[@"dir"] stringByAppendingPathComponent:epRel];
    double timeoutSec = [target[@"timeout_ms"] doubleValue] / 1000.0;
    if (timeoutSec <= 0.0 || timeoutSec > 60.0) {
        timeoutSec = 10.0;
    }

    SpecularSupervisorOptions *opts = [[SpecularSupervisorOptions alloc] init];
    opts.timeoutSeconds = timeoutSec;
    opts.maxStdoutBytes = 1024U * 1024U;
    opts.maxStderrBytes = 256U * 1024U;
    opts.requireJsonOk = YES;

    NSArray<NSString *> *args = @[route ?: @"cli", actionId ?: @"", payloadJson ?: @"{}"];
    SpecularSupervisorResult *res = SpecularSupervisorRun(epPath, args, opts);
    if (!res.ok) {
        return @{
            @"ok": @NO,
            @"error_code": res.errorReason ?: @"extension_failed",
            @"exit_code": @(res.exitCode),
            @"timed_out": @(res.timedOut),
            @"route": route ?: @"cli"
        };
    }
    NSData *d = [res.stdoutString dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *parsed = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([parsed isKindOfClass:[NSDictionary class]]) {
        return parsed;
    }
    return @{@"ok": @NO, @"error_code": @"invalid_json_response", @"route": route ?: @"cli"};
}
