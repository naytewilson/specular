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
