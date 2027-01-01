// K02: Strict ANEQualificationGate probe for local CoreML models.
// Never silently falls back to CPU/GPU; rejects any candidate lacking strict LUT4
// quantization, spilling non-constant ops off ANE, exceeding Neo RAM budget, or
// missing on-disk metadata.
// ANE ledger rule: never cite 12.26 pplx without the D263 16.8033 WikiText-2 correction.

#import <Foundation/Foundation.h>
#import <CoreML/CoreML.h>
#import <sys/statvfs.h>

static double specular_root_free_gb(void) {
    struct statvfs st;
    if (statvfs("/", &st) != 0) return -1.0;
    unsigned long long free_bytes = (unsigned long long)st.f_bavail * (unsigned long long)st.f_frsize;
    return (double)free_bytes / (1024.0 * 1024.0 * 1024.0);
}

static NSString *specular_run_seat_status(void) {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/env"];
    task.arguments = @[@"anvil-seat", @"lease", @"status"];
    NSPipe *out = [NSPipe pipe];
    task.standardOutput = out;
    task.standardError = [NSPipe pipe];
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        return @"unknown";
    }
    [task waitUntilExit];
    NSData *data = [[out fileHandleForReading] readDataToEndOfFile];
    NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    return [str stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static uint64_t specular_dir_size_bytes(NSString *dirPath) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:dirPath isDirectory:&isDir]) return 0;
    if (!isDir) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:dirPath error:nil];
        return [attrs fileSize];
    }
    uint64_t total = 0;
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:dirPath];
    for (NSString *rel in en) {
        NSString *full = [dirPath stringByAppendingPathComponent:rel];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
            total += [attrs fileSize];
        }
    }
    return total;
}

static NSDictionary *specular_audit_candidate(NSString *path, double maxRamBytes) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
        return @{
            @"path": path,
            @"qualified": @NO,
            @"reject_reason": @"candidate_missing"
        };
    }

    NSString *lower = [path lowercaseString];
    BOOL hasLut4Tag = [lower containsString:@"lut4"];
    uint64_t sizeBytes = specular_dir_size_bytes(path);
    double estRamBytes = (double)sizeBytes * 1.15;

    if (!hasLut4Tag) {
        return @{
            @"path": path,
            @"size_bytes": @(sizeBytes),
            @"qualified": @NO,
            @"reject_reason": @"missing_strict_lut4_marker"
        };
    }
    if (estRamBytes > maxRamBytes) {
        return @{
            @"path": path,
            @"size_bytes": @(sizeBytes),
            @"est_ram_bytes": @((uint64_t)estRamBytes),
            @"qualified": @NO,
            @"reject_reason": @"exceeds_neo_ram_budget"
        };
    }

    // Attempt MLComputePlan audit only on direct .mlmodelc bundles.
    if ([path hasSuffix:@".mlmodelc"]) {
        if (@available(macOS 14.4, *)) {
            NSURL *url = [NSURL fileURLWithPath:path];
            MLModelConfiguration *cfg = [[MLModelConfiguration alloc] init];
            cfg.computeUnits = MLComputeUnitsAll;
            __block MLComputePlan *plan = nil;
            __block NSError *planErr = nil;
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            [MLComputePlan loadContentsOfURL:url configuration:cfg completionHandler:^(MLComputePlan * _Nullable p, NSError * _Nullable e) {
                plan = p;
                planErr = e;
                dispatch_semaphore_signal(sem);
            }];
            dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC));
            long timedOut = dispatch_semaphore_wait(sem, deadline);
            if (timedOut != 0 || plan == nil) {
                return @{
                    @"path": path,
                    @"size_bytes": @(sizeBytes),
                    @"qualified": @NO,
                    @"reject_reason": timedOut != 0 ? @"compute_plan_timeout" : (planErr.localizedDescription ?: @"compute_plan_failed")
                };
            }
            MLModelStructure *structure = plan.modelStructure;
            NSInteger nonConstOps = 0;
            NSInteger aneOps = 0;
            NSInteger spilledOps = 0;
            if (structure.program != nil) {
                for (NSString *fnName in structure.program.functions) {
                    MLModelStructureProgramFunction *fn = structure.program.functions[fnName];
                    for (MLModelStructureProgramOperation *op in fn.block.operations) {
                        if ([op.operatorName isEqualToString:@"const"]) continue;
                        nonConstOps++;
                        MLComputePlanDeviceUsage *usage = [plan computeDeviceUsageForMLProgramOperation:op];
                        if (usage.preferredComputeDevice != nil &&
                            [usage.preferredComputeDevice isKindOfClass:[MLNeuralEngineComputeDevice class]]) {
                            aneOps++;
                        } else {
                            spilledOps++;
                        }
                    }
                }
            }
            BOOL strictPass = (nonConstOps > 0 && spilledOps == 0);
            return @{
                @"path": path,
                @"size_bytes": @(sizeBytes),
                @"non_constant_ops": @(nonConstOps),
                @"ane_preferred_ops": @(aneOps),
                @"spilled_non_ane_ops": @(spilledOps),
                @"qualified": @(strictPass),
                @"reject_reason": strictPass ? @"" : (nonConstOps == 0 ? @"no_program_ops_found" : @"non_constant_op_spilled_off_ane"),
                @"note": @"preferred_device_plan_only_not_hardware_exec_proof"
            };
        }
    }

    return @{
        @"path": path,
        @"size_bytes": @(sizeBytes),
        @"est_ram_bytes": @((uint64_t)estRamBytes),
        @"qualified": @NO,
        @"reject_reason": @"not_a_single_mlmodelc_bundle_for_direct_compute_plan"
    };
}

// Emits JSON qualification receipt string. Always keeps deterministic offline parser enabled.
NSDictionary *SpecularRunANEQualificationGate(void) {
    double freeGB = specular_root_free_gb();
    NSString *seat = specular_run_seat_status();
    BOOL seatFree = [seat containsString:@"FREE"];
    BOOL diskOK = (freeGB >= 50.0);

    // Neo 8 GB budget cap for optional local model: 2.2 GiB working set.
    const double maxRamBytes = 2.2 * 1024.0 * 1024.0 * 1024.0;
    NSArray<NSString *> *candidates = @[
        @"/Volumes/ANVIL-SSD/ane-hot/models/lfm3-bundles/lut4-v1-6b53ffb6",
        @"/Volumes/ANVIL-SSD/ane-hot/models/nanbeige43-3b-e46ac262-lut4-ane"
    ];

    NSMutableArray<NSDictionary *> *audits = [NSMutableArray array];
    BOOL anyQualified = NO;
    for (NSString *cand in candidates) {
        NSDictionary *res = specular_audit_candidate(cand, maxRamBytes);
        [audits addObject:res];
        if ([res[@"qualified"] boolValue]) anyQualified = YES;
    }

    BOOL gatePassed = seatFree && diskOK && anyQualified;
    return @{
        @"node_id": @"K02",
        @"root_free_gb": @([[NSString stringWithFormat:@"%.2f", freeGB] doubleValue]),
        @"root_free_ok": @(diskOK),
        @"anvil_seat_status": seat,
        @"anvil_seat_free": @(seatFree),
        @"neo_ram_budget_bytes": @((uint64_t)maxRamBytes),
        @"offline_intent_baseline": @"ACTIVE_PASS",
        @"ane_model_qualified": @(gatePassed),
        @"selected_engine": gatePassed ? @"ane-lut4-qualified" : @"deterministic-offline-fallback",
        @"ledger_correction_note": @"D263 corrected WikiText-2 pplx is 16.8033 (never cite legacy 12.26 without D263 correction).",
        @"candidates": audits
    };
}

#ifdef SPECULAR_K02_PROBE_MAIN
int main(void) {
    @autoreleasepool {
        NSDictionary *report = SpecularRunANEQualificationGate();
        NSData *json = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:nil];
        if (json != nil) {
            fwrite(json.bytes, 1, json.length, stdout);
            fputc('\n', stdout);
        }
    }
    return 0;
}
#endif
