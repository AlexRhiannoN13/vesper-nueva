#!/usr/bin/env bash
# Parecido de cada pregunta de Tools/MemoriaCheck con cada ficha, para cada motor de memoria. Sirve para ajustar la búsqueda sin volver a correr los modelos.
set -euo pipefail
w="$1"; aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; mkdir -p "$w/s"
curl -sSL --fail -o "$w/s.tgz" https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-bin-ubuntu-x64.tar.gz
echo "20bc773e5520fd593df1cd7f51d9845f4b7e565296fbda940db739727358ba83  $w/s.tgz" | sha256sum -c -
tar xzf "$w/s.tgz" -C "$w/s"; srv="$(find "$w/s" -name llama-server -type f | head -1)"
probar() { # modelo, prefijo de pregunta, prefijo de ficha, agrupado
  bash "$aqui/Tools/MotorCheck/modelos.sh" "$w/m" "$1" > /dev/null
  "$srv" -m "$w/m/$1.gguf" --embeddings --pooling "$4" --host 127.0.0.1 --port 8098 -c 2048 -ub 512 > "$w/servidor.log" 2>&1 & local pid=$!
  for _ in $(seq 60); do curl -sf http://127.0.0.1:8098/health > /dev/null && break; sleep 1; done
  python3 -I "$aqui/Tools/Laboratorio/parecidos.py" "$aqui/Tools/MemoriaCheck/main.swift" "$1" "$2" "$3"; kill $pid; wait $pid || true
}
probar memoria-granite-embedding-278m-multilingual-q8_0 "" "" cls
probar memoria-embeddinggemma-300m-q8_0 "task: search result | query: " "title: none | text: " mean
probar memoria-harrier-oss-v1-270m-q8_0 $'Instruct: Given a web search query, retrieve relevant passages that answer the query\nQuery: ' "" last
probar memoria-multilingual-e5-small-q8_0 "query: " "passage: " mean
