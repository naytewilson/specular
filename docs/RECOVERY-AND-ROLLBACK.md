# Specular v3.0.0 Recovery & Rollback Guide

## Pinned Checksums
| Artifact | SHA-256 |
|---|---|
| `Specular-3.0.0-arm64.dmg` | `968d713d0926944dd4c5cffd6ce5999cd174198e1f967864276001be35a42f4d` |
| `Specular.app/Contents/MacOS/Specular` (v3.0.0 RC) | `765748d9ae4bd52896fce6e9365001775b1bf8ec7a92d375cc7cc2e038869be6` |
| `Specular-2.0.0-arm64.dmg` (retained rollback) | `130fa3fb99d80b1f958f6e4bfb7d94d42fd9f2b28836c01006d935f8921ab6ec` |
| `Specular.app/Contents/MacOS/Specular` (v2.0.0) | `31252b559cd6756c0db7b2dd1f461cdb018efa042ee73bc3fe022bfa424530a6` |

## State Backup Before Upgrading from v2.0.0
1. Quit any running `Specular` daemon.
2. Create an untouched copy of `~/Library/Application Support/Specular`:
   ```sh
   cp -R "$HOME/Library/Application Support/Specular" "$HOME/Library/Application Support/Specular.v2.0.0.backup"
   ```
3. Never open a `v3.0.0`-migrated data directory with the `v2.0.0` binary.

## Rollback to v2.0.0
1. Quit `Specular` 3.0.0.
2. Remove `/Applications/Specular.app` and install `Specular.app` from `Specular-2.0.0-arm64.dmg` (verify SHA-256 above).
3. Restore the untouched `v2.0.0` state backup:
   ```sh
   rm -rf "$HOME/Library/Application Support/Specular"
   mv "$HOME/Library/Application Support/Specular.v2.0.0.backup" "$HOME/Library/Application Support/Specular"
   ```
4. Verify `/Applications/Specular.app/Contents/MacOS/Specular --self-test` reports `{"ok":true,"checks":18,...}`.

## Corrupt Memory Index Recovery
- `app/memory_store.blood` (`bsqlite`) detects corrupt SQLite files, renames them safely to `<db>.corrupt-<ts>`, and rebuilds cleanly from opt-in sources without storing `Sensitive` or `Excluded` items.
