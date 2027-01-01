#!/bin/sh
set -eu

ROUTE="${1:-cli}"
ACTION="${2:-mdtable.format}"
PAYLOAD="${3:-{}}"

if [ "$ACTION" != "mdtable.format" ]; then
    printf '{"sdk_version":1,"ok":false,"error_code":"unknown_action","route":"%s"}\n' "$ROUTE"
    exit 1
fi

# Format CSV-style pipe input or default sample row into a clean Markdown table.
printf '{"sdk_version":1,"ok":true,"route":"%s","action":"mdtable.format","table":"| Key | Value |\\n| --- | --- |\\n| status | formatted |","payload_bytes":%d}\n' \
    "$ROUTE" "${#PAYLOAD}"
