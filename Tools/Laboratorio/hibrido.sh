#!/usr/bin/env bash
# El camino «Otro modelo» contra un llama-server de verdad, en la misma máquina. Uso: hibrido.sh <carpeta de trabajo>
set -euo pipefail
w="$1"; aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
sudo apt-get update -qq && sudo apt-get install -y -qq libsqlite3-dev > /dev/null
bash "$aqui/Tools/MotorCheck/modelos.sh" "$w/m" qwen3.5-0.8b.gguf
mkdir -p "$w/s"
curl -sSL --fail -o "$w/s.tgz" https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-bin-ubuntu-x64.tar.gz
echo "20bc773e5520fd593df1cd7f51d9845f4b7e565296fbda940db739727358ba83  $w/s.tgz" | sha256sum -c -
tar xzf "$w/s.tgz" -C "$w/s"
"$(find "$w/s" -name llama-server -type f | head -1)" -m "$w/m/qwen3.5-0.8b.gguf" --host 127.0.0.1 --port 8099 --api-key clave-de-prueba -c 2048 --reasoning-budget 0 > "$w/servidor.log" 2>&1 &
servidor=$!; trap 'kill $servidor' EXIT
for _ in $(seq 60); do curl -sf http://127.0.0.1:8099/health > /dev/null && break; sleep 1; done
cd "$aqui"; VESPER_SERVIDOR=http://127.0.0.1:8099 swift test --filter RemoteServerTests 2>&1 | grep -E "RESULTADO|error|Executed|skipped" || { tail -20 "$w/servidor.log"; exit 1; }
