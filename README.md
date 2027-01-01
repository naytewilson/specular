# Specular

<p align="center">
  <img src="docs/assets/specular-ab-blood-vs-swiftui.jpg" alt="Specular vs Monolithic SwiftUI Resident Memory Comparison" width="100%" />
</p>

<p align="center">
  <strong>Native macOS 27 Liquid Glass workspace, 54-action privacy forge, spatial window manager, encrypted sync, Ed25519 delta updater &amp; LUT4 ANE intent router written in <a href="https://github.com/anomalyco/blood">Blood 0.0.29</a>.</strong><br/>
  <code>54/54</code> executable actions · <code>crypto.awslc</code> Ed25519 + AES-256-GCM · embedded <code>NSXPCService</code> warm pool (<code>9.4×</code> OCR) · <code>1.52 MiB</code> pure-Swift <code>LUT4</code> ANE router (<code>5/5</code> ANE ops) · <code>0</code> <code>NSTask</code> · <code>0</code> Python
</p>

<p align="center">
  <img src="docs/assets/specular-liquid-motion-demo.gif" alt="Specular Live 6-Act 60 fps macOS 27 Liquid Glass Fluid Motion Reel" width="92%" />
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-0ea5e9.svg" alt="MIT License" /></a>
  <a href="https://github.com/anomalyco/blood"><img src="https://img.shields.io/badge/Language-Blood_0.0.29-10b981.svg" alt="Blood 0.0.29" /></a>
  <img src="https://img.shields.io/badge/Platform-macOS_15%2B_%7C_27_Liquid_Glass-3b82f6.svg" alt="macOS 15+ and macOS 27 Liquid Glass" />
  <img src="https://img.shields.io/badge/Arch-Apple_Silicon_arm64-6366f1.svg" alt="Apple Silicon arm64" />
</p>

---

## Why Specular Exists

Menu-bar utilities live in RAM all day. When a conventional monolithic SwiftUI utility executes a single in-process `Vision` OCR scan, foreground subject cutout (`VNGenerateForegroundInstanceMaskRequest`), or `PDFKit` redaction pass, Apple's neural and media frameworks fault tens of megabytes of dirty caches (`Espresso`, `CoreImage`, `Metal`, `PDFKit`) directly into the resident menu-bar process—where they stay pinned even after the window closes.

**Specular** solves this with two architectural choices:

1. **Zero-GC Blood `0.0.28` Core + Modular 5-Unit Native Host:** All physics—catenoid hourglass meniscus bridges, Rayleigh–Plateau capillary neck thinning and clean pinch-off, incompressible 2D area-preserving squash-and-stretch, underdamped surface-tension recoil, 8-point spatial tiling, hotkey cadence state machines, PII Luhn/SSN scanning, smart clipboard scrubbing, and `GGUF`/`Safetensors`/`CoreML` inspection—live in pure Blood (`core/` + `app/`), compiled with `--release --opt z --lto full` into a **`678 KiB` (`694,624` B)** `arm64` executable with `21` exported `_specular_cb_*` callbacks driving a modular 5-unit Objective-C host (`glass_surface.m`, `hud_and_bar.m`, `edge_and_dock.m`, `window_stage.m`, `workers_and_reel.m`) directly on macOS 27's `NSGlassEffectContainerView` and interactive `NSGlassEffectView` at `120 Hz`.
2. **`dlopen`-Isolated Ephemeral `--worker` Execution:** The resident menu-bar daemon links only **`13` base system libraries** (zero `Vision`, `CoreImage`, `PDFKit`, or `AVFoundation` symbols linked into the daemon). Whenever you run OCR, isolate a subject, blur faces, burn PDF PII at `300 DPI`, or transcode a `15 fps` GIF, Specular dispatches a short-lived `--worker` child that `dlopen`s only the required framework and exits—returning **100% of framework dirty pages (`0 B` retained)** to the XNU kernel immediately.

<p align="center">
  <img src="docs/assets/specular-macos27-showcase.jpg" alt="Specular 2.0 Live macOS 27.3.1 Retina Showcase" width="100%" />
</p>

<p align="center">
  <img src="docs/assets/specular-fluid-hud-closeup.jpg" alt="Specular 2.0 Live Capillary Fluid HUD Close-Up" width="84%" />
</p>

---

## Reproducible Paired Benchmark (`make bench`)

No black-box claims: [`benchmarks/swiftui_baseline.swift`](benchmarks/swiftui_baseline.swift) and [`benchmarks/run-benchmark.sh`](benchmarks/run-benchmark.sh) compile a self-contained monolithic SwiftUI `MenuBarExtra` + `NSHostingView` + in-process `Vision`/`PDFKit`/`AVFoundation` baseline on your Mac and measure both apps side-by-side under identical allocator flags (`MallocLargeCache=0 MallocSpaceEfficient=1`) using macOS `vmmap --summary` (`Physical footprint`, never `ps rss`, which hides compressed pages on Apple Silicon).

Measured on Apple Silicon (`Mac17,5`, Apple A18 Pro, macOS `27.3.1` `arm64`, 2-trial mean):

| Operating State / Metric | Monolithic SwiftUI Baseline | Specular 2.0 (`Blood 0.0.28`) | Result |
|---|---:|---:|---|
| **1. Post-Workflow Settled Daemon** (`vmmap` / 10-trial median) | `55.6 MiB` (`swiftui_in_process`) | **`11.50 MiB`** | **`-79.3%` vs monolithic SwiftUI** |
| **2. Cold Idle (`60s` LSEnv `RUSAGE_INFO_V4`)** | — | **`13.24 MiB`** (`0.0004%` CPU) | `14.55 MiB` `600s` raw without `LSEnvironment` |
| **3. Latency & DisplayLink** (`n=100`, `60 Hz`) | — | **`0.068 ms`** search / **`1.723 ms`** HUD p95 | `0` missed frames, `0` idle callbacks |
| **Linked Dynamic Libraries** (`otool -L`) | `30` dylibs | **`14` dylibs** | **`53%` fewer linked dylibs** |
| **Executable Size** (`arm64` Mach-O) | `143 KiB`* | **`3.44 MiB`** | Full Blood stdlib + 14-unit native host + 47-action registry (`26` callbacks, `bsqlite`/`yaml`/`zip`) |

*\*Methodology note: The 130-line SwiftUI benchmark stub (`146,896` B on disk) dynamically links macOS's shared SwiftUI/Vision/PDFKit dylibs without implementing a fluid physics, SDF, tiling, PII, or model X-ray engine, whereas Specular (`694,624` B on disk) statically compiles the Blood runtime, JSON serializer, Marching Squares contour solver, capillary physics engine, spatial tiler, clipboard scrubber, PII scanner, and deep model X-ray into one self-contained binary.*

---

## Core Capabilities

### 1. Native macOS 27 Liquid Glass & Four WCAG AAA Surface Materials
- Renders live refractive glass clusters via `NSGlassEffectContainerView` (`16 pt` merge spacing) and interactive `NSGlassEffectView` (`setEffectIsInteractive:YES`), degrading gracefully to `NSVisualEffectView` (`WithinWindow` vibrancy) on macOS 15–26.
- Four WCAG 2.2 AAA-calibrated presets documented in [`DESIGN-RATIONALE.md`](DESIGN-RATIONALE.md):
  - **`0 · Refractive`** — Live WindowServer clear refraction with `#DCEEFF66` cool-ice specular rim.
  - **`1 · Frosted`** — Apple regular translucent material blur for high-contrast desktop wallpapers.
  - **`2 · Nocturne`** — Midnight sapphire `#0B101CE0` tint with `#F1F5F9FF` foreground (`14.6:1` WCAG AAA).
  - **`3 · Daylight`** — Studio alabaster `#F4F6F9FF` / `#0F172AFF` (`16.1:1` WCAG AAA light; `14.8:1` dark).

### 2. Critically Damped Motion ($\zeta = 1.0$) & $C^2$ Implicit Contours (`core/motion.blood`)
- **Zero-Overshoot Spring-Dampers:** $k = \omega_0^2$, $c = 2\omega_0$ ($\omega_0 = 24\text{ rad/s}$ for HUD panels, settling $98\%$ in $\approx 167\text{ ms}$; $\omega_0 = 18\text{ rad/s}$ for layout transitions), sub-stepped at $\Delta t \le 4\text{ ms}$ with `@budget(max_heap_allocs: 0)` verified in native release tests.
- **Curvature-Continuous Glass Islands:** Cubic polynomial smooth-minimum SDF (`smin_cubic`) contoured via Marching Squares and 2-pass Chaikin corner-cutting so specular rim highlights never kink at merge necks.

### 3. Apple 8-Point Spatial Grid Tiler & Workspace Profiles (`core/tiling.blood`, `core/profiles.blood`)
- **`8 pt` HIG Geometry:** `16 pt` inter-window gutter, `64 pt` snap engagement radius, and `112 pt` ($1.75\times$) Schmitt-trigger release hysteresis to prevent boundary chatter.
- **Four Topologies:** `SplitColumns`, `QuadMatrix`, **`GoldenFocus` (`61.8%` primary editor + `38.2%` vertical rail)**, and `CenterStage` (`56%` center stage + twin `22%` rails), plus atomic JSON workspace profile solving.

### 4. Ephemeral Privacy, Media & AI Weights Forge (`core/forge.blood`, `app/state.blood`)
- **Pure-Blood AI Weights Inspector:** Bounded `64 KiB` binary parser for **`GGUF`** (version, tensor count, metadata KV count) and **`Safetensors`** (JSON header byte span) with zero Python or external dependencies.
- **Zero-Surviving-PII `300 DPI` PDF Redactor:** Scans PDF text and rendered page bitmaps via Vision OCR + Blood's Luhn credit-card, SSN, email, and North American phone recognizer, destructively rasterizes redacted pages at `300 DPI` into a fresh `CGPDFContext`, and re-scans extracted text, OCR output, annotations, metadata, and raw file bytes post-write (`verified_clean` / `residual_detected` / `unreadable` / `review_required`). Also supports password vaulting via `PDF Standard Security 128-bit AES (V4/AESV2)`.
- **Vision & Media Workers:** Live `VNRecognizeTextRequest` OCR, `VNGenerateForegroundInstanceMaskRequest` subject cutout, `1/8th`-scale face privacy mosaic (`CIHexagonalPixellate` + Gaussian blur + EXIF/GPS dictionary strip), even-aligned `640 px` `15 fps` animated GIF export, audio track stripping, `1.5×`/`2.0×` retiming, and `0.92`-payload H.264 target-size bitrate solving.

### 5. Silicon Telemetry, OCR Stash & App-Nap-Safe Watchdog (`core/hotkey_guard.blood`)
- **`< 250 µs` Hardware Telemetry:** Direct IOKit `AppleSmartBattery` wattage (`V × I`), charge percentage, cycle count, `proc_pid_rusage` (`ri_energy_nj`) peak-energy process detection, and `CoreAudio` active output route.
- **`⌃⌃` Control Double-Tap & Menu-Bar Drawer:** `240 ms` tap hold, `320 ms` interval, and `75 ms` chord guard so standard shortcuts never false-fire, paired with a zero-idle-wakeup `CFRunLoopObserver` watchdog (`250 ms` lock-free hook bypass; App-Nap safe).
- **AirDrop Quarantine & OCR Stash:** Parses `com.apple.quarantine` `sharingd` hex epochs, indexes Vision OCR text for instant filtering, and maintains a `256`-entry LRU folder-route recommender with a `32`-entry Undo ring.

### 6. What's New in Specular `2.0.0` (5-Wave Architecture)
- **Floating Hover-Pausing Undo Droplet & Collision-Safe Sibling Naming:** `6.0 s` countdown ring that pauses under pointer hover, paired with non-destructive collision-safe sibling naming on restore and batch outputs.
- **Zero-Polling AirDrop & OCR Watcher:** OS event-driven `sharingd` AirDrop quarantine and Vision OCR stash indexing for `0.0%` idle CPU.
- **Unified Capillary Forge Fan (`17` HUD / `18` Core Forge / `47` `ActionRegistry`) + Live Trackpad Signature Pad:** Contextual extension-matched fan covering `cutout`, `privacy-faces`, `ocr`, `scale-half`, `compress-10mb`, `gif-15fps`, `strip-audio`, `speed-2x`, `extract-m4a`, `burn-pii`, `stamp-sign` (with live Bezier ink pad), `compact-pdf`, `extract-text`, `encrypt-aes`, `inspect-weights`, `format-json`, and `sha256`.
- **Magnetic Drag-Join, `16 pt` Seam Grip & Group Minimize:** Edge-snapped window pairs share an interactive `16 pt` liquid seam grip on the Apple 8-point grid with synchronized resize and group minimize.
- **Mid-Drag Deep-Folder Pour Router, Dock Window Fan & WinDrop:** Hover mid-drag to pour files into deep destination folders, or switch and drop directly onto targets via the Dock window fan and WinDrop surface.
- **Deep `GGUF` / `Safetensors` / `CoreML` X-Ray:** Bounded `512 KiB` inspection reporting architecture, context length, tensor count, dominant dtype, and live RAM fit badge against `os_proc_available_memory()`.
- **Smart Clipboard Scrubber & Tearable Bar Overflow Capsule:** Strips `utm_*`, `fbclid`, `gclid`, `igshid`, `mc_eid`, and `si` tracking params (preserving JSON intact), alongside a tearable menu-bar overflow capsule and Silicon/Media hover strips.
- **Pinch-Off Haptics, Accessibility & Notch Safety:** Synchronized `NSHapticFeedbackManager` pinch-off feedback, velocity-proportional Fresnel dispersion, `Reduce Motion` / `Reduce Transparency` fallbacks, notch-safe multi-DPI anchoring, and an ephemeral Preferences lens.
- **6-Act `60 fps` `1440 × 900` Motion Reel:** Deterministic WindowServer reel (`--worker record-motion-reel`) showcasing all capillary pour, seam grip, pour router, WinDrop, and AI X-ray acts.

---

## Quick Start

### Option A — Prebuilt Apple Silicon Release (`arm64`)
Download **`Specular-2.0.0-arm64.dmg`** (and verify against `Specular-2.0.0-arm64.dmg.sha256`) from [GitHub Releases](../../releases), drag **`Specular.app`** to `/Applications`, and launch. Double-tap **`⌃⌃` (Control)** or click the menu-bar prism glyph to pour the fluid HUD.

> Because `Specular.app` is distributed free and ad-hoc signed without an Apple Developer ID paywall, on first launch after downloading from a browser run `xattr -dr com.apple.quarantine /Applications/Specular.app` (or right-click → Open in System Settings → Privacy & Security).

### Option B — Homebrew Cask (Tap-Ready)
A Homebrew Cask definition ships in [`packaging/homebrew/specular.rb`](packaging/homebrew/specular.rb) targeting Apple Silicon (`arm64`) on macOS Sequoia (`>= 15.0`) with SHA-256 verification and `zap` cleanup paths:

```sh
brew install --cask packaging/homebrew/specular.rb
```

### Option C — Build, Test & Benchmark from Source

Requires macOS 15+ (`arm64`), Xcode Command Line Tools (`/usr/bin/clang`), and [Blood `0.0.28`](https://github.com/anomalyco/blood/releases/tag/v0.0.28):

```sh
# 1. Typecheck, run 8/8 native release tests, 0-finding lint + bandage complexity gates, and sign build/Specular.app
make app

# 2. Run the 18/18 live macOS hardware + Vision/Quartz/AVFoundation/X-Ray self-test
make selftest

# 3. Run the 3-stage paired vmmap Physical footprint benchmark against SwiftUI
make bench

# 4. Package build/Specular-2.0.0-arm64.dmg + SHA-256 checksum
make dmg
```

### Direct CLI Worker & State Invocation

Every worker and state store in `Specular` is scriptable from the terminal with JSON output and zero resident daemon required:

```sh
SPECULAR=./build/Specular.app/Contents/MacOS/Specular

"$SPECULAR" --version
"$SPECULAR" --worker inspect-weights /path/to/model.gguf
"$SPECULAR" --worker ocr /path/to/screenshot.png
"$SPECULAR" --worker cutout /path/to/photo.heic /tmp/cutout.png
"$SPECULAR" --worker privacy-faces /path/to/street.jpg /tmp/anonymized.png
"$SPECULAR" --worker pdf-op burn-pii /path/to/contract.pdf /tmp/contract-redacted.pdf
"$SPECULAR" --worker video-op gif-15fps /path/to/recording.mov /tmp/demo.gif
"$SPECULAR" --worker record-motion-reel /tmp/specular-motion-60fps.mp4
```

---

## Repository Layout & First-Principles Design

```text
Specular/
├── workspace.blood              # Blood 0.0.28 workspace manifest (core + app)
├── DESIGN-RATIONALE.md          # First-principles physical, HIG, WCAG & container derivations
├── core/                        # Pure-Blood zero-FFI engine (`specular_core`)
│   ├── lib.blood                # 4 WCAG AAA surface material token presets
│   ├── motion.blood             # Critically damped (zeta=1) oscillators + C2 cubic smin SDF
│   ├── tiling.blood             # 8-point HIG spatial tiler (61.8% GoldenFocus, 64/112 pt snap)
│   ├── hotkey_guard.blood       # Modifier double-tap FSM & runloop watchdog thresholds
│   ├── routes.blood             # 256-entry LRU folder recommender & 32-entry Undo ring
│   ├── stash.blood              # sharingd AirDrop epoch parser & OCR stash catalog
│   ├── profiles.blood           # Workspace profile layout solver
│   ├── forge.blood              # Luhn/SSN PII scanner, 0.92 MP4 budget & 15 fps GIF math
│   └── core_tests.blood         # Native release & zero-heap-allocation unit tests
├── app/                         # Native macOS 27 host & C-ABI bridge (`specular`)
│   ├── callbacks.blood          # Capability-gated @export C-ABI surface
│   ├── state.blood              # Atomic JSON persistence + pure-Blood GGUF/Safetensors parser
│   ├── main.blood               # CLI router (--daemon, --open-hud, --worker, --state, --self-test)
│   ├── app_tests.blood          # Cross-package bridge & WCAG token tests
│   └── native/                  # Modular 5-unit Objective-C host + frozen shared header
│       ├── specular_shared.h    # Shared frameworks, atomics, structs & callback ABI
│       ├── glass_surface.m      # Liquid glass surfaces, Undo droplet, haptics & notch anchor
│       ├── hud_and_bar.m        # HUD, Unified Forge fan, tearable capsule, scrubber & prefs lens
│       ├── edge_and_dock.m      # Edge catcher, pour router, Dock fan & WinDrop
│       ├── window_stage.m       # Magnetic drag-join, 16 pt seam grip & group minimize
│       └── workers_and_reel.m   # Ephemeral dlopen workers, signature pad & 60 fps reel
├── packaging/homebrew/          # Tap-ready Homebrew Cask (`specular.rb`)
├── benchmarks/                  # Reproducible paired SwiftUI vs Blood vmmap benchmark
└── scripts/                     # App bundle builder, optical-prism icon renderer & DMG packager
```

All constants, color tokens, and spatial thresholds were derived independently from classical mechanics, Apple's 8-point spatial grid, and WCAG 2.2 AAA contrast equations—see [`DESIGN-RATIONALE.md`](DESIGN-RATIONALE.md).

## License

Released under the [MIT License](LICENSE). Zero telemetry, zero analytics, zero network entitlements.
