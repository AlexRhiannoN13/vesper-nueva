#!/usr/bin/env bash
# Las pruebas de lógica, con las APIs de los proveedores simuladas en esta misma máquina. No sale a internet ni gasta créditos.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
puerto=8098
python3 Scripts/apis-simuladas.py "$puerto" & apis=$!
trap 'kill $apis 2>/dev/null || true' EXIT
for _ in $(seq 50); do curl -s --noproxy 127.0.0.1 -o /dev/null "http://127.0.0.1:$puerto/" && break; sleep 0.2; done
VESPER_APIS="http://127.0.0.1:$puerto" swift test "$@"
