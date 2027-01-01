#import "worker_supervisor.h"

#import <Foundation/Foundation.h>

static NSString *SpecularExtensionsDir(NSString *dataDir) {
    NSString *base = dataDir.length > 0 ? dataDir : NSHomeDirectory();
    return [base stringByAppendingPathComponent:@"extensions"];
}

static NSString *SpecularRevokedFilePath(NSString *dataDir) {
    NSString *base = dataDir.length > 0 ? dataDir : NSHomeDirectory();
    return [base stringByAppendingPathComponent:@"extensions_revoked.json"];
}

static NSString *SpecularLegacyRevokedFilePath(NSString *dataDir) {
    return [SpecularExtensionsDir(dataDir) stringByAppendingPathComponent:@"revoked.json"];
}

static NSSet<NSString *> *SpecularLoadRevokedSet(NSString *dataDir) {
    NSMutableSet<NSString *> *out = [NSMutableSet set];
    for (NSString *path in @[SpecularRevokedFilePath(dataDir), SpecularLegacyRevokedFilePath(dataDir)]) {
        NSData *d = [NSData dataWithContentsOfFile:path];
        if (!d) continue;
        id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
        if ([obj isKindOfClass:[NSArray class]]) {
            [out addObjectsFromArray:(NSArray *)obj];
        }
    }
    return out;
}

static BOOL SpecularSaveRevokedSet(NSString *dataDir, NSSet<NSString *> *revoked) {
    NSString *base = dataDir.length > 0 ? dataDir : NSHomeDirectory();
    [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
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

BOOL SpecularExtEnable(NSString *dataDir, NSString *extId) {
    if (extId.length == 0) return NO;
    NSMutableSet<NSString *> *revoked = [SpecularLoadRevokedSet(dataDir) mutableCopy];
    [revoked removeObject:extId];
    // Clean legacy file too if present so re-enabling sticks across restarts.
    NSString *legacyPath = SpecularLegacyRevokedFilePath(dataDir);
    if ([[NSFileManager defaultManager] fileExistsAtPath:legacyPath]) {
        NSArray *sorted = [[revoked allObjects] sortedArrayUsingSelector:@selector(compare:)];
        NSData *ld = [NSJSONSerialization dataWithJSONObject:sorted options:0 error:nil];
        if (ld) [ld writeToFile:legacyPath options:NSDataWritingAtomic error:nil];
    }
    return SpecularSaveRevokedSet(dataDir, revoked);
}

NSArray<NSDictionary *> *SpecularExtListAll(NSString *dataDir, NSString *route) {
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

        BOOL sdkOk = ([sdk isKindOfClass:[NSNumber class]] && sdk.intValue == 1);
        BOOL isRevoked = [revoked containsObject:extId];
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
        [out addObject:@{
            @"id": extId,
            @"sdk_version": [sdk isKindOfClass:[NSNumber class]] ? sdk : @(0),
            @"sdk_ok": @(sdkOk),
            @"capabilities_ok": @(capsOk),
            @"revoked": @(isRevoked),
            @"enabled": @(sdkOk && capsOk && !isRevoked),
            @"route": route ?: @"cli",
            @"entrypoint": m[@"entrypoint"] ?: @"",
            @"dir": [extDir stringByAppendingPathComponent:name],
            @"actions": [m[@"actions"] isKindOfClass:[NSArray class]] ? m[@"actions"] : @[],
            @"timeout_ms": m[@"timeout_ms"] ?: @(10000)
        }];
    }
    return out;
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
        return @{@"ok": @NO, @"executed": @NO, @"error_code": @"extension_revoked", @"error": @"extension_revoked", @"route": route ?: @"cli"};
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
        return @{@"ok": @NO, @"executed": @NO, @"error_code": @"extension_not_found", @"error": @"extension_not_found", @"route": route ?: @"cli"};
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
            @"executed": @NO,
            @"error_code": res.errorReason ?: @"extension_failed",
            @"error": res.errorReason ?: @"extension_failed",
            @"exit_code": @(res.exitCode),
            @"timed_out": @(res.timedOut),
            @"route": route ?: @"cli"
        };
    }
    NSData *d = [res.stdoutString dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *parsed = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([parsed isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [parsed mutableCopy];
        if (!out[@"executed"]) out[@"executed"] = out[@"ok"] ?: @NO;
        return out;
    }
    return @{@"ok": @NO, @"executed": @NO, @"error_code": @"invalid_json_response", @"error": @"invalid_json_response", @"route": route ?: @"cli"};
}

static NSString *se_dict_to_json(NSDictionary *dict) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:dict ?: @{} options:0 error:nil];
    if (!d) return @"{\"ok\":false,\"executed\":false,\"error\":\"json_encode_failed\"}";
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

NSString *SpecularExtDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL *okOut) {
    NSData *ad = [argsJson dataUsingEncoding:NSUTF8StringEncoding];
    id parsed = ad ? [NSJSONSerialization JSONObjectWithData:ad options:0 error:nil] : nil;
    NSDictionary *args = [parsed isKindOfClass:[NSDictionary class]] ? (NSDictionary *)parsed : @{};
    NSString *dataDir = [args[@"data_dir"] isKindOfClass:[NSString class]] ? args[@"data_dir"] : @"";
    NSString *route = [args[@"route"] isKindOfClass:[NSString class]] ? args[@"route"] : @"cli";
    NSString *extId = [args[@"ext_id"] isKindOfClass:[NSString class]] ? args[@"ext_id"] : @"";
    NSString *actionId = [args[@"action_id"] isKindOfClass:[NSString class]] ? args[@"action_id"] : @"";
    NSString *payload = [args[@"payload"] isKindOfClass:[NSString class]] ? args[@"payload"] : @"{}";
    NSString *op = subOp ?: @"";

    if ([op isEqualToString:@"list"]) {
        NSArray<NSDictionary *> *all = SpecularExtListAll(dataDir, route);
        NSSet<NSString *> *revoked = SpecularLoadRevokedSet(dataDir);
        if (okOut) *okOut = YES;
        return se_dict_to_json(@{
            @"ok": @YES,
            @"executed": @YES,
            @"extensions_dir": SpecularExtensionsDir(dataDir),
            @"revoked_file": SpecularRevokedFilePath(dataDir),
            @"extensions": all,
            @"revoked_ids": [[revoked allObjects] sortedArrayUsingSelector:@selector(compare:)],
            @"sdk_version": @(1)
        });
    }
    if ([op isEqualToString:@"status"]) {
        NSArray<NSDictionary *> *all = SpecularExtListAll(dataDir, route);
        NSUInteger activeCount = 0;
        NSUInteger revokedCount = 0;
        for (NSDictionary *item in all) {
            if ([item[@"revoked"] boolValue]) revokedCount++;
            else if ([item[@"enabled"] boolValue]) activeCount++;
        }
        if (okOut) *okOut = YES;
        return se_dict_to_json(@{
            @"ok": @YES,
            @"executed": @YES,
            @"total": @(all.count),
            @"active": @(activeCount),
            @"revoked": @(revokedCount),
            @"revoked_file": SpecularRevokedFilePath(dataDir),
            @"extensions_dir": SpecularExtensionsDir(dataDir),
            @"sdk_version": @(1)
        });
    }
    if ([op isEqualToString:@"revoke"]) {
        BOOL ok = SpecularExtRevoke(dataDir, extId);
        if (okOut) *okOut = ok;
        return se_dict_to_json(@{
            @"ok": @(ok),
            @"executed": @(ok),
            @"ext_id": extId,
            @"revoked": @(ok),
            @"revoked_file": SpecularRevokedFilePath(dataDir),
            @"error": ok ? @"" : @"revoke_failed"
        });
    }
    if ([op isEqualToString:@"enable"]) {
        BOOL ok = SpecularExtEnable(dataDir, extId);
        if (okOut) *okOut = ok;
        return se_dict_to_json(@{
            @"ok": @(ok),
            @"executed": @(ok),
            @"ext_id": extId,
            @"enabled": @(ok),
            @"revoked_file": SpecularRevokedFilePath(dataDir),
            @"error": ok ? @"" : @"enable_failed"
        });
    }
    if ([op isEqualToString:@"run"]) {
        NSDictionary *res = SpecularExtRun(dataDir, route, extId, actionId, payload);
        BOOL ok = [res[@"ok"] boolValue];
        if (okOut) *okOut = ok;
        return se_dict_to_json(res);
    }

    if (okOut) *okOut = NO;
    return se_dict_to_json(@{
        @"ok": @NO,
        @"executed": @NO,
        @"error": @"unknown_ext_subcommand",
        @"sub": op
    });
}
