# Specular v3.0.0 Release Notes (Candidate — Local Only)

- **Branch/Commit:** `ascension-rc` @ `37cb4f332aac510a6dcea160f44b8237483086c6` (docs/cask commit follows; executable unchanged)
- **Executable SHA-256:** `dbe08710aa4e3bbbae496ae566f220d8a2693a6c3eb74fb48fc8ab2554aac656`
- **DMG SHA-256:** `93f4551a07fb4ae7969cd012db4e1bb514cbfb58ece8350e4a17a6b4042f1fb7`
- **Motion Reel SHA-256:** `555889d6798067f45c15ceeed3a5c45088f74d096bc5f8c38092c7e146a9ebf5` (`60 Hz`, `1440x900`, `540` frames, `8.997s`, `h264`, 6 acts)
- **ABI:** `26` exported `_specular_*` symbols (`22` `_specular_cb_*` + `4` `_specular_host_*`), `19` linked dylibs (includes `AVFoundation`, `CoreMedia`, `PDFKit`, `Vision`, `AVFAudio`), `47` actions in `ActionRegistry` (`docs/action-execution-matrix.json`).

## Key Improvements (Q00–Q09 Operational Closure)
- **Zero Descriptor Masquerade & 47/47 Live Actions (`Q01`–`Q04`):** All `47` actions execute via real persistent Blood dispatchers (`action`, `policy`, `journal`, `pipeline`, `media`, `docs`, `ext`, `shortcut-bridge`, `automation`, `memory`, `continuum`, `echo`, `retrieval-eval`). Unknown top-level flags/subcommands exit `1` with `{"ok":false,"executed":false,"error":"unknown_command"}` (`D1`).
- **Zero Production `NSTask` in `Specular.app` (`E01`):** All worker and self-invocation paths route through `SpecularSupervisorRun` (`5 ms` polling, live `parent+child` `RUSAGE_INFO_V4` footprint, process-group kill/timeout).
- **PDF Redaction & Vault Security (`C01`–`C03`):** 300 DPI Vision OCR pass, dynamic span buffers, `verify-pii` residual detection, `extract-text` locked-PDF fail-closed unlock via `SPECULAR_VAULT_PASSWORD_FD`/`SPECULAR_VAULT_PASSWORD`, strict GGUF/Safetensors/CoreML validation.
- **Persistent Memory, Continuum, Echo & Automation (`H03`–`K02`):** `bsqlite` FTS5 memory store with `Sensitive`/`Excluded` zero-byte persistence, real disk `revoke-object`, `.corrupt-<ts>` rebuild from JSONL; `Continuum` cross-process display remap; `Echo` review-gated replay (zero keystrokes); `automation trigger` actual output-digest self-write suppression (`C2`); `250`-doc/`60`-query `K01` retrieval eval (`neg_false_alarm=0`).
- **Perf & UI Polish (`Q03`–`Q05`):** Event-driven `_guardTimer`, zero-fork `settings.json` load/save, deferred `SMAppService`, split `Silicon Lens` `AUDIO ROUTE` / `NETWORK I/O` cards, `Forge Studio` Retina A/B thumbnails.

## Honest Qualification Summary (`Q05`–`Q08`)
- **Automated gates:** `68/68` native Blood tests (`BLOOD_NO_VERDICT_CACHE=1`), `0` errors / `0` warnings `blood lint`, `0` `bandage` errors (`175` warnings, `0.8%` dup), `0` `bandage complexity` errors (`5` warnings), `18/18` `--self-test`, `47/47` `./scripts/verify-coverage.sh --exec-actions` (minimal `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, `descriptor_rejected=0`), `CONTAMINATION=0`.
- **4-Arm × 10 Alternating Trials (`Q05`, `40/40 VALID`, `5 ms` poll, uncapped phases):**
  - `native_blood_isolated`: **`11.40 MiB`** settled parent median (`11,674 KiB`), **`91.70 MiB`** true simultaneous peak (`93,905 KiB`, **`-20.5%`** vs `swiftui_isolated` **`115.33 MiB`** / `118,097 KiB`), `1 ms` spawn, `679 ms` compute, `892 ms` wall.
  - `native_blood_in_process`: `74.20 MiB` parent (`75,981 KiB`), `79.97 MiB` sim peak (`81,888 KiB`), `461 ms` wall.
  - `swiftui_in_process`: `65.20 MiB` parent (`66,765 KiB`), `79.23 MiB` sim peak (`81,137 KiB`), `564 ms` wall.
- **Quiet Idle (`RUSAGE_INFO_V4`, `caffeinate -ims`, `SPECULAR_WATCH_DIRS`):**
  - `600.011s` with `LSEnvironment`: **`0.020 wakeups/s`** (`12` wakeups in 10 min), **`0.0001%`** mean idle CPU, **`13.14 MiB`** (`13,456.7 KiB`).
  - `10.009s` with `LSEnvironment`: **`11.41 MiB`** (`11,680.7 KiB`), `0.0005%` mean idle CPU, `0.500 wakeups/s` (`5` wakeups).
- **Interaction & `CADisplayLink` (Real `SpecularPrismController` + `NSGlassEffectView`, `60 Hz`):**
  - Command Lens search (`n=100`): **`1.255 ms` p95** (`<= 50 ms` target).
  - HUD present (`n=100`): **`0.508 ms` p95** (`<= 100 ms` target).
  - `CADisplayLink` (`120` frames @ `60 Hz`): `p50=p95=p99=16.671 ms`, **`0` missed frames**, **`0` idle callbacks after stop**.
- **Per-OS Compatibility Matrix:**
  - `macOS 27.3.1 arm64`: **`LIVE_TESTED` (`PASS`)**
  - `macOS 26 arm64` / `macOS 15 arm64`: **`STATIC_API_GUARD_ONLY` (no host available)**
