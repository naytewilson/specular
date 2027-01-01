#!/bin/sh
set -eu

ROUTE="${1:-cli}"
ACTION="${2:-mdtable.format}"
PAYLOAD="${3:-{}}"

if [ "$ACTION" != "mdtable.format" ]; then
    printf '{"sdk_version":1,"ok":false,"error_code":"unknown_action","route":"%s"}\n' "$ROUTE"
    exit 1
fi

# Parse comma-separated "key=value" pairs from PAYLOAD into a real Markdown table.
TABLE_ROWS="$(printf '%s' "$PAYLOAD" | tr -d '{}' | tr ',' '\n' | awk -F'[:=]' '
    {
        k=$1; v=$2
        gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", k)
        gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", v)
        if (k != "") {
            if (rows != "") rows = rows "\\\\n"
            rows = rows "| " k " | " v " |"
        }
    }
    END {
        if (rows == "") rows = "| input | empty |"
        printf "%s", rows
    }
')"

printf '{"sdk_version":1,"ok":true,"route":"%s","action":"mdtable.format","table":"| Key | Value |\\\\n| --- | --- |\\\\n%s","payload_bytes":%d}\n' \
    "$ROUTE" "$TABLE_ROWS" "${#PAYLOAD}"
