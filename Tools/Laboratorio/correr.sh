#!/usr/bin/env bash
# Corre un guion de esta carpeta: correr.sh <guion[/argumento]> <carpeta>. Solo nombres simples.
set -euo pipefail
aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ "$1" =~ ^([a-z0-9-]+)(/([a-z0-9.-]+))?$ ]]
guion="${BASH_REMATCH[1]}"; arg="${BASH_REMATCH[3]:-}"; test -f "$aqui/$guion.sh"
mkdir -p "$2"; bash "$aqui/$guion.sh" "$2" $arg
