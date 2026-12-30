#!/usr/bin/env bash
# Elige el guion que pide el mensaje del commit. Solo nombres de esta carpeta.
set -euo pipefail
aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
nombre="$(printf '%s' "${MENSAJE:-}" | grep -oE "\[solo $1:[a-z0-9-]+\]" | head -1 | sed -E 's/.*:([a-z0-9-]+)\]/\1/')"
test -n "$nombre"; test -f "$aqui/$nombre.sh"
mkdir -p "$2"; bash "$aqui/$nombre.sh" "$2"
