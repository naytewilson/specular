#import "forge_docs_native.h"
#import "forge_media.h"
#import "worker_pool.h"

#import <CoreGraphics/CoreGraphics.h>
#import <CoreImage/CoreImage.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <Vision/Vision.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

static void sw_isolate_environment(void) {
    // Zero-network isolation: strip all outbound proxy variables.
    const char *vars[] = {
        "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "FTP_PROXY", "NO_PROXY",
        "http_proxy", "https_proxy", "all_proxy", "ftp_proxy", "no_proxy",
        NULL
    };
    for (int i = 0; vars[i] != NULL; i++) {
        unsetenv(vars[i]);
    }
    // Bound open file descriptors sensibly.
    struct rlimit rl;
    if (getrlimit(RLIMIT_NOFILE, &rl) == 0) {
        rlim_t target = 256;
        if (rl.rlim_max != RLIM_INFINITY && target > rl.rlim_max) {
            target = rl.rlim_max;
        }
        if (rl.rlim_cur > target || rl.rlim_cur < 64) {
            rl.rlim_cur = target;
            setrlimit(RLIMIT_NOFILE, &rl);
        }
    }
}

static NSString *sw_dict_to_json(NSDictionary *dict) {
    if (!dict) return @"{\"ok\":false,\"executed\":false,\"error\":\"null_result\"}";
    NSData *d = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!d) return @"{\"ok\":false,\"executed\":false,\"error\":\"json_encode_failed\"}";
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static NSDictionary *sw_ocr_image_path(NSString *inPath) {
    if (!inPath || inPath.length == 0) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"ocr", @"error": @"missing_input_path"};
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:inPath]) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"ocr", @"error": @"file_not_found"};
    }
    if ([[inPath pathExtension].lowercaseString isEqualToString:@"pdf"]) {
        NSMutableDictionary *d = [SpecularDocsOCRPDFToJSON(inPath, 0) mutableCopy];
        d[@"executed"] = d[@"ok"] ?: @NO;
        return d;
    }

    NSURL *url = [NSURL fileURLWithPath:inPath];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"ocr", @"error": @"image_open_failed"};
    }
    CGImageRef cg = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!cg) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"ocr", @"error": @"image_decode_failed"};
    }

    __block NSMutableString *text = [NSMutableString string];
    __block NSInteger lineCount = 0;
    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:
                                   ^(VNRequest *request, NSError *error) {
        if (error) return;
        for (VNRecognizedTextObservation *obs in request.results) {
            VNRecognizedText *top = [obs topCandidates:1].firstObject;
            if (top.string.length > 0) {
                if (text.length > 0) [text appendString:@"\n"];
                [text appendString:top.string];
                lineCount++;
            }
        }
    }];
    req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
    NSError *err = nil;
    BOOL ok = [handler performRequests:@[req] error:&err];
    CGImageRelease(cg);

    if (!ok || err) {
        return @{
            @"ok": @NO,
            @"executed": @NO,
            @"op": @"ocr",
            @"error": err.localizedDescription ?: @"vision_ocr_failed"
        };
    }
    return @{
        @"ok": @YES,
        @"executed": @YES,
        @"op": @"ocr",
        @"path": inPath,
        @"line_count": @(lineCount),
        @"text": text
    };
}

static NSDictionary *sw_cutout_image_path(NSString *inPath, NSString *outPath) {
    if (!inPath || inPath.length == 0 || !outPath || outPath.length == 0) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"cutout", @"error": @"missing_input_or_output"};
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:inPath]) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"cutout", @"error": @"file_not_found"};
    }

    NSURL *url = [NSURL fileURLWithPath:inPath];
    CIImage *inputCI = [CIImage imageWithContentsOfURL:url];
    if (!inputCI) {
        return @{@"ok": @NO, @"executed": @NO, @"op": @"cutout", @"error": @"image_decode_failed"};
    }

    if (@available(macOS 14.0, *)) {
        VNGenerateForegroundInstanceMaskRequest *req = [[VNGenerateForegroundInstanceMaskRequest alloc] init];
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCIImage:inputCI options:@{}];
        NSError *err = nil;
        if (![handler performRequests:@[req] error:&err] || req.results.count == 0) {
            return @{
                @"ok": @NO,
                @"executed": @NO,
                @"op": @"cutout",
                @"error": err.localizedDescription ?: @"no_foreground_instance_found"
            };
        }
        VNInstanceMaskObservation *obs = req.results.firstObject;
        CVPixelBufferRef maskedBuf = [obs generateMaskedImageOfInstances:obs.allInstances
                                                     fromRequestHandler:handler
                                                croppedToInstancesExtent:NO
                                                                  error:&err];
        if (!maskedBuf || err) {
            return @{
                @"ok": @NO,
                @"executed": @NO,
                @"op": @"cutout",
                @"error": err.localizedDescription ?: @"mask_generate_failed"
            };
        }
        CIImage *outCI = [CIImage imageWithCVPixelBuffer:maskedBuf];
        CIContext *ciCtx = [CIContext contextWithOptions:nil];
        CGImageRef outCG = [ciCtx createCGImage:outCI fromRect:outCI.extent];
        CVPixelBufferRelease(maskedBuf);
        if (!outCG) {
            return @{@"ok": @NO, @"executed": @NO, @"op": @"cutout", @"error": @"cutout_render_failed"};
        }
        NSURL *outURL = [NSURL fileURLWithPath:outPath];
        CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)outURL,
                                                                   (__bridge CFStringRef)UTTypePNG.identifier,
                                                                   1,
                                                                   NULL);
        if (!dest) {
            CGImageRelease(outCG);
            return @{@"ok": @NO, @"executed": @NO, @"op": @"cutout", @"error": @"cutout_dest_failed"};
        }
        CGImageDestinationAddImage(dest, outCG, NULL);
        BOOL wrote = CGImageDestinationFinalize(dest);
        CFRelease(dest);
        CGImageRelease(outCG);
        return @{
            @"ok": @(wrote),
            @"executed": @(wrote),
            @"op": @"cutout",
            @"input": inPath,
            @"output": outPath
        };
    }

    return @{@"ok": @NO, @"executed": @NO, @"op": @"cutout", @"error": @"requires_macos_14"};
}

static NSString *sw_execute_op(NSString *op,
                               NSString *arg1,
                               NSString *arg2,
                               NSString *arg3,
                               BOOL *okOut,
                               BOOL *shouldExitOut) {
    NSString *cmd = op ?: @"";
    BOOL ok = NO;
    NSString *json = nil;

    if ([cmd isEqualToString:@"ping"]) {
        ok = YES;
        json = sw_dict_to_json(@{
            @"ok": @YES,
            @"executed": @YES,
            @"op": @"ping",
            @"pid": @(getpid())
        });
    } else if ([cmd isEqualToString:@"shutdown"]) {
        ok = YES;
        if (shouldExitOut) *shouldExitOut = YES;
        json = @"{\"ok\":true,\"executed\":true,\"op\":\"shutdown\"}";
    } else if ([cmd isEqualToString:@"ocr"]) {
        NSDictionary *d = sw_ocr_image_path(arg1);
        ok = [d[@"ok"] boolValue];
        json = sw_dict_to_json(d);
    } else if ([cmd isEqualToString:@"cutout"]) {
        NSDictionary *d = sw_cutout_image_path(arg1, arg2);
        ok = [d[@"ok"] boolValue];
        json = sw_dict_to_json(d);
    } else if ([cmd isEqualToString:@"redact-spans"]) {
        json = SpecularDocsRedactSpansJSON(arg1 ?: @"");
        ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
    } else if ([cmd isEqualToString:@"redact-selective"]) {
        json = SpecularDocsRedactSelectiveJSON(arg1 ?: @"", arg2 ?: @"", arg3.length > 0 ? arg3 : nil, nil);
        ok = [json rangeOfString:@"\"ok\":true"].location != NSNotFound;
    } else if ([cmd isEqualToString:@"strip-metadata"]) {
        NSDictionary *d = SpecularMediaStripMetadata(arg1 ?: @"", arg2 ?: @"");
        ok = [d[@"ok"] boolValue];
        NSMutableDictionary *m = [d mutableCopy];
        m[@"executed"] = @(ok);
        json = sw_dict_to_json(m);
    } else if ([cmd isEqualToString:@"resize-1280"]) {
        NSString *ext = [[arg2 pathExtension] lowercaseString];
        NSString *fmt = (ext.length > 0) ? ext : @"png";
        NSDictionary *d = SpecularMediaConvertImage(arg1 ?: @"", arg2 ?: @"", fmt, 1280, 1280, 0.90, NO);
        ok = [d[@"ok"] boolValue];
        NSMutableDictionary *m = [d mutableCopy];
        m[@"executed"] = @(ok);
        json = sw_dict_to_json(m);
    } else {
        ok = NO;
        json = sw_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"op": cmd,
            @"error": @"unknown_worker_op"
        });
    }

    if (okOut) *okOut = ok;
    return json;
}

@interface SpecularWorkerService : NSObject <SpecularWorkerXPCProtocol>
@end

@implementation SpecularWorkerService
- (void)runOperation:(NSString *)op
                arg1:(NSString *)arg1
                arg2:(NSString *)arg2
                arg3:(NSString *)arg3
               reply:(void (^)(BOOL ok, NSString *jsonResult))reply {
    @autoreleasepool {
        BOOL ok = NO;
        NSString *res = sw_execute_op(op, arg1, arg2, arg3, &ok, NULL);
        if (reply) reply(ok, res);
    }
}
@end

@interface SpecularWorkerServiceDelegate : NSObject <NSXPCListenerDelegate>
@end

@implementation SpecularWorkerServiceDelegate
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)newConnection {
    (void)listener;
    newConnection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SpecularWorkerXPCProtocol)];
    newConnection.exportedObject = [[SpecularWorkerService alloc] init];
    [newConnection resume];
    return YES;
}
@end

static int sw_run_stdio_daemon(void) {
    char *line = NULL;
    size_t cap = 0;
    ssize_t len = 0;

    while ((len = getline(&line, &cap, stdin)) >= 0) {
        @autoreleasepool {
            if (len == 0) continue;
            NSData *data = [NSData dataWithBytes:line length:(NSUInteger)len];
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![obj isKindOfClass:[NSDictionary class]]) {
                const char *errLine = "{\"id\":0,\"ok\":false,\"result\":\"{\\\"ok\\\":false,\\\"error\\\":\\\"invalid_json\\\"}\"}\n";
                fwrite(errLine, 1, strlen(errLine), stdout);
                fflush(stdout);
                continue;
            }
            NSDictionary *req = (NSDictionary *)obj;
            id reqId = req[@"id"] ?: @(0);
            NSString *op = [req[@"op"] isKindOfClass:[NSString class]] ? req[@"op"] : @"";
            NSString *arg1 = [req[@"arg1"] isKindOfClass:[NSString class]] ? req[@"arg1"] : @"";
            NSString *arg2 = [req[@"arg2"] isKindOfClass:[NSString class]] ? req[@"arg2"] : @"";
            NSString *arg3 = [req[@"arg3"] isKindOfClass:[NSString class]] ? req[@"arg3"] : @"";

            BOOL ok = NO;
            BOOL shouldExit = NO;
            NSString *resultJSON = sw_execute_op(op, arg1, arg2, arg3, &ok, &shouldExit);

            NSDictionary *resp = @{
                @"id": reqId,
                @"ok": @(ok),
                @"result": resultJSON ?: @"{\"ok\":false}"
            };
            NSData *outData = [NSJSONSerialization dataWithJSONObject:resp options:0 error:nil];
            if (outData) {
                fwrite(outData.bytes, 1, outData.length, stdout);
                fputc('\n', stdout);
                fflush(stdout);
            }
            if (shouldExit) break;
        }
    }

    if (line) free(line);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        sw_isolate_environment();

        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--stdio-pool-daemon") == 0) {
                return sw_run_stdio_daemon();
            }
        }

        // Default: NSXPCService mode for Specular.app/Contents/XPCServices/org.macbrains.specular.worker.xpc.
        SpecularWorkerServiceDelegate *delegate = [[SpecularWorkerServiceDelegate alloc] init];
        NSXPCListener *listener = [NSXPCListener serviceListener];
        listener.delegate = delegate;
        [listener resume];
    }
    return 0;
}
