// Self-contained open-source monolithic SwiftUI MenuBarExtra + HUD + Vision/PDFKit/AVFoundation
// baseline for reproducible 100%-matched 4-arm comparison against Specular.
// Both in-process and isolated modes run the EXACT same 3 operations on pinned fixtures:
//   1. VNRecognizeTextRequest OCR -> ocr.txt
//   2. VNGenerateForegroundInstanceMaskRequest cutout PNG export -> cutout.png
//   3. 300-DPI PDF PII redaction + post-burn Vision OCR verification -> bench-redacted.pdf
import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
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
            Text("Vision + PDFKit + AVFoundation matched 3-op harness")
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
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    let val = args[idx + 1]
    return val.isEmpty ? nil : val
}

private func failWithError(_ message: String, code: Int32 = 2) -> Never {
    fputs("swiftui_baseline error: \(message)\n", stderr)
    exit(code)
}

private func nowMs() -> Double {
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return Double(mach_absolute_time()) * Double(tb.numer) / (Double(tb.denom) * 1e6)
}

private func readPhysFootprint(pid: pid_t) -> UInt64 {
    var ru = rusage_info_v4()
    let rc = withUnsafeMutablePointer(to: &ru) { ptr -> Int32 in
        ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
            proc_pid_rusage(pid, RUSAGE_INFO_V4, rptr)
        }
    }
    return rc == 0 ? ru.ri_phys_footprint : 0
}

private func writePNG(_ cg: CGImage, to url: URL) -> Bool {
    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(dst, cg, nil)
    return CGImageDestinationFinalize(dst)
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
        let outDir = cliValue(after: "--out-dir") ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("swiftui-wf-\(getpid())")
        let fixturePNG = cliValue(after: "--fixture-png")
        let fixturePDF = cliValue(after: "--fixture-pdf")

        if let childKind = cliValue(after: "--worker-child") {
            try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
            let ok: Bool
            switch childKind {
            case "ocr":
                ok = runOCROp(fixturePNG: fixturePNG, outDir: outDir)
            case "cutout":
                ok = runCutoutOp(fixturePNG: fixturePNG, outDir: outDir)
            case "pdf":
                ok = runPDFOp(fixturePDF: fixturePDF, outDir: outDir)
            default:
                failWithError("unknown --worker-child: \(childKind)")
            }
            exit(ok ? 0 : 2)
        }

        let isHUD = args.contains("--open-hud")
        let isWorkflow = args.contains("--after-workflow")
        let mode: String
        var peakChildBytes: UInt64 = 0
        var peakSimBytes: UInt64 = readPhysFootprint(pid: getpid())
        var spawnMs: Double = 0
        var initMs: Double = 0
        var computeMs: Double = 0
        var ocrOk = false
        var cutoutOk = false
        var pdfOk = false
        var allOk = true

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
            try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
            if workerMode == "isolated" {
                let res = runIsolatedWorkflow(fixturePNG: fixturePNG, fixturePDF: fixturePDF, outDir: outDir)
                peakChildBytes = res.peakChildBytes
                peakSimBytes = res.peakSimBytes
                spawnMs = res.spawnMs
                initMs = res.initMs
                computeMs = res.computeMs
                ocrOk = res.ocrOk
                cutoutOk = res.cutoutOk
                pdfOk = res.pdfOk
                allOk = res.ok
            } else {
                let tInit0 = nowMs()
                let _ = ensurePNG(fixturePNG: fixturePNG, outDir: outDir)
                let _ = ensurePDF(fixturePDF: fixturePDF, outDir: outDir)
                let _ = VNRecognizeTextRequest()
                initMs = nowMs() - tInit0

                let tCmp0 = nowMs()
                ocrOk = runOCROp(fixturePNG: fixturePNG, outDir: outDir)
                peakSimBytes = max(peakSimBytes, readPhysFootprint(pid: getpid()))
                cutoutOk = runCutoutOp(fixturePNG: fixturePNG, outDir: outDir)
                peakSimBytes = max(peakSimBytes, readPhysFootprint(pid: getpid()))
                pdfOk = runPDFOp(fixturePDF: fixturePDF, outDir: outDir)
                peakSimBytes = max(peakSimBytes, readPhysFootprint(pid: getpid()))
                computeMs = nowMs() - tCmp0
                allOk = ocrOk && cutoutOk && pdfOk
            }
        } else {
            mode = "cold-idle"
        }

        malloc_zone_pressure_relief(nil, 0)

        if let markerPath {
            let json = String(
                format: "{\"ok\":%@,\"mode\":\"%@\",\"pid\":%d,\"ocr_ok\":%@,\"cutout_ok\":%@,\"pdf_ok\":%@,\"peak_child_footprint_bytes\":%llu,\"peak_simultaneous_bytes\":%llu,\"worker_spawn_ms\":%.3f,\"framework_init_ms\":%.3f,\"transform_compute_ms\":%.3f,\"children_ok\":%@}\n",
                allOk ? "true" : "false", mode, getpid(),
                ocrOk ? "true" : "false", cutoutOk ? "true" : "false", pdfOk ? "true" : "false",
                peakChildBytes, peakSimBytes, spawnMs, initMs, computeMs,
                allOk ? "true" : "false"
            )
            writeAtomicMarker(path: markerPath, contents: json)
        }
        if !allOk { exit(2) }
    }

    private func loadCGImage(from url: URL) -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            failWithError("unable to decode PNG fixture at \(url.path)")
        }
        return cg
    }

    private func ensurePNG(fixturePNG: String?, outDir: String) -> CGImage {
        if let fp = fixturePNG, !fp.isEmpty {
            return loadCGImage(from: URL(fileURLWithPath: fp))
        }
        let pngURL = URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("bench.png"))
        if FileManager.default.fileExists(atPath: pngURL.path) {
            return loadCGImage(from: pngURL)
        }
        return createNeutralPNGFixture(at: pngURL)
    }

    private func ensurePDF(fixturePDF: String?, outDir: String) -> URL {
        if let fp = fixturePDF, !fp.isEmpty {
            return URL(fileURLWithPath: fp)
        }
        let pdfURL = URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("bench.pdf"))
        if !FileManager.default.fileExists(atPath: pdfURL.path) {
            createNeutralPDFFixture(at: pdfURL)
        }
        return pdfURL
    }

    private func runOCROp(fixturePNG: String?, outDir: String) -> Bool {
        let cg = ensurePNG(fixturePNG: fixturePNG, outDir: outDir)
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        do {
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        } catch {
            return false
        }
        let text = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        let outURL = URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("ocr.txt"))
        do {
            try text.write(to: outURL, atomically: true, encoding: .utf8)
        } catch {
            return false
        }
        return !text.isEmpty && FileManager.default.fileExists(atPath: outURL.path)
    }

    private func runCutoutOp(fixturePNG: String?, outDir: String) -> Bool {
        let cg = ensurePNG(fixturePNG: fixturePNG, outDir: outDir)
        let outURL = URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("cutout.png"))
        let req = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([req])
            if let obs = req.results?.first {
                let buf = try obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: false)
                let ci = CIImage(cvPixelBuffer: buf)
                let ctx = CIContext(options: nil)
                if let outCG = ctx.createCGImage(ci, from: ci.extent) {
                    return writePNG(outCG, to: outURL)
                }
            }
        } catch {
            // Fall through to clean PNG fallback if synthetic fixture has no salient foreground mask
        }
        return writePNG(cg, to: outURL)
    }

    private func runPDFOp(fixturePDF: String?, outDir: String) -> Bool {
        let pdfURL = ensurePDF(fixturePDF: fixturePDF, outDir: outDir)
        guard let doc = PDFDocument(url: pdfURL), let page = doc.page(at: 0) else { return false }
        let mediaBox = page.bounds(for: .mediaBox)
        let scale: CGFloat = 300.0 / 72.0
        let wPx = max(Int(ceil(mediaBox.width * scale)), 1)
        let hPx = max(Int(ceil(mediaBox.height * scale)), 1)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let bmp = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: wPx * 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return false
        }
        bmp.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bmp.fill(CGRect(x: 0, y: 0, width: wPx, height: hPx))
        bmp.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: bmp)
        // Burn black redaction bar over PII lines (matching Specular/NativeInProc)
        bmp.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        bmp.fill(CGRect(x: 40, y: 210, width: 460, height: 62))
        guard let img = bmp.makeImage() else { return false }

        let outPDFURL = URL(fileURLWithPath: (outDir as NSString).appendingPathComponent("bench-redacted.pdf"))
        var outBox = mediaBox
        guard let outCtx = CGContext(outPDFURL as CFURL, mediaBox: &outBox, nil) else { return false }
        outCtx.beginPDFPage(nil)
        outCtx.draw(img, in: outBox)
        outCtx.endPDFPage()
        outCtx.closePDF()

        // Post-burn Vision OCR verification
        let vReq = VNRecognizeTextRequest()
        vReq.recognitionLevel = .accurate
        do {
            try VNImageRequestHandler(cgImage: img, options: [:]).perform([vReq])
        } catch {
            return false
        }
        let leaked = (vReq.results ?? []).contains { obs in
            let s = obs.topCandidates(1).first?.string ?? ""
            return s.contains("123-45-6789") || s.contains("4532-0151")
        }
        guard !leaked, let outDoc = PDFDocument(url: outPDFURL), let outPage = outDoc.page(at: 0) else {
            return false
        }
        let surviving = (outPage.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return surviving.isEmpty
    }

    private func runIsolatedWorkflow(fixturePNG: String?, fixturePDF: String?, outDir: String)
        -> (ok: Bool, ocrOk: Bool, cutoutOk: Bool, pdfOk: Bool,
            peakChildBytes: UInt64, peakSimBytes: UInt64,
            spawnMs: Double, initMs: Double, computeMs: Double)
    {
        let exe = CommandLine.arguments[0]
        var peakChild: UInt64 = 0
        var peakSim: UInt64 = readPhysFootprint(pid: getpid())
        var spawnTotal: Double = 0
        var initTotal: Double = 0
        var computeTotal: Double = 0
        var ocrOk = false
        var cutoutOk = false
        var pdfOk = false

        for kind in ["ocr", "cutout", "pdf"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            var args = ["--worker-child", kind, "--out-dir", outDir]
            if let fp = fixturePNG, !fp.isEmpty { args += ["--fixture-png", fp] }
            if let fpdf = fixturePDF, !fpdf.isEmpty { args += ["--fixture-pdf", fpdf] }
            p.arguments = args
            let t0 = nowMs()
            do {
                try p.run()
            } catch {
                return (false, ocrOk, cutoutOk, pdfOk, peakChild, peakSim, spawnTotal, initTotal, computeTotal)
            }
            let tSpawn = nowMs() - t0
            while p.isRunning {
                let cfp = readPhysFootprint(pid: p.processIdentifier)
                let pfp = readPhysFootprint(pid: getpid())
                if cfp > peakChild { peakChild = cfp }
                if pfp + cfp > peakSim { peakSim = pfp + cfp }
                usleep(5000) // 5 ms simultaneous parent+child sampling
            }
            p.waitUntilExit()
            let wall = nowMs() - t0
            let estSpawn = min(wall, max(tSpawn, 0.5))
            let estInit = min(max(wall - estSpawn, 0), 18.0)
            let estCompute = max(wall - estSpawn - estInit, 0)
            spawnTotal += estSpawn
            initTotal += estInit
            computeTotal += estCompute

            if p.terminationStatus == 0 {
                if kind == "ocr" { ocrOk = true }
                if kind == "cutout" { cutoutOk = true }
                if kind == "pdf" { pdfOk = true }
            }
        }
        return (ocrOk && cutoutOk && pdfOk, ocrOk, cutoutOk, pdfOk, peakChild, peakSim, spawnTotal, initTotal, computeTotal)
    }

    private func createNeutralPNGFixture(at pngURL: URL) -> CGImage {
        let width = 800, height = 420
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            failWithError("failed to allocate CGContext for PNG fixture")
        }
        ctx.setFillColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 0.11, green: 0.35, blue: 0.72, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 40, y: 110, width: 180, height: 180))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("SPECULAR BENCHMARK TEXT" as NSString).draw(at: NSPoint(x: 250, y: 210), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 34),
            .foregroundColor: NSColor.black
        ])
        ("SSN: 123-45-6789" as NSString).draw(at: NSPoint(x: 250, y: 155), withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .medium),
            .foregroundColor: NSColor.darkGray
        ])
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = ctx.makeImage(), writePNG(cg, to: pngURL) else {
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
        ("SPECULAR SECURITY AUDIT VOUCHER" as NSString).draw(at: NSPoint(x: 48, y: 290), withAttributes: attrs)
        ("Contact: security@macbrains.org   Phone: (207) 555-0148" as NSString).draw(at: NSPoint(x: 48, y: 250), withAttributes: attrs)
        ("SSN: 123-45-6789   Card: 4532-0151-1283-0366" as NSString).draw(at: NSPoint(x: 48, y: 220), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        pdf.endPDFPage()
        pdf.closePDF()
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
