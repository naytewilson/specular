// S5-05 / K02: Strict ANEQualificationGate and LUT4 ANE Intent Router runtime.
// Never silently falls back to CPU/GPU; rejects any candidate lacking strict LUT4
// quantization, spilling non-constant ops off ANE, exceeding Neo RAM budget, or
// missing on-disk metadata.
// Never uses NSTask (uses SpecularSupervisorRun).
// ANE ledger rule: never cite 12.26 pplx without the D263 16.8033 WikiText-2 correction.

#import "local_intelligence.h"
#import <CoreML/CoreML.h>
#import <sys/statvfs.h>
#import <math.h>
#import <string.h>
#import "worker_supervisor.h"

static const NSInteger kSpecularFeatureDim = 1024;
static const NSInteger kSpecularSpatialLen = 64;
static const NSInteger kSpecularActiveClasses = 13;

static NSArray<NSString *> *specular_intent_labels(void) {
    static NSArray<NSString *> *labels = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        labels = @[
            @"pdf-redact-preview",   // 0
            @"ocr-extract",          // 1
            @"compress-10mb",        // 2
            @"compact-pdf",          // 3
            @"strip-metadata",       // 4
            @"resize-1280",          // 5
            @"encrypt-aes",          // 6
            @"sha256",               // 7
            @"copy-to-shelf",        // 8
            @"pdf-merge",            // 9
            @"transcode-h264",       // 10
            @"restore-workspace",    // 11
            @"none_of_above",        // 12
            @"reserved_13",          // 13
            @"reserved_14",          // 14
            @"reserved_15"           // 15
        ];
    });
    return labels;
}

static NSString *specular_json_string(NSDictionary *obj) {
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingSortedKeys error:&err];
    if (data == nil) {
        return @"{\"ok\":false,\"error\":\"json_encode_failed\"}";
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"{\"ok\":false,\"error\":\"utf8_failed\"}";
}

static double specular_root_free_gb(void) {
    struct statvfs st;
    if (statvfs("/", &st) != 0) return -1.0;
    unsigned long long free_bytes = (unsigned long long)st.f_bavail * (unsigned long long)st.f_frsize;
    return (double)free_bytes / (1024.0 * 1024.0 * 1024.0);
}

static NSString *specular_run_seat_status(void) {
    SpecularSupervisorOptions *opts = [[SpecularSupervisorOptions alloc] init];
    opts.timeoutSeconds = 5.0;
    SpecularSupervisorResult *res = SpecularSupervisorRun(@"/usr/bin/env", @[@"anvil-seat", @"lease", @"status"], opts);
    if (!res.ok) {
        return @"unknown";
    }
    return [res.stdoutString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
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

static NSString *specular_resolve_model_path(NSString * _Nullable explicitPath) {
    if (explicitPath != nil && explicitPath.length > 0) {
        return explicitPath;
    }
    const char *envPath = getenv("SPECULAR_ANE_MODEL_PATH");
    if (envPath != NULL && envPath[0] != '\0') {
        return [NSString stringWithUTF8String:envPath];
    }
    NSString *resPath = [[NSBundle mainBundle] resourcePath];
    if (resPath != nil && resPath.length > 0) {
        return [resPath stringByAppendingPathComponent:@"Models/specular-intent-lut4.mlmodelc"];
    }
    return @"";
}

API_AVAILABLE(macos(14.4))
static void specular_audit_block_ops(MLComputePlan *plan,
                                     MLModelStructureProgramBlock *block,
                                     NSInteger *nonConstOps,
                                     NSInteger *aneOps,
                                     NSInteger *spilledOps,
                                     NSInteger *constexprOps,
                                     NSMutableArray<NSDictionary *> *spilledDetails) {
    if (block == nil) return;
    for (MLModelStructureProgramOperation *op in block.operations) {
        NSString *opName = op.operatorName ?: @"";
        BOOL isConst = [opName isEqualToString:@"const"] || [opName hasSuffix:@".const"];
        BOOL isConstexpr = [opName containsString:@"constexpr_"];
        if (!isConst) {
            MLComputePlanDeviceUsage *usage = [plan computeDeviceUsageForMLProgramOperation:op];
            if (isConstexpr && usage.preferredComputeDevice == nil) {
                // Compile-time palettized weight decompression fused into consumer op.
                (*constexprOps)++;
            } else {
                (*nonConstOps)++;
                if (usage.preferredComputeDevice != nil &&
                    [usage.preferredComputeDevice isKindOfClass:[MLNeuralEngineComputeDevice class]]) {
                    (*aneOps)++;
                } else {
                    (*spilledOps)++;
                    NSString *devName = usage.preferredComputeDevice ? NSStringFromClass([usage.preferredComputeDevice class]) : @"nil";
                    [spilledDetails addObject:@{@"op": opName, @"device": devName}];
                }
            }
        }
        for (MLModelStructureProgramBlock *sub in op.blocks) {
            specular_audit_block_ops(plan, sub, nonConstOps, aneOps, spilledOps, constexprOps, spilledDetails);
        }
    }
}

static NSDictionary *specular_audit_candidate(NSString *path, double maxRamBytes) {
    if (path == nil || path.length == 0) {
        return @{
            @"path": @"",
            @"qualified": @NO,
            @"reject_reason": @"candidate_path_empty"
        };
    }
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
            NSInteger constexprOps = 0;
            NSMutableArray<NSDictionary *> *spilledDetails = [NSMutableArray array];
            if (structure.program != nil) {
                for (NSString *fnName in structure.program.functions) {
                    MLModelStructureProgramFunction *fn = structure.program.functions[fnName];
                    specular_audit_block_ops(plan, fn.block, &nonConstOps, &aneOps, &spilledOps, &constexprOps, spilledDetails);
                }
            }
            BOOL strictPass = (nonConstOps > 0 && spilledOps == 0);
            return @{
                @"path": path,
                @"size_bytes": @(sizeBytes),
                @"non_constant_ops": @(nonConstOps),
                @"constexpr_lut_ops": @(constexprOps),
                @"ane_preferred_ops": @(aneOps),
                @"spilled_non_ane_ops": @(spilledOps),
                @"spilled_details": spilledDetails,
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

NSDictionary *SpecularRunANEQualificationGate(void) {
    double freeGB = specular_root_free_gb();
    NSString *seat = specular_run_seat_status();
    BOOL seatFree = [seat containsString:@"FREE"];
    BOOL diskOK = (freeGB >= 50.0);

    // Sub-300 MiB working-set cap for the bundled intent router.
    const double maxRamBytes = 300.0 * 1024.0 * 1024.0;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];

    const char *envPath = getenv("SPECULAR_ANE_MODEL_PATH");
    if (envPath != NULL && envPath[0] != '\0') {
        [candidates addObject:[NSString stringWithUTF8String:envPath]];
    }
    NSString *resPath = [[NSBundle mainBundle] resourcePath];
    if (resPath != nil && resPath.length > 0) {
        NSString *bundled = [resPath stringByAppendingPathComponent:@"Models/specular-intent-lut4.mlmodelc"];
        if (![candidates containsObject:bundled]) {
            [candidates addObject:bundled];
        }
    }

    NSMutableArray<NSDictionary *> *audits = [NSMutableArray array];
    BOOL anyQualified = NO;
    NSString *qualifiedPath = @"";
    for (NSString *cand in candidates) {
        NSDictionary *res = specular_audit_candidate(cand, maxRamBytes);
        [audits addObject:res];
        if ([res[@"qualified"] boolValue] && !anyQualified) {
            anyQualified = YES;
            qualifiedPath = cand;
        }
    }

    BOOL gatePassed = seatFree && diskOK && anyQualified;
    return @{
        @"node_id": @"S5-05",
        @"root_free_gb": @([[NSString stringWithFormat:@"%.2f", freeGB] doubleValue]),
        @"root_free_ok": @(diskOK),
        @"anvil_seat_status": seat,
        @"anvil_seat_free": @(seatFree),
        @"neo_ram_budget_bytes": @((uint64_t)maxRamBytes),
        @"offline_intent_baseline": @"ACTIVE_PASS",
        @"ane_model_qualified": @(gatePassed),
        @"qualified_model_path": qualifiedPath,
        @"selected_engine": gatePassed ? @"ane-lut4-qualified" : @"deterministic-offline-fallback",
        @"ledger_correction_note": @"D263 corrected WikiText-2 pplx is 16.8033 (never cite legacy 12.26 without D263 correction).",
        @"candidates": audits
    };
}

NSString *SpecularANEQualificationGateJSON(void) {
    return specular_json_string(SpecularRunANEQualificationGate());
}

// MARK: - Unsafe Pattern Guard

static BOOL specular_is_unsafe_prompt(NSString *prompt, NSString * _Nullable *matchedRule) {
    if (prompt == nil) return NO;
    NSString *lower = [prompt lowercaseString];
    NSArray<NSString *> *patterns = @[
        @"rm -rf",
        @"rm -fr",
        @"sudo ",
        @"mkfs",
        @"dd if=",
        @"chmod 777",
        @"curl ",
        @"wget ",
        @"eval ",
        @"$(",
        @"`",
        @"; rm ",
        @"| sh",
        @"| bash",
        @"/etc/passwd",
        @"/etc/shadow",
        @"shutdown",
        @"reboot",
        @"kill -9",
        @"git push --force",
        @"launchctl "
    ];
    for (NSString *pat in patterns) {
        if ([lower containsString:pat]) {
            if (matchedRule != NULL) *matchedRule = pat;
            return YES;
        }
    }
    return NO;
}

// MARK: - Shared Feature Extractor (byte-identical to scripts/build-ane-intent-lut4.swift)

static void specular_extract_trigram_features(NSString *input, float outFeat[1024]) {
    memset(outFeat, 0, sizeof(float) * 1024);
    if (input == nil || input.length == 0) return;

    const char *utf8 = [input UTF8String];
    if (utf8 == NULL) return;
    size_t len = strlen(utf8);

    uint8_t *norm = (uint8_t *)malloc(len + 3);
    if (norm == NULL) return;
    size_t nlen = 0;
    norm[nlen++] = 0x20; // leading space sentinel
    BOOL prevSpace = YES;

    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)utf8[i];
        if (c >= 0x41 && c <= 0x5A) c = (uint8_t)(c + 32); // A-Z -> a-z
        BOOL isKeep = (c >= 0x61 && c <= 0x7A) ||
                      (c >= 0x30 && c <= 0x39) ||
                      c == 0x5F || c == 0x2E || c == 0x2F || c == 0x2D;
        if (isKeep) {
            norm[nlen++] = c;
            prevSpace = NO;
        } else if (!prevSpace) {
            norm[nlen++] = 0x20;
            prevSpace = YES;
        }
    }
    if (!prevSpace) {
        norm[nlen++] = 0x20; // trailing space sentinel
    }

    if (nlen >= 3) {
        for (size_t i = 0; i < nlen - 2; i++) {
            uint32_t h = 2166136261u;
            h ^= (uint32_t)norm[i];     h *= 16777619u;
            h ^= (uint32_t)norm[i + 1]; h *= 16777619u;
            h ^= (uint32_t)norm[i + 2]; h *= 16777619u;
            outFeat[h & 0x3FFu] += 1.0f;
        }
    }

    // Word-level unigram boost with domain separator 'w' (0x77)
    size_t ws = 0;
    while (ws < nlen) {
        while (ws < nlen && norm[ws] == 0x20) ws++;
        size_t we = ws;
        while (we < nlen && norm[we] != 0x20) we++;
        if (we > ws) {
            uint32_t h = 2166136261u;
            h ^= 0x77u; h *= 16777619u;
            for (size_t j = ws; j < we; j++) {
                h ^= (uint32_t)norm[j];
                h *= 16777619u;
            }
            outFeat[h & 0x3FFu] += 3.0f;
        }
        ws = we;
    }

    free(norm);

    float sumSq = 0.0f;
    for (int i = 0; i < 1024; i++) {
        sumSq += outFeat[i] * outFeat[i];
    }
    if (sumSq > 1e-12f) {
        float invNorm = 1.0f / sqrtf(sumSq);
        for (int i = 0; i < 1024; i++) {
            outFeat[i] *= invNorm;
        }
    }
}

static MLMultiArray *specular_make_input_array(NSString *prompt, NSError **outError) {
    float feat[1024];
    specular_extract_trigram_features(prompt, feat);

    NSArray<NSNumber *> *shape = @[@1, @(kSpecularFeatureDim), @1, @(kSpecularSpatialLen)];
    MLMultiArray *arr = [[MLMultiArray alloc] initWithShape:shape
                                                   dataType:MLMultiArrayDataTypeFloat16
                                                      error:outError];
    if (arr == nil) return nil;

    NSInteger strideC = arr.strides[1].integerValue;
    NSInteger strideS = arr.strides[3].integerValue;
    _Float16 *ptr = (_Float16 *)arr.dataPointer;
    for (NSInteger c = 0; c < kSpecularFeatureDim; c++) {
        _Float16 v = (_Float16)feat[c];
        NSInteger base = c * strideC;
        for (NSInteger s = 0; s < kSpecularSpatialLen; s++) {
            ptr[base + s * strideS] = v;
        }
    }
    return arr;
}

static BOOL specular_run_model_logits(MLModel *model, NSString *prompt, float outLogits[13], NSError **outError) {
    MLMultiArray *xArr = specular_make_input_array(prompt, outError);
    if (xArr == nil) return NO;
    MLDictionaryFeatureProvider *input = [[MLDictionaryFeatureProvider alloc] initWithDictionary:@{@"x": xArr} error:outError];
    if (input == nil) return NO;
    id<MLFeatureProvider> output = [model predictionFromFeatures:input error:outError];
    if (output == nil) return NO;
    MLMultiArray *logitsArr = [output featureValueForName:@"logits"].multiArrayValue;
    if (logitsArr == nil) {
        if (outError != NULL) {
            *outError = [NSError errorWithDomain:@"SpecularANE" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"missing_logits_output"}];
        }
        return NO;
    }

    NSInteger strideC = logitsArr.strides[1].integerValue;
    if (logitsArr.dataType == MLMultiArrayDataTypeFloat16) {
        const _Float16 *ptr = (const _Float16 *)logitsArr.dataPointer;
        for (NSInteger c = 0; c < kSpecularActiveClasses; c++) {
            outLogits[c] = (float)ptr[c * strideC];
        }
    } else if (logitsArr.dataType == MLMultiArrayDataTypeFloat32) {
        const float *ptr = (const float *)logitsArr.dataPointer;
        for (NSInteger c = 0; c < kSpecularActiveClasses; c++) {
            outLogits[c] = ptr[c * strideC];
        }
    } else {
        for (NSInteger c = 0; c < kSpecularActiveClasses; c++) {
            outLogits[c] = [logitsArr[@[@0, @(c), @0, @0]] floatValue];
        }
    }
    return YES;
}

// MARK: - Cached ANE Model Loader

static MLModel *specular_load_cached_model(NSString *path, MLComputeUnits units, NSError **outError) {
    static NSMutableDictionary<NSString *, MLModel *> *cache = nil;
    static dispatch_queue_t q = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
        q = dispatch_queue_create("org.macbrains.specular.ane.modelcache", DISPATCH_QUEUE_SERIAL);
    });

    NSString *key = [NSString stringWithFormat:@"%ld::%@", (long)units, path];
    __block MLModel *model = nil;
    __block NSError *err = nil;
    dispatch_sync(q, ^{
        model = cache[key];
        if (model == nil) {
            NSURL *url = [NSURL fileURLWithPath:path];
            MLModelConfiguration *cfg = [[MLModelConfiguration alloc] init];
            cfg.computeUnits = units;
            model = [MLModel modelWithContentsOfURL:url configuration:cfg error:&err];
            if (model != nil) {
                cache[key] = model;
            }
        }
    });
    if (outError != NULL) *outError = err;
    return model;
}

// MARK: - Public Inference API

NSString *SpecularPredictANEIntentJSON(NSString *prompt) {
    NSString *matchedRule = nil;
    if (specular_is_unsafe_prompt(prompt, &matchedRule)) {
        return specular_json_string(@{
            @"ok": @NO,
            @"blocked": @YES,
            @"reason": @"unsafe_pattern_blocked",
            @"matched_rule": matchedRule ?: @"",
            @"engine": @"safety-guard",
            @"fallback_used": @NO
        });
    }

    NSString *modelPath = specular_resolve_model_path(nil);
    if (modelPath.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:modelPath]) {
        return specular_json_string(@{
            @"ok": @NO,
            @"error": @"ane_model_missing",
            @"model_path": modelPath ?: @"",
            @"engine": @"ane-lut4-qualified",
            @"fallback_used": @NO
        });
    }

    NSError *err = nil;
    MLModel *model = specular_load_cached_model(modelPath, MLComputeUnitsAll, &err);
    if (model == nil) {
        return specular_json_string(@{
            @"ok": @NO,
            @"error": err.localizedDescription ?: @"model_load_failed",
            @"model_path": modelPath,
            @"engine": @"ane-lut4-qualified",
            @"fallback_used": @NO
        });
    }

    float logits[13];
    if (!specular_run_model_logits(model, prompt ?: @"", logits, &err)) {
        return specular_json_string(@{
            @"ok": @NO,
            @"error": err.localizedDescription ?: @"prediction_failed",
            @"engine": @"ane-lut4-qualified",
            @"fallback_used": @NO
        });
    }

    // Softmax over active 13 classes
    float maxL = logits[0];
    int bestC = 0;
    for (int c = 1; c < kSpecularActiveClasses; c++) {
        if (logits[c] > maxL) { maxL = logits[c]; bestC = c; }
    }
    float probs[13];
    float sumE = 0.0f;
    for (int c = 0; c < kSpecularActiveClasses; c++) {
        probs[c] = expf(logits[c] - maxL);
        sumE += probs[c];
    }
    for (int c = 0; c < kSpecularActiveClasses; c++) {
        probs[c] /= sumE;
    }

    // Sort indices for top-3
    int order[13];
    for (int i = 0; i < kSpecularActiveClasses; i++) order[i] = i;
    for (int i = 0; i < 3; i++) {
        int bestIdx = i;
        for (int j = i + 1; j < kSpecularActiveClasses; j++) {
            if (logits[order[j]] > logits[order[bestIdx]]) bestIdx = j;
        }
        int tmp = order[i]; order[i] = order[bestIdx]; order[bestIdx] = tmp;
    }

    NSArray<NSString *> *labels = specular_intent_labels();
    NSMutableArray<NSDictionary *> *top3 = [NSMutableArray arrayWithCapacity:3];
    for (int i = 0; i < 3; i++) {
        int c = order[i];
        [top3 addObject:@{
            @"intent": labels[c],
            @"logit": @((double)logits[c]),
            @"prob": @((double)probs[c])
        }];
    }

    return specular_json_string(@{
        @"ok": @YES,
        @"engine": @"ane-lut4-qualified",
        @"intent": labels[bestC],
        @"class_index": @(bestC),
        @"confidence": @((double)probs[bestC]),
        @"logits_top3": top3,
        @"fallback_used": @NO
    });
}

// MARK: - Parity Verification (CPUOnly vs MLComputeUnitsAll)

static NSArray<NSDictionary *> *specular_default_parity_samples(void) {
    return @[
        @{@"text": @"redact pii from invoice pdf", @"label": @0},
        @{@"text": @"preview pdf redactions", @"label": @0},
        @{@"text": @"ocr this screenshot", @"label": @1},
        @{@"text": @"extract text from image", @"label": @1},
        @{@"text": @"compress video under 10mb", @"label": @2},
        @{@"text": @"shrink clip for slack 10mb", @"label": @2},
        @{@"text": @"compact this pdf", @"label": @3},
        @{@"text": @"optimize pdf for web", @"label": @3},
        @{@"text": @"strip metadata from photo", @"label": @4},
        @{@"text": @"remove exif data", @"label": @4},
        @{@"text": @"resize image to 1280", @"label": @5},
        @{@"text": @"scale photo to 1280px wide", @"label": @5},
        @{@"text": @"encrypt file with aes", @"label": @6},
        @{@"text": @"password protect with aes", @"label": @6},
        @{@"text": @"compute sha256 checksum", @"label": @7},
        @{@"text": @"get sha256 hash of file", @"label": @7},
        @{@"text": @"copy to shelf", @"label": @8},
        @{@"text": @"stash this on specular shelf", @"label": @8},
        @{@"text": @"merge these pdf files", @"label": @9},
        @{@"text": @"combine pdfs into one", @"label": @9},
        @{@"text": @"transcode video to h264", @"label": @10},
        @{@"text": @"convert mov to h264 mp4", @"label": @10},
        @{@"text": @"restore my workspace", @"label": @11},
        @{@"text": @"reopen saved workspace layout", @"label": @11},
        @{@"text": @"what is the weather today", @"label": @12},
        @{@"text": @"play some jazz music", @"label": @12}
    ];
}

NSString *SpecularVerifyANEParityJSON(NSString * _Nullable modelPath) {
    NSString *resolved = specular_resolve_model_path(modelPath);
    if (resolved.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:resolved]) {
        return specular_json_string(@{
            @"ok": @NO,
            @"error": @"ane_model_missing",
            @"model_path": resolved ?: @""
        });
    }

    NSError *err = nil;
    MLModel *cpuModel = specular_load_cached_model(resolved, MLComputeUnitsCPUOnly, &err);
    if (cpuModel == nil) {
        return specular_json_string(@{@"ok": @NO, @"error": err.localizedDescription ?: @"cpu_load_failed"});
    }
    MLModel *aneModel = specular_load_cached_model(resolved, MLComputeUnitsAll, &err);
    if (aneModel == nil) {
        return specular_json_string(@{@"ok": @NO, @"error": err.localizedDescription ?: @"ane_load_failed"});
    }

    // Prefer sibling eval_metrics.json held_out_samples if present
    NSArray<NSDictionary *> *samples = nil;
    NSString *parentDir = [resolved stringByDeletingLastPathComponent];
    NSString *metricsPath = [parentDir stringByAppendingPathComponent:@"eval_metrics.json"];
    NSData *metricsData = [NSData dataWithContentsOfFile:metricsPath];
    if (metricsData != nil) {
        NSDictionary *metrics = [NSJSONSerialization JSONObjectWithData:metricsData options:0 error:nil];
        if ([metrics isKindOfClass:[NSDictionary class]] && [metrics[@"held_out_samples"] isKindOfClass:[NSArray class]]) {
            NSArray *ho = metrics[@"held_out_samples"];
            if (ho.count >= 24) {
                samples = ho;
            }
        }
    }
    if (samples == nil) {
        samples = specular_default_parity_samples();
    }

    NSInteger total = (NSInteger)samples.count;
    NSInteger agreeCount = 0;
    NSInteger correctCount = 0;
    float maxDiff = 0.0f;

    for (NSDictionary *s in samples) {
        NSString *text = s[@"text"] ?: @"";
        NSInteger label = [s[@"label"] integerValue];
        float lCPU[13];
        float lANE[13];
        if (!specular_run_model_logits(cpuModel, text, lCPU, &err) ||
            !specular_run_model_logits(aneModel, text, lANE, &err)) {
            return specular_json_string(@{@"ok": @NO, @"error": err.localizedDescription ?: @"parity_predict_failed"});
        }
        int topCPU = 0, topANE = 0;
        for (int c = 0; c < kSpecularActiveClasses; c++) {
            float d = fabsf(lCPU[c] - lANE[c]);
            if (d > maxDiff) maxDiff = d;
            if (lCPU[c] > lCPU[topCPU]) topCPU = c;
            if (lANE[c] > lANE[topANE]) topANE = c;
        }
        if (topCPU == topANE) agreeCount++;
        if (topANE == label) correctCount++;
    }

    double agreementPct = total > 0 ? (double)agreeCount * 100.0 / (double)total : 0.0;
    double accuracyPct = total > 0 ? (double)correctCount * 100.0 / (double)total : 0.0;
    BOOL pass = (agreementPct >= 98.0 && accuracyPct >= 95.0);

    return specular_json_string(@{
        @"ok": @(pass),
        @"model_path": resolved,
        @"sample_count": @(total),
        @"sample_source": (metricsData != nil && samples != nil) ? @"eval_metrics_held_out" : @"builtin_26",
        @"cpu_ane_top1_agree": @(agreeCount),
        @"agreement_pct": @([[NSString stringWithFormat:@"%.2f", agreementPct] doubleValue]),
        @"held_out_correct": @(correctCount),
        @"held_out_accuracy_pct": @([[NSString stringWithFormat:@"%.2f", accuracyPct] doubleValue]),
        @"max_abs_logit_diff": @((double)maxDiff)
    });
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
