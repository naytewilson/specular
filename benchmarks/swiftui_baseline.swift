// Self-contained open-source monolithic SwiftUI MenuBarExtra + HUD + in-process Vision/PDFKit/AVFoundation
// baseline for reproducible paired resident-memory (`vmmap --summary` Physical footprint) comparison against Specular.
import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct SwiftUIBaselineHUDView: View {
    @State private var selectedMaterial: Int = 0
    private let materials = ["Refractive", "Frosted", "Nocturne", "Daylight"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SwiftUI Monolithic Menu-Bar HUD Baseline")
                .font(.system(size: 15, weight: .bold, design: .rounded))
            Text("Vision + PDFKit + AVFoundation linked & executed in-process")
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(0..<materials.count, id: \.self) { idx in
                    Button(materials[idx]) { selectedMaterial = idx }
                        .buttonStyle(.borderedProminent)
                }
            }
            HStack(spacing: 10) {
                Button("Forge File…") {}
                Button("Tile Golden 62%") {}
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 472, height: 236)
        .background(.ultraThinMaterial)
    }
}

private func cliValue(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else {
        return nil
    }
    let val = args[idx + 1]
    return val.isEmpty ? nil : val
}

private func failWithError(_ message: String, code: Int32 = 2) -> Never {
    fputs("swiftui_baseline error: \(message)\n", stderr)
    exit(code)
}

private func writeAtomicMarker(path: String, contents: String) {
    let url = URL(fileURLWithPath: path)
    let dir = url.deletingLastPathComponent()
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = contents.data(using: .utf8) else {
            failWithError("failed to encode completion marker")
        }
        try data.write(to: url, options: .atomic)
    } catch {
        failWithError("failed to write completion marker at \(path): \(error.localizedDescription)")
    }
}

final class SwiftUIBaselineCoordinator: NSObject, NSApplicationDelegate {
    private var panel: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let args = CommandLine.arguments
        let markerPath = cliValue(after: "--completion-marker")
        let workerMode = cliValue(after: "--worker-mode") ?? "in-process"
        if let childKind = cliValue(after: "--worker-child") {
            let outDirPath = cliValue(after: "--out-dir") ?? NSTemporaryDirectory()
            if childKind == "ocr" {
                runOCRChild(outDirPath: outDirPath)
            } else if childKind == "pdf" {
                runPDFChild(outDirPath: outDirPath)
            } else {
                failWithError("unknown --worker-child: \(childKind)")
            }
            exit(0)
        }
        let isHUD = args.contains("--open-hud")
        let isWorkflow = args.contains("--after-workflow")
        let mode: String
        var peakChildFootprintBytes: UInt64 = 0
        var childrenOk = true

        if isHUD {
            mode = "hud-open"
            let p = NSPanel(
                contentRect: NSRect(x: 200, y: 500, width: 472, height: 236),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.contentView = NSHostingView(rootView: SwiftUIBaselineHUDView())
            p.orderFrontRegardless()
            panel = p
        } else if isWorkflow {
            mode = "post-workflow-\(workerMode)"
            if workerMode == "isolated" {
                let res = runIsolatedWorkflowSubprocesses()
                peakChildFootprintBytes = res.peakChildBytes
                childrenOk = res.ok
            } else {
                runInProcessOCRAndPDFPass()
            }
        } else {
            mode = "cold-idle"
        }

        malloc_zone_pressure_relief(nil, 0)

        if let markerPath {
            writeAtomicMarker(
                path: markerPath,
                contents: "ok=\(childrenOk ? "true" : "false")\nmode=\(mode)\npid=\(getpid())\npeak_child_footprint_bytes=\(peakChildFootprintBytes)\nchildren_ok=\(childrenOk ? "true" : "false")\n"
            )
        }
    }

    private func runOCRChild(outDirPath: String) {
        let pngURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("bench.png"))
        let cgImage = FileManager.default.fileExists(atPath: pngURL.path) ? loadCGImage(from: pngURL) : createNeutralPNGFixture(at: pngURL)
        let ocrReq = VNRecognizeTextRequest()
        ocrReq.recognitionLevel = .accurate
        do {
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([ocrReq])
        } catch {
            failWithError("child Vision OCR failed: \(error.localizedDescription)")
        }
        let ocrText = (ocrReq.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        try? ocrText.write(to: URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("ocr.txt")), atomically: true, encoding: .utf8)
    }

    private func runPDFChild(outDirPath: String) {
        let pdfURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("bench.pdf"))
        if !FileManager.default.fileExists(atPath: pdfURL.path) {
            createNeutralPDFFixture(at: pdfURL)
        }
        guard let doc = PDFDocument(url: pdfURL), let page = doc.page(at: 0) else {
            failWithError("child failed to open PDF")
        }
        let mediaBox = page.bounds(for: .mediaBox)
        let scale: CGFloat = 300.0 / 72.0
        let wPx = max(Int(ceil(mediaBox.width * scale)), 1)
        let hPx = max(Int(ceil(mediaBox.height * scale)), 1)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let bmp = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: wPx * 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            failWithError("child failed to allocate PDF bitmap")
        }
        bmp.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bmp.fill(CGRect(x: 0, y: 0, width: wPx, height: hPx))
        bmp.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: bmp)
        let outPDFURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("bench-redacted.pdf"))
        var outBox = mediaBox
        guard let img = bmp.makeImage(), let outCtx = CGContext(outPDFURL as CFURL, mediaBox: &outBox, nil) else {
            failWithError("child failed to write redacted PDF")
        }
        outCtx.beginPDFPage(nil)
        outCtx.draw(img, in: outBox)
        outCtx.endPDFPage()
        outCtx.closePDF()
    }

    private func runIsolatedWorkflowSubprocesses() -> (ok: Bool, peakChildBytes: UInt64) {
        let exe = CommandLine.arguments[0]
        let outDir = cliValue(after: "--out-dir") ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("swiftui-iso-\(getpid())")
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        var peakBytes: UInt64 = 0
        for kind in ["ocr", "pdf"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = ["--worker-child", kind, "--out-dir", outDir]
            do {
                try p.run()
            } catch {
                return (false, peakBytes)
            }
            while p.isRunning {
                var ru = rusage_info_v4()
                let rc = withUnsafeMutablePointer(to: &ru) { ptr -> Int32 in
                    ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
                        proc_pid_rusage(p.processIdentifier, RUSAGE_INFO_V4, rptr)
                    }
                }
                if rc == 0 {
                    let cur = max(ru.ri_phys_footprint, ru.ri_lifetime_max_phys_footprint)
                    if cur > peakBytes { peakBytes = cur }
                }
                usleep(5000)
            }
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                return (false, peakBytes)
            }
        }
        return (true, peakBytes)
    }

    private func loadCGImage(from url: URL) -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            failWithError("unable to decode PNG fixture at \(url.path)")
        }
        return cg
    }

    private func createNeutralPNGFixture(at pngURL: URL) -> CGImage {
        let width = 640
        let height = 220
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            failWithError("failed to allocate CGContext for synthetic PNG fixture")
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("BENCHMARK SAMPLE TEXT" as NSString).draw(at: NSPoint(x: 40, y: 88), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 34),
            .foregroundColor: NSColor.black
        ])
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = ctx.makeImage(),
              let dst = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            failWithError("failed to create PNG destination")
        }
        CGImageDestinationAddImage(dst, cg, nil)
        guard CGImageDestinationFinalize(dst) else {
            failWithError("failed to finalize synthetic PNG fixture")
        }
        return cg
    }

    private func createNeutralPDFFixture(at pdfURL: URL) {
        var box = CGRect(x: 0, y: 0, width: 612, height: 360)
        guard let pdf = CGContext(pdfURL as CFURL, mediaBox: &box, nil) else {
            failWithError("failed to create synthetic PDF fixture")
        }
        pdf.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.black
        ]
        ("BENCHMARK DOCUMENT HEADER" as NSString).draw(at: NSPoint(x: 48, y: 290), withAttributes: attrs)
        ("Reference ID: DOC-0000-0000" as NSString).draw(at: NSPoint(x: 48, y: 220), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        pdf.endPDFPage()
        pdf.closePDF()
    }

    private func verifyNonEmptyFile(_ url: URL, label: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            failWithError("\(label) missing at \(url.path)")
        }
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              size.uint64Value > 0 else {
            failWithError("\(label) is empty at \(url.path)")
        }
    }

    private func runInProcessOCRAndPDFPass() {
        let fm = FileManager.default
        let ownsOutDir: Bool
        let outDirPath: String
        if let customOut = cliValue(after: "--out-dir") {
            outDirPath = customOut
            ownsOutDir = false
        } else {
            outDirPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("swiftui-wf-\(getpid())")
            ownsOutDir = true
        }
        do {
            try fm.createDirectory(atPath: outDirPath, withIntermediateDirectories: true)
        } catch {
            failWithError("failed to create out-dir \(outDirPath): \(error.localizedDescription)")
        }
        defer {
            if ownsOutDir {
                try? fm.removeItem(atPath: outDirPath)
            }
        }

        let pngURL: URL
        let cgImage: CGImage
        if let fixturePNG = cliValue(after: "--fixture-png") {
            pngURL = URL(fileURLWithPath: fixturePNG)
            guard fm.fileExists(atPath: pngURL.path) else {
                failWithError("pinned PNG fixture missing: \(pngURL.path)")
            }
            cgImage = loadCGImage(from: pngURL)
        } else {
            if CommandLine.arguments.contains("--require-fixtures") {
                failWithError("--require-fixtures set without --fixture-png")
            }
            pngURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("bench.png"))
            cgImage = createNeutralPNGFixture(at: pngURL)
        }

        let pdfURL: URL
        if let fixturePDF = cliValue(after: "--fixture-pdf") {
            pdfURL = URL(fileURLWithPath: fixturePDF)
            guard fm.fileExists(atPath: pdfURL.path) else {
                failWithError("pinned PDF fixture missing: \(pdfURL.path)")
            }
        } else {
            if CommandLine.arguments.contains("--require-fixtures") {
                failWithError("--require-fixtures set without --fixture-pdf")
            }
            pdfURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("bench.pdf"))
            createNeutralPDFFixture(at: pdfURL)
        }

        // 1. Vision OCR pass (errors are fatal, never swallowed with try?).
        let ocrReq = VNRecognizeTextRequest()
        ocrReq.recognitionLevel = .accurate
        do {
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([ocrReq])
        } catch {
            failWithError("Vision OCR failed: \(error.localizedDescription)")
        }
        let lines = (ocrReq.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let ocrText = lines.joined(separator: "\n")
        let ocrOutURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("ocr.txt"))
        do {
            try ocrText.write(to: ocrOutURL, atomically: true, encoding: .utf8)
        } catch {
            failWithError("failed to write OCR output: \(error.localizedDescription)")
        }
        verifyNonEmptyFile(ocrOutURL, label: "OCR output")

        // 2. Vision foreground instance mask pass (separate request matching Specular worker isolation).
        let maskReq = VNGenerateForegroundInstanceMaskRequest()
        do {
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([maskReq])
        } catch {
            failWithError("Vision foreground mask failed: \(error.localizedDescription)")
        }
        if let obs = maskReq.results?.first {
            do {
                let pixelBuf = try obs.generateScaledMaskForImage(
                    forInstances: obs.allInstances,
                    from: VNImageRequestHandler(cgImage: cgImage, options: [:])
                )
                let maskOutURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("cutout-mask.bin"))
                CVPixelBufferLockBaseAddress(pixelBuf, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(pixelBuf, .readOnly) }
                if let base = CVPixelBufferGetBaseAddress(pixelBuf) {
                    let byteCount = CVPixelBufferGetBytesPerRow(pixelBuf) * CVPixelBufferGetHeight(pixelBuf)
                    let data = Data(bytes: base, count: byteCount)
                    try data.write(to: maskOutURL, options: .atomic)
                    verifyNonEmptyFile(maskOutURL, label: "foreground mask output")
                }
            } catch {
                failWithError("mask rasterization failed: \(error.localizedDescription)")
            }
        }

        // 3. PDFKit inspection & 300-DPI raster redaction pass, verifying output contract.
        guard let doc = PDFDocument(url: pdfURL), let page = doc.page(at: 0) else {
            failWithError("failed to open PDF fixture at \(pdfURL.path)")
        }
        let mediaBox = page.bounds(for: .mediaBox)
        guard mediaBox.width > 0 && mediaBox.height > 0 else {
            failWithError("invalid PDF mediaBox dimensions")
        }
        let scale: CGFloat = 300.0 / 72.0
        let wPx = max(Int(ceil(mediaBox.width * scale)), 1)
        let hPx = max(Int(ceil(mediaBox.height * scale)), 1)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let bmp = CGContext(
                data: nil,
                width: wPx,
                height: hPx,
                bitsPerComponent: 8,
                bytesPerRow: wPx * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            failWithError("failed to allocate 300-DPI raster bitmap context")
        }
        bmp.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bmp.fill(CGRect(x: 0, y: 0, width: wPx, height: hPx))
        bmp.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: bmp)

        let outPDFURL = URL(fileURLWithPath: (outDirPath as NSString).appendingPathComponent("bench-redacted.pdf"))
        var outBox = CGRect(x: 0, y: 0, width: mediaBox.width, height: mediaBox.height)
        guard let img = bmp.makeImage(),
              let outCtx = CGContext(outPDFURL as CFURL, mediaBox: &outBox, nil) else {
            failWithError("failed to create redacted PDF context")
        }
        outCtx.beginPDFPage(nil)
        outCtx.draw(img, in: outBox)
        outCtx.endPDFPage()
        outCtx.closePDF()

        verifyNonEmptyFile(outPDFURL, label: "redacted PDF output")
        guard let outDoc = PDFDocument(url: outPDFURL), let outPage = outDoc.page(at: 0) else {
            failWithError("redacted PDF failed to reopen")
        }
        let outBounds = outPage.bounds(for: .mediaBox)
        if abs(outBounds.width - mediaBox.width) > 1.0 || abs(outBounds.height - mediaBox.height) > 1.0 {
            failWithError("redacted PDF dimensions mismatch: got \(outBounds.size) vs \(mediaBox.size)")
        }
        let survivingText = (outPage.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !survivingText.isEmpty {
            failWithError("redacted raster PDF unexpectedly retained selectable text (\(survivingText.count) chars)")
        }
    }
}

@main
struct SwiftUIBaselineApp: App {
    @NSApplicationDelegateAdaptor(SwiftUIBaselineCoordinator.self) private var coordinator

    var body: some Scene {
        MenuBarExtra("SwiftUIBaseline", systemImage: "pyramid.fill") {
            SwiftUIBaselineHUDView()
        }
        .menuBarExtraStyle(.window)
    }
}
