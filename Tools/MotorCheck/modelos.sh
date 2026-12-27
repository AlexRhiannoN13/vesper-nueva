#!/usr/bin/env bash
# Baja los modelos de prueba, fijados por SHA-256. Uso: modelos.sh <carpeta> [solo los que empiezan así]
set -euo pipefail
dir="$1"; only="${2:-}"; mkdir -p "$dir"
bajar() { # nombre url sha256
  if [[ -n "$only" && "$1" != "$only"* ]]; then return; fi
  curl --fail --location --silent --show-error --retry 3 --output "$dir/$1" "$2"
  local got; got="$(shasum -a 256 "$dir/$1" | cut -d' ' -f1)"
  if [[ "$got" != "$3" ]]; then echo "ERROR: $1 no coincide. Esperado $3, bajado $got"; exit 1; fi
  echo "Verificado: $1"
}
# Apache-2.0
bajar qwen3.5-0.8b.gguf "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf" bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517
# Apache-2.0
bajar gemma-4-E2B-it.gguf "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf" 740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8
# MIT. Embeddings multilingües para la memoria.
bajar memoria-multilingual-e5-small-q8_0.gguf "https://huggingface.co/TwinSunsLLC/multilingual-e5-small-gguf/resolve/main/multilingual-e5-small-q8_0.gguf" e011debc1208e31bf7b6aebee2d9fc8bd2ca11694a77ed66ac9d0c9d0a877c93
# Apache-2.0
bajar memoria-granite-embedding-278m-multilingual-q8_0.gguf "https://huggingface.co/bartowski/granite-embedding-278m-multilingual-GGUF/resolve/main/granite-embedding-278m-multilingual-Q8_0.gguf" b8b3ebc5f98d179493adf28e6e9e16508766ed85b72cedfbd9bc1540c4905a23
# Apache-2.0
bajar memoria-qwen3-embedding-0.6b-q8_0.gguf "https://huggingface.co/Mungert/Qwen3-Embedding-0.6B-GGUF/resolve/main/Qwen3-Embedding-0.6B-q8_0.gguf" a0e820fb3f8f448d3582862f9161bfaf58a63f89b46353f061e017597655821c
