#import "forge_docs_native.h"
#import "worker_supervisor.h"

#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import <CoreGraphics/CoreGraphics.h>
#import <PDFKit/PDFKit.h>
#import <Vision/Vision.h>

static NSString *sdn_unique_path_if_needed(NSString *path, BOOL overwrite, BOOL *collidedOut) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (overwrite || ![fm fileExistsAtPath:path]) {
        if (collidedOut) *collidedOut = NO;
        return path;
    }
    if (collidedOut) *collidedOut = YES;
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSString *base = [[path lastPathComponent] stringByDeletingPathExtension];
    NSString *ext = [path pathExtension];
    for (int i = 2; i < 1000; i++) {
        NSString *name = ext.length > 0
            ? [NSString stringWithFormat:@"%@-%d.%@", base, i, ext]
            : [NSString stringWithFormat:@"%@-%d", base, i];
        NSString *cand = [dir stringByAppendingPathComponent:name];
        if (![fm fileExistsAtPath:cand]) return cand;
    }
    return nil;
}

NSDictionary *SpecularDocsMergePDFs(NSArray<NSString *> *inPaths,
                                    NSString *outPath,
                                    BOOL overwrite) {
    if (!inPaths || inPaths.count == 0) {
        return @{ @"ok": @(NO), @"error": @"no_input_pdfs" };
    }
    BOOL collided = NO;
    NSString *finalOut = sdn_unique_path_if_needed(outPath, overwrite, &collided);
    if (!finalOut) {
        return @{ @"ok": @(NO), @"error": @"output_collision_exhausted" };
    }

    PDFDocument *merged = [[PDFDocument alloc] init];
    NSInteger outPageCount = 0;
    for (NSString *p in inPaths) {
        NSURL *url = [NSURL fileURLWithPath:p];
        PDFDocument *doc = [[PDFDocument alloc] initWithURL:url];
        if (!doc || doc.pageCount == 0) {
            return @{ @"ok": @(NO), @"error": @"invalid_pdf_input", @"path": p ?: @"" };
        }
        for (NSUInteger i = 0; i < doc.pageCount; i++) {
            PDFPage *page = [doc pageAtIndex:i];
            if (page) {
                [merged insertPage:page atIndex:(NSUInteger)outPageCount];
                outPageCount++;
            }
        }
    }

    NSString *tmp = [NSString stringWithFormat:@"%@.tmp.%d.pdf", finalOut, getpid()];
    if (![merged writeToFile:tmp]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return @{ @"ok": @(NO), @"error": @"pdf_write_failed" };
    }
    if (overwrite) [[NSFileManager defaultManager] removeItemAtPath:finalOut error:nil];
    if (![[NSFileManager defaultManager] moveItemAtPath:tmp toPath:finalOut error:nil]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return @{ @"ok": @(NO), @"error": @"atomic_move_failed" };
    }

    // Re-open to independently verify page count.
    PDFDocument *check = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:finalOut]];
    if (!check || (NSInteger)check.pageCount != outPageCount) {
        return @{ @"ok": @(NO), @"error": @"post_write_verify_failed" };
    }
    return @{
        @"ok": @(YES),
        @"op": @"pdf-merge",
        @"output": finalOut,
        @"pages": @(outPageCount),
        @"input_files": @(inPaths.count),
        @"collision_renamed": @(collided)
    };
}

NSDictionary *SpecularDocsSplitPDF(NSString *inPath,
                                   NSString *outPath,
                                   NSInteger startPage,
                                   NSInteger endPage,
                                   BOOL overwrite) {
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:inPath]];
    if (!doc || doc.pageCount == 0) {
        return @{ @"ok": @(NO), @"error": @"invalid_pdf_input" };
    }
    if (startPage < 1 || endPage < startPage || endPage > (NSInteger)doc.pageCount) {
        return @{
            @"ok": @(NO),
            @"error": @"page_range_out_of_bounds",
            @"page_count": @(doc.pageCount)
        };
    }
    BOOL collided = NO;
    NSString *finalOut = sdn_unique_path_if_needed(outPath, overwrite, &collided);
    if (!finalOut) return @{ @"ok": @(NO), @"error": @"output_collision_exhausted" };

    PDFDocument *sub = [[PDFDocument alloc] init];
    NSInteger written = 0;
    for (NSInteger p = startPage; p <= endPage; p++) {
        PDFPage *page = [doc pageAtIndex:(NSUInteger)(p - 1)];
        if (page) {
            [sub insertPage:page atIndex:(NSUInteger)written];
            written++;
        }
    }
    NSString *tmp = [NSString stringWithFormat:@"%@.tmp.%d.pdf", finalOut, getpid()];
    if (![sub writeToFile:tmp]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return @{ @"ok": @(NO), @"error": @"pdf_write_failed" };
    }
    if (overwrite) [[NSFileManager defaultManager] removeItemAtPath:finalOut error:nil];
    if (![[NSFileManager defaultManager] moveItemAtPath:tmp toPath:finalOut error:nil]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return @{ @"ok": @(NO), @"error": @"atomic_move_failed" };
    }
    PDFDocument *check = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:finalOut]];
    if (!check || (NSInteger)check.pageCount != written) {
        return @{ @"ok": @(NO), @"error": @"post_write_verify_failed" };
    }
    return @{
        @"ok": @(YES),
        @"op": @"pdf-split",
        @"output": finalOut,
        @"pages": @(written),
        @"start_page": @(startPage),
        @"end_page": @(endPage),
        @"collision_renamed": @(collided)
    };
}

NSDictionary *SpecularDocsOCRPDFToJSON(NSString *inPath, NSInteger maxPages) {
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:inPath]];
    if (!doc || doc.pageCount == 0) {
        return @{ @"ok": @(NO), @"error": @"invalid_pdf_input" };
    }
    NSInteger limit = (maxPages > 0 && maxPages < (NSInteger)doc.pageCount) ? maxPages : (NSInteger)doc.pageCount;
    NSMutableArray *pagesOut = [NSMutableArray array];
    NSMutableString *allText = [NSMutableString string];

    for (NSInteger i = 0; i < limit; i++) {
        PDFPage *page = [doc pageAtIndex:(NSUInteger)i];
        CGRect bounds = [page boundsForBox:kPDFDisplayBoxMediaBox];
        CGFloat scale = 2.0;
        size_t w = (size_t)fmax(16.0, ceil(bounds.size.width * scale));
        size_t h = (size_t)fmax(16.0, ceil(bounds.size.height * scale));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (!ctx) continue;
        CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
        CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
        CGContextScaleCTM(ctx, scale, scale);
        CGContextTranslateCTM(ctx, -bounds.origin.x, -bounds.origin.y);
        [page drawWithBox:kPDFDisplayBoxMediaBox toContext:ctx];
        CGImageRef img = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        if (!img) continue;

        __block NSMutableString *pageText = [NSMutableString string];
        VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:
                                       ^(VNRequest *request, NSError *error) {
            if (error) return;
            for (VNRecognizedTextObservation *obs in request.results) {
                VNRecognizedText *top = [obs topCandidates:1].firstObject;
                if (top.string.length > 0) {
                    if (pageText.length > 0) [pageText appendString:@"\n"];
                    [pageText appendString:top.string];
                }
            }
        }];
        req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
        NSError *ocrErr = nil;
        [handler performRequests:@[req] error:&ocrErr];
        CGImageRelease(img);

        if (allText.length > 0 && pageText.length > 0) [allText appendString:@"\n\n"];
        [allText appendString:pageText];
        [pagesOut addObject:@{ @"page": @(i + 1), @"text": pageText }];
    }

    return @{
        @"ok": @(YES),
        @"op": @"pdf-ocr",
        @"page_count": @(limit),
        @"text": allText,
        @"pages": pagesOut
    };
}

NSDictionary *SpecularDocsAnnotatePDF(NSString *inPath,
                                      NSString *outPath,
                                      NSInteger pageIndex1,
                                      NSString *kind,
                                      NSString *text,
                                      CGRect rect,
                                      BOOL overwrite) {
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:inPath]];
    if (!doc || doc.pageCount == 0) return @{ @"ok": @(NO), @"error": @"invalid_pdf_input" };
    if (pageIndex1 < 1 || pageIndex1 > (NSInteger)doc.pageCount) {
        return @{ @"ok": @(NO), @"error": @"page_out_of_bounds" };
    }
    BOOL collided = NO;
    NSString *finalOut = sdn_unique_path_if_needed(outPath, overwrite, &collided);
    if (!finalOut) return @{ @"ok": @(NO), @"error": @"output_collision_exhausted" };

    PDFPage *page = [doc pageAtIndex:(NSUInteger)(pageIndex1 - 1)];
    PDFAnnotationSubtype subtype = [[kind lowercaseString] isEqualToString:@"highlight"]
        ? PDFAnnotationSubtypeHighlight : PDFAnnotationSubtypeText;
    PDFAnnotation *ann = [[PDFAnnotation alloc] initWithBounds:rect forType:subtype withProperties:nil];
    if (subtype == PDFAnnotationSubtypeHighlight) {
        ann.color = [NSColor colorWithCalibratedRed:1.0 green:0.92 blue:0.25 alpha:0.55];
    } else {
        ann.color = [NSColor colorWithCalibratedRed:0.25 green:0.65 blue:1.0 alpha:1.0];
        ann.contents = text ?: @"";
    }
    [page addAnnotation:ann];

    NSString *tmp = [NSString stringWithFormat:@"%@.tmp.%d.pdf", finalOut, getpid()];
    if (![doc writeToFile:tmp]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return @{ @"ok": @(NO), @"error": @"pdf_write_failed" };
    }
    if (overwrite) [[NSFileManager defaultManager] removeItemAtPath:finalOut error:nil];
    if (![[NSFileManager defaultManager] moveItemAtPath:tmp toPath:finalOut error:nil]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return @{ @"ok": @(NO), @"error": @"atomic_move_failed" };
    }

    PDFDocument *check = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:finalOut]];
    PDFPage *cp = check ? [check pageAtIndex:(NSUInteger)(pageIndex1 - 1)] : nil;
    NSUInteger annCount = cp ? cp.annotations.count : 0;
    return @{
        @"ok": @(annCount > 0),
        @"op": @"pdf-annotate",
        @"output": finalOut,
        @"page": @(pageIndex1),
        @"kind": kind ?: @"note",
        @"annotations_on_page": @(annCount),
        @"collision_renamed": @(collided)
    };
}

static NSString *sdn_hex(const unsigned char *buf, size_t len) {
    NSMutableString *s = [NSMutableString stringWithCapacity:len * 2];
    for (size_t i = 0; i < len; i++) {
        [s appendFormat:@"%02x", buf[i]];
    }
    return s;
}

NSDictionary *SpecularDocsChecksumFile(NSString *inPath) {
    NSData *data = [NSData dataWithContentsOfFile:inPath options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return @{ @"ok": @(NO), @"error": @"file_not_found" };
    unsigned char d256[CC_SHA256_DIGEST_LENGTH];
    unsigned char d512[CC_SHA512_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, d256);
    CC_SHA512(data.bytes, (CC_LONG)data.length, d512);
    return @{
        @"ok": @(YES),
        @"op": @"checksum",
        @"bytes": @(data.length),
        @"sha256": sdn_hex(d256, CC_SHA256_DIGEST_LENGTH),
        @"sha512": sdn_hex(d512, CC_SHA512_DIGEST_LENGTH)
    };
}

BOOL SpecularDocsPathsCollideUnicode(NSString *a, NSString *b) {
    if (!a || !b) return NO;
    return [[a precomposedStringWithCanonicalMapping]
            isEqualToString:[b precomposedStringWithCanonicalMapping]];
}

static NSString *sdn_dict_to_json(NSDictionary *dict) {
    if (!dict) return @"{\"ok\":false,\"executed\":false,\"error\":\"null_result\"}";
    NSData *d = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!d) return @"{\"ok\":false,\"executed\":false,\"error\":\"json_encode_failed\"}";
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static NSDictionary *sdn_parse_args(NSString *argsJson) {
    if (!argsJson || argsJson.length == 0) return @{};
    NSData *d = [argsJson dataUsingEncoding:NSUTF8StringEncoding];
    if (!d) return @{};
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : @{};
}

NSString *SpecularDocsDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL *okOut) {
    NSString *op = subOp ?: @"";
    NSDictionary *args = sdn_parse_args(argsJson);
    NSDictionary *res = nil;

    if ([op isEqualToString:@"pdf-merge"]) {
        NSArray *inputs = [args[@"inputs"] isKindOfClass:[NSArray class]] ? args[@"inputs"] : @[];
        NSString *outPath = [args[@"output"] isKindOfClass:[NSString class]] ? args[@"output"] : @"";
        BOOL overwrite = args[@"overwrite"] ? [args[@"overwrite"] boolValue] : NO;
        res = SpecularDocsMergePDFs(inputs, outPath, overwrite);
    } else if ([op isEqualToString:@"pdf-split"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        NSString *outPath = [args[@"output"] isKindOfClass:[NSString class]] ? args[@"output"] : @"";
        NSInteger startP = args[@"start_page"] ? [args[@"start_page"] integerValue] : 1;
        NSInteger endP = args[@"end_page"] ? [args[@"end_page"] integerValue] : startP;
        BOOL overwrite = args[@"overwrite"] ? [args[@"overwrite"] boolValue] : NO;
        res = SpecularDocsSplitPDF(inPath, outPath, startP, endP, overwrite);
    } else if ([op isEqualToString:@"pdf-annotate"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        NSString *outPath = [args[@"output"] isKindOfClass:[NSString class]] ? args[@"output"] : @"";
        NSInteger page = args[@"page"] ? [args[@"page"] integerValue] : 1;
        NSString *kind = [args[@"kind"] isKindOfClass:[NSString class]] ? args[@"kind"] : @"note";
        NSString *text = [args[@"text"] isKindOfClass:[NSString class]] ? args[@"text"] : @"";
        BOOL overwrite = args[@"overwrite"] ? [args[@"overwrite"] boolValue] : NO;
        CGRect rect = CGRectMake(
            args[@"x"] ? [args[@"x"] doubleValue] : 72.0,
            args[@"y"] ? [args[@"y"] doubleValue] : 720.0,
            args[@"w"] ? [args[@"w"] doubleValue] : 220.0,
            args[@"h"] ? [args[@"h"] doubleValue] : 36.0
        );
        res = SpecularDocsAnnotatePDF(inPath, outPath, page, kind, text, rect, overwrite);
    } else if ([op isEqualToString:@"pdf-ocr"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        NSInteger maxPages = args[@"max_pages"] ? [args[@"max_pages"] integerValue] : 0;
        res = SpecularDocsOCRPDFToJSON(inPath, maxPages);
    } else if ([op isEqualToString:@"redact-spans"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        NSString *json = SpecularDocsRedactSpansJSON(inPath);
        BOOL ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
        if (okOut) *okOut = ok;
        return json;
    } else if ([op isEqualToString:@"redact-selective"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        NSString *outPath = [args[@"output"] isKindOfClass:[NSString class]] ? args[@"output"] : @"";
        NSString *onlyCSV = [args[@"only_spans"] isKindOfClass:[NSString class]] ? args[@"only_spans"] : nil;
        NSString *exclCSV = [args[@"exclude_spans"] isKindOfClass:[NSString class]] ? args[@"exclude_spans"] : nil;
        NSString *json = SpecularDocsRedactSelectiveJSON(inPath, outPath, onlyCSV, exclCSV);
        BOOL ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
        if (okOut) *okOut = ok;
        return json;
    } else if ([op isEqualToString:@"checksum"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        res = SpecularDocsChecksumFile(inPath);
    } else if ([op isEqualToString:@"zip-extract"] || [op isEqualToString:@"tar-extract"]) {
        NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
        NSString *destDir = [args[@"output"] isKindOfClass:[NSString class]] ? args[@"output"] : @"";
        if (inPath.length == 0 || destDir.length == 0) {
            if (okOut) *okOut = NO;
            return sdn_dict_to_json(@{@"ok": @NO, @"executed": @NO, @"error": @"missing_input_or_output"});
        }
        [[NSFileManager defaultManager] createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];
        SpecularSupervisorOptions *opts = [[SpecularSupervisorOptions alloc] init];
        opts.timeoutSeconds = 30.0;
        opts.maxStdoutBytes = 512U * 1024U;
        opts.maxStderrBytes = 256U * 1024U;
        opts.requireJsonOk = NO;
        SpecularSupervisorResult *sr = nil;
        if ([op isEqualToString:@"zip-extract"]) {
            sr = SpecularSupervisorRun(@"/usr/bin/unzip", @[@"-o", @"-q", inPath, @"-d", destDir], opts);
        } else {
            sr = SpecularSupervisorRun(@"/usr/bin/tar", @[@"-xf", inPath, @"-C", destDir], opts);
        }
        res = @{
            @"ok": @(sr.ok),
            @"op": op,
            @"output": destDir,
            @"exit_code": @(sr.exitCode),
            @"error": sr.ok ? @"" : (sr.errorReason ?: sr.stderrString ?: @"extract_failed")
        };
    } else {
        if (okOut) *okOut = NO;
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"error": @"unknown_docs_subcommand",
            @"sub": op
        });
    }

    NSMutableDictionary *out = [res mutableCopy];
    BOOL ok = [out[@"ok"] boolValue];
    out[@"executed"] = @(ok);
    out[@"descriptor_only"] = @(NO);
    if (okOut) *okOut = ok;
    return sdn_dict_to_json(out);
}

// =============================================================================
// Selective PDF Redaction (S5-03): PDFKit + 300-DPI Vision OCR span detection,
// opaque black-box rasterization, and post-burn 300-DPI OCR verification.
// =============================================================================

@interface SDNRedactionSpan : NSObject
@property (nonatomic, assign) NSInteger spanId;
@property (nonatomic, assign) NSInteger page;          // 1-indexed
@property (nonatomic, assign) CGRect pdfRect;          // PDF page points (bottom-left origin)
@property (nonatomic, assign) CGRect normTopLeftRect;  // normalized [0..1] (top-left origin)
@property (nonatomic, copy) NSString *category;
@property (nonatomic, copy) NSString *redactedPreview;
@property (nonatomic, copy) NSString *rawSecret;       // in-memory only; never serialized
@property (nonatomic, assign) BOOL selected;
@end

@implementation SDNRedactionSpan
@end

static NSString *sdn_mask_secret(NSString *raw, NSString *category) {
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0) return @"***";

    if ([category isEqualToString:@"email"]) {
        NSRange at = [s rangeOfString:@"@"];
        if (at.location != NSNotFound && at.location > 0) {
            NSString *lead = [s substringToIndex:1];
            NSString *domain = [s substringFromIndex:at.location + 1];
            NSRange dot = [domain rangeOfString:@"." options:NSBackwardsSearch];
            NSString *tld = (dot.location != NSNotFound) ? [domain substringFromIndex:dot.location] : @"";
            return [NSString stringWithFormat:@"%@***@***%@", lead, tld];
        }
    } else if ([category isEqualToString:@"ssn"]) {
        if (s.length >= 4) {
            return [NSString stringWithFormat:@"***-**-%@", [s substringFromIndex:s.length - 4]];
        }
        return @"***-**-****";
    } else if ([category isEqualToString:@"card"]) {
        if (s.length >= 4) {
            return [NSString stringWithFormat:@"****-****-****-%@", [s substringFromIndex:s.length - 4]];
        }
        return @"****-****";
    } else if ([category isEqualToString:@"phone"]) {
        if (s.length >= 4) {
            return [NSString stringWithFormat:@"***-***-%@", [s substringFromIndex:s.length - 4]];
        }
        return @"***-***-****";
    } else if ([category isEqualToString:@"ipv4"]) {
        NSArray<NSString *> *parts = [s componentsSeparatedByString:@"."];
        if (parts.count == 4) {
            return [NSString stringWithFormat:@"%@.***.***.%@", parts[0], parts[3]];
        }
    } else if ([category isEqualToString:@"api_key"]) {
        NSUInteger keepLead = MIN((NSUInteger)3, s.length);
        NSUInteger keepTail = (s.length > 6) ? 2 : 0;
        NSString *lead = [s substringToIndex:keepLead];
        NSString *tail = (keepTail > 0) ? [s substringFromIndex:s.length - keepTail] : @"";
        return [NSString stringWithFormat:@"%@***%@", lead, tail];
    } else if ([category isEqualToString:@"coord"]) {
        return @"[coord ***]";
    }

    if (s.length <= 3) return @"***";
    NSString *lead = [s substringToIndex:1];
    NSString *tail = [s substringFromIndex:s.length - 1];
    return [NSString stringWithFormat:@"%@***%@", lead, tail];
}

static NSString *sdn_normalize_for_match(NSString *s) {
    if (!s) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:s.length];
    NSString *lower = [s lowercaseString];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (NSUInteger i = 0; i < lower.length; i++) {
        unichar c = [lower characterAtIndex:i];
        if (![ws characterIsMember:c]) {
            [out appendFormat:@"%C", c];
        }
    }
    return out;
}

static BOOL sdn_rects_overlap_iou(CGRect a, CGRect b, CGFloat iouThreshold) {
    CGRect inter = CGRectIntersection(a, b);
    if (CGRectIsNull(inter) || inter.size.width <= 0 || inter.size.height <= 0) {
        return NO;
    }
    CGFloat interArea = inter.size.width * inter.size.height;
    CGFloat areaA = a.size.width * a.size.height;
    CGFloat areaB = b.size.width * b.size.height;
    CGFloat unionArea = areaA + areaB - interArea;
    if (unionArea <= 0.0) return NO;
    return (interArea / unionArea) >= iouThreshold;
}

static NSArray<NSDictionary *> *sdn_pii_patterns(void) {
    static NSArray<NSDictionary *> *patterns = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSArray<NSString *> *> *specs = @[
            @[ @"email",   @"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}" ],
            @[ @"api_key", @"\\b(?:sk|pk|ghp|gho|AKIA|xoxb|xoxp|AIza)[A-Za-z0-9_-]{8,}\\b" ],
            @[ @"ssn",     @"\\b\\d{3}-\\d{2}-\\d{4}\\b" ],
            @[ @"card",    @"\\b(?:\\d{4}[ -]?){3}\\d{4}\\b" ],
            @[ @"ipv4",    @"\\b(?:(?:25[0-5]|2[0-4]\\d|1?\\d\\d?)\\.){3}(?:25[0-5]|2[0-4]\\d|1?\\d\\d?)\\b" ],
            @[ @"phone",   @"\\b(?:\\+?1[-.\\s]?)?\\(?\\d{3}\\)?[-.\\s]\\d{3}[-.\\s]\\d{4}\\b" ],
            @[ @"coord",   @"[-+]?\\d{1,3}\\.\\d{3,}[,\\s]+[-+]?\\d{1,3}\\.\\d{3,}" ]
        ];
        NSMutableArray<NSDictionary *> *compiled = [NSMutableArray array];
        for (NSArray<NSString *> *sp in specs) {
            NSError *err = nil;
            NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:sp[1] options:0 error:&err];
            if (rx && !err) {
                [compiled addObject:@{ @"category": sp[0], @"regex": rx }];
            }
        }
        patterns = [compiled copy];
    });
    return patterns;
}

static BOOL sdn_span_is_valid_match(NSString *category, NSString *match) {
    if ([category isEqualToString:@"card"]) {
        NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
        NSInteger digitCount = 0;
        for (NSUInteger i = 0; i < match.length; i++) {
            if ([digits characterIsMember:[match characterAtIndex:i]]) digitCount++;
        }
        return (digitCount >= 13 && digitCount <= 16);
    }
    return (match.length > 0);
}

static CGImageRef sdn_render_pdf_page_300dpi(PDFPage *page, CGFloat *outScale, CGRect *outBounds) {
    CGRect bounds = [page boundsForBox:kPDFDisplayBoxMediaBox];
    CGFloat targetScale = 300.0 / 72.0;
    CGFloat maxDim = 3600.0;
    if (bounds.size.width * targetScale > maxDim) {
        targetScale = maxDim / fmax(1.0, bounds.size.width);
    }
    if (bounds.size.height * targetScale > maxDim) {
        targetScale = fmin(targetScale, maxDim / fmax(1.0, bounds.size.height));
    }
    size_t w = (size_t)fmax(16.0, ceil(bounds.size.width * targetScale));
    size_t h = (size_t)fmax(16.0, ceil(bounds.size.height * targetScale));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    CGContextScaleCTM(ctx, targetScale, targetScale);
    CGContextTranslateCTM(ctx, -bounds.origin.x, -bounds.origin.y);
    [page drawWithBox:kPDFDisplayBoxMediaBox toContext:ctx];

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (outScale) *outScale = targetScale;
    if (outBounds) *outBounds = bounds;
    return img;
}

static void sdn_add_or_dedup_span(NSMutableArray<SDNRedactionSpan *> *list,
                                  NSInteger pageNum,
                                  CGRect pdfRect,
                                  CGRect pageBounds,
                                  NSString *category,
                                  NSString *rawMatch) {
    if (pdfRect.size.width <= 0.5 || pdfRect.size.height <= 0.5) return;
    NSString *normNew = sdn_normalize_for_match(rawMatch);

    for (SDNRedactionSpan *existing in list) {
        if (existing.page != pageNum) continue;
        NSString *normEx = sdn_normalize_for_match(existing.rawSecret);
        if (sdn_rects_overlap_iou(existing.pdfRect, pdfRect, 0.25) ||
            ([existing.category isEqualToString:category] &&
             [normEx isEqualToString:normNew] &&
             CGRectIntersectsRect(CGRectInset(existing.pdfRect, -4.0, -4.0), pdfRect))) {
            // Merge union box so the black box reliably covers both PDFKit and OCR bounds.
            CGRect u = CGRectUnion(existing.pdfRect, pdfRect);
            existing.pdfRect = u;
            CGFloat pw = fmax(1.0, pageBounds.size.width);
            CGFloat ph = fmax(1.0, pageBounds.size.height);
            CGFloat nx = (u.origin.x - pageBounds.origin.x) / pw;
            CGFloat nyBottom = (u.origin.y - pageBounds.origin.y) / ph;
            CGFloat nw = u.size.width / pw;
            CGFloat nh = u.size.height / ph;
            existing.normTopLeftRect = CGRectMake(nx, fmax(0.0, 1.0 - (nyBottom + nh)), nw, nh);
            return;
        }
    }

    SDNRedactionSpan *sp = [[SDNRedactionSpan alloc] init];
    sp.spanId = (NSInteger)list.count;
    sp.page = pageNum;
    sp.pdfRect = pdfRect;
    CGFloat pw = fmax(1.0, pageBounds.size.width);
    CGFloat ph = fmax(1.0, pageBounds.size.height);
    CGFloat nx = (pdfRect.origin.x - pageBounds.origin.x) / pw;
    CGFloat nyBottom = (pdfRect.origin.y - pageBounds.origin.y) / ph;
    CGFloat nw = pdfRect.size.width / pw;
    CGFloat nh = pdfRect.size.height / ph;
    sp.normTopLeftRect = CGRectMake(nx, fmax(0.0, 1.0 - (nyBottom + nh)), nw, nh);
    sp.category = category;
    sp.rawSecret = rawMatch;
    sp.redactedPreview = sdn_mask_secret(rawMatch, category);
    sp.selected = YES;
    [list addObject:sp];
}

static NSArray<SDNRedactionSpan *> *sdn_detect_spans_in_doc(PDFDocument *doc) {
    NSMutableArray<SDNRedactionSpan *> *spans = [NSMutableArray array];
    NSArray<NSDictionary *> *patterns = sdn_pii_patterns();

    for (NSUInteger i = 0; i < doc.pageCount; i++) {
        PDFPage *page = [doc pageAtIndex:i];
        if (!page) continue;
        NSInteger pageNum = (NSInteger)i + 1;
        CGRect pageBounds = [page boundsForBox:kPDFDisplayBoxMediaBox];

        // 1. PDFKit exact text selection pass.
        NSString *pageText = page.string ?: @"";
        if (pageText.length > 0) {
            NSRange fullRange = NSMakeRange(0, pageText.length);
            for (NSDictionary *p in patterns) {
                NSString *cat = p[@"category"];
                NSRegularExpression *rx = p[@"regex"];
                NSArray<NSTextCheckingResult *> *matches = [rx matchesInString:pageText options:0 range:fullRange];
                for (NSTextCheckingResult *m in matches) {
                    NSString *raw = [pageText substringWithRange:m.range];
                    if (!sdn_span_is_valid_match(cat, raw)) continue;
                    PDFSelection *sel = [page selectionForRange:m.range];
                    if (sel) {
                        CGRect r = [sel boundsForPage:page];
                        if (r.size.width > 0.5 && r.size.height > 0.5) {
                            sdn_add_or_dedup_span(spans, pageNum, r, pageBounds, cat, raw);
                        }
                    }
                }
            }
        }

        // 2. 300-DPI Vision OCR fallback/merge pass (catches scanned/flattened/image text).
        CGFloat scale = 1.0;
        CGImageRef img = sdn_render_pdf_page_300dpi(page, &scale, &pageBounds);
        if (img) {
            VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:nil];
            req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            req.usesLanguageCorrection = NO;
            VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
            NSError *ocrErr = nil;
            [handler performRequests:@[req] error:&ocrErr];
            if (!ocrErr) {
                for (VNRecognizedTextObservation *obs in req.results) {
                    VNRecognizedText *top = [obs topCandidates:1].firstObject;
                    NSString *line = top.string;
                    if (!line || line.length == 0) continue;
                    NSRange lr = NSMakeRange(0, line.length);
                    for (NSDictionary *p in patterns) {
                        NSString *cat = p[@"category"];
                        NSRegularExpression *rx = p[@"regex"];
                        NSArray<NSTextCheckingResult *> *matches = [rx matchesInString:line options:0 range:lr];
                        for (NSTextCheckingResult *m in matches) {
                            NSString *raw = [line substringWithRange:m.range];
                            if (!sdn_span_is_valid_match(cat, raw)) continue;
                            NSError *boxErr = nil;
                            VNRectangleObservation *box = [top boundingBoxForRange:m.range error:&boxErr];
                            CGRect nb = (box && !boxErr) ? box.boundingBox : obs.boundingBox;
                            CGRect pdfRect = CGRectMake(
                                pageBounds.origin.x + nb.origin.x * pageBounds.size.width,
                                pageBounds.origin.y + nb.origin.y * pageBounds.size.height,
                                nb.size.width * pageBounds.size.width,
                                nb.size.height * pageBounds.size.height
                            );
                            sdn_add_or_dedup_span(spans, pageNum, pdfRect, pageBounds, cat, raw);
                        }
                    }
                }
            }
            CGImageRelease(img);
        }
    }

    // Re-index stably by page then top-to-bottom.
    [spans sortUsingComparator:^NSComparisonResult(SDNRedactionSpan *a, SDNRedactionSpan *b) {
        if (a.page != b.page) return a.page < b.page ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(a.normTopLeftRect.origin.y - b.normTopLeftRect.origin.y) > 0.01) {
            return a.normTopLeftRect.origin.y < b.normTopLeftRect.origin.y ? NSOrderedAscending : NSOrderedDescending;
        }
        return a.normTopLeftRect.origin.x < b.normTopLeftRect.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (NSUInteger i = 0; i < spans.count; i++) {
        spans[i].spanId = (NSInteger)i;
    }
    return spans;
}

static NSArray<NSDictionary *> *sdn_serialize_spans(NSArray<SDNRedactionSpan *> *spans) {
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray arrayWithCapacity:spans.count];
    for (SDNRedactionSpan *sp in spans) {
        [arr addObject:@{
            @"span_id": @(sp.spanId),
            @"page": @(sp.page),
            @"x": @(round(sp.pdfRect.origin.x * 100.0) / 100.0),
            @"y": @(round(sp.pdfRect.origin.y * 100.0) / 100.0),
            @"w": @(round(sp.pdfRect.size.width * 100.0) / 100.0),
            @"h": @(round(sp.pdfRect.size.height * 100.0) / 100.0),
            @"nx": @(round(sp.normTopLeftRect.origin.x * 10000.0) / 10000.0),
            @"ny": @(round(sp.normTopLeftRect.origin.y * 10000.0) / 10000.0),
            @"nw": @(round(sp.normTopLeftRect.size.width * 10000.0) / 10000.0),
            @"nh": @(round(sp.normTopLeftRect.size.height * 10000.0) / 10000.0),
            @"category": sp.category ?: @"unknown",
            @"redacted_preview": sp.redactedPreview ?: @"***",
            @"selected": @(sp.selected)
        }];
    }
    return arr;
}

static NSSet<NSNumber *> *sdn_parse_id_csv(NSString *csv) {
    if (!csv || csv.length == 0) return nil;
    NSMutableSet<NSNumber *> *set = [NSMutableSet set];
    NSArray<NSString *> *parts = [csv componentsSeparatedByString:@","];
    for (NSString *raw in parts) {
        NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length == 0) continue;
        NSScanner *sc = [NSScanner scannerWithString:t];
        NSInteger val = -1;
        if ([sc scanInteger:&val] && [sc isAtEnd] && val >= 0) {
            [set addObject:@(val)];
        }
    }
    return set;
}

static PDFDocument *sdn_open_pdf_checked(NSString *path, NSString **errOut) {
    if (!path || path.length == 0) {
        if (errOut) *errOut = @"missing_input_path";
        return nil;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        if (errOut) *errOut = @"file_not_found";
        return nil;
    }
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:path]];
    if (!doc) {
        if (errOut) *errOut = @"corrupt_or_unreadable_pdf";
        return nil;
    }
    if (doc.isLocked) {
        if (errOut) *errOut = @"pdf_is_locked";
        return nil;
    }
    if (doc.pageCount == 0) {
        if (errOut) *errOut = @"empty_pdf";
        return nil;
    }
    return doc;
}

NSString *SpecularDocsRedactSpansJSON(NSString *inPath) {
    NSString *err = nil;
    PDFDocument *doc = sdn_open_pdf_checked(inPath, &err);
    if (!doc) {
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"redact-spans",
            @"path": inPath ?: @"",
            @"error": err ?: @"invalid_pdf_input"
        });
    }
    NSArray<SDNRedactionSpan *> *spans = sdn_detect_spans_in_doc(doc);
    return sdn_dict_to_json(@{
        @"ok": @YES,
        @"executed": @YES,
        @"op": @"redact-spans",
        @"path": inPath,
        @"page_count": @(doc.pageCount),
        @"span_count": @(spans.count),
        @"spans": sdn_serialize_spans(spans)
    });
}

NSString *SpecularDocsRedactSelectiveJSON(NSString *inPath,
                                          NSString *outPath,
                                          NSString * _Nullable onlySpansCSV,
                                          NSString * _Nullable excludeSpansCSV) {
    if (!outPath || outPath.length == 0) {
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"redact-selective",
            @"error": @"missing_output_path"
        });
    }
    NSString *err = nil;
    PDFDocument *doc = sdn_open_pdf_checked(inPath, &err);
    if (!doc) {
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"redact-selective",
            @"input": inPath ?: @"",
            @"error": err ?: @"invalid_pdf_input"
        });
    }

    NSArray<SDNRedactionSpan *> *spans = sdn_detect_spans_in_doc(doc);
    NSSet<NSNumber *> *onlySet = sdn_parse_id_csv(onlySpansCSV);
    NSSet<NSNumber *> *excludeSet = sdn_parse_id_csv(excludeSpansCSV);

    NSInteger selectedCount = 0;
    NSInteger unselectedCount = 0;
    for (SDNRedactionSpan *sp in spans) {
        BOOL sel = YES;
        if (onlySet != nil) {
            sel = [onlySet containsObject:@(sp.spanId)];
        }
        if (excludeSet != nil && [excludeSet containsObject:@(sp.spanId)]) {
            sel = NO;
        }
        sp.selected = sel;
        if (sel) selectedCount++;
        else unselectedCount++;
    }

    // Ensure output parent directory exists.
    NSString *outDir = [outPath stringByDeletingLastPathComponent];
    if (outDir.length > 0) {
        [[NSFileManager defaultManager] createDirectoryAtPath:outDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    }

    NSString *tmpPath = [NSString stringWithFormat:@"%@.tmp.%d.pdf", outPath, getpid()];
    NSURL *tmpURL = [NSURL fileURLWithPath:tmpPath];
    CGRect firstBounds = [[doc pageAtIndex:0] boundsForBox:kPDFDisplayBoxMediaBox];
    CGContextRef pdfCtx = CGPDFContextCreateWithURL((__bridge CFURLRef)tmpURL, &firstBounds, NULL);
    if (!pdfCtx) {
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"redact-selective",
            @"error": @"pdf_context_create_failed"
        });
    }

    for (NSUInteger i = 0; i < doc.pageCount; i++) {
        PDFPage *page = [doc pageAtIndex:i];
        if (!page) continue;
        NSInteger pageNum = (NSInteger)i + 1;
        CGRect bounds = [page boundsForBox:kPDFDisplayBoxMediaBox];

        // Render page at 300 DPI into flattened bitmap context.
        CGFloat targetScale = 300.0 / 72.0;
        CGFloat maxDim = 3600.0;
        if (bounds.size.width * targetScale > maxDim) {
            targetScale = maxDim / fmax(1.0, bounds.size.width);
        }
        if (bounds.size.height * targetScale > maxDim) {
            targetScale = fmin(targetScale, maxDim / fmax(1.0, bounds.size.height));
        }
        size_t w = (size_t)fmax(16.0, ceil(bounds.size.width * targetScale));
        size_t h = (size_t)fmax(16.0, ceil(bounds.size.height * targetScale));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef bmp = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (!bmp) continue;

        CGContextSetRGBFillColor(bmp, 1.0, 1.0, 1.0, 1.0);
        CGContextFillRect(bmp, CGRectMake(0, 0, w, h));
        CGContextSaveGState(bmp);
        CGContextScaleCTM(bmp, targetScale, targetScale);
        CGContextTranslateCTM(bmp, -bounds.origin.x, -bounds.origin.y);
        [page drawWithBox:kPDFDisplayBoxMediaBox toContext:bmp];

        // Burn SOLID OPAQUE BLACK rectangles strictly over selected spans.
        CGContextSetRGBFillColor(bmp, 0.0, 0.0, 0.0, 1.0);
        for (SDNRedactionSpan *sp in spans) {
            if (sp.page != pageNum || !sp.selected) continue;
            CGRect burnRect = CGRectInset(sp.pdfRect, -2.5, -2.0);
            CGContextFillRect(bmp, burnRect);
        }
        CGContextRestoreGState(bmp);

        CGImageRef flatImg = CGBitmapContextCreateImage(bmp);
        CGContextRelease(bmp);
        if (!flatImg) continue;

        CFMutableDictionaryRef pageInfo = CFDictionaryCreateMutable(NULL, 1,
                                                                    &kCFTypeDictionaryKeyCallBacks,
                                                                    &kCFTypeDictionaryValueCallBacks);
        CFDataRef boxData = CFDataCreate(NULL, (const UInt8 *)&bounds, sizeof(CGRect));
        CFDictionarySetValue(pageInfo, kCGPDFContextMediaBox, boxData);
        CFRelease(boxData);

        CGPDFContextBeginPage(pdfCtx, pageInfo);
        CGContextDrawImage(pdfCtx, bounds, flatImg);
        CGPDFContextEndPage(pdfCtx);

        CFRelease(pageInfo);
        CGImageRelease(flatImg);
    }

    CGPDFContextClose(pdfCtx);
    CGContextRelease(pdfCtx);

    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:outPath error:nil];
    NSError *mvErr = nil;
    if (![fm moveItemAtPath:tmpPath toPath:outPath error:&mvErr]) {
        [fm removeItemAtPath:tmpPath error:nil];
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"redact-selective",
            @"error": @"atomic_move_failed"
        });
    }

    // Post-burn 300-DPI Vision OCR verification on output PDF.
    NSString *verifyErr = nil;
    PDFDocument *outDoc = sdn_open_pdf_checked(outPath, &verifyErr);
    if (!outDoc) {
        return sdn_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"redact-selective",
            @"output": outPath,
            @"error": verifyErr ?: @"post_burn_verify_open_failed"
        });
    }

    NSMutableDictionary<NSNumber *, NSString *> *pageOcrNorm = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < outDoc.pageCount; i++) {
        PDFPage *page = [outDoc pageAtIndex:i];
        if (!page) continue;
        CGImageRef img = sdn_render_pdf_page_300dpi(page, NULL, NULL);
        if (!img) continue;
        __block NSMutableString *txt = [NSMutableString string];
        VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:
                                       ^(VNRequest *request, NSError *error) {
            if (error) return;
            for (VNRecognizedTextObservation *obs in request.results) {
                VNRecognizedText *top = [obs topCandidates:1].firstObject;
                if (top.string.length > 0) {
                    [txt appendString:top.string];
                    [txt appendString:@"\n"];
                }
            }
        }];
        req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        req.usesLanguageCorrection = NO;
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
        NSError *ocrErr = nil;
        [handler performRequests:@[req] error:&ocrErr];
        CGImageRelease(img);
        pageOcrNorm[@((NSInteger)i + 1)] = sdn_normalize_for_match(txt);
    }

    NSInteger selectedResidual = 0;
    NSInteger unselectedSurvived = 0;
    NSMutableArray<NSNumber *> *residualIds = [NSMutableArray array];
    for (SDNRedactionSpan *sp in spans) {
        NSString *ocrPage = pageOcrNorm[@(sp.page)] ?: @"";
        NSString *needle = sdn_normalize_for_match(sp.rawSecret);
        BOOL found = (needle.length > 0 && [ocrPage rangeOfString:needle].location != NSNotFound);
        if (sp.selected) {
            if (found) {
                selectedResidual++;
                [residualIds addObject:@(sp.spanId)];
            }
        } else {
            if (found) {
                unselectedSurvived++;
            }
        }
    }

    BOOL ok = (selectedResidual == 0);
    NSMutableDictionary *res = [NSMutableDictionary dictionaryWithDictionary:@{
        @"ok": @(ok),
        @"executed": @YES,
        @"op": @"redact-selective",
        @"input": inPath,
        @"output": outPath,
        @"page_count": @(outDoc.pageCount),
        @"span_count": @(spans.count),
        @"selected_count": @(selectedCount),
        @"unselected_count": @(unselectedCount),
        @"selected_residual_count": @(selectedResidual),
        @"residual_span_ids": residualIds,
        @"unselected_survived_count": @(unselectedSurvived),
        @"unselected_total_count": @(unselectedCount),
        @"spans": sdn_serialize_spans(spans)
    }];
    if (!ok) {
        res[@"error"] = @"residual_selected_pii_detected";
    }
    return sdn_dict_to_json(res);
}
