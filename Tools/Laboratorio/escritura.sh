#!/usr/bin/env bash
# Velocidad al escribir con el motor de la app, con y sin acelerador. Uso: escritura.sh <carpeta de trabajo> <e2b|e2b-qat|e4b-qat|12b|qwen35|qwen38|qwen08>
set -euo pipefail
w="$1"; aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
case "$2" in
  e2b) m=gemma-4-E2B-it; a=acelerador-gemma-4-E2B-it.gguf ;;
  e2b-qat) m=grande-gemma-4-E2B-it-qat; a=acelerador-gemma-4-E2B-it-qat ;;
  e4b-qat) m=grande-gemma-4-E4B-it-qat; a=acelerador-gemma-4-E4B-it-qat ;;
  12b) m=grande-gemma-4-12B-it-iq3_xxs; a=acelerador-gemma-4-12B-it ;;
  qwen35) m=grande-qwen3.5-9b-q4_k_m; a="" ;;
  qwen38) m=grande-qwen3.8-9b-q4_k_m; a="" ;;
  qwen08) m=qwen3.5-0.8b; a="" ;;
esac
sudo apt-get update -qq && sudo apt-get install -y -qq libsqlite3-dev > /dev/null
bash "$aqui/Tools/MotorCheck/modelos.sh" "$w/m" "$m"
d=-
if [[ -n "$a" ]]; then bash "$aqui/Tools/MotorCheck/modelos.sh" "$w/m" "$a"; d="$(ls "$w/m/${a%.gguf}.gguf")"; fi
swift --version 2>&1 | head -2
bash "$aqui/Tools/MotorCheck/linux.sh" "$w/m/$m.gguf" "$w/t" escritura "$d"
