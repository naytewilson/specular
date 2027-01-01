# Specular v3.1.0 Release Notes — Horizon Wave (Blood 0.0.29)

All 7 Section 5 post-`v3.0.0` roadmap features plus full closure of every `v3.0.0` collateral finding, built on **Blood `0.0.29`** (`crypto.awslc`, `http`, `tls`, `bsqlite`, `yaml`, `zip`) with **zero Python** and **zero `NSTask`** across `app/`.

## What's New in `v3.1.0`

1. **`S5-01` — Hardened Runtime Signing Pipeline & `crypto.awslc` Ed25519 Binary Delta Updates:**
   - Native Blood `SPDLTA01` `4 KiB` block-indexed `zstd` binary delta creator/verifier/patcher signed with AWS-LC Ed25519 (`Specular updater keygen | delta-create | delta-verify | delta-apply | appcast | status`).
   - Sparkle 2-compatible `appcast.xml` + `update-manifest.json` emitter.
   - Inside-out signing script `scripts/sign-and-notarize.sh` (`--mode auto|adhoc|apple-dev|developer-id`) with Hardened Runtime + zero-network worker entitlements (`packaging/entitlements/`). Ad-hoc signing omits `app-sandbox` to avoid `secinitd` crashes; `--mode developer-id` fails closed until a Developer ID Application certificate is installed.
   - Official release Ed25519 public key embedded (`bbd6bd2b7e6c8d7a2b7d146c639a539d05ed1b50c4b58be52694537362abf176`); private key stays strictly outside git (`0600`).

2. **`S5-02` — Embedded `NSXPCService` Bundle & `4.0 s` TTL Warm Worker Pool:**
   - Dedicated zero-network `Contents/XPCServices/org.macbrains.specular.worker.xpc` supporting both `NSXPCListener` and `--stdio-pool-daemon` pipe RPC.
   - One-shot non-repeating `4.0 s` idle eviction timer (`0` periodic idle wakeups after eviction) plus instant eviction on `DISPATCH_SOURCE_TYPE_MEMORYPRESSURE` (`WARN | CRITICAL`).
   - `~9.4×` faster repeat Vision OCR (`454.8 ms` cold → `48.6 ms` warm median) with `0` warm workers alive post-TTL.

3. **`S5-03` — Interactive `Forge Studio` DAG Canvas, Selective PDF Redaction & `2.5×` Glass Loupe:**
   - Draggable pipeline nodes, cubic Bézier port wires with socket hit-testing & DFS cycle rejection, keyboard navigation (`Tab`/Arrows/`Space`/`Cmd+R`), clickable PDF redaction span overlays, split-curtain slider, and `2.5×` circular magnified loupe.
   - `Specular docs redact-spans <in.pdf>` and `Specular docs redact-selective <in.pdf> <out.pdf> [--only-spans | --exclude-spans]` burn only selected spans at 300 DPI and verify via post-burn OCR that selected spans are gone while unselected text survives.

4. **`S5-04` — E2E Encrypted `Continuum` & `Echo` Sync (`crypto.awslc` AES-256-GCM + Argon2id):**
   - `.specsync` (`SPECSYNC1`) envelopes sealed with AWS-LC AES-256-GCM (`12`-byte random nonce, `AAD = "specular-sync-v1|<device_id>|<epoch>"`), Argon2id passphrase KDF or mode-`0600` 32-byte keyfile.
   - Strict `Sensitive`/`Excluded`/`Credential` stripping and deterministic `(lamport_clock, device_id)` CRDT merge where tombstones strictly dominate upserts.
   - Folder/`--icloud` and `pkg/http` loopback/LAN (`lan-serve --once` / `lan-pull`) transports.

5. **`S5-05` — Pure-Swift Sub-`2 MiB` `LUT4` ANE Intent Router:**
   - Zero-Python pure-Swift CoreML v8 `MLProgram` emitter (`scripts/build-ane-intent-lut4.swift`) compiling `Contents/Resources/Models/specular-intent-lut4.mlmodelc` (`~1.52 MiB`, `3×` `[1024,1024,1,1]` `constexpr_lut_to_dense` `uint4` LSB-first layers).
   - `MLComputePlan`: `5/5` non-constant ops preferred on `MLNeuralEngineComputeDevice` (`0` spilled ops, `3` fused `constexpr_lut_ops`).
   - `97.44%` held-out accuracy (`76/78`), `100.00%` (`78/78`) CPU vs `MLComputeUnitsAll` top-1 agreement; safety guard blocks unsafe prompts before inference. *(Note: `MLComputePlan` reports `preferredComputeDevice`, not PowerMetrics hardware counter proof.)*

6. **`S5-06` — Deep `App Intents`, `NSServices` & Embedded `FinderSync` Extension:**
   - Swift `AppIntents` (`SpecularRunActionIntent`, `SpecularRedactPDFIntent`, `SpecularSearchMemoryIntent`, `SpecularRestoreWorkspaceIntent`, `SpecularShortcutsProvider`), `NSServices` in `Info.plist` + `servicesProvider`, and embedded `Contents/PlugIns/SpecularFinderExtension.appex` (`specular://` URL scheme + `NSDistributedNotificationCenter`).
   - Persistent `intent_ledger.json` deduplication via `Specular shortcut-bridge intents-list | invoke-intent`.

7. **`S5-07` — Primary `bsqlite` FTS5 `K01` Ranker & Event-Driven `FSEvents` Watcher:**
   - `eval_select_primary_ranker` promotes `sqlite_fts5` (`100%` top-5 precision, `0%` negative false alarms) as default `memory search` ranker (`--ranker fts5|lexical|hybrid`).
   - `FSEventStreamCreate` (`0.25 s` coalescing, `0` polling timers) + `memory_watch_cursor.json` incrementally indexes opted-in text dirs and purges deleted files while skipping `.env`/`.pem`/`.key`/`.ssh`/`0600` credential files with `0` bytes indexed.

## Collateral Fixes Closed
- `local_intelligence.m` migrated off `NSTask` → `SpecularSupervisorRun` (**`0` `NSTask` matches across `app/`**).
- `bandage complexity` reduced from `5` warnings → **`0` errors, `0` warnings** across all `62` files.
- `echo clip-pin` rejects `"Credential"` tier and secret payload markers (`ssh-rsa`, `-----BEGIN`, `AKIA`, `ghp_`, `sk-`).
- `media capabilities` / `docs capabilities` / `pipeline compile` / `pipeline dry-run` explicitly emit `"status":"capability_descriptor"`.
- Unified action registry expanded from `47` → **`54` executable actions** (`docs/action-execution-matrix.json`).

## Honest Environment Notes
- Default DMG distribution remains ad-hoc signed until a `Developer ID Application` certificate and `SPECULAR_NOTARY_PROFILE` are installed on Neo.
- `macOS 15` and `macOS 26` remain `STATIC_API_GUARD_ONLY` (no physical host on Neo).
- `MLComputePlan` verifies preferred compute-device placement, not PowerMetrics hardware execution counters.
