#ifndef SPECULAR_FORGE_MEDIA_H
#define SPECULAR_FORGE_MEDIA_H

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Runtime capability probe for ImageIO / AVFoundation / AudioToolbox encoders.
// Returns a JSON string describing host support for image, video, and audio codecs.
NSString *SpecularMediaProbeCapabilitiesJSON(void);

// Convert and optionally target-box resize an image (png, jpeg, heic, webp, avif).
// Rejects unsupported output formats cleanly rather than failing late.
NSDictionary *SpecularMediaConvertImage(NSString *inPath,
                                        NSString *outPath,
                                        NSString *format,
                                        int maxWidth,
                                        int maxHeight,
                                        double quality,
                                        BOOL stripMetadata);

// Strip EXIF, GPS, TIFF, IPTC, and MakerApple metadata and independently verify
// that zero residual GPS/EXIF location tags exist in the output file.
NSDictionary *SpecularMediaStripMetadata(NSString *inPath, NSString *outPath);

// Independently decode an image output and report format, dimensions, byte size,
// and residual GPS/EXIF/TIFF key counts.
NSDictionary *SpecularMediaVerifyImage(NSString *path);

// Transcode (h264, hevc, prores) and optionally frame-accurately trim a video.
NSDictionary *SpecularMediaTranscodeVideo(NSString *inPath,
                                          NSString *outPath,
                                          NSString *codec,
                                          double startSec,
                                          double durationSec);

// Extract audio track to .m4a (aac) or .wav (pcm) with optional peak/RMS
// loudness normalization.
NSDictionary *SpecularMediaExtractNormalizeAudio(NSString *inPath,
                                                 NSString *outPath,
                                                 NSString *format,
                                                 BOOL normalize,
                                                 double targetPeakDB,
                                                 double targetRmsDB);

// Independently decode an AV output (.mp4/.mov/.m4a/.wav) and verify duration,
// dimensions (for video), audio track presence, and byte size.
NSDictionary *SpecularMediaVerifyAV(NSString *path);

// Unified JSON worker dispatcher used by workers_and_reel.m and NSServices.
NSString * _Nonnull SpecularMediaDispatchWorkerJSON(NSString * _Nonnull subOp, NSString * _Nonnull argsJson, BOOL * _Nullable okOut);

#ifdef __cplusplus
}
#endif

#endif // SPECULAR_FORGE_MEDIA_H
