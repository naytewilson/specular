# Specular v3.0.0 Release Notes (Candidate — Local Only)

- **Branch/Commit:** `ascension-rc` @ `38553913ee412589360134f94c63da3bc2e579f9` (docs/cask commit follows; executable unchanged)
- **Executable SHA-256:** `765748d9ae4bd52896fce6e9365001775b1bf8ec7a92d375cc7cc2e038869be6`
- **DMG SHA-256:** `968d713d0926944dd4c5cffd6ce5999cd174198e1f967864276001be35a42f4d`
- **ABI:** `26` exported `_specular_*` symbols (`22` `_specular_cb_*` + `4` `_specular_host_*`), `14` linked dylibs, `47` actions in `ActionRegistry`.

## Key Improvements
- **PDF Redaction Hardening (`C01`):** 300 DPI Vision OCR pass on rendered page bitmaps, dynamic span buffers (`>64` matches), structural raw-byte/metadata/annotation PII scan, explicit 4-state verdict (`verified_clean` / `residual_detected` / `unreadable` / `review_required`), and elimination of missing/corrupt PDF `SIGSEGV` crashes in both `burn-pii` and `ocr`.
- **PDF Vault Honesty (`C02`):** Removed hardcoded password; requires `SPECULAR_VAULT_PASSWORD_FD` or `SPECULAR_VAULT_PASSWORD`; truthfully reports `PDF Standard Security 128-bit AES (V4/AESV2)` (no false `AES-GCM` label).
- **Strict Model X-Ray (`C03`):** Bounds-checked GGUF v2/v3 typed KV walker (defeats decoy substrings), Safetensors overlap validator, and CoreML manifest validator.
- **Supervised Workers & Unified Actions (`D01`–`E03`, `J01`–`J02`):** Bounded concurrent stdout/stderr draining (`dispatch_io`), process-group timeout/kill, `RUSAGE_INFO_V4` child peak footprint capture, `47`-action `ActionRegistry`, idempotent `ActionDispatcher`, `max_heavy_normal = 2` governor, and out-of-process extension SDK.
- **Foundation, Spatial, Forge & Memory (`B01`–`B04`, `F01`–`F04`, `G01`–`G04`, `H01`–`H04`, `I01`–`I03`, `K01`–`K02`):** Typed context reducer, privacy policy gate, WAL storage transactions, hierarchical layout trees, real `CADisplayLink` telemetry, `Prism` Command Lens, `Silicon Lens`, `Forge Studio` DAG builder with loop-safe triggers, on-disk `bsqlite` FTS5 memory store (`yaml`/`zip` pure Blood), `Continuum`, `Echo`, lexical-default retrieval eval (`K01`), and deterministic offline intent baseline (`K02`).

## Honest Qualification Summary (`L01`–`L04`)
- **Automated gates:** `58/58` native Blood tests, `0` lint findings, `0` `bandage` errors (`350` warnings, `0.3%` dup), `0` complexity findings, `18/18` `--self-test`, `verify-coverage.sh` `OK`, `CONTAMINATION=0`, `STALE_CLAIMS=0`.
- **4-Arm × 10 Alternating Trials (`L02`, `40/40 VALID`):**
  - Post-workflow settled daemon (`native_blood_isolated`): **`11.50 MiB`** median (`11.40–11.70 MiB`, **`-79.3%`** vs `swiftui_in_process` `55.6 MiB`).
  - Quiet-idle `60s` with `Info.plist` `LSEnvironment` (`MallocLargeCache=0 MallocSpaceEfficient=1`): **`13.24 MiB`** (`RUSAGE_INFO_V4`), **`0.0004%`** mean idle CPU, `2.10` wakeups/s.
  - Quiet-idle `600.006s` raw without `LSEnvironment`: **`14.55 MiB`** (`RUSAGE_INFO_V4`), **`0.0004%`** mean idle CPU, `2.01` wakeups/s.
  - Interaction (`n=100`): Command Lens search **`0.068 ms` p95** (`<= 50 ms`), HUD present **`1.723 ms` p95** (`<= 100 ms`).
  - `CADisplayLink` (`60 Hz`, `120` frames): `p50=p95=p99=16.671 ms`, **`0` missed frames**, **`0` idle callbacks after stop**.
- **Per-OS Compatibility Matrix (`L03`):**
  - `macOS 27.3.1 arm64`: **`LIVE_TESTED` (`PASS`)**
  - `macOS 26 arm64` / `macOS 15 arm64`: **`STATIC_API_GUARD_ONLY` (no host available)**
