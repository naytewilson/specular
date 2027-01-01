# Changelog

All notable changes to **Specular** are documented in this file.

## [3.1.0] - 2027-01-01

### Added & Changed
- **Blood `0.0.29` & `crypto.awslc`:** Migrated full workspace and lockfile (`bsqlite`, `yaml`, `zip`, `crypto`, `crypto.awslc`, `tls`, `http`).
- **`S5-01` Signed Delta Updater & Inside-Out Signing:** Added `SPDLTA01` `4 KiB` `zstd` binary delta creator/verifier/patcher signed with AWS-LC Ed25519, Sparkle 2 `appcast.xml`, Hardened Runtime worker entitlements, and `scripts/sign-and-notarize.sh`.
- **`S5-02` Embedded `NSXPCService` & `4.0 s` Warm Worker Pool:** Added zero-network `Contents/XPCServices/org.macbrains.specular.worker.xpc` with one-shot `4.0 s` idle eviction and memory-pressure eviction (`~9.4×` faster repeat Vision OCR).
- **`S5-03` Interactive `Forge Studio` & Selective PDF Redaction:** Added draggable DAG nodes, cubic Bézier wires with DFS cycle rejection, clickable PDF redaction span toggles, split-curtain diff slider, `2.5×` circular loupe, and `docs redact-spans` / `docs redact-selective`.
- **`S5-04` Encrypted `Continuum` & `Echo` Sync:** Added AWS-LC AES-256-GCM + Argon2id `.specsync` envelopes with privacy stripping, tombstone-wins CRDT merge, folder/`--icloud` sync, and `pkg/http` `lan-serve` / `lan-pull`.
- **`S5-05` Pure-Swift `LUT4` ANE Intent Router:** Added zero-Python `scripts/build-ane-intent-lut4.swift` compiling `~1.52 MiB` `specular-intent-lut4.mlmodelc` (`5/5` non-constant ops preferred on `MLNeuralEngineComputeDevice`, `0` spilled, `97.44%` held-out accuracy, `100%` CPU/ANE parity).
- **`S5-06` `App Intents`, `NSServices` & `FinderSync` Extension:** Added `SpecularAppIntents.swift`, `NSServices` handlers, embedded `SpecularFinderExtension.appex`, and persistent `intent_ledger.json` idempotency dedup.
- **`S5-07` Primary `bsqlite` FTS5 Ranker & `FSEvents` Watcher:** Promoted `sqlite_fts5` via `eval_select_primary_ranker` and added zero-polling `FSEventStreamCreate` incremental `memory watch-sync` with `.env`/`.pem`/`0600` secret skipping.
- **Collateral Closure:** Migrated `local_intelligence.m` off `NSTask` (`0` `NSTask` in `app/`), reduced `bandage complexity` warnings to `0`, added `echo clip-pin` credential guard, and expanded `ActionRegistry` from `47` to `54` actions.

## [3.0.0] - 2026-12-31

### Added & Changed
- Operational closure (`Q00`–`Q09`): `47/47` executable actions, zero descriptor masquerade, `SpecularSupervisorRun` across all production subprocess callers, `300-DPI` OCR + residual PII verification, persistent `bsqlite` FTS5 memory / `Continuum` / `Echo` / `automation`, event-driven `_guardTimer` (`100×` idle wakeup reduction), and matched 4-arm benchmark (`-20.5%` simultaneous peak vs `swiftui_isolated`).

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
