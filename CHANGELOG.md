# Changelog

All notable changes to **Specular** are documented in this file.

## [2.0.0] - 2026-12-31

### Added & Changed
- **Modular 5-Unit Native Host:** Split the Objective-C native host into five focused compilation units to isolate windowing, fluid rendering, input/watchers, forge/model inspection, and preferences/packaging concerns.
- **Floating Hover-Pausing Undo Droplet & Collision-Safe Sibling Naming:** Added a floating Undo droplet that pauses its auto-dismiss timer while hovered, paired with collision-safe sibling naming on restore and batch outputs.
- **Zero-Polling AirDrop & OCR Watcher:** Replaced periodic directory scanning with event-driven `sharingd` AirDrop quarantine and Vision OCR stash indexing.
- **Unified Capillary Forge Fan (`17` HUD / `18` Core Forge / `47` `ActionRegistry`):** Contextual file action surface covering image, PDF, video, clipboard, and model-weight workflows.
- **Magnetic Drag-Join & 16 pt Seam Grip:** Added magnetic drag-join window snapping with an interactive `16 pt` liquid seam grip for direct paired resizing on the Apple 8-point grid.
- **Mid-Drag Deep-Folder Pour Router:** Enabled mid-drag hovering to route files directly into deep destination folders without releasing the drag session.
- **Dock Window Fan & WinDrop:** Added a Dock-aligned window fan and WinDrop surface for quick window switching and direct drag-to-window drop actions.
- **Deep GGUF, Safetensors & CoreML X-Ray:** Extended bounded model-weight inspection to deep metadata and structure X-ray for `GGUF`, `Safetensors`, and `CoreML` packages.
- **Smart Clipboard Scrubber:** Added clipboard inspection and sanitization to strip tracking parameters and unwanted formatting before paste.
- **Tearable Bar Overflow Capsule:** Added a tearable menu-bar overflow capsule that detaches cleanly as an independent glass cluster.
- **Pinch-Off Haptics & Accessibility Modes:** Paired capillary pinch-off transitions with tactile haptic feedback and reduced-motion/high-contrast accessibility modes.
- **Ephemeral Preferences Lens & Homebrew Cask:** Added an ephemeral Preferences lens that releases its pages on close, plus a Homebrew Cask definition (`packaging/homebrew/specular.rb`) targeting Apple Silicon on macOS 15+.

## [1.2.0] - 2026-12-31

### Added & Changed
- **Rayleigh–Plateau Capillary Fluid Physics in Blood (`core/motion.blood`):**
  - Added catenoid hourglass meniscus bridging (`sdf_link`), Rayleigh–Plateau capillary neck thinning and clean pinch-off (`capillary_neck_profile`), incompressible 2D area-preserving squash-and-stretch (`squash_stretch_dims`, $h_x' h_y' = h_x h_y$), and underdamped surface-tension ripple oscillation ($\zeta \in [0.48, 0.76]$).
- **Lockstep HUD Pour, Pinch-Off & Suck-Back Retract Animations:**
  - Synchronized HUD emergence and dismissal with the Blood fluid solver so menu-bar detach pours smoothly through a thinning capillary neck, snaps cleanly at pinch-off, and retracts with elastic suck-back.
- **Cursor-Tracked Fresnel Caustics & Ferrofluid Wall Bulge:**
  - Added pointer-tracked Fresnel specular rim rotation and localized ferrofluid wall bulging along active glass perimeters.
- **Live Screen-Edge Ferrofluid Catcher & Drag-Drop Pour:**
  - Added a live screen-edge ferrofluid catcher that swells toward approaching files and pours dropped items into the stash.
- **Magnetic Window-Join Liquid Seam Overlay:**
  - Added a live liquid-glass seam overlay bridging magnetically snapped windows along the Apple 8-point spatial grid.
- **Motion Reel Capture Worker (`--worker record-motion-reel`):**
  - Added an ephemeral `60 fps` `1440 × 900` H.264 MP4 WindowServer motion reel recorder for deterministic frame-by-frame visual verification.

## [1.1.0] - 2026-12-31

### Changed & Added
- **Consumer-Grade Liquid Glass Visual Overhaul:**
  - **Live $C^2$ Fluid Droplet Clusters (`SpecularFluidClusterView`):** Renders `smin_cubic` + Marching Squares + 2-pass Chaikin + quadratic-midpoint Bezier contours as live `CAShapeLayer` masks over `NSGlassEffectView`.
  - **`120 Hz` `CADisplayLink` Menu-Bar Detach HUD:** Critically damped spring-animated detach transition with a fused floating action pill shelf, auto-pausing to `0.0%` idle CPU when `specular_cb_step_oscillators == 0`.
  - **Pure Un-Veiled Refraction & `135°` Fresnel Dual-Rim Lighting:** Removed muddy full-surface contrast veils on `Refractive` and `Frosted` presets in favor of un-veiled `NSGlassEffectView` refraction, `135°` Fresnel dual-rim specular highlights, and localized glyph drop-shadows for readability over bright wallpapers.
  - **Tactile Capsule Controls & Custom Previews:** Updated interactive HUD actions to tactile capsule controls and added custom CoreGraphics miniature preview thumbnails.
  - **Editorial Showcase & Worker Mode:** Added an editorial warm-sunset + prism-cyan visual showcase and `--worker showcase-hud` mode for reproducible HUD rendering.

## [1.0.0] - 2026-12-31

### Added
- **Pure-Blood Core Engine (`specular_core`):**
  - Critically damped harmonic oscillators ($\zeta = 1.0$, $\omega_0 \in \{24, 18\}\text{ rad/s}$) integrated at $\Delta t \le 4\text{ ms}$ with zero heap allocations per frame.
  - $C^2$ cubic smooth-minimum SDF (`smin_cubic`) contoured via Marching Squares and 2-pass Chaikin corner-cutting (`core/motion.blood`).
  - Four WCAG 2.2 AAA-calibrated surface materials (`Refractive`, `Frosted`, `Nocturne` `14.6:1`, `Daylight` `16.1:1` light / `14.8:1` dark) aligned to Apple's 8-point spatial grid (`16 pt` corner radius and container merge spacing).
  - Apple 8-point spatial window tiler (`SplitColumns`, `QuadMatrix`, `GoldenFocus` `61.8% / 38.2%`, `CenterStage`) with `64 pt` snap and `112 pt` Schmitt-trigger release hysteresis (`core/tiling.blood`).
  - Modifier double-tap cadence detector (`240 ms` hold, `320 ms` interval, `75 ms` chord guard) and App-Nap-safe `CFRunLoopObserver` watchdog (`250 ms` hook bypass, `8 s` / `120 s` hang recovery).
  - `256`-entry LRU folder-route recommender, `32`-entry Undo ring, `sharingd` AirDrop quarantine epoch parser, OCR stash catalog, and JSON workspace profile solver.
  - Pure-Blood `GGUF` & `Safetensors` model weight header inspector (`64 KiB` bounded read), Luhn/SSN/email/phone PII scanner, `0.92` MP4 payload bitrate solver, and even-aligned `15 fps` GIF box solver (`core/forge.blood`, `app/state.blood`).
- **Direct macOS 27 Liquid Glass Host & Ephemeral Worker Architecture (`specular`):**
  - Direct Objective-C `NSGlassEffectContainerView` + interactive `NSGlassEffectView` command HUD with zero SwiftUI runtime overhead and zero network sockets.
  - `< 250 µs` IOKit `AppleSmartBattery` wattage/cycle telemetry, `proc_pid_rusage` (`ri_energy_nj`) peak-energy process sensor, and `CoreAudio` active output route probe.
  - Ephemeral `dlopen`-isolated `--worker` subprocess execution for Vision OCR, foreground subject isolation, `1/8th` face privacy mosaic + EXIF stripping, `300 DPI` destructive Quartz PDF PII redaction (post-verified across text, OCR, annotations, metadata, and raw bytes), `PDF Standard Security 128-bit AES (V4/AESV2)` PDF encryption, and `15 fps` GIF / `AVFoundation` video transforms — returning 100% of framework dirty pages to macOS on worker exit.
- **Reproducible Open-Source Benchmark Suite (`benchmarks/`):**
  - Self-contained `benchmarks/swiftui_baseline.swift` and `benchmarks/run-benchmark.sh` comparing `Specular` against a monolithic SwiftUI `MenuBarExtra` + in-process Vision/PDFKit/AVFoundation baseline across Cold Idle, Active HUD, and Post-Workflow steady states via `vmmap --summary`.
