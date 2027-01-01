#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

// ============================================================================
// B04: Durable WAL Storage Transaction Engine
//   prepare -> stage_on_dest_vol -> validate -> atomic_publish -> commit
//   + statfs volume check, O_CREAT|O_EXCL atomic sibling reservation,
//     cross-volume SHA-256 copy verification, idempotent crash recovery,
//     and conflict-safe undo.
// ============================================================================

static const uint32_t kSpecularTxSchemaVersion = 1;

static BOOL SpecularTxFsyncDir(NSString *dirPath) {
    int dfd = open(dirPath.fileSystemRepresentation, O_RDONLY);
    if (dfd < 0) return NO;
    int rc = fsync(dfd);
    close(dfd);
    return rc == 0;
}

static NSString *SpecularTxSHA256File(NSString *path, uint64_t *outBytes) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd < 0) return nil;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buf[65536];
    uint64_t total = 0;
    for (;;) {
        ssize_t n = read(fd, buf, sizeof(buf));
        if (n < 0) {
            if (errno == EINTR) continue;
            close(fd);
            return nil;
        }
        if (n == 0) break;
        CC_SHA256_Update(&ctx, buf, (CC_LONG)n);
        total += (uint64_t)n;
    }
    close(fd);
    if (outBytes) *outBytes = total;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static BOOL SpecularTxSameVolume(NSString *pathA, NSString *pathB) {
    struct statfs a, b;
    if (statfs(pathA.fileSystemRepresentation, &a) != 0) return NO;
    if (statfs(pathB.fileSystemRepresentation, &b) != 0) return NO;
    return (a.f_fsid.val[0] == b.f_fsid.val[0]) && (a.f_fsid.val[1] == b.f_fsid.val[1]);
}

static BOOL SpecularTxAppendWAL(NSString *journalPath, NSDictionary *entry) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
    if (!json) return NO;
    int fd = open(journalPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0) return NO;
    BOOL ok = YES;
    ssize_t w1 = write(fd, json.bytes, json.length);
    ssize_t w2 = write(fd, "\n", 1);
    if (w1 != (ssize_t)json.length || w2 != 1) {
        ok = NO;
    } else if (fsync(fd) != 0) {
        ok = NO;
    }
    close(fd);
    if (ok) {
        SpecularTxFsyncDir(journalPath.stringByDeletingLastPathComponent);
    }
    return ok;
}

static NSDictionary<NSNumber *, NSDictionary *> *SpecularTxLoadLatestStates(NSString *journalPath) {
    NSString *raw = [NSString stringWithContentsOfFile:journalPath encoding:NSUTF8StringEncoding error:nil];
    if (raw.length == 0) {
        return @{};
    }
    NSMutableDictionary<NSNumber *, NSDictionary *> *latest = [NSMutableDictionary dictionary];
    for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if (line.length == 0) continue;
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([obj isKindOfClass:[NSDictionary class]] && obj[@"tx_id"]) {
            latest[obj[@"tx_id"]] = obj;
        }
    }
    return latest;
}

// Race-safe output path reservation using O_CREAT | O_EXCL
static NSString *SpecularTxReserveOutputPath(NSString *destDir,
                                             NSString *stem,
                                             NSString *ext,
                                             int *outFd) {
    for (uint64_t attempt = 1; attempt <= 1024; attempt++) {
        NSString *name = (attempt == 1)
            ? (ext.length > 0 ? [NSString stringWithFormat:@"%@.%@", stem, ext] : stem)
            : (ext.length > 0 ? [NSString stringWithFormat:@"%@-%llu.%@", stem, (unsigned long long)attempt, ext]
                              : [NSString stringWithFormat:@"%@-%llu", stem, (unsigned long long)attempt]);
        NSString *candidate = [destDir stringByAppendingPathComponent:name];
        int fd = open(candidate.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0644);
        if (fd >= 0) {
            if (outFd) *outFd = fd;
            else close(fd);
            return candidate;
        }
        if (errno != EEXIST) {
            return nil;
        }
    }
    return nil;
}

static BOOL SpecularTxCopyVerified(NSString *srcPath,
                                   int dstFd,
                                   NSString *expectedSha256,
                                   BOOL simulateEnospc,
                                   int *outErrno) {
    if (simulateEnospc) {
        if (outErrno) *outErrno = ENOSPC;
        return NO;
    }
    int sfd = open(srcPath.fileSystemRepresentation, O_RDONLY);
    if (sfd < 0) {
        if (outErrno) *outErrno = errno;
        return NO;
    }
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buf[65536];
    for (;;) {
        ssize_t n = read(sfd, buf, sizeof(buf));
        if (n < 0) {
            if (errno == EINTR) continue;
            if (outErrno) *outErrno = errno;
            close(sfd);
            return NO;
        }
        if (n == 0) break;
        CC_SHA256_Update(&ctx, buf, (CC_LONG)n);
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = write(dstFd, buf + off, (size_t)(n - off));
            if (w < 0) {
                if (errno == EINTR) continue;
                if (outErrno) *outErrno = errno;
                close(sfd);
                return NO;
            }
            off += w;
        }
    }
    close(sfd);
    if (fsync(dstFd) != 0) {
        if (outErrno) *outErrno = errno;
        return NO;
    }
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    if (expectedSha256.length > 0 && ![hex isEqualToString:expectedSha256]) {
        if (outErrno) *outErrno = EIO;
        return NO;
    }
    return YES;
}

// Execute a durable copy/publish transaction.
// Returns YES on commit; writes final committed dst path to *outCommittedPath.
BOOL SpecularTxExecuteCopy(NSString *journalPath,
                           uint64_t txId,
                           NSString *srcPath,
                           NSString *destDir,
                           NSString *stem,
                           NSString *ext,
                           BOOL simulateEnospc,
                           NSString **outCommittedPath,
                           NSString **outError) {
    NSFileManager *fm = [NSFileManager defaultManager];
    uint64_t srcBytes = 0;
    NSString *srcSha = SpecularTxSHA256File(srcPath, &srcBytes);
    if (!srcSha) {
        if (outError) *outError = @"src_unreadable";
        return NO;
    }
    BOOL sameVol = SpecularTxSameVolume(srcPath.stringByDeletingLastPathComponent, destDir);
    NSString *stageDir = [destDir stringByAppendingPathComponent:@".specular-stage"];
    [fm createDirectoryAtPath:stageDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *stagePath = [stageDir stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"tx-%llu.stage", (unsigned long long)txId]];

    // 1. PREPARE
    SpecularTxAppendWAL(journalPath, @{
        @"tx_id": @(txId), @"schema_version": @(kSpecularTxSchemaVersion),
        @"phase": @"prepared", @"src_path": srcPath, @"stage_path": stagePath,
        @"expected_sha256": srcSha, @"bytes": @(srcBytes), @"cross_volume": @(!sameVol)
    });

    // 2. STAGE on destination volume
    int stageFd = open(stagePath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (stageFd < 0) {
        SpecularTxAppendWAL(journalPath, @{
            @"tx_id": @(txId), @"phase": @"failed", @"error_code": @"stage_create_failed"
        });
        if (outError) *outError = @"stage_create_failed";
        return NO;
    }
    int copyErr = 0;
    BOOL stagedOk = SpecularTxCopyVerified(srcPath, stageFd, srcSha, simulateEnospc, &copyErr);
    close(stageFd);
    if (!stagedOk) {
        unlink(stagePath.fileSystemRepresentation);
        NSString *code = (copyErr == ENOSPC) ? @"ENOSPC" : @"stage_write_failed";
        SpecularTxAppendWAL(journalPath, @{
            @"tx_id": @(txId), @"phase": @"rolled_back", @"error_code": code
        });
        if (outError) *outError = code;
        return NO;
    }
    SpecularTxAppendWAL(journalPath, @{
        @"tx_id": @(txId), @"phase": @"staged", @"stage_path": stagePath, @"expected_sha256": srcSha
    });

    // 3. VALIDATE staged checksum on disk
    uint64_t stagedBytes = 0;
    NSString *stagedSha = SpecularTxSHA256File(stagePath, &stagedBytes);
    if (!stagedSha || stagedBytes != srcBytes || ![stagedSha isEqualToString:srcSha]) {
        unlink(stagePath.fileSystemRepresentation);
        SpecularTxAppendWAL(journalPath, @{
            @"tx_id": @(txId), @"phase": @"rolled_back", @"error_code": @"validation_mismatch"
        });
        if (outError) *outError = @"validation_mismatch";
        return NO;
    }
    SpecularTxAppendWAL(journalPath, @{
        @"tx_id": @(txId), @"phase": @"validated", @"stage_path": stagePath, @"expected_sha256": srcSha
    });

    // 4. ATOMIC PUBLISH via O_CREAT|O_EXCL reservation + same-volume rename
    int resvFd = -1;
    NSString *dstPath = SpecularTxReserveOutputPath(destDir, stem, ext, &resvFd);
    if (!dstPath) {
        unlink(stagePath.fileSystemRepresentation);
        SpecularTxAppendWAL(journalPath, @{
            @"tx_id": @(txId), @"phase": @"rolled_back", @"error_code": @"reserve_failed"
        });
        if (outError) *outError = @"reserve_failed";
        return NO;
    }
    close(resvFd);
    if (rename(stagePath.fileSystemRepresentation, dstPath.fileSystemRepresentation) != 0) {
        unlink(dstPath.fileSystemRepresentation);
        unlink(stagePath.fileSystemRepresentation);
        SpecularTxAppendWAL(journalPath, @{
            @"tx_id": @(txId), @"phase": @"rolled_back", @"error_code": @"publish_rename_failed"
        });
        if (outError) *outError = @"publish_rename_failed";
        return NO;
    }
    SpecularTxFsyncDir(destDir);
    SpecularTxAppendWAL(journalPath, @{
        @"tx_id": @(txId), @"phase": @"published", @"dst_path": dstPath, @"expected_sha256": srcSha
    });

    // 5. COMMIT
    SpecularTxAppendWAL(journalPath, @{
        @"tx_id": @(txId), @"phase": @"committed", @"dst_path": dstPath, @"expected_sha256": srcSha
    });
    if (outCommittedPath) *outCommittedPath = dstPath;
    return YES;
}

// Idempotent crash recovery: safe to call repeatedly on startup.
NSUInteger SpecularTxRecoverJournal(NSString *journalPath) {
    NSDictionary<NSNumber *, NSDictionary *> *latest = SpecularTxLoadLatestStates(journalPath);
    NSUInteger actions = 0;
    for (NSNumber *txId in latest) {
        NSDictionary *rec = latest[txId];
        NSString *phase = rec[@"phase"] ?: @"";
        NSString *stagePath = [rec[@"stage_path"] isKindOfClass:[NSString class]] ? rec[@"stage_path"] : @"";
        if ([phase isEqualToString:@"prepared"]) {
            SpecularTxAppendWAL(journalPath, @{
                @"tx_id": txId, @"phase": @"rolled_back", @"error_code": @"recovered_prepared"
            });
            actions++;
        } else if ([phase isEqualToString:@"staged"] || [phase isEqualToString:@"validated"]) {
            if (stagePath.length > 0) {
                unlink(stagePath.fileSystemRepresentation);
            }
            SpecularTxAppendWAL(journalPath, @{
                @"tx_id": txId, @"phase": @"rolled_back", @"error_code": @"recovered_stage_removed"
            });
            actions++;
        } else if ([phase isEqualToString:@"published"]) {
            SpecularTxAppendWAL(journalPath, @{
                @"tx_id": txId, @"phase": @"committed", @"dst_path": rec[@"dst_path"] ?: @""
            });
            actions++;
        }
    }
    return actions;
}

// Conflict-safe undo: removes dst only if its SHA-256 still matches the committed hash.
BOOL SpecularTxUndo(NSString *journalPath, uint64_t txId, NSString **outError) {
    NSDictionary<NSNumber *, NSDictionary *> *latest = SpecularTxLoadLatestStates(journalPath);
    NSDictionary *rec = latest[@(txId)];
    if (!rec || ![rec[@"phase"] isEqualToString:@"committed"]) {
        if (outError) *outError = @"tx_not_committed";
        return NO;
    }
    NSString *dstPath = rec[@"dst_path"];
    NSString *expectedSha = rec[@"expected_sha256"];
    if (!dstPath.length || !expectedSha.length) {
        if (outError) *outError = @"tx_missing_metadata";
        return NO;
    }
    uint64_t curBytes = 0;
    NSString *curSha = SpecularTxSHA256File(dstPath, &curBytes);
    if (!curSha || ![curSha isEqualToString:expectedSha]) {
        // Conflict: file was modified or replaced externally — do NOT delete!
        if (outError) *outError = @"undo_conflict_hash_mismatch";
        return NO;
    }
    if (unlink(dstPath.fileSystemRepresentation) != 0) {
        if (outError) *outError = @"undo_unlink_failed";
        return NO;
    }
    SpecularTxFsyncDir(dstPath.stringByDeletingLastPathComponent);
    SpecularTxAppendWAL(journalPath, @{
        @"tx_id": @(txId), @"phase": @"undone", @"dst_path": dstPath
    });
    return YES;
}
