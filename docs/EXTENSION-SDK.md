# Specular Extension SDK v1

Extensions run out-of-process under `SpecularSupervisorRun` with bounded stdout/stderr pipes, wall-clock timeout enforcement, and automatic disabling after 3 consecutive crashes or timeouts. Disabling or crashing an extension never affects built-in actions.

## Directory Layout

Install extensions under `$SPECULAR_DATA_DIR/extensions/<folder>/` (default `~/Library/Application Support/Specular/extensions/<folder>/`):

- `manifest.json` — required metadata and capability declarations
- executable entrypoint referenced by `entrypoint` (e.g., `main.sh` or compiled Blood binary)

## Manifest Schema (`sdk_version: 1`)

```json
{
  "id": "org.specular.sample.mdtable",
  "sdk_version": 1,
  "entrypoint": "main.sh",
  "actions": ["mdtable.format"],
  "capabilities": ["network.none"],
  "timeout_ms": 5000,
  "memory_limit_mib": 64
}
```

### Capability Allowlist

Unknown capabilities are rejected at load time:

- `files.read`
- `files.write`
- `clipboard.read`
- `clipboard.write`
- `process.ui_notify`
- `state.read_public`
- `network.none`

### Limits

- `timeout_ms`: default `10000`, maximum `60000`
- `memory_limit_mib`: default `128`, maximum `512`

## Invocation Routes

All valid, non-revoked extensions are exposed uniformly across:

1. **CLI**: `Specular ext list` / `Specular ext run <id> <action> <payload>` / `Specular ext revoke <id>`
2. **Shortcuts**: `Specular shortcut-bridge <id> <action> <payload>`
3. **Discovery**: `SpecularExtList(dataDir, "discovery")` / Command Lens catalog

Revocation writes the extension ID into `$SPECULAR_DATA_DIR/extensions/revoked.json`, immediately hiding its actions and rejecting queued calls with `extension_revoked`.

## Output Protocol

Entrypoints must exit `0` and emit a single JSON object on stdout containing `"ok": true`:

```json
{"sdk_version":1,"ok":true,"action":"mdtable.format","result":"..."}
```
