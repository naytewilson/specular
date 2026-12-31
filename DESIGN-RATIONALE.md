# Specular Design & Engineering Rationale

Every physical constant, color token, spatial threshold, and media parameter in **Specular** is derived from first principles — classical mechanics, Apple Human Interface Guidelines (8-point spatial grid), WCAG 2.2 AAA contrast ratios, and standard container specifications.

## 1. Critically Damped Motion & $C^2$ Implicit Contours (`core/motion.blood`)

- **Critically Damped Harmonic Oscillator ($\zeta = 1.0$):**
  A 1D spring-damper $a = \omega_0^2(x_{\text{target}} - x) - 2\zeta\omega_0 v$ achieves fastest convergence without overshoot at critical damping $\zeta = 1.0$, giving stiffness $k = \omega_0^2$ and damping $c = 2\omega_0$:
  - **HUD Panels ($\omega_0 = 24\text{ rad/s}$):** $k = 576.0$, $c = 48.0$ ($98\%$ settled in $4/\omega_0 \approx 167\text{ ms}$).
  - **Fluid Layout Transitions ($\omega_0 = 18\text{ rad/s}$):** $k = 324.0$, $c = 36.0$ ($98\%$ settled in $\approx 222\text{ ms}$).
  - **Integration, Display Pacing & Idle Auto-Pause (`v1.1.0`):** Semi-implicit Euler sub-stepped at $\Delta t \le 4\text{ ms}$ ($250\text{ Hz}$); rest reached at $|x_{\text{target}} - x| < 0.01\text{ pt}$ and $|v| < 0.02\text{ pt/s}$ (sub-pixel on 2x/3x Retina displays). A `60/120 Hz` `CADisplayLink` drives oscillator stepping only while motion is active and automatically pauses itself when `specular_cb_step_oscillators == 0`, yielding `0.0%` idle CPU at rest.
- **Cubic $C^2$ Smooth-Minimum SDF (`smin_cubic`) & Live Glass Masking (`v1.1.0`):**
  Uses Inigo Quilez's cubic polynomial smooth-minimum $h = \max(k - |a - b|, 0)/k$, $\min(a,b) - \frac{1}{6} k h^3$ so merged glass islands have continuous second derivatives ($C^2$ curvature continuity prevents specular highlight kinks). In `v1.1.0`, the extracted contour pipeline—Marching Squares isoline extraction, 2-pass Chaikin corner-cutting, and quadratic-midpoint Bezier curve smoothing—drives live `CAShapeLayer` masks directly over `NSGlassEffectView` instances so fluid droplet bridges refract desktop content in real time.
- **Liquid-Glass Fluid Physics & Motion Capture (`v1.2.0`):**
  - **Catenoid Hourglass Meniscus (`sdf_link`):** Liquid bridges between separating or approaching islands use a catenoid-inspired waist profile along the normalized bridge coordinate $u \in [-1, 1]$, tapering symmetrically toward the midpoint waist radius $r(u) = r_{\text{waist}} + (r_{\text{end}} - r_{\text{waist}}) u^2$ so capillary necks preserve smooth hourglass curvature without bulbous midpoint artifacts.
  - **Rayleigh–Plateau Capillary Neck Thinning & Pinch-Off (`capillary_neck_profile`):** Models capillary instability as two glass droplets separate: the neck radius narrows continuously as gap distance approaches the critical breakup threshold and transitions cleanly to zero thickness at pinch-off, eliminating abrupt contour snapping during pour and retract sequences.
  - **Incompressible 2D Area-Preserving Squash-and-Stretch (`squash_stretch_dims`):** Velocity-driven deformation scales primary and orthogonal half-extents $(h_x', h_y') = (h_x \cdot s, h_y / s)$ so the 2D cross-sectional area remains strictly invariant ($h_x' h_y' = h_x h_y$), giving detaching, landing, and retracting glass pills realistic incompressible fluid mass.
  - **Underdamped Surface-Tension Ripple Oscillator ($\zeta \in [0.48, 0.76]$):** Post-pinch-off and impact settlement excites a bounded underdamped harmonic ring-down ($\zeta \in [0.48, 0.76]$) that delivers subtle elastic capillary recoil before converging to rest under the existing sub-pixel idle cutoff.
  - **Cursor-Tracked Fresnel Rim Rotation & Ferrofluid Wall Bulge:** Pointer proximity continuously rotates the dual-rim Fresnel specular highlight angle toward the cursor vector and injects a localized SDF attraction lobe along the nearest glass boundary, creating tactile magnetic wall bulging along screen edges and HUD capsules.
  - **WindowServer Motion Reel Capture (`--worker record-motion-reel`):** Captures deterministic `60 fps` WindowServer motion reels (`1440 × 900` H.264 MP4) in an isolated ephemeral worker so fluid pour, pinch-off, retract, and magnetic join physics can be verified frame-by-frame without retaining encoder pages in the resident host.

## 2. Four WCAG-Calibrated Surface Materials (`core/lib.blood`)

All spatial radii and container merge distances sit on Apple's **8-point spatial grid** (`corner_radius = 16.0 pt`, `merge_spacing = 16.0 pt`). In `v1.1.0`, `Refractive` and `Frosted` preserve pure, un-veiled `NSGlassEffectView` optical refraction with zero muddy full-surface contrast veils; foreground legibility over bright refracted wallpapers is maintained via localized glyph drop-shadows paired with `135°` Fresnel dual-rim specular lighting along the glass perimeter:

| ID | Preset | Backing | Palette & WCAG Contrast Basis |
|---|---|---|---|
| `0` | **Refractive** | `NSGlassEffectView` (`Clear`, `effectIsInteractive = YES`) | Pure un-veiled live macOS 27 WindowServer clear refraction with `135°` Fresnel dual-rim highlights (`#DCEEFF66` cool-ice rim) and localized glyph drop-shadows. |
| `1` | **Frosted** | `NSGlassEffectView` (`Regular`) | Pure un-veiled Apple regular translucent material blur with `135°` Fresnel dual-rim lighting and localized glyph drop-shadows for busy desktop backgrounds. |
| `2` | **Nocturne** | Tinted `NSGlassEffectView` (`Clear`, interactive) | Midnight sapphire tint `#0B101CE0` with `#F1F5F9FF` Slate-100 foreground (`14.6:1` WCAG AAA) and `#7CC4FF48` cyan specular border. |
| `3` | **Daylight** | Opaque `CALayer` | Light `#F4F6F9FF` surface + `#0F172AFF` ink (`16.1:1` WCAG AAA); Dark `#141923FF` surface + `#F1F5F9FF` ink (`14.8:1` WCAG AAA), `1.0 pt` `#CBD5E1FF` / `#2A3446FF` hairline. |

## 3. Apple 8-Point Spatial Grid Tiling (`core/tiling.blood`)

- **Grid Multiples (`8.0 pt` base unit):**
  - `TILE_GUTTER_PT = 16.0` (`2 × 8 pt` inter-window breathing margin).
  - `SNAP_ZONE_PT = 64.0` (`8 × 8 pt` snap engagement radius).
  - `RELEASE_ZONE_PT = 112.0` (`14 × 8 pt`, $1.75\times$ Schmitt-trigger hysteresis to eliminate boundary chatter).
  - `MIN_PANE_SHARE = 0.20` ($20\%$ minimum readable window width).
  - `display_pane_limit`: $\text{clamp}(\lfloor W / 560 \rfloor \times \max(\lfloor H / 360 \rfloor, 1), 2, 8)$ based on minimum comfortable `560 × 360 pt` document panes.
- **Four Tiling Topologies:** `SplitColumns`, `QuadMatrix`, `GoldenFocus` ($\varphi^{-1} \approx 0.618$ primary editor + $0.382$ vertical rail), and `CenterStage` ($56\%$ center stage flanked by twin $22\%$ side rails).

## 4. Input Cadence & Runloop Safety Guard (`core/hotkey_guard.blood`)

- **Modifier Double-Tap Cadence:** Derived from macOS's default `NSEvent.doubleClickInterval` ($500\text{ ms}$): `TAP_HOLD_LIMIT_MS = 240` ($< 0.5\times$), `TAP_INTERVAL_LIMIT_MS = 320`, and `CHORD_GUARD_MS = 75` so standard keyboard shortcuts never false-fire.
- **Screen Zones:** `DOCK_BAND_PT = 96.0` (`12 × 8 pt` standard Dock region) and `STASH_EDGE_PT = 8.0` (`1 × 8 pt` screen edge).
- **Runloop Safety Watchdog:** `250 ms` ($15$ frames at $60\text{ Hz}$) lock-free event-tap bypass; `8,000 ms` ($8\text{ s}$) hard hang self-exit (`120,000 ms` during batch media/PDF export).

## 5. Privacy, Media & Model Inspection Parameters (`core/forge.blood`, `core/routes.blood`)

- **Route Cache:** `256` entries ($2^8$ power-of-two table) with `32`-entry Undo ring and `stem-2.ext` collision-safe naming.
- **Destructive PDF Redaction:** `300 DPI` print-grade rasterization of redacted pages into a fresh `CGPDFContext` followed by post-write byte-level + `PDFDocument` re-scan asserting `surviving_pii == 0`.
- **Face Privacy Mosaic:** `clamp(min(w, h) * 0.125, 4.0, 32.0)` ($8\times 8$ macro-blocks across any detected face bounding box) + Gaussian smoothing + EXIF/GPS dictionary strip.
- **Media Export:** `15 fps` ($66.7\text{ ms}$ delay), `640 px` even-aligned animated GIFs; `0.92` MP4 container payload factor ($8\%$ muxing/audio container overhead) with a `64 kbps` video bitrate floor.

## 6. v2.0.0 Modular Host, Interaction Fabric & Packaging Rationale

- **Modular 5-Unit Native Host:** Decomposes the Objective-C host into five single-responsibility units so WindowServer glass rendering, input guards/watchers, forge actions, preferences, and lifecycle code stay independently auditable without expanding the resident memory footprint.
- **Floating Hover-Pausing Undo Droplet & Collision-Safe Sibling Naming:** Keeps reversal reachable as a compact floating droplet that suspends dismissal under pointer hover, while collision-safe sibling naming guarantees non-destructive writes when target paths already exist.
- **Zero-Polling AirDrop & OCR Watcher:** Drives quarantine detection and OCR stash indexing from OS file events rather than timer polling, preserving `0.0%` idle CPU while maintaining instant pickup of incoming AirDrop transfers.
- **19-Op Capillary Forge Fan:** Organizes all 19 file, media, PDF, clipboard, and model-weight actions into a single capillary fan so high-frequency operations stay one drag or tap away without cluttering the base HUD.
- **Magnetic Drag-Join & 16 pt Seam Grip:** Aligns paired windows onto the Apple 8-point spatial grid (`16 pt = 2 × 8 pt` seam grip) so users can join adjacent edges magnetically and resize both panes through a single tactile handle.
- **Mid-Drag Deep-Folder Pour Router:** Routes active drag sessions straight into nested destination folders mid-drag, eliminating multi-step Finder navigation and intermediate drops.
- **Dock Window Fan & WinDrop:** Extends the liquid-glass interaction model to the Dock band with a fanned window picker and direct drop-to-window targeting.
- **Deep GGUF, Safetensors & CoreML X-Ray:** Extends the bounded header inspector into a deep structural X-ray covering `GGUF`, `Safetensors`, and `CoreML` packages without mapping multi-gigabyte weight tensors into RAM.
- **Smart Clipboard Scrubber:** Sanitizes copied content on demand to remove tracking tokens and stray formatting before paste while keeping inspection local and zero-network.
- **Tearable Bar Overflow Capsule:** Lets overflow menu-bar items detach as a tearable glass capsule, unifying bar overflow management with the same capillary pinch-off mechanics used by the primary HUD.
- **Pinch-Off Haptics & Accessibility Modes:** Pairs capillary breakup events with synchronized haptic pulses while honoring reduced-motion and high-contrast accessibility modes so physical cues remain legible across user preferences.
- **Ephemeral Preferences Lens & Homebrew Cask:** Presents settings inside an ephemeral lens that discards its backing pages on close, and ships a standard `packaging/homebrew/specular.rb` Cask targeting `arm64` on macOS Sequoia (`>= 15.0`) with `zap` cleanup paths.
