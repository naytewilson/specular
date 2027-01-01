// S5-05: Pure-Swift LUT4 ANE Intent Router builder for Specular v3.1.0.
// Zero Python, zero external Swift packages.
// Emits:
//   <out>/specular-intent-lut4.mlpackage
//   <out>/specular-intent-lut4.mlmodelc  (via coremlcompiler)
//   <out>/intent_labels.json
//   <out>/eval_metrics.json
//
// Build & run:
//   /usr/bin/xcrun swiftc -O scripts/build-ane-intent-lut4.swift -o /tmp/build-ane-intent-lut4
//   /tmp/build-ane-intent-lut4 --out /tmp/spec_lane_c_out

import Foundation

// MARK: - Constants & Canonical Labels

let kFeatureDim = 1024     // >= 768 required on A18 Pro so CoreML planner places conv+relu 100% on ANE
let kHiddenDim = 1024
let kOutDim = 1024         // Padded to 1024 so all 3 convs stay [1024,1024,1,1] 100% ANE
let kSpatialLen = 64       // Proven ANE-resident shape [1, 1024, 1, 64]
let kGroupSize = 8         // d047 law: 8 output rows per LUT4 group -> 128 groups
let kNumGroups = kOutDim / kGroupSize
let kNumPalettes = 16      // 2^4 for uint4

let kIntentLabels: [String] = [
    "pdf-redact-preview",   // 0
    "ocr-extract",          // 1
    "compress-10mb",        // 2
    "compact-pdf",          // 3
    "strip-metadata",       // 4
    "resize-1280",          // 5
    "encrypt-aes",          // 6
    "sha256",               // 7
    "copy-to-shelf",        // 8
    "pdf-merge",            // 9
    "transcode-h264",       // 10
    "restore-workspace",    // 11
    "none_of_above",        // 12
    "reserved_13",          // 13
    "reserved_14",          // 14
    "reserved_15"           // 15
]

let kActiveClassCount = 13

// MARK: - Shared Feature Extractor (must stay byte-identical to local_intelligence.m)

func extractTrigramFeatures(_ input: String) -> [Float] {
    var feat = [Float](repeating: 0.0, count: kFeatureDim)
    // Normalize ASCII: lowercase A-Z, keep [a-z0-9_./-], collapse other/whitespace to single ' '
    var norm: [UInt8] = []
    norm.reserveCapacity(input.utf8.count + 2)
    norm.append(0x20) // leading space sentinel
    var prevSpace = true
    for b in input.utf8 {
        var c = b
        if c >= 0x41 && c <= 0x5A { c += 32 } // A-Z -> a-z
        let isKeep = (c >= 0x61 && c <= 0x7A) ||
                     (c >= 0x30 && c <= 0x39) ||
                     c == 0x5F || c == 0x2E || c == 0x2F || c == 0x2D
        if isKeep {
            norm.append(c)
            prevSpace = false
        } else if !prevSpace {
            norm.append(0x20)
            prevSpace = true
        }
    }
    if !prevSpace {
        norm.append(0x20) // trailing space sentinel
    }

    if norm.count >= 3 {
        for i in 0..<(norm.count - 2) {
            var h: UInt32 = 2166136261
            h ^= UInt32(norm[i]);     h = h &* 16777619
            h ^= UInt32(norm[i + 1]); h = h &* 16777619
            h ^= UInt32(norm[i + 2]); h = h &* 16777619
            let idx = Int(h & 0x3FF) // mod 1024
            feat[idx] += 1.0
        }
    }

    // Word-level unigram boost (hashed into the same 1024-d non-negative space)
    var ws = 0
    while ws < norm.count {
        while ws < norm.count && norm[ws] == 0x20 { ws += 1 }
        var we = ws
        while we < norm.count && norm[we] != 0x20 { we += 1 }
        if we > ws {
            var h: UInt32 = 2166136261
            h ^= 0x77; h = h &* 16777619 // domain separator 'w'
            for j in ws..<we {
                h ^= UInt32(norm[j])
                h = h &* 16777619
            }
            let idx = Int(h & 0x3FF)
            feat[idx] += 3.0
        }
        ws = we
    }

    var sumSq: Float = 0.0
    for v in feat { sumSq += v * v }
    let invNorm = (sumSq > 1e-12) ? (1.0 / sqrtf(sumSq)) : 0.0
    if invNorm > 0.0 {
        for i in 0..<kFeatureDim { feat[i] *= invNorm }
    }
    return feat
}

// MARK: - Labeled Dataset (>= 260 utterances, deterministic held-out split >= 48)

struct Sample {
    let text: String
    let label: Int
}

func buildDataset() -> [Sample] {
    let byClass: [(Int, [String])] = [
        (0, [ // pdf-redact-preview
            "redact pii from invoice pdf",
            "redact sensitive text in this pdf",
            "black out ssn in document",
            "preview pdf redactions",
            "redact credit card numbers",
            "remove personal info from pdf preview",
            "redact names and addresses",
            "mask emails in contract pdf",
            "check redaction boxes on pdf",
            "find and redact phone numbers",
            "redact bank account from statement",
            "hide private fields before sharing pdf",
            "apply redaction preview",
            "scan pdf for pii to redact",
            "redact medical record pdf",
            "censor sensitive clauses in pdf",
            "redact tax form social security",
            "preview redaction overlay",
            "redact patient name from report",
            "sanitize pdf with redactions",
            "redact client info from proposal",
            "mask confidential numbers pdf",
            "redact ids on scanned form",
            "blur private text in pdf preview",
            "show pii redaction preview",
            "redact confidential pdf fields",
            "preview redaction marks on document",
            "mask ssn and email in pdf",
            "redact sensitive info preview",
            "hide pii before pdf export"
        ]),
        (1, [ // ocr-extract
            "ocr this screenshot",
            "extract text from image",
            "read text in scanned pdf",
            "run ocr on receipt photo",
            "convert image to text",
            "recognize text from png",
            "grab text from screenshot",
            "ocr extract from photo",
            "copy text out of image",
            "scan text from document picture",
            "perform ocr on clipboard image",
            "extract words from jpeg",
            "transcribe text inside screenshot",
            "read printed text with ocr",
            "ocr this slide deck image",
            "get text content from image file",
            "run text recognition on scan",
            "pull text from scanned invoice",
            "ocr extract text",
            "detect text in screenshot",
            "parse text from image capture",
            "extract copyable text from png",
            "turn photo of notes into text",
            "read text from camera shot",
            "ocr the selected image",
            "extract text with ocr",
            "scan screenshot for text",
            "ocr photo to plain text",
            "read words from screenshot",
            "recognize printed text in image"
        ]),
        (2, [ // compress-10mb
            "compress video under 10mb",
            "shrink file to 10 megabytes",
            "compress to 10mb for discord",
            "make video smaller than 10mb",
            "reduce size to 10mb limit",
            "compress attachment for email 10mb",
            "squeeze clip below 10 mb",
            "fit video inside 10mb",
            "target 10mb file size",
            "compress media to 10mb",
            "downsize recording under 10mb",
            "shrink clip for slack 10mb",
            "compress export under ten megabytes",
            "reduce video bitrate to 10mb",
            "pack video into 10mb",
            "trim size below 10mb",
            "compress to fit 10mb cap",
            "make attachment under 10mb",
            "compress movie 10mb",
            "encode under 10 mb limit",
            "compress large clip to 10mb",
            "shrink attachment to 10mb max",
            "reduce mp4 under 10mb",
            "compress for email attachment 10mb",
            "hit 10mb size target",
            "compress clip under 10mb",
            "shrink video to 10mb max",
            "reduce attachment below 10mb",
            "compress recording to 10mb",
            "make clip fit 10mb limit"
        ]),
        (3, [ // compact-pdf
            "compact this pdf",
            "shrink pdf file size",
            "optimize pdf for web",
            "reduce pdf size without losing text",
            "make pdf smaller",
            "compress pdf pages",
            "slim down large pdf",
            "downsample images in pdf",
            "compact scanned pdf",
            "reduce pdf weight for email",
            "shrink pdf report",
            "optimize heavy pdf document",
            "compact presentation pdf",
            "minimize pdf storage size",
            "compress pdf attachments",
            "clean and compact pdf",
            "make invoice pdf lighter",
            "reduce megabytes of pdf",
            "deflate pdf streams",
            "smaller pdf copy",
            "compact brochure pdf",
            "optimize pdf footprint",
            "trim bloated pdf size",
            "save compact version of pdf",
            "reduce pdf disk size",
            "compact pdf document",
            "shrink large pdf file",
            "optimize pdf file size",
            "make smaller pdf version",
            "compress pdf file size"
        ]),
        (4, [ // strip-metadata
            "strip metadata from photo",
            "remove exif data",
            "clean gps location from image",
            "erase camera metadata",
            "scrub file metadata",
            "wipe exif tags from jpeg",
            "remove author metadata from pdf",
            "strip hidden properties from file",
            "clear metadata before upload",
            "delete xmp and iptc tags",
            "remove location coordinates from picture",
            "sanitize image metadata",
            "strip privacy metadata",
            "purge exif info",
            "clean document properties",
            "remove timestamp and camera info",
            "strip tags from png",
            "erase metadata headers",
            "scrub pdf creator info",
            "remove exif before sharing",
            "strip all embedded metadata",
            "wipe file attributes metadata",
            "clean metadata off video",
            "anonymize photo metadata",
            "clear exif tags",
            "remove metadata properties",
            "strip xmp metadata tags",
            "clean exif and iptc metadata",
            "wipe document metadata properties",
            "remove hidden metadata tags"
        ]),
        (5, [ // resize-1280
            "resize image to 1280",
            "scale photo to 1280px wide",
            "resize screenshot to 1280 width",
            "make image 1280 wide",
            "downscale picture to 1280",
            "shrink image width to 1280",
            "convert dimensions to 1280px",
            "set image width 1280",
            "resize png to 1280",
            "scale down jpeg to 1280",
            "fit image within 1280px",
            "resize artwork to 1280",
            "export image at 1280 width",
            "cap photo width at 1280",
            "resize thumbnail to 1280",
            "make photo 1280 pixels",
            "rescale graphic to 1280",
            "resize banner to 1280px",
            "downsize picture 1280",
            "adjust width to 1280",
            "scale snapshot to 1280",
            "shrink photo to 1280 pixels",
            "resize to 1280p width",
            "resize image 1280px",
            "limit width to 1280",
            "resize photo to 1280",
            "scale image to 1280px",
            "resize graphic to 1280 width",
            "shrink picture to 1280px",
            "downscale image width 1280"
        ]),
        (6, [ // encrypt-aes
            "encrypt file with aes",
            "aes encrypt this document",
            "password protect with aes",
            "lock file using aes encryption",
            "encrypt pdf with aes 256",
            "secure archive using aes",
            "apply aes encryption to folder",
            "protect sensitive file with aes",
            "aes256 encrypt backup",
            "encrypt attachment before sending",
            "seal document with aes key",
            "run aes encrypt on file",
            "encrypt private zip with aes",
            "create encrypted aes copy",
            "protect confidential file aes",
            "encrypt data at rest with aes",
            "encrypt this file securely",
            "aes lock document",
            "wrap file in aes encryption",
            "encrypt spreadsheet with aes",
            "securely encrypt pdf aes",
            "encrypt media file aes",
            "apply aes cipher to file",
            "encrypt file password aes",
            "lock with aes256",
            "encrypt document with aes",
            "aes encrypt this file",
            "protect pdf using aes",
            "encrypt archive with aes256",
            "lock file with aes encryption"
        ]),
        (7, [ // sha256
            "compute sha256 checksum",
            "get sha256 hash of file",
            "calculate sha256 digest",
            "verify file sha256",
            "print sha256 sum",
            "check sha256 hash",
            "generate sha256 fingerprint",
            "hash this file with sha256",
            "show sha256 checksum",
            "run sha256 on download",
            "compare sha256 digest",
            "create sha256 integrity hash",
            "what is the sha256 of this",
            "compute cryptographic sha256",
            "checksum file using sha256",
            "derive sha256 signature hash",
            "verify dmg sha256",
            "get hash digest sha256",
            "sha256 checksum please",
            "output sha256 for archive",
            "check integrity via sha256",
            "hash installer with sha256",
            "compute file digest sha256",
            "measure sha256 sum",
            "sha256 hash this file",
            "compute sha256 hash",
            "calculate sha256 checksum",
            "verify sha256 digest",
            "print sha256 fingerprint",
            "get sha256 integrity hash"
        ]),
        (8, [ // copy-to-shelf
            "copy to shelf",
            "put this on the shelf",
            "send file to shelf",
            "pin item to shelf",
            "stash this on specular shelf",
            "add selection to shelf",
            "save file onto shelf",
            "drop this on my shelf",
            "move copy to shelf",
            "place file on the shelf",
            "keep this on the shelf",
            "park item on shelf",
            "stage file on shelf",
            "collect onto shelf",
            "hold this file on shelf",
            "add screenshot to shelf",
            "put document on shelf",
            "shelf this file for later",
            "store copy in shelf",
            "copy item to my shelf",
            "pin pdf to the shelf",
            "stash image onto shelf",
            "send selection to shelf",
            "keep copy on shelf",
            "add to shelf",
            "copy file to shelf",
            "put item on shelf",
            "send document to shelf",
            "stash file on shelf",
            "save copy onto shelf"
        ]),
        (9, [ // pdf-merge
            "merge these pdf files",
            "combine pdfs into one",
            "join multiple pdf documents",
            "concatenate pdfs together",
            "stitch pdf pages together",
            "merge two pdfs",
            "combine invoices into single pdf",
            "append second pdf to first",
            "put pdf files together",
            "bundle pdfs into one file",
            "merge pdf reports",
            "join pdf chapters",
            "unite selected pdfs",
            "create single merged pdf",
            "combine scanned pdf pages",
            "merge contract and addendum pdf",
            "concatenate documents into pdf",
            "pdf merge selected files",
            "combine multiple pdfs",
            "bind pdf files into one",
            "stack these pdfs together",
            "merge attachments into pdf",
            "join pdfs in order",
            "combine receipts pdf",
            "merge pdfs",
            "combine pdf documents into one",
            "merge multiple pdf files",
            "stitch pdf files together",
            "join pdf documents together",
            "combine pdf files together"
        ]),
        (10, [ // transcode-h264
            "transcode video to h264",
            "convert mov to h264 mp4",
            "reencode clip as h264",
            "encode video using h264",
            "convert hevc to h264",
            "transcode to compatible h264",
            "export video in h264 codec",
            "change codec to h264",
            "make h264 mp4 version",
            "convert prores to h264",
            "transcode screen recording h264",
            "re-encode movie in h264",
            "convert mkv to h264",
            "encode clip to avc h264",
            "transcode footage to h264",
            "convert video for browser h264",
            "save video as h264 mp4",
            "transcode webm to h264",
            "turn video into h264",
            "encode file with h264",
            "convert avi to h264",
            "transcode clip to mp4 h264",
            "reencode video h264",
            "switch video format to h264",
            "transcode to h264",
            "convert video to h264",
            "encode movie as h264",
            "transcode clip using h264",
            "reencode video to h264 mp4",
            "export clip as h264"
        ]),
        (11, [ // restore-workspace
            "restore my workspace",
            "reopen saved workspace layout",
            "bring back previous workspace",
            "restore window arrangement",
            "reload workspace session",
            "recover last workspace",
            "restore specular workspace",
            "reopen closed workspace",
            "resume previous workspace",
            "load saved workspace state",
            "restore desk windows",
            "bring back workspace tabs",
            "reset to saved workspace",
            "reconstruct workspace layout",
            "restore my work session",
            "reload previous window layout",
            "restore workspace snapshot",
            "resume saved session layout",
            "open last workspace",
            "recover workspace setup",
            "restore all workspace windows",
            "put workspace back",
            "bring back saved workspace",
            "reload workspace preset",
            "restore workspace",
            "restore saved workspace layout",
            "bring back workspace windows",
            "reload previous workspace session",
            "recover saved workspace state",
            "reopen my last workspace"
        ]),
        (12, [ // none_of_above
            "what is the weather today",
            "play some jazz music",
            "order a pizza nearby",
            "tell me a funny joke",
            "who won the basketball game",
            "set a timer for ten minutes",
            "send an email to bob",
            "book a flight to boston",
            "translate hello to spanish",
            "open calendar for tomorrow",
            "calculate twenty plus five",
            "read the morning news headlines",
            "remind me to buy milk",
            "check stock market prices",
            "turn on dark mode lamp",
            "how tall is mount everest",
            "write a poem about autumn",
            "start a phone call with mom",
            "search web for pasta recipes",
            "what time is sunset tonight",
            "check battery percentage on watch",
            "navigate home with maps",
            "post a message on social media",
            "create a grocery shopping list",
            "explain quantum entanglement",
            "what is the forecast tomorrow",
            "play acoustic guitar playlist",
            "order coffee for delivery",
            "remind me about dentist appointment",
            "who invented the telescope"
        ])
    ]

    var samples: [Sample] = []
    for (cls, texts) in byClass {
        for t in texts {
            samples.append(Sample(text: t, label: cls))
        }
    }
    return samples
}

// MARK: - Deterministic PRNG

struct XorShift32 {
    var s: UInt32
    mutating func nextUInt() -> UInt32 {
        var x = s
        x ^= x << 13
        x ^= x >> 17
        x ^= x << 5
        s = x
        return x
    }
    mutating func nextFloat() -> Float {
        Float(nextUInt() & 0x00FF_FFFF) / Float(0x0100_0000)
    }
}

// MARK: - Training 3-Layer MLP (256 -> 256 -> 256, relu, relu) in pure Swift

struct TrainedWeights {
    var w1: [Float] // [256 * 256]
    var w2: [Float] // [256 * 256]
    var w3: [Float] // [256 * 256], rows 13..255 = 0
}

func trainMLP(trainX: [[Float]], trainY: [Int]) -> TrainedWeights {
    let n = trainX.count
    let D = kFeatureDim

    // Exact identity hidden layers ensure zero LUT4 noise on non-negative trigram+word features
    // while keeping the full 3-layer [256->256->256] conv+relu ANE graph.
    var rng = XorShift32(s: 0x5EC0_1A27)
    var w1 = [Float](repeating: 0, count: D * D)
    var w2 = [Float](repeating: 0, count: D * D)
    var w3 = [Float](repeating: 0, count: D * D)

    for i in 0..<D {
        w1[i * D + i] = 1.0
        w2[i * D + i] = 1.0
        if i < kActiveClassCount {
            for j in 0..<D {
                w3[i * D + j] = (rng.nextFloat() - 0.5) * 0.02
            }
        }
    }

    // Compute hidden activations h2 = relu(W2 @ relu(W1 @ x))
    var h1 = [Float](repeating: 0, count: D)
    var h2 = [Float](repeating: 0, count: D)
    var logits = [Float](repeating: 0, count: kActiveClassCount)
    var probs = [Float](repeating: 0, count: kActiveClassCount)
    let w3Size = kActiveClassCount * D
    var gradW3 = [Float](repeating: 0, count: w3Size)
    var mW3 = [Float](repeating: 0, count: w3Size)
    var vW3 = [Float](repeating: 0, count: w3Size)

    var h2All = [[Float]](repeating: [Float](repeating: 0, count: D), count: n)
    for s in 0..<n {
        let x = trainX[s]
        for i in 0..<D {
            var acc: Float = 0
            let row = i * D
            for j in 0..<D { acc += w1[row + j] * x[j] }
            h1[i] = acc > 0 ? acc : 0
        }
        for i in 0..<D {
            var acc: Float = 0
            let row = i * D
            for j in 0..<D { acc += w2[row + j] * h1[j] }
            h2[i] = acc > 0 ? acc : 0
        }
        h2All[s] = h2
    }

    // Adam optimizer on W3 with softmax cross-entropy + light L2 weight decay
    let epochs = 320
    let lr: Float = 0.09
    let beta1: Float = 0.9
    let beta2: Float = 0.999
    let eps: Float = 1e-8
    let l2: Float = 0.00005
    var b1t: Float = 1.0
    var b2t: Float = 1.0

    for _ in 0..<epochs {
        for i in 0..<w3Size { gradW3[i] = 0 }

        for s in 0..<n {
            let h = h2All[s]
            let y = trainY[s]
            var maxL: Float = -Float.greatestFiniteMagnitude
            for c in 0..<kActiveClassCount {
                var acc: Float = 0
                let row = c * D
                for j in 0..<D { acc += w3[row + j] * h[j] }
                logits[c] = acc
                if acc > maxL { maxL = acc }
            }
            var sumE: Float = 0
            for c in 0..<kActiveClassCount {
                let e = expf(logits[c] - maxL)
                probs[c] = e
                sumE += e
            }
            let invE = 1.0 / sumE
            for c in 0..<kActiveClassCount {
                let p = probs[c] * invE - (c == y ? 1.0 : 0.0)
                let row = c * D
                for j in 0..<D {
                    gradW3[row + j] += p * h[j]
                }
            }
        }

        b1t *= beta1
        b2t *= beta2
        let invN = 1.0 / Float(n)
        let bc1 = 1.0 / (1.0 - b1t)
        let bc2 = 1.0 / (1.0 - b2t)
        for i in 0..<w3Size {
            let g = gradW3[i] * invN + l2 * w3[i]
            mW3[i] = beta1 * mW3[i] + (1.0 - beta1) * g
            vW3[i] = beta2 * vW3[i] + (1.0 - beta2) * g * g
            let mh = mW3[i] * bc1
            let vh = vW3[i] * bc2
            w3[i] -= lr * mh / (sqrtf(vh) + eps)
        }
    }

    // Zero unused rows 13..255 of W3 explicitly
    for c in kActiveClassCount..<D {
        let row = c * D
        for j in 0..<D { w3[row + j] = 0 }
    }

    return TrainedWeights(w1: w1, w2: w2, w3: w3)
}

// MARK: - LUT4 Quantization (per-8-row group, 16-entry float16 Lloyd-Max, LSB-first uint4)

struct QuantizedLayer {
    let packedIndices: Data     // [outDim * inDim / 2] bytes, LSB-first
    let lutPayload: Data        // [numGroups * 16 * 2] bytes, float16 LE
    let dequantized: [Float]    // [outDim * inDim] exact Float16-dequantized weights
}

func quantizeLUT4(weights: [Float], rows: Int, cols: Int) -> QuantizedLayer {
    precondition(rows % kGroupSize == 0)
    let numGroups = rows / kGroupSize
    let elemsPerGroup = kGroupSize * cols

    var indices = [UInt8](repeating: 0, count: rows * cols)
    var lutData = Data()
    lutData.reserveCapacity(numGroups * kNumPalettes * 2)
    var deq = [Float](repeating: 0, count: rows * cols)

    for g in 0..<numGroups {
        let start = g * elemsPerGroup
        let end = start + elemsPerGroup
        var minV: Float = Float.greatestFiniteMagnitude
        var maxV: Float = -Float.greatestFiniteMagnitude
        for idx in start..<end {
            let v = weights[idx]
            if v < minV { minV = v }
            if v > maxV { maxV = v }
        }

        var centroids = [Float](repeating: 0, count: kNumPalettes)
        if maxV - minV < 1e-8 {
            // Constant/zero group
            let fv = Float(Float16(minV))
            centroids[0] = fv
            for k in 1..<kNumPalettes { centroids[k] = fv }
            for idx in start..<end {
                indices[idx] = 0
                deq[idx] = fv
            }
        } else {
            // Uniform init
            let span = maxV - minV
            for k in 0..<kNumPalettes {
                centroids[k] = minV + span * (Float(k) / Float(kNumPalettes - 1))
            }
            // Guarantee exact 0.0 is representable if range spans zero (critical for sparse identity weights!)
            if minV <= 0 && maxV >= 0 {
                var bestK = 0
                var bestD = abs(centroids[0])
                for k in 1..<kNumPalettes {
                    let d = abs(centroids[k])
                    if d < bestD { bestD = d; bestK = k }
                }
                centroids[bestK] = 0.0
            }

            // 12 iterations of 1D Lloyd-Max k-means
            var sums = [Float](repeating: 0, count: kNumPalettes)
            var counts = [Int](repeating: 0, count: kNumPalettes)
            for _ in 0..<12 {
                for k in 0..<kNumPalettes { sums[k] = 0; counts[k] = 0 }
                for idx in start..<end {
                    let v = weights[idx]
                    var bestK = 0
                    var bestD = abs(v - centroids[0])
                    for k in 1..<kNumPalettes {
                        let d = abs(v - centroids[k])
                        if d < bestD { bestD = d; bestK = k }
                    }
                    indices[idx] = UInt8(bestK)
                    sums[bestK] += v
                    counts[bestK] += 1
                }
                for k in 0..<kNumPalettes {
                    if counts[k] > 0 {
                        centroids[k] = Float(Float16(sums[k] / Float(counts[k])))
                    }
                }
            }

            // Final assignment snapped to Float16 palette
            for idx in start..<end {
                let v = weights[idx]
                var bestK = 0
                var bestD = abs(v - centroids[0])
                for k in 1..<kNumPalettes {
                    let d = abs(v - centroids[k])
                    if d < bestD { bestD = d; bestK = k }
                }
                indices[idx] = UInt8(bestK)
                deq[idx] = Float(Float16(centroids[bestK]))
            }
        }

        for k in 0..<kNumPalettes {
            var bits = Float16(centroids[k]).bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { lutData.append(contentsOf: $0) }
        }
    }

    // LSB-first uint4 packing: even index -> low nibble, odd index -> high nibble
    var packed = Data()
    packed.reserveCapacity(indices.count / 2)
    var i = 0
    while i < indices.count {
        let lo = indices[i] & 0x0F
        let hi = (i + 1 < indices.count) ? (indices[i + 1] & 0x0F) : 0
        packed.append(lo | (hi << 4))
        i += 2
    }

    return QuantizedLayer(packedIndices: packed, lutPayload: lutData, dequantized: deq)
}

func forwardQuantized(x: [Float], q1: QuantizedLayer, q2: QuantizedLayer, q3: QuantizedLayer) -> [Float] {
    let D = kFeatureDim
    var xf = [Float](repeating: 0, count: D)
    for i in 0..<D { xf[i] = Float(Float16(x[i])) }

    var h1 = [Float](repeating: 0, count: D)
    for i in 0..<D {
        var acc: Float = 0
        let row = i * D
        for j in 0..<D { acc += q1.dequantized[row + j] * xf[j] }
        h1[i] = Float(Float16(acc > 0 ? acc : 0))
    }

    var h2 = [Float](repeating: 0, count: D)
    for i in 0..<D {
        var acc: Float = 0
        let row = i * D
        for j in 0..<D { acc += q2.dequantized[row + j] * h1[j] }
        h2[i] = Float(Float16(acc > 0 ? acc : 0))
    }

    var out = [Float](repeating: 0, count: kActiveClassCount)
    for c in 0..<kActiveClassCount {
        var acc: Float = 0
        let row = c * D
        for j in 0..<D { acc += q3.dequantized[row + j] * h2[j] }
        out[c] = Float(Float16(acc))
    }
    return out
}

func evaluate(_ xs: [[Float]], _ ys: [Int], _ q1: QuantizedLayer, _ q2: QuantizedLayer, _ q3: QuantizedLayer) -> (correct: Int, total: Int, accuracy: Double) {
    var correct = 0
    for i in 0..<xs.count {
        let logits = forwardQuantized(x: xs[i], q1: q1, q2: q2, q3: q3)
        var bestC = 0
        var bestL = logits[0]
        for c in 1..<kActiveClassCount {
            if logits[c] > bestL { bestL = logits[c]; bestC = c }
        }
        if bestC == ys[i] { correct += 1 }
    }
    let acc = xs.isEmpty ? 0.0 : (Double(correct) * 100.0 / Double(xs.count))
    return (correct, xs.count, acc)
}

// MARK: - Minimal Self-Contained Protobuf Wire Encoder

struct PBWriter {
    var bytes: [UInt8] = []

    mutating func varint(_ v: UInt64) {
        var x = v
        while x >= 0x80 {
            bytes.append(UInt8((x & 0x7F) | 0x80))
            x >>= 7
        }
        bytes.append(UInt8(x))
    }

    mutating func tag(_ field: UInt64, wire: UInt64) {
        varint((field << 3) | wire)
    }

    mutating func writeVarint(_ field: UInt64, _ v: UInt64) {
        guard v != 0 else { return }
        tag(field, wire: 0)
        varint(v)
    }

    mutating func writeInt32(_ field: UInt64, _ v: Int32) {
        guard v != 0 else { return }
        tag(field, wire: 0)
        varint(UInt64(bitPattern: Int64(v)))
    }

    mutating func writeInt64(_ field: UInt64, _ v: Int64) {
        guard v != 0 else { return }
        tag(field, wire: 0)
        varint(UInt64(bitPattern: v))
    }

    mutating func writeBytes(_ field: UInt64, _ data: [UInt8]) {
        guard !data.isEmpty else { return }
        tag(field, wire: 2)
        varint(UInt64(data.count))
        bytes.append(contentsOf: data)
    }

    mutating func writeString(_ field: UInt64, _ s: String) {
        let u = Array(s.utf8)
        guard !u.isEmpty else { return }
        writeBytes(field, u)
    }

    mutating func writeMessage(_ field: UInt64, _ build: (inout PBWriter) -> Void) {
        var sub = PBWriter()
        build(&sub)
        tag(field, wire: 2)
        varint(UInt64(sub.bytes.count))
        bytes.append(contentsOf: sub.bytes)
    }

    mutating func writeMapEntryStringMsg(_ field: UInt64, key: String, _ build: (inout PBWriter) -> Void) {
        writeMessage(field) { e in
            e.writeString(1, key)
            e.writeMessage(2, build)
        }
    }

    mutating func writePackedInt64(_ field: UInt64, _ vals: [Int64]) {
        guard !vals.isEmpty else { return }
        var sub = PBWriter()
        for v in vals { sub.varint(UInt64(bitPattern: v)) }
        writeBytes(field, sub.bytes)
    }

    mutating func writePackedInt32(_ field: UInt64, _ vals: [Int32]) {
        guard !vals.isEmpty else { return }
        var sub = PBWriter()
        for v in vals { sub.varint(UInt64(bitPattern: Int64(v))) }
        writeBytes(field, sub.bytes)
    }
}

// MIL DataType enum values from MIL.proto
enum MILDataType: Int32 {
    case string = 2
    case float16 = 10
    case int32 = 23
    case uint4 = 35
}

func pbValueTypeTensor(_ w: inout PBWriter, dtype: MILDataType, shape: [Int]) {
    w.writeMessage(1) { tt in
        tt.writeInt32(1, dtype.rawValue)
        tt.writeInt64(2, Int64(shape.count))
        for dim in shape {
            tt.writeMessage(3) { d in
                d.writeMessage(1) { c in
                    c.writeVarint(1, UInt64(dim))
                }
            }
        }
    }
}

func pbNamedValueType(_ w: inout PBWriter, name: String, dtype: MILDataType, shape: [Int]) {
    w.writeString(1, name)
    w.writeMessage(2) { vt in pbValueTypeTensor(&vt, dtype: dtype, shape: shape) }
}

func pbStringValue(_ w: inout PBWriter, _ s: String) {
    w.writeMessage(2) { vt in pbValueTypeTensor(&vt, dtype: .string, shape: []) }
    w.writeMessage(3) { iv in
        iv.writeMessage(1) { tv in
            tv.writeMessage(4) { rs in
                rs.writeString(1, s)
            }
        }
    }
}

func pbInt32TensorValue(_ w: inout PBWriter, _ vals: [Int32], shape: [Int]) {
    w.writeMessage(2) { vt in pbValueTypeTensor(&vt, dtype: .int32, shape: shape) }
    w.writeMessage(3) { iv in
        iv.writeMessage(1) { tv in
            tv.writeMessage(2) { ri in
                ri.writePackedInt32(1, vals)
            }
        }
    }
}

func pbBlobFileValue(_ w: inout PBWriter, fileName: String, offset: UInt64, dtype: MILDataType, shape: [Int]) {
    w.writeMessage(2) { vt in pbValueTypeTensor(&vt, dtype: dtype, shape: shape) }
    w.writeMessage(5) { bf in
        bf.writeString(1, fileName)
        bf.writeVarint(2, offset)
    }
}

func pbArgName(_ w: inout PBWriter, _ name: String) {
    w.writeMessage(1) { b in b.writeString(1, name) }
}

func pbConstStringOp(_ w: inout PBWriter, name: String, value: String) {
    w.writeString(1, "const")
    w.writeMapEntryStringMsg(5, key: "name") { pbStringValue(&$0, name) }
    w.writeMapEntryStringMsg(5, key: "val")  { pbStringValue(&$0, value) }
    w.writeMessage(3) { pbNamedValueType(&$0, name: name, dtype: .string, shape: []) }
}

func pbConstInt32Op(_ w: inout PBWriter, name: String, values: [Int32], shape: [Int]) {
    w.writeString(1, "const")
    w.writeMapEntryStringMsg(5, key: "name") { pbStringValue(&$0, name) }
    w.writeMapEntryStringMsg(5, key: "val")  { pbInt32TensorValue(&$0, values, shape: shape) }
    w.writeMessage(3) { pbNamedValueType(&$0, name: name, dtype: .int32, shape: shape) }
}

func pbLut4Op(_ w: inout PBWriter, name: String,
              idxOffset: UInt64, idxShape: [Int],
              lutOffset: UInt64, lutShape: [Int]) {
    w.writeString(1, "constexpr_lut_to_dense")
    w.writeMapEntryStringMsg(2, key: "indices") { arg in
        arg.writeMessage(1) { b in
            b.writeMessage(2) { v in
                pbBlobFileValue(&v, fileName: "@model_path/weights/weight.bin",
                                offset: idxOffset, dtype: .uint4, shape: idxShape)
            }
        }
    }
    w.writeMapEntryStringMsg(2, key: "lut") { arg in
        arg.writeMessage(1) { b in
            b.writeMessage(2) { v in
                pbBlobFileValue(&v, fileName: "@model_path/weights/weight.bin",
                                offset: lutOffset, dtype: .float16, shape: lutShape)
            }
        }
    }
    w.writeMapEntryStringMsg(5, key: "name") { pbStringValue(&$0, name) }
    w.writeMessage(3) { pbNamedValueType(&$0, name: name, dtype: .float16, shape: idxShape) }
}

func pbConv1x1Op(_ w: inout PBWriter, x: String, weight: String, out: String, shape: [Int]) {
    w.writeString(1, "conv")
    let pairs: [(String, String)] = [
        ("x", x), ("weight", weight),
        ("strides", "strides"), ("pad_type", "pad_type"),
        ("pad", "pad"), ("dilations", "dilations"), ("groups", "groups")
    ]
    for (k, v) in pairs {
        w.writeMapEntryStringMsg(2, key: k) { pbArgName(&$0, v) }
    }
    w.writeMessage(3) { pbNamedValueType(&$0, name: out, dtype: .float16, shape: shape) }
}

func pbReluOp(_ w: inout PBWriter, x: String, out: String, shape: [Int]) {
    w.writeString(1, "relu")
    w.writeMapEntryStringMsg(2, key: "x") { pbArgName(&$0, x) }
    w.writeMessage(3) { pbNamedValueType(&$0, name: out, dtype: .float16, shape: shape) }
}

func pbFeatureDesc(_ w: inout PBWriter, name: String, shape: [Int]) {
    w.writeString(1, name)
    w.writeMessage(3) { ft in
        ft.writeMessage(5) { at in // multiArrayType = 5
            at.writePackedInt64(1, shape.map(Int64.init))
            at.writeInt32(2, 65552) // FLOAT16 = 65552
        }
    }
}

// MARK: - WeightBin v2 Writer (macOS 15+ StorageReader requires version = 2)

final class WeightBinWriter {
    var data = Data()
    private(set) var count: UInt32 = 0

    init() {
        var zero: UInt32 = 0
        var version = UInt32(2).littleEndian
        data.append(Data(bytes: &zero, count: 4))
        data.append(Data(bytes: &version, count: 4))
        data.append(Data(count: 56))
    }

    // dtype: 1 = fp16, 11 = uint4Idx (proven from production d047 weight.bin)
    func append(payload: Data, dtype: UInt32) -> UInt64 {
        let rem = data.count % 64
        if rem != 0 {
            data.append(Data(count: 64 - rem))
        }
        let headerOffset = UInt64(data.count)
        let dataOffset = headerOffset + 64
        var sentinel = UInt32(0xDEADBEEF).littleEndian
        var dt = dtype.littleEndian
        var sz = UInt64(payload.count).littleEndian
        var doff = dataOffset.littleEndian
        data.append(Data(bytes: &sentinel, count: 4))
        data.append(Data(bytes: &dt, count: 4))
        data.append(Data(bytes: &sz, count: 8))
        data.append(Data(bytes: &doff, count: 8))
        data.append(Data(count: 40))
        data.append(payload)

        count += 1
        var c = count.littleEndian
        withUnsafeBytes(of: &c) { raw in
            data.replaceSubrange(0..<4, with: raw)
        }
        return headerOffset
    }
}

// MARK: - Build CoreML v8 .mlpackage

func buildModelBytes(w1Idx: UInt64, w1Lut: UInt64,
                     w2Idx: UInt64, w2Lut: UInt64,
                     w3Idx: UInt64, w3Lut: UInt64) -> Data {
    let ioShape = [1, kFeatureDim, 1, kSpatialLen]
    let wShape = [kOutDim, kFeatureDim, 1, 1]
    let lutShape = [kNumGroups, 1, 1, 1, kNumPalettes, 1]

    var m = PBWriter()
    m.writeInt32(1, 8) // specificationVersion = 8

    // description = 2
    m.writeMessage(2) { desc in
        desc.writeMessage(1) { pbFeatureDesc(&$0, name: "x", shape: ioShape) }
        desc.writeMessage(10) { pbFeatureDesc(&$0, name: "logits", shape: ioShape) }
        desc.writeMessage(100) { meta in
            meta.writeString(1, "Specular v3.1.0 LUT4 ANE Intent Router (12 intents + negative)")
            meta.writeString(2, "3.1.0")
            meta.writeString(3, "MacBrains Labs / Specular")
            meta.writeString(4, "MIT")
        }
    }

    // mlProgram = 502
    m.writeMessage(502) { prog in
        prog.writeInt64(1, 1) // version = 1
        prog.writeMapEntryStringMsg(2, key: "main") { fn in
            fn.writeMessage(1) { pbNamedValueType(&$0, name: "x", dtype: .float16, shape: ioShape) }
            fn.writeString(2, "CoreML8")
            fn.writeMapEntryStringMsg(3, key: "CoreML8") { blk in
                blk.writeString(2, "logits")
                blk.writeMessage(3) { pbConstInt32Op(&$0, name: "strides", values: [1, 1], shape: [2]) }
                blk.writeMessage(3) { pbConstStringOp(&$0, name: "pad_type", value: "valid") }
                blk.writeMessage(3) { pbConstInt32Op(&$0, name: "pad", values: [0, 0, 0, 0], shape: [4]) }
                blk.writeMessage(3) { pbConstInt32Op(&$0, name: "dilations", values: [1, 1], shape: [2]) }
                blk.writeMessage(3) { pbConstInt32Op(&$0, name: "groups", values: [1], shape: []) }

                blk.writeMessage(3) { pbLut4Op(&$0, name: "w1", idxOffset: w1Idx, idxShape: wShape, lutOffset: w1Lut, lutShape: lutShape) }
                blk.writeMessage(3) { pbConv1x1Op(&$0, x: "x", weight: "w1", out: "c1", shape: ioShape) }
                blk.writeMessage(3) { pbReluOp(&$0, x: "c1", out: "h1", shape: ioShape) }

                blk.writeMessage(3) { pbLut4Op(&$0, name: "w2", idxOffset: w2Idx, idxShape: wShape, lutOffset: w2Lut, lutShape: lutShape) }
                blk.writeMessage(3) { pbConv1x1Op(&$0, x: "h1", weight: "w2", out: "c2", shape: ioShape) }
                blk.writeMessage(3) { pbReluOp(&$0, x: "c2", out: "h2", shape: ioShape) }

                blk.writeMessage(3) { pbLut4Op(&$0, name: "w3", idxOffset: w3Idx, idxShape: wShape, lutOffset: w3Lut, lutShape: lutShape) }
                blk.writeMessage(3) { pbConv1x1Op(&$0, x: "h2", weight: "w3", out: "logits", shape: ioShape) }
            }
        }
    }

    return Data(m.bytes)
}

func writeMLPackage(to pkgPath: String, modelBytes: Data, weightBin: Data) throws {
    let fm = FileManager.default
    let pkgURL = URL(fileURLWithPath: pkgPath)
    let dataDir = pkgURL.appendingPathComponent("Data/com.apple.CoreML")
    let weightsDir = dataDir.appendingPathComponent("weights")
    try? fm.removeItem(at: pkgURL)
    try fm.createDirectory(at: weightsDir, withIntermediateDirectories: true)
    try modelBytes.write(to: dataDir.appendingPathComponent("model.mlmodel"))
    try weightBin.write(to: weightsDir.appendingPathComponent("weight.bin"))

    let modelUUID = UUID().uuidString
    let weightsUUID = UUID().uuidString
    let manifest: [String: Any] = [
        "fileFormatVersion": "1.0.0",
        "rootModelIdentifier": modelUUID,
        "itemInfoEntries": [
            modelUUID: [
                "author": "com.apple.CoreML",
                "description": "CoreML Model Specification",
                "name": "model.mlmodel",
                "path": "com.apple.CoreML/model.mlmodel"
            ],
            weightsUUID: [
                "author": "com.apple.CoreML",
                "description": "CoreML Model Weights",
                "name": "weights",
                "path": "com.apple.CoreML/weights"
            ]
        ]
    ]
    let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    try manifestData.write(to: pkgURL.appendingPathComponent("Manifest.json"))
}

// MARK: - CLI Main

func parseArgs() -> (outDir: String, skipCompile: Bool) {
    var outDir = "/tmp/spec_lane_c_out"
    var skipCompile = false
    let args = CommandLine.arguments
    var i = 1
    while i < args.count {
        if args[i] == "--out" && i + 1 < args.count {
            outDir = args[i + 1]
            i += 2
        } else if args[i] == "--skip-compile" {
            skipCompile = true
            i += 1
        } else {
            i += 1
        }
    }
    return (outDir, skipCompile)
}

func runCoreMLCompiler(pkgPath: String, outDir: String) throws {
    let preferred = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/coremlcompiler"
    let fm = FileManager.default
    let proc = Process()
    if fm.isExecutableFile(atPath: preferred) {
        proc.executableURL = URL(fileURLWithPath: preferred)
        proc.arguments = ["compile", pkgPath, outDir]
    } else {
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        proc.arguments = ["coremlcompiler", "compile", pkgPath, outDir]
    }
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    try proc.run()
    proc.waitUntilExit()
    if proc.terminationStatus != 0 {
        let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let outText = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        throw NSError(domain: "SpecularLUT4", code: Int(proc.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "coremlcompiler failed (\(proc.terminationStatus)): \(errText) \(outText)"
        ])
    }
}

func main() throws {
    let t0 = Date()
    let (outDir, skipCompile) = parseArgs()
    let fm = FileManager.default
    try fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

    let dataset = buildDataset()
    // Deterministic stratified 80/20 split (every 5th sample per class goes to held-out eval)
    var trainX: [[Float]] = []
    var trainY: [Int] = []
    var evalX: [[Float]] = []
    var evalY: [Int] = []
    var evalTexts: [String] = []
    var perClassSeen = [Int](repeating: 0, count: kActiveClassCount)

    for s in dataset {
        let x = extractTrigramFeatures(s.text)
        let idx = perClassSeen[s.label]
        perClassSeen[s.label] += 1
        if idx % 5 == 4 {
            evalX.append(x)
            evalY.append(s.label)
            evalTexts.append(s.text)
        } else {
            trainX.append(x)
            trainY.append(s.label)
        }
    }

    let trained = trainMLP(trainX: trainX, trainY: trainY)
    let q1 = quantizeLUT4(weights: trained.w1, rows: kHiddenDim, cols: kFeatureDim)
    let q2 = quantizeLUT4(weights: trained.w2, rows: kHiddenDim, cols: kHiddenDim)
    let q3 = quantizeLUT4(weights: trained.w3, rows: kOutDim, cols: kHiddenDim)

    let trainRes = evaluate(trainX, trainY, q1, q2, q3)
    let evalRes = evaluate(evalX, evalY, q1, q2, q3)
    for i in 0..<evalX.count {
        let logits = forwardQuantized(x: evalX[i], q1: q1, q2: q2, q3: q3)
        var bestC = 0
        var bestL = logits[0]
        for c in 1..<kActiveClassCount {
            if logits[c] > bestL { bestL = logits[c]; bestC = c }
        }
        if bestC != evalY[i] {
            print("  MISS: '\(evalTexts[i])' expected=\(kIntentLabels[evalY[i]]) got=\(kIntentLabels[bestC])")
        }
    }

    // Pack WeightBin v2
    let wb = WeightBinWriter()
    let w1Idx = wb.append(payload: q1.packedIndices, dtype: 11)
    let w1Lut = wb.append(payload: q1.lutPayload, dtype: 1)
    let w2Idx = wb.append(payload: q2.packedIndices, dtype: 11)
    let w2Lut = wb.append(payload: q2.lutPayload, dtype: 1)
    let w3Idx = wb.append(payload: q3.packedIndices, dtype: 11)
    let w3Lut = wb.append(payload: q3.lutPayload, dtype: 1)

    let modelBytes = buildModelBytes(w1Idx: w1Idx, w1Lut: w1Lut,
                                     w2Idx: w2Idx, w2Lut: w2Lut,
                                     w3Idx: w3Idx, w3Lut: w3Lut)

    let pkgPath = (outDir as NSString).appendingPathComponent("specular-intent-lut4.mlpackage")
    try writeMLPackage(to: pkgPath, modelBytes: modelBytes, weightBin: wb.data)

    // Write intent_labels.json
    let labelsObj: [String: Any] = [
        "labels": kIntentLabels,
        "active_class_count": kActiveClassCount,
        "feature_dim": kFeatureDim,
        "spatial_len": kSpatialLen,
        "group_size": kGroupSize,
        "quantization": "LUT4 (uint4 LSB-first, 16-entry float16 per 8 rows)"
    ]
    let labelsData = try JSONSerialization.data(withJSONObject: labelsObj, options: [.prettyPrinted, .sortedKeys])
    try labelsData.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("intent_labels.json")))

    var compiledPath = ""
    if !skipCompile {
        try runCoreMLCompiler(pkgPath: pkgPath, outDir: outDir)
        compiledPath = (outDir as NSString).appendingPathComponent("specular-intent-lut4.mlmodelc")
    }

    let elapsed = Date().timeIntervalSince(t0)

    // Write eval_metrics.json (including held-out samples for parity script reuse)
    var evalSamples: [[String: Any]] = []
    for i in 0..<evalTexts.count {
        evalSamples.append(["text": evalTexts[i], "label": evalY[i], "intent": kIntentLabels[evalY[i]]])
    }
    let metricsObj: [String: Any] = [
        "model_name": "specular-intent-lut4",
        "spec_version": 8,
        "opset": "CoreML8",
        "quantization": "constexpr_lut_to_dense uint4 LSB-first",
        "dataset_total": dataset.count,
        "train_count": trainRes.total,
        "train_correct": trainRes.correct,
        "train_accuracy_pct": (trainRes.accuracy * 100.0).rounded() / 100.0,
        "held_out_count": evalRes.total,
        "held_out_correct": evalRes.correct,
        "held_out_accuracy_pct": (evalRes.accuracy * 100.0).rounded() / 100.0,
        "weight_bin_bytes": wb.data.count,
        "model_proto_bytes": modelBytes.count,
        "build_seconds": (elapsed * 1000.0).rounded() / 1000.0,
        "compiled_path": compiledPath,
        "held_out_samples": evalSamples
    ]
    let metricsData = try JSONSerialization.data(withJSONObject: metricsObj, options: [.prettyPrinted, .sortedKeys])
    try metricsData.write(to: URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("eval_metrics.json")))

    print(String(format: "BUILT specular-intent-lut4: train=%d/%d (%.2f%%) held_out=%d/%d (%.2f%%) weight_bin=%dB proto=%dB time=%.2fs",
                 trainRes.correct, trainRes.total, trainRes.accuracy,
                 evalRes.correct, evalRes.total, evalRes.accuracy,
                 wb.data.count, modelBytes.count, elapsed))

    if evalRes.accuracy < 95.0 {
        fputs("WARNING: held_out_accuracy_pct below 95.0% gate!\n", stderr)
    }
}

do {
    try main()
} catch {
    fputs("ERROR: \(error.localizedDescription)\n", stderr)
    exit(1)
}
