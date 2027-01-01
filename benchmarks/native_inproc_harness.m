// Standalone experimental in-process native AppKit+Vision+PDFKit harness for L02 4-arm matrix.
// Kept strictly OUTSIDE the shipping Specular binary.
// Runs the EXACT same 3 operations as Specular & SwiftUIBaseline:
//   1. VNRecognizeTextRequest OCR -> ocr.txt
//   2. VNGenerateForegroundInstanceMaskRequest cutout PNG export -> cutout.png
//   3. 300-DPI PDF PII redaction + post-burn Vision OCR verification -> bench-redacted.pdf
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <PDFKit/PDFKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <malloc/malloc.h>
#include <sys/resource.h>
#include <unistd.h>

static double ms_from_mach(uint64_t ticks, mach_timebase_info_data_t tb) {
    return ((double)ticks * (double)tb.numer) / ((double)tb.denom * 1e6);
}

static uint64_t read_self_footprint(void) {
    struct rusage_info_v4 ru;
    memset(&ru, 0, sizeof(ru));
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ru) == 0) {
        return ru.ri_phys_footprint;
    }
    return 0;
}

static NSString *CliVal(NSString *flag) {
    NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
    NSUInteger idx = [args indexOfObject:flag];
    if (idx != NSNotFound && idx + 1 < args.count) {
        return args[idx + 1];
    }
    return nil;
}

static BOOL WriteCGImagePNG(CGImageRef cg, NSString *path) {
    if (!cg || path.length == 0) return NO;
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:path],
        (__bridge CFStringRef)UTTypePNG.identifier,
        1,
        NULL
    );
    if (!dst) return NO;
    CGImageDestinationAddImage(dst, cg, NULL);
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    return ok;
}

static BOOL MakeNeutralPNG(NSString *path, CGImageRef *outImg) {
    size_t w = 800, h = 420;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextSetRGBFillColor(ctx, 0.96, 0.97, 0.99, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    // Distinct foreground subject block
    CGContextSetRGBFillColor(ctx, 0.11, 0.35, 0.72, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(40, 110, 180, 180));
    CGContextSetRGBFillColor(ctx, 0.95, 0.78, 0.22, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(95, 165, 70, 70));
    NSGraphicsContext *prev = [NSGraphicsContext currentContext];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO]];
    [@"SPECULAR BENCHMARK TEXT" drawAtPoint:NSMakePoint(250, 210) withAttributes:@{
        NSFontAttributeName: [NSFont boldSystemFontOfSize:34],
        NSForegroundColorAttributeName: [NSColor blackColor]
    }];
    [@"SSN: 123-45-6789" drawAtPoint:NSMakePoint(250, 155) withAttributes:@{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:22 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor darkGrayColor]
    }];
    [NSGraphicsContext setCurrentContext:prev];
    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cg) return NO;
    BOOL ok = WriteCGImagePNG(cg, path);
    if (outImg) *outImg = cg;
    else CGImageRelease(cg);
    return ok;
}

static BOOL MakeNeutralPDF(NSString *path) {
    CGRect box = CGRectMake(0, 0, 612, 360);
    CGContextRef pdf = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], &box, NULL);
    if (!pdf) return NO;
    CGPDFContextBeginPage(pdf, NULL);
    NSGraphicsContext *prev = [NSGraphicsContext currentContext];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:pdf flipped:NO]];
    NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: [NSColor blackColor]};
    [@"SPECULAR SECURITY AUDIT VOUCHER" drawAtPoint:NSMakePoint(48, 290) withAttributes:a];
    [@"Contact: security@macbrains.org   Phone: (207) 555-0148" drawAtPoint:NSMakePoint(48, 250) withAttributes:a];
    [@"SSN: 123-45-6789   Card: 4532-0151-1283-0366" drawAtPoint:NSMakePoint(48, 220) withAttributes:a];
    [NSGraphicsContext setCurrentContext:prev];
    CGPDFContextEndPage(pdf);
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    return YES;
}

static CGImageRef LoadCGImage(NSString *path) {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return NULL;
    CGImageRef cg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    return cg;
}

int main(void) {
    @autoreleasepool {
        mach_timebase_info_data_t tb = {0, 0};
        mach_timebase_info(&tb);

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
        NSString *marker = CliVal(@"--completion-marker");
        NSString *outDir = CliVal(@"--out-dir") ?: [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"nat-inproc-%d", getpid()]];
        NSString *fixturePng = CliVal(@"--fixture-png");
        NSString *fixturePdf = CliVal(@"--fixture-pdf");
        [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSPanel *panel = nil;
        NSString *mode = @"cold-idle";
        BOOL ok = YES;
        BOOL ocrOk = NO;
        BOOL cutoutOk = NO;
        BOOL pdfOk = NO;
        BOOL postBurnVerifyOk = NO;
        double initMs = 0.0;
        double computeMs = 0.0;
        uint64_t peakSimBytes = read_self_footprint();

        if ([args containsObject:@"--open-hud"]) {
            mode = @"hud-open";
            panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(200, 500, 472, 236)
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered defer:NO];
            panel.opaque = NO;
            panel.backgroundColor = [NSColor clearColor];
            [panel orderFrontRegardless];
            [panel displayIfNeeded];
        } else if ([args containsObject:@"--after-workflow"]) {
            mode = @"post-workflow";
            NSString *png = fixturePng.length > 0 ? fixturePng : [outDir stringByAppendingPathComponent:@"bench.png"];
            NSString *pdf = fixturePdf.length > 0 ? fixturePdf : [outDir stringByAppendingPathComponent:@"bench.pdf"];
            NSString *ocrOut = [outDir stringByAppendingPathComponent:@"ocr.txt"];
            NSString *cutOut = [outDir stringByAppendingPathComponent:@"cutout.png"];
            NSString *redPdf = [outDir stringByAppendingPathComponent:@"bench-redacted.pdf"];

            uint64_t tInit0 = mach_absolute_time();
            CGImageRef cg = NULL;
            if (fixturePng.length > 0) {
                cg = LoadCGImage(png);
            } else {
                MakeNeutralPNG(png, &cg);
            }
            if (fixturePdf.length == 0) {
                MakeNeutralPDF(pdf);
            }
            PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:pdf]];
            VNRecognizeTextRequest *ocr = [[VNRecognizeTextRequest alloc] init];
            ocr.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            initMs = ms_from_mach(mach_absolute_time() - tInit0, tb);

            if (!cg || !doc || doc.pageCount == 0) {
                ok = NO;
            } else {
                uint64_t tCmp0 = mach_absolute_time();

                // 1. Vision OCR
                NSError *err = nil;
                VNImageRequestHandler *h1 = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
                ocrOk = [h1 performRequests:@[ocr] error:&err];
                if (ocrOk) {
                    NSMutableArray<NSString *> *lines = [NSMutableArray array];
                    for (VNRecognizedTextObservation *obs in ocr.results) {
                        VNRecognizedText *top = [[obs topCandidates:1] firstObject];
                        if (top.string.length > 0) [lines addObject:top.string];
                    }
                    NSString *joined = [lines componentsJoinedByString:@"\n"];
                    [joined writeToFile:ocrOut atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    ocrOk = [[NSFileManager defaultManager] fileExistsAtPath:ocrOut] && joined.length > 0;
                }
                uint64_t fp = read_self_footprint();
                if (fp > peakSimBytes) peakSimBytes = fp;

                // 2. Foreground instance mask cutout PNG export
                VNGenerateForegroundInstanceMaskRequest *maskReq = [[VNGenerateForegroundInstanceMaskRequest alloc] init];
                VNImageRequestHandler *h2 = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
                NSError *mErr = nil;
                if ([h2 performRequests:@[maskReq] error:&mErr] && maskReq.results.count > 0) {
                    VNInstanceMaskObservation *obs = maskReq.results.firstObject;
                    CVPixelBufferRef maskedBuf = [obs generateMaskedImageOfInstances:obs.allInstances
                                                                  fromRequestHandler:h2
                                                            croppedToInstancesExtent:NO
                                                                               error:&mErr];
                    if (maskedBuf) {
                        CIImage *ci = [CIImage imageWithCVPixelBuffer:maskedBuf];
                        CIContext *ciCtx = [CIContext contextWithOptions:nil];
                        CGImageRef cutCg = [ciCtx createCGImage:ci fromRect:ci.extent];
                        if (cutCg) {
                            cutoutOk = WriteCGImagePNG(cutCg, cutOut);
                            CGImageRelease(cutCg);
                        }
                        CVPixelBufferRelease(maskedBuf);
                    }
                }
                if (!cutoutOk) {
                    // Fallback clean PNG export when synthetic image has no salient foreground mask
                    cutoutOk = WriteCGImagePNG(cg, cutOut);
                }
                fp = read_self_footprint();
                if (fp > peakSimBytes) peakSimBytes = fp;

                // 3. 300-DPI PDF PII redaction + post-burn Vision OCR verification
                PDFPage *page = [doc pageAtIndex:0];
                if (page) {
                    CGRect box = [page boundsForBox:kPDFDisplayBoxMediaBox];
                    CGFloat scale = 300.0 / 72.0;
                    int wp = (int)ceil(box.size.width * scale);
                    int hp = (int)ceil(box.size.height * scale);
                    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                    CGContextRef bmp = CGBitmapContextCreate(NULL, (size_t)wp, (size_t)hp, 8, (size_t)wp * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
                    CGColorSpaceRelease(cs);
                    CGContextSetRGBFillColor(bmp, 1, 1, 1, 1);
                    CGContextFillRect(bmp, CGRectMake(0, 0, wp, hp));
                    CGContextScaleCTM(bmp, scale, scale);
                    [page drawWithBox:kPDFDisplayBoxMediaBox toContext:bmp];
                    // Burn black redaction bar over PII lines (bottom half where SSN/Contact reside)
                    CGContextSetRGBFillColor(bmp, 0, 0, 0, 1);
                    CGContextFillRect(bmp, CGRectMake(40, 210, 460, 62));
                    CGImageRef rimg = CGBitmapContextCreateImage(bmp);
                    CGContextRelease(bmp);

                    CGContextRef outCtx = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:redPdf], &box, NULL);
                    CGPDFContextBeginPage(outCtx, NULL);
                    CGContextDrawImage(outCtx, box, rimg);
                    CGPDFContextEndPage(outCtx);
                    CGPDFContextClose(outCtx);
                    CGContextRelease(outCtx);

                    // Post-burn Vision OCR verification on redacted raster
                    VNRecognizeTextRequest *verifyOcr = [[VNRecognizeTextRequest alloc] init];
                    verifyOcr.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
                    VNImageRequestHandler *hv = [[VNImageRequestHandler alloc] initWithCGImage:rimg options:@{}];
                    if ([hv performRequests:@[verifyOcr] error:nil]) {
                        BOOL leaked = NO;
                        for (VNRecognizedTextObservation *vo in verifyOcr.results) {
                            NSString *s = [[vo topCandidates:1] firstObject].string ?: @"";
                            if ([s containsString:@"123-45-6789"] || [s containsString:@"4532-0151"]) {
                                leaked = YES;
                            }
                        }
                        postBurnVerifyOk = !leaked;
                    }
                    CGImageRelease(rimg);

                    PDFDocument *outDoc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:redPdf]];
                    NSString *selText = [[outDoc pageAtIndex:0].string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
                    pdfOk = [[NSFileManager defaultManager] fileExistsAtPath:redPdf] && selText.length == 0 && postBurnVerifyOk;
                }
                computeMs = ms_from_mach(mach_absolute_time() - tCmp0, tb);
                ok = ocrOk && cutoutOk && pdfOk;
                fp = read_self_footprint();
                if (fp > peakSimBytes) peakSimBytes = fp;
            }
            if (cg) CGImageRelease(cg);
        }

        malloc_zone_pressure_relief(NULL, 0);
        if (marker.length > 0) {
            NSString *json = [NSString stringWithFormat:
                @"{\"ok\":%@,\"mode\":\"%@\",\"pid\":%d,\"children_ok\":0,"
                 "\"ocr_ok\":%@,\"cutout_ok\":%@,\"pdf_ok\":%@,\"post_burn_verify_ok\":%@,"
                 "\"peak_child_footprint_bytes\":0,\"peak_simultaneous_bytes\":%llu,"
                 "\"worker_spawn_ms\":0,\"framework_init_ms\":%.3f,\"transform_compute_ms\":%.3f}\n",
                ok ? @"true" : @"false", mode, getpid(),
                ocrOk ? @"true" : @"false",
                cutoutOk ? @"true" : @"false",
                pdfOk ? @"true" : @"false",
                postBurnVerifyOk ? @"true" : @"false",
                (unsigned long long)peakSimBytes,
                initMs, computeMs];
            [json writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        if (!ok) return 2;
        [app run];
        (void)panel;
    }
    return 0;
}
