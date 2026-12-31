// Self-contained open-source monolithic SwiftUI MenuBarExtra + HUD + in-process Vision/PDFKit/AVFoundation
// baseline for reproducible paired resident-memory (`vmmap --summary` Physical footprint) comparison against Specular.
import AppKit
import AVFoundation
import CoreGraphics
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

final class SwiftUIBaselineCoordinator: NSObject, NSApplicationDelegate {
    private var panel: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--open-hud") {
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
        } else if CommandLine.arguments.contains("--after-workflow") {
            runInProcessOCRAndPDFPass()
        }
        malloc_zone_pressure_relief(nil, 0)
    }

    private func runInProcessOCRAndPDFPass() {
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("swiftui-wf-\(getpid())")
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: tmp) }

        let pngURL = URL(fileURLWithPath: (tmp as NSString).appendingPathComponent("bench.png"))
        let pdfURL = URL(fileURLWithPath: (tmp as NSString).appendingPathComponent("bench.pdf"))
        let outPDFURL = URL(fileURLWithPath: (tmp as NSString).appendingPathComponent("bench-redacted.pdf"))

        // 1. Identical 640x220 PNG + Vision VNRecognizeTextRequest OCR pass (in-process)
        if let cs = CGColorSpace(name: CGColorSpace.sRGB),
           let ctx = CGContext(data: nil, width: 640, height: 220, bitsPerComponent: 8, bytesPerRow: 640 * 4,
                               space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 220))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            ("SPECULAR BLOOD 27" as NSString).draw(at: NSPoint(x: 40, y: 88), withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: 36),
                .foregroundColor: NSColor.black
            ])
            NSGraphicsContext.restoreGraphicsState()
            if let cg = ctx.makeImage(),
               let dst = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dst, cg, nil)
                CGImageDestinationFinalize(dst)
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                let maskReq = VNGenerateForegroundInstanceMaskRequest()
                try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req, maskReq])
            }
        }

        // 2. Identical 612x360 PDF + PDFKit inspection & 300 DPI raster redaction pass (in-process)
        var box = CGRect(x: 0, y: 0, width: 612, height: 360)
        if let pdf = CGContext(pdfURL as CFURL, mediaBox: &box, nil) {
            pdf.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]
            ("SPECULAR SECURITY AUDIT VOUCHER" as NSString).draw(at: NSPoint(x: 48, y: 290), withAttributes: attrs)
            ("SSN: 123-45-6789   Card: 4532-0151-1283-0366" as NSString).draw(at: NSPoint(x: 48, y: 220), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            pdf.endPDFPage()
            pdf.closePDF()
        }
        if let doc = PDFDocument(url: pdfURL), let page = doc.page(at: 0) {
            _ = page.string
            let wPx = Int(612.0 * (300.0 / 72.0))
            let hPx = Int(360.0 * (300.0 / 72.0))
            if let cs = CGColorSpace(name: CGColorSpace.sRGB),
               let bmp = CGContext(data: nil, width: wPx, height: hPx, bitsPerComponent: 8, bytesPerRow: wPx * 4,
                                   space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                bmp.scaleBy(x: 300.0 / 72.0, y: 300.0 / 72.0)
                page.draw(with: .mediaBox, to: bmp)
                if let img = bmp.makeImage(), let out = CGContext(outPDFURL as CFURL, mediaBox: &box, nil) {
                    out.beginPDFPage(nil)
                    out.draw(img, in: box)
                    out.endPDFPage()
                    out.closePDF()
                }
            }
        }
        _ = AVAssetExportSession.allExportPresets()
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
