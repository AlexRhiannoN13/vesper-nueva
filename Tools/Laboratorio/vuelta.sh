#!/usr/bin/env bash
# Volver a la charla después de cerrar la app: con y sin lo guardado. Uso: vuelta.sh <carpeta> <e2b|12b|qwen35|qwen08>
set -euo pipefail
w="$1"; aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
case "$2" in
  e2b) m=gemma-4-E2B-it; a="" ;;
  12b) m=grande-gemma-4-12B-it-iq3_xxs; a="" ;;
  qwen35) m=grande-qwen3.5-9b-q4_k_m; a="" ;;
  qwen08) m=qwen3.5-0.8b; a="" ;;
esac
sudo apt-get update -qq && sudo apt-get install -y -qq libsqlite3-dev > /dev/null
bash "$aqui/Tools/MotorCheck/modelos.sh" "$w/m" "$m"
d=-
if [[ -n "$a" ]]; then bash "$aqui/Tools/MotorCheck/modelos.sh" "$w/m" "$a"; d="$(ls "$w/m/${a%.gguf}.gguf")"; fi
swift --version 2>&1 | head -2
bash "$aqui/Tools/MotorCheck/linux.sh" "$w/m/$m.gguf" "$w/t" vuelta "$d"
