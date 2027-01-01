#import "forge_media.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>

static NSString *sm_uti_for_format(NSString *fmt) {
    NSString *low = [[fmt lowercaseString] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([low isEqualToString:@"png"]) return @"public.png";
    if ([low isEqualToString:@"jpg"] || [low isEqualToString:@"jpeg"]) return @"public.jpeg";
    if ([low isEqualToString:@"heic"]) return @"public.heic";
    if ([low isEqualToString:@"webp"]) return @"org.webmproject.webp";
    if ([low isEqualToString:@"avif"]) return @"public.avif";
    if ([low isEqualToString:@"tiff"] || [low isEqualToString:@"tif"]) return @"public.tiff";
    return nil;
}

static BOOL sm_image_encoder_supported(NSString *uti) {
    if (!uti) return NO;
    CFArrayRef dests = CGImageDestinationCopyTypeIdentifiers();
    if (!dests) return NO;
    BOOL found = NO;
    CFIndex n = CFArrayGetCount(dests);
    for (CFIndex i = 0; i < n; i++) {
        CFStringRef cand = (CFStringRef)CFArrayGetValueAtIndex(dests, i);
        if (cand && [(__bridge NSString *)cand isEqualToString:uti]) {
            found = YES;
            break;
        }
    }
    CFRelease(dests);
    return found;
}

static NSString *sm_export_preset_for_codec(NSString *codec) {
    NSString *low = [[codec lowercaseString] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([low isEqualToString:@"h264"] || [low isEqualToString:@"avc"]) {
        return AVAssetExportPresetHighestQuality;
    }
    if ([low isEqualToString:@"hevc"] || [low isEqualToString:@"h265"]) {
        return AVAssetExportPresetHEVCHighestQuality;
    }
    if ([low isEqualToString:@"prores"]) {
        return AVAssetExportPresetAppleProRes422LPCM;
    }
    return nil;
}

static BOOL sm_export_preset_supported(NSString *preset) {
    if (!preset) return NO;
    NSArray<NSString *> *all = [AVAssetExportSession allExportPresets];
    return [all containsObject:preset];
}

static uint64_t sm_file_size(NSString *path) {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    return attrs ? [attrs[NSFileSize] unsignedLongLongValue] : 0;
}

NSString *SpecularMediaProbeCapabilitiesJSON(void) {
    NSMutableDictionary *img = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"png", @"jpeg", @"heic", @"webp", @"avif", @"tiff"]) {
        NSString *uti = sm_uti_for_format(name);
        BOOL ok = sm_image_encoder_supported(uti);
        img[name] = @{ @"uti": uti ?: @"", @"supported": @(ok) };
    }

    NSMutableDictionary *vid = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"h264", @"hevc", @"prores"]) {
        NSString *preset = sm_export_preset_for_codec(name);
        BOOL ok = sm_export_preset_supported(preset);
        vid[name] = @{ @"preset": preset ?: @"", @"supported": @(ok) };
    }

    NSDictionary *aud = @{
        @"m4a": @{ @"codec": @"aac", @"supported": @(sm_export_preset_supported(AVAssetExportPresetAppleM4A)) },
        @"wav": @{ @"codec": @"lpcm", @"supported": @(YES) }
    };

    NSDictionary *payload = @{
        @"ok": @(YES),
        @"image_encoders": img,
        @"video_encoders": vid,
        @"audio_encoders": aud
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!data) return @"{\"ok\":false,\"error\":\"json_encode_failed\"}";
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

NSDictionary *SpecularMediaVerifyImage(NSString *path) {
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return @{ @"ok": @(NO), @"error": @"file_not_found" };
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) {
        return @{ @"ok": @(NO), @"error": @"decode_failed" };
    }
    CFStringRef srcType = CGImageSourceGetType(src);
    NSString *uti = srcType ? [(__bridge NSString *)srcType copy] : @"";
    CFDictionaryRef propsCF = CGImageSourceCopyPropertiesAtIndex(src, 0, NULL);
    NSDictionary *props = propsCF ? [(__bridge NSDictionary *)propsCF copy] : @{};
    if (propsCF) CFRelease(propsCF);

    int width = [props[(__bridge NSString *)kCGImagePropertyPixelWidth] intValue];
    int height = [props[(__bridge NSString *)kCGImagePropertyPixelHeight] intValue];
    NSDictionary *gps = props[(__bridge NSString *)kCGImagePropertyGPSDictionary];
    NSDictionary *exif = props[(__bridge NSString *)kCGImagePropertyExifDictionary];
    NSDictionary *tiff = props[(__bridge NSString *)kCGImagePropertyTIFFDictionary];
    NSDictionary *iptc = props[(__bridge NSString *)kCGImagePropertyIPTCDictionary];
    int gpsCount = [gps isKindOfClass:[NSDictionary class]] ? (int)gps.count : 0;
    int exifCount = [exif isKindOfClass:[NSDictionary class]] ? (int)exif.count : 0;
    int tiffCount = [tiff isKindOfClass:[NSDictionary class]] ? (int)tiff.count : 0;
    int iptcCount = [iptc isKindOfClass:[NSDictionary class]] ? (int)iptc.count : 0;

    CGImageRef decoded = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    BOOL pixelDecodeOk = (decoded != NULL && width > 0 && height > 0);
    if (decoded) CGImageRelease(decoded);
    CFRelease(src);

    return @{
        @"ok": @(pixelDecodeOk),
        @"uti": uti,
        @"width": @(width),
        @"height": @(height),
        @"bytes": @(sm_file_size(path)),
        @"gps_keys": @(gpsCount),
        @"exif_keys": @(exifCount),
        @"tiff_keys": @(tiffCount),
        @"iptc_keys": @(iptcCount)
    };
}

static BOOL sm_write_cgimage_atomic(CGImageRef image,
                                    NSString *outPath,
                                    NSString *uti,
                                    double quality,
                                    BOOL stripMetadata,
                                    NSDictionary *srcProps,
                                    NSString **errOut) {
    NSString *tmpPath = [NSString stringWithFormat:@"%@.tmp.%d", outPath, getpid()];
    NSURL *tmpURL = [NSURL fileURLWithPath:tmpPath];
    CGImageDestinationRef dst = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)tmpURL, (__bridge CFStringRef)uti, 1, NULL);
    if (!dst) {
        if (errOut) *errOut = @"destination_create_failed";
        return NO;
    }

    NSMutableDictionary *opts = [NSMutableDictionary dictionary];
    double clampedQ = quality;
    if (clampedQ < 0.05) clampedQ = 0.05;
    if (clampedQ > 1.0) clampedQ = 1.0;
    if ([uti isEqualToString:@"public.jpeg"] ||
        [uti isEqualToString:@"public.heic"] ||
        [uti isEqualToString:@"public.avif"] ||
        [uti isEqualToString:@"org.webmproject.webp"]) {
        opts[(__bridge NSString *)kCGImageDestinationLossyCompressionQuality] = @(clampedQ);
    }

    if (!stripMetadata && srcProps) {
        for (NSString *k in @[(__bridge NSString *)kCGImagePropertyExifDictionary,
                              (__bridge NSString *)kCGImagePropertyTIFFDictionary]) {
            if (srcProps[k]) opts[k] = srcProps[k];
        }
    }
    // When stripMetadata is YES, we deliberately omit all metadata dicts because
    // we encode from the decoded CGImageRef pixel buffer alone (verified post-write).

    CGImageDestinationAddImage(dst, image, (__bridge CFDictionaryRef)opts);
    BOOL ok = CGImageDestinationFinalize(dst);
    CFRelease(dst);
    if (!ok) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        if (errOut) *errOut = @"destination_finalize_failed";
        return NO;
    }

    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
    NSError *mvErr = nil;
    if (![[NSFileManager defaultManager] moveItemAtPath:tmpPath toPath:outPath error:&mvErr]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        if (errOut) *errOut = @"atomic_move_failed";
        return NO;
    }
    return YES;
}

static CGImageRef sm_resize_cgimage(CGImageRef src, int targetW, int targetH) {
    size_t w = (size_t)targetW;
    size_t h = (size_t)targetH;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        NULL, w, h, 8, w * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), src);
    CGImageRef scaled = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return scaled;
}

NSDictionary *SpecularMediaConvertImage(NSString *inPath,
                                        NSString *outPath,
                                        NSString *format,
                                        int maxWidth,
                                        int maxHeight,
                                        double quality,
                                        BOOL stripMetadata) {
    NSString *uti = sm_uti_for_format(format);
    if (!uti) {
        return @{ @"ok": @(NO), @"error": @"unknown_image_format", @"format": format ?: @"" };
    }
    if (!sm_image_encoder_supported(uti)) {
        return @{ @"ok": @(NO), @"error": @"encoder_unsupported", @"uti": uti, @"format": format ?: @"" };
    }
    if (!inPath || ![[NSFileManager defaultManager] fileExistsAtPath:inPath]) {
        return @{ @"ok": @(NO), @"error": @"file_not_found" };
    }

    NSURL *inURL = [NSURL fileURLWithPath:inPath];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)inURL, NULL);
    if (!src) return @{ @"ok": @(NO), @"error": @"decode_failed" };

    CFDictionaryRef propsCF = CGImageSourceCopyPropertiesAtIndex(src, 0, NULL);
    NSDictionary *props = propsCF ? [(__bridge NSDictionary *)propsCF copy] : @{};
    if (propsCF) CFRelease(propsCF);

    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!img) return @{ @"ok": @(NO), @"error": @"image_decode_failed" };

    int srcW = (int)CGImageGetWidth(img);
    int srcH = (int)CGImageGetHeight(img);
    int dstW = srcW;
    int dstH = srcH;
    if (maxWidth > 0 || maxHeight > 0) {
        double sw = (maxWidth > 0 && srcW > maxWidth) ? ((double)maxWidth / (double)srcW) : 1.0;
        double sh = (maxHeight > 0 && srcH > maxHeight) ? ((double)maxHeight / (double)srcH) : 1.0;
        double scale = fmin(sw, sh);
        if (scale < 1.0) {
            dstW = (int)fmax(1.0, round((double)srcW * scale));
            dstH = (int)fmax(1.0, round((double)srcH * scale));
        }
    }

    CGImageRef toWrite = img;
    BOOL needReleaseScaled = NO;
    if (dstW != srcW || dstH != srcH) {
        CGImageRef scaled = sm_resize_cgimage(img, dstW, dstH);
        if (!scaled) {
            CGImageRelease(img);
            return @{ @"ok": @(NO), @"error": @"resize_failed" };
        }
        toWrite = scaled;
        needReleaseScaled = YES;
    }

    NSString *err = nil;
    BOOL wrote = sm_write_cgimage_atomic(toWrite, outPath, uti, quality, stripMetadata, props, &err);
    if (needReleaseScaled) CGImageRelease(toWrite);
    CGImageRelease(img);
    if (!wrote) {
        return @{ @"ok": @(NO), @"error": err ?: @"write_failed" };
    }

    NSDictionary *ver = SpecularMediaVerifyImage(outPath);
    if (![ver[@"ok"] boolValue]) {
        return @{ @"ok": @(NO), @"error": @"post_write_verify_failed", @"verify": ver };
    }
    if (stripMetadata && [ver[@"gps_keys"] intValue] != 0) {
        return @{ @"ok": @(NO), @"error": @"residual_gps_metadata", @"verify": ver };
    }
    return @{
        @"ok": @(YES),
        @"op": @"convert-image",
        @"format": [format lowercaseString],
        @"uti": uti,
        @"output": outPath,
        @"width": ver[@"width"],
        @"height": ver[@"height"],
        @"bytes": ver[@"bytes"],
        @"gps_keys": ver[@"gps_keys"]
    };
}

NSDictionary *SpecularMediaStripMetadata(NSString *inPath, NSString *outPath) {
    NSString *ext = [[outPath pathExtension] lowercaseString];
    if (ext.length == 0) ext = [[inPath pathExtension] lowercaseString];
    if (!sm_uti_for_format(ext)) ext = @"png";
    return SpecularMediaConvertImage(inPath, outPath, ext, 0, 0, 0.92, YES);
}

static NSArray<AVAssetTrack *> *sm_load_tracks(AVURLAsset *asset, AVMediaType type) {
    __block NSArray<AVAssetTrack *> *res = @[];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [asset loadTracksWithMediaType:type completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *err) {
        if (!err && tracks) res = tracks;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    return res;
}

NSDictionary *SpecularMediaVerifyAV(NSString *path) {
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return @{ @"ok": @(NO), @"error": @"file_not_found" };
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block double durSec = 0.0;
    __block int vidW = 0;
    __block int vidH = 0;
    __block BOOL hasVideo = NO;
    __block BOOL hasAudio = NO;
    __block BOOL loadOk = NO;

    [asset loadValuesAsynchronouslyForKeys:@[@"duration", @"tracks"] completionHandler:^{
        NSError *err1 = nil;
        NSError *err2 = nil;
        AVKeyValueStatus s1 = [asset statusOfValueForKey:@"duration" error:&err1];
        AVKeyValueStatus s2 = [asset statusOfValueForKey:@"tracks" error:&err2];
        if (s1 == AVKeyValueStatusLoaded && s2 == AVKeyValueStatusLoaded) {
            CMTime dur = asset.duration;
            if (CMTIME_IS_NUMERIC(dur)) {
                durSec = CMTimeGetSeconds(dur);
            }
            NSArray<AVAssetTrack *> *vTracks = sm_load_tracks(asset, AVMediaTypeVideo);
            NSArray<AVAssetTrack *> *aTracks = sm_load_tracks(asset, AVMediaTypeAudio);
            hasVideo = (vTracks.count > 0);
            hasAudio = (aTracks.count > 0);
            if (hasVideo) {
                CGSize sz = vTracks[0].naturalSize;
                vidW = (int)llround(fabs(sz.width));
                vidH = (int)llround(fabs(sz.height));
            }
            loadOk = (hasVideo || hasAudio);
        }
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));

    return @{
        @"ok": @(loadOk),
        @"bytes": @(sm_file_size(path)),
        @"duration_sec": @(durSec),
        @"has_video": @(hasVideo),
        @"has_audio": @(hasAudio),
        @"width": @(vidW),
        @"height": @(vidH)
    };
}

NSDictionary *SpecularMediaTranscodeVideo(NSString *inPath,
                                          NSString *outPath,
                                          NSString *codec,
                                          double startSec,
                                          double durationSec) {
    NSString *preset = sm_export_preset_for_codec(codec);
    if (!preset) {
        return @{ @"ok": @(NO), @"error": @"unknown_video_codec", @"codec": codec ?: @"" };
    }
    if (!sm_export_preset_supported(preset)) {
        return @{ @"ok": @(NO), @"error": @"video_codec_unsupported", @"codec": codec ?: @"" };
    }
    if (!inPath || ![[NSFileManager defaultManager] fileExistsAtPath:inPath]) {
        return @{ @"ok": @(NO), @"error": @"file_not_found" };
    }

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:inPath] options:nil];
    AVAssetExportSession *session = [AVAssetExportSession exportSessionWithAsset:asset presetName:preset];
    if (!session) {
        return @{ @"ok": @(NO), @"error": @"export_session_failed", @"codec": codec ?: @"" };
    }

    NSString *ext = [[outPath pathExtension] lowercaseString];
    AVFileType ft = ([ext isEqualToString:@"mov"] || [[codec lowercaseString] isEqualToString:@"prores"])
        ? AVFileTypeQuickTimeMovie : AVFileTypeMPEG4;
    if (![session.supportedFileTypes containsObject:ft]) {
        ft = session.supportedFileTypes.firstObject ?: AVFileTypeQuickTimeMovie;
    }

    NSString *tmpPath = [NSString stringWithFormat:@"%@.tmp.%d.%@", outPath, getpid(),
                         (ft == AVFileTypeQuickTimeMovie ? @"mov" : @"mp4")];
    [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
    session.outputURL = [NSURL fileURLWithPath:tmpPath];
    session.outputFileType = ft;
    session.shouldOptimizeForNetworkUse = YES;

    if (durationSec > 0.0 || startSec > 0.0) {
        double total = CMTIME_IS_NUMERIC(asset.duration) ? CMTimeGetSeconds(asset.duration) : 0.0;
        double s = fmax(0.0, startSec);
        double d = (durationSec > 0.0) ? durationSec : fmax(0.0, total - s);
        if (total > 0.0 && s + d > total) d = fmax(0.0, total - s);
        CMTime start = CMTimeMakeWithSeconds(s, 600);
        CMTime dur = CMTimeMakeWithSeconds(d, 600);
        session.timeRange = CMTimeRangeMake(start, dur);
    }

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [session exportAsynchronouslyWithCompletionHandler:^{
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));

    if (session.status != AVAssetExportSessionStatusCompleted) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        return @{
            @"ok": @(NO),
            @"error": @"transcode_failed",
            @"detail": session.error.localizedDescription ?: @"export_incomplete"
        };
    }

    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
    NSError *mvErr = nil;
    if (![[NSFileManager defaultManager] moveItemAtPath:tmpPath toPath:outPath error:&mvErr]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        return @{ @"ok": @(NO), @"error": @"atomic_move_failed" };
    }

    NSDictionary *ver = SpecularMediaVerifyAV(outPath);
    if (![ver[@"ok"] boolValue]) {
        return @{ @"ok": @(NO), @"error": @"post_write_verify_failed", @"verify": ver };
    }
    return @{
        @"ok": @(YES),
        @"op": @"transcode-video",
        @"codec": [codec lowercaseString],
        @"output": outPath,
        @"bytes": ver[@"bytes"],
        @"duration_sec": ver[@"duration_sec"],
        @"width": ver[@"width"],
        @"height": ver[@"height"]
    };
}

static BOOL sm_write_normalized_wav(AVURLAsset *asset,
                                    NSString *outPath,
                                    BOOL normalize,
                                    double targetPeakDB,
                                    double targetRmsDB,
                                    double *peakAfterOut,
                                    double *rmsAfterOut,
                                    NSString **errOut) {
    NSArray<AVAssetTrack *> *tracks = sm_load_tracks(asset, AVMediaTypeAudio);
    if (tracks.count == 0) {
        if (errOut) *errOut = @"no_audio_track";
        return NO;
    }

    NSError *rErr = nil;
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&rErr];
    if (!reader) {
        if (errOut) *errOut = @"reader_init_failed";
        return NO;
    }

    double sampleRate = 48000.0;
    int channels = 2;
    NSDictionary *readSettings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @(sampleRate),
        AVNumberOfChannelsKey: @(channels),
        AVLinearPCMBitDepthKey: @(32),
        AVLinearPCMIsFloatKey: @(YES),
        AVLinearPCMIsBigEndianKey: @(NO),
        AVLinearPCMIsNonInterleaved: @(NO)
    };
    AVAssetReaderTrackOutput *out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tracks[0]
                                                                              outputSettings:readSettings];
    [reader addOutput:out];
    if (![reader startReading]) {
        if (errOut) *errOut = @"reader_start_failed";
        return NO;
    }

    NSMutableData *pcm = [NSMutableData data];
    while (reader.status == AVAssetReaderStatusReading) {
        CMSampleBufferRef sbuf = [out copyNextSampleBuffer];
        if (!sbuf) break;
        CMBlockBufferRef bbuf = CMSampleBufferGetDataBuffer(sbuf);
        if (bbuf) {
            size_t len = CMBlockBufferGetDataLength(bbuf);
            if (len > 0) {
                NSMutableData *chunk = [NSMutableData dataWithLength:len];
                CMBlockBufferCopyDataBytes(bbuf, 0, len, chunk.mutableBytes);
                [pcm appendData:chunk];
            }
        }
        CFRelease(sbuf);
    }

    size_t sampleCount = pcm.length / sizeof(float);
    if (sampleCount == 0) {
        if (errOut) *errOut = @"empty_audio_samples";
        return NO;
    }

    float *samples = (float *)pcm.mutableBytes;
    double peak = 0.0;
    double sumSq = 0.0;
    for (size_t i = 0; i < sampleCount; i++) {
        double v = (double)samples[i];
        double a = fabs(v);
        if (a > peak) peak = a;
        sumSq += v * v;
    }
    double rms = sqrt(sumSq / (double)sampleCount);

    double gain = 1.0;
    if (normalize && peak > 1e-6 && rms > 1e-6) {
        double desiredPeak = pow(10.0, targetPeakDB / 20.0);
        double desiredRms = pow(10.0, targetRmsDB / 20.0);
        double gPeak = desiredPeak / peak;
        double gRms = desiredRms / rms;
        gain = fmin(gPeak, gRms);
        if (gain * peak > 0.988) gain = 0.988 / peak; // safety ceiling ~ -0.1 dBFS
    }

    double peakAfter = 0.0;
    double sumSqAfter = 0.0;
    for (size_t i = 0; i < sampleCount; i++) {
        double v = (double)samples[i] * gain;
        if (v > 0.999) v = 0.999;
        if (v < -0.999) v = -0.999;
        samples[i] = (float)v;
        double a = fabs(v);
        if (a > peakAfter) peakAfter = a;
        sumSqAfter += v * v;
    }
    double rmsAfter = sqrt(sumSqAfter / (double)sampleCount);
    if (peakAfterOut) *peakAfterOut = peakAfter;
    if (rmsAfterOut) *rmsAfterOut = rmsAfter;

    // Write 16-bit PCM RIFF/WAVE file atomically.
    NSString *tmpPath = [NSString stringWithFormat:@"%@.tmp.%d", outPath, getpid()];
    uint32_t dataBytes = (uint32_t)(sampleCount * sizeof(int16_t));
    uint32_t riffSize = 36 + dataBytes;
    uint32_t fmtSize = 16;
    uint16_t audioFmt = 1;
    uint16_t ch16 = (uint16_t)channels;
    uint32_t sr32 = (uint32_t)sampleRate;
    uint32_t byteRate = sr32 * ch16 * 2;
    uint16_t blockAlign = ch16 * 2;
    uint16_t bitsPerSample = 16;

    NSMutableData *wav = [NSMutableData dataWithCapacity:44 + dataBytes];
    [wav appendBytes:"RIFF" length:4];
    [wav appendBytes:&riffSize length:4];
    [wav appendBytes:"WAVEfmt " length:8];
    [wav appendBytes:&fmtSize length:4];
    [wav appendBytes:&audioFmt length:2];
    [wav appendBytes:&ch16 length:2];
    [wav appendBytes:&sr32 length:4];
    [wav appendBytes:&byteRate length:4];
    [wav appendBytes:&blockAlign length:2];
    [wav appendBytes:&bitsPerSample length:2];
    [wav appendBytes:"data" length:4];
    [wav appendBytes:&dataBytes length:4];

    NSMutableData *i16 = [NSMutableData dataWithLength:dataBytes];
    int16_t *dst = (int16_t *)i16.mutableBytes;
    for (size_t i = 0; i < sampleCount; i++) {
        dst[i] = (int16_t)llround((double)samples[i] * 32767.0);
    }
    [wav appendData:i16];

    if (![wav writeToFile:tmpPath atomically:YES]) {
        if (errOut) *errOut = @"wav_write_failed";
        return NO;
    }
    [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
    if (![[NSFileManager defaultManager] moveItemAtPath:tmpPath toPath:outPath error:nil]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        if (errOut) *errOut = @"atomic_move_failed";
        return NO;
    }
    return YES;
}

NSDictionary *SpecularMediaExtractNormalizeAudio(NSString *inPath,
                                                 NSString *outPath,
                                                 NSString *format,
                                                 BOOL normalize,
                                                 double targetPeakDB,
                                                 double targetRmsDB) {
    NSString *low = [[format lowercaseString] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!inPath || ![[NSFileManager defaultManager] fileExistsAtPath:inPath]) {
        return @{ @"ok": @(NO), @"error": @"file_not_found" };
    }
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:inPath] options:nil];

    if ([low isEqualToString:@"wav"]) {
        double pAfter = 0.0;
        double rAfter = 0.0;
        NSString *err = nil;
        if (!sm_write_normalized_wav(asset, outPath, normalize, targetPeakDB, targetRmsDB,
                                     &pAfter, &rAfter, &err)) {
            return @{ @"ok": @(NO), @"error": err ?: @"wav_extract_failed" };
        }
        NSDictionary *ver = SpecularMediaVerifyAV(outPath);
        if (![ver[@"ok"] boolValue] || ![ver[@"has_audio"] boolValue]) {
            return @{ @"ok": @(NO), @"error": @"post_write_verify_failed", @"verify": ver };
        }
        return @{
            @"ok": @(YES),
            @"op": @"extract-audio",
            @"format": @"wav",
            @"output": outPath,
            @"normalized": @(normalize),
            @"peak_after": @(pAfter),
            @"rms_after": @(rAfter),
            @"duration_sec": ver[@"duration_sec"],
            @"bytes": ver[@"bytes"]
        };
    }

    if ([low isEqualToString:@"m4a"]) {
        NSString *tmpWav = [NSString stringWithFormat:@"%@.norm.%d.wav", outPath, getpid()];
        NSString *sourcePath = inPath;
        double pAfter = 0.0;
        double rAfter = 0.0;
        if (normalize) {
            NSString *err = nil;
            if (!sm_write_normalized_wav(asset, tmpWav, YES, targetPeakDB, targetRmsDB,
                                         &pAfter, &rAfter, &err)) {
                return @{ @"ok": @(NO), @"error": err ?: @"normalize_failed" };
            }
            sourcePath = tmpWav;
        }
        AVURLAsset *srcAsset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:sourcePath] options:nil];
        AVAssetExportSession *session = [AVAssetExportSession exportSessionWithAsset:srcAsset
                                                                          presetName:AVAssetExportPresetAppleM4A];
        if (!session) {
            [[NSFileManager defaultManager] removeItemAtPath:tmpWav error:nil];
            return @{ @"ok": @(NO), @"error": @"m4a_export_unsupported" };
        }
        NSString *tmpOut = [NSString stringWithFormat:@"%@.tmp.%d.m4a", outPath, getpid()];
        [[NSFileManager defaultManager] removeItemAtPath:tmpOut error:nil];
        session.outputURL = [NSURL fileURLWithPath:tmpOut];
        session.outputFileType = AVFileTypeAppleM4A;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [session exportAsynchronouslyWithCompletionHandler:^{
            dispatch_semaphore_signal(sem);
        }];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC));
        [[NSFileManager defaultManager] removeItemAtPath:tmpWav error:nil];

        if (session.status != AVAssetExportSessionStatusCompleted) {
            [[NSFileManager defaultManager] removeItemAtPath:tmpOut error:nil];
            return @{ @"ok": @(NO), @"error": @"m4a_export_failed" };
        }
        [[NSFileManager defaultManager] removeItemAtPath:outPath error:nil];
        if (![[NSFileManager defaultManager] moveItemAtPath:tmpOut toPath:outPath error:nil]) {
            [[NSFileManager defaultManager] removeItemAtPath:tmpOut error:nil];
            return @{ @"ok": @(NO), @"error": @"atomic_move_failed" };
        }
        NSDictionary *ver = SpecularMediaVerifyAV(outPath);
        if (![ver[@"ok"] boolValue] || ![ver[@"has_audio"] boolValue]) {
            return @{ @"ok": @(NO), @"error": @"post_write_verify_failed", @"verify": ver };
        }
        return @{
            @"ok": @(YES),
            @"op": @"extract-audio",
            @"format": @"m4a",
            @"output": outPath,
            @"normalized": @(normalize),
            @"peak_after": @(pAfter),
            @"rms_after": @(rAfter),
            @"duration_sec": ver[@"duration_sec"],
            @"bytes": ver[@"bytes"]
        };
    }

    return @{ @"ok": @(NO), @"error": @"unsupported_audio_format", @"format": format ?: @"" };
}

static NSString *sm_dict_to_json(NSDictionary *dict) {
    if (!dict) return @"{\"ok\":false,\"executed\":false,\"error\":\"null_result\"}";
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!data) return @"{\"ok\":false,\"executed\":false,\"error\":\"json_encode_failed\"}";
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static NSDictionary *sm_parse_json_dict(NSString *raw) {
    if (!raw || raw.length == 0) return @{};
    NSData *d = [raw dataUsingEncoding:NSUTF8StringEncoding];
    if (!d) return @{};
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : @{};
}

NSString *SpecularMediaDispatchWorkerJSON(NSString *subOp, NSString *argsJson, BOOL *okOut) {
    NSString *op = subOp ?: @"";
    if ([op isEqualToString:@"capabilities"]) {
        NSString *base = SpecularMediaProbeCapabilitiesJSON();
        NSMutableDictionary *d = [sm_parse_json_dict(base) mutableCopy];
        d[@"status"] = @"capability_descriptor";
        d[@"descriptor_only"] = @(YES);
        d[@"executed"] = @(NO);
        if (okOut) *okOut = [d[@"ok"] boolValue];
        return sm_dict_to_json(d);
    }

    NSDictionary *args = sm_parse_json_dict(argsJson);
    NSString *inPath = [args[@"input"] isKindOfClass:[NSString class]] ? args[@"input"] : @"";
    NSString *outPath = [args[@"output"] isKindOfClass:[NSString class]] ? args[@"output"] : @"";
    NSDictionary *res = nil;

    if ([op isEqualToString:@"convert"]) {
        NSString *fmt = [args[@"format"] isKindOfClass:[NSString class]] ? args[@"format"] : @"";
        if (fmt.length == 0) fmt = [[outPath pathExtension] lowercaseString];
        int maxW = args[@"max_width"] ? [args[@"max_width"] intValue] : 0;
        int maxH = args[@"max_height"] ? [args[@"max_height"] intValue] : 0;
        double q = args[@"quality"] ? [args[@"quality"] doubleValue] : 0.92;
        BOOL strip = args[@"strip_metadata"] ? [args[@"strip_metadata"] boolValue] : NO;
        res = SpecularMediaConvertImage(inPath, outPath, fmt, maxW, maxH, q, strip);
    } else if ([op isEqualToString:@"resize"]) {
        NSString *fmt = [args[@"format"] isKindOfClass:[NSString class]] ? args[@"format"] : @"";
        if (fmt.length == 0) fmt = [[outPath pathExtension] lowercaseString];
        if (fmt.length == 0) fmt = @"png";
        int maxW = args[@"max_width"] ? [args[@"max_width"] intValue] : 0;
        int maxH = args[@"max_height"] ? [args[@"max_height"] intValue] : 0;
        res = SpecularMediaConvertImage(inPath, outPath, fmt, maxW, maxH, 0.92, NO);
    } else if ([op isEqualToString:@"strip-exif"]) {
        res = SpecularMediaStripMetadata(inPath, outPath);
    } else if ([op isEqualToString:@"transcode"]) {
        NSString *codec = [args[@"codec"] isKindOfClass:[NSString class]] ? args[@"codec"] : @"h264";
        res = SpecularMediaTranscodeVideo(inPath, outPath, codec, 0.0, 0.0);
    } else if ([op isEqualToString:@"trim"]) {
        NSString *codec = [args[@"codec"] isKindOfClass:[NSString class]] ? args[@"codec"] : @"h264";
        double startSec = args[@"start_sec"] ? [args[@"start_sec"] doubleValue] : 0.0;
        double durSec = args[@"duration_sec"] ? [args[@"duration_sec"] doubleValue] : 0.0;
        res = SpecularMediaTranscodeVideo(inPath, outPath, codec, startSec, durSec);
    } else if ([op isEqualToString:@"extract-audio"]) {
        NSString *fmt = [args[@"format"] isKindOfClass:[NSString class]] ? args[@"format"] : @"";
        if (fmt.length == 0) fmt = [[outPath pathExtension] lowercaseString];
        if (fmt.length == 0) fmt = @"m4a";
        res = SpecularMediaExtractNormalizeAudio(inPath, outPath, fmt, NO, -1.0, -14.0);
    } else if ([op isEqualToString:@"normalize-audio"]) {
        NSString *fmt = [args[@"format"] isKindOfClass:[NSString class]] ? args[@"format"] : @"";
        if (fmt.length == 0) fmt = [[outPath pathExtension] lowercaseString];
        if (fmt.length == 0) fmt = @"wav";
        double tp = args[@"target_peak_db"] ? [args[@"target_peak_db"] doubleValue] : -1.0;
        double tr = args[@"target_rms_db"] ? [args[@"target_rms_db"] doubleValue] : -14.0;
        res = SpecularMediaExtractNormalizeAudio(inPath, outPath, fmt, YES, tp, tr);
    } else if ([op isEqualToString:@"verify-image"]) {
        res = SpecularMediaVerifyImage(inPath);
    } else if ([op isEqualToString:@"verify-av"]) {
        res = SpecularMediaVerifyAV(inPath);
    } else {
        if (okOut) *okOut = NO;
        return sm_dict_to_json(@{
            @"ok": @(NO),
            @"executed": @(NO),
            @"error": @"unknown_media_subcommand",
            @"sub": op
        });
    }

    NSMutableDictionary *out = [res mutableCopy];
    BOOL ok = [out[@"ok"] boolValue];
    out[@"executed"] = @(ok);
    out[@"descriptor_only"] = @(NO);
    if (okOut) *okOut = ok;
    return sm_dict_to_json(out);
}
