// Standalone experimental in-process native AppKit+Vision+PDFKit harness for L02 4-arm matrix.
// Kept strictly OUTSIDE the shipping Specular binary.
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <PDFKit/PDFKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>
#include <malloc/malloc.h>
#include <unistd.h>

static NSString *CliVal(NSString *flag) {
    NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
    NSUInteger idx = [args indexOfObject:flag];
    if (idx != NSNotFound && idx + 1 < args.count) {
        return args[idx + 1];
    }
    return nil;
}

static BOOL MakeNeutralPNG(NSString *path, CGImageRef *outImg) {
    size_t w = 640, h = 220;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    NSGraphicsContext *prev = [NSGraphicsContext currentContext];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO]];
    [@"BENCHMARK SAMPLE TEXT" drawAtPoint:NSMakePoint(40, 88) withAttributes:@{
        NSFontAttributeName: [NSFont boldSystemFontOfSize:34],
        NSForegroundColorAttributeName: [NSColor blackColor]
    }];
    [NSGraphicsContext setCurrentContext:prev];
    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cg) return NO;
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
    CGImageDestinationAddImage(dst, cg, NULL);
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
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
    [@"BENCHMARK DOCUMENT HEADER" drawAtPoint:NSMakePoint(48, 290) withAttributes:a];
    [@"Reference ID: DOC-0000-0000" drawAtPoint:NSMakePoint(48, 220) withAttributes:a];
    [NSGraphicsContext setCurrentContext:prev];
    CGPDFContextEndPage(pdf);
    CGPDFContextClose(pdf);
    CGContextRelease(pdf);
    return YES;
}

int main(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
        NSString *marker = CliVal(@"--completion-marker");
        NSString *outDir = CliVal(@"--out-dir") ?: [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"nat-inproc-%d", getpid()]];
        [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSPanel *panel = nil;
        NSString *mode = @"cold-idle";
        BOOL ok = YES;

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
            NSString *png = [outDir stringByAppendingPathComponent:@"bench.png"];
            NSString *pdf = [outDir stringByAppendingPathComponent:@"bench.pdf"];
            NSString *redPdf = [outDir stringByAppendingPathComponent:@"redacted.pdf"];
            CGImageRef cg = NULL;
            if (!MakeNeutralPNG(png, &cg) || !MakeNeutralPDF(pdf)) {
                ok = NO;
            } else {
                VNRecognizeTextRequest *ocr = [[VNRecognizeTextRequest alloc] init];
                ocr.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
                NSError *err = nil;
                VNImageRequestHandler *h1 = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
                ok = [h1 performRequests:@[ocr] error:&err];
                CGImageRelease(cg);

                PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:pdf]];
                PDFPage *page = [doc pageAtIndex:0];
                if (ok && page) {
                    CGRect box = [page boundsForBox:kPDFDisplayBoxMediaBox];
                    CGFloat scale = 300.0 / 72.0;
                    int wp = (int)ceil(box.size.width * scale);
                    int hp = (int)ceil(box.size.height * scale);
                    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                    CGContextRef bmp = CGBitmapContextCreate(NULL, (size_t)wp, (size_t)hp, 8, (size_t)wp * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
                    CGColorSpaceRelease(cs);
                    CGContextScaleCTM(bmp, scale, scale);
                    [page drawWithBox:kPDFDisplayBoxMediaBox toContext:bmp];
                    CGImageRef rimg = CGBitmapContextCreateImage(bmp);
                    CGContextRelease(bmp);
                    CGContextRef outCtx = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:redPdf], &box, NULL);
                    CGPDFContextBeginPage(outCtx, NULL);
                    CGContextDrawImage(outCtx, box, rimg);
                    CGPDFContextEndPage(outCtx);
                    CGPDFContextClose(outCtx);
                    CGContextRelease(outCtx);
                    CGImageRelease(rimg);
                    ok = [[NSFileManager defaultManager] fileExistsAtPath:redPdf];
                } else {
                    ok = NO;
                }
            }
        }

        malloc_zone_pressure_relief(NULL, 0);
        if (marker.length > 0) {
            NSString *body = [NSString stringWithFormat:@"ok=%@\nmode=%@\npid=%d\npeak_child_footprint_bytes=0\nchildren_ok=true\n",
                              ok ? @"true" : @"false", mode, getpid()];
            [body writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        if (!ok) return 2;
        [app run];
        (void)panel;
    }
    return 0;
}
