#!/usr/bin/env bash
# El binario publicado de llama.cpp no trae la versión para el simulador. Acá se compila, con el mismo commit de b11985,
# solo para el recorrido de prueba. El IPA usa siempre el binario publicado y verificado.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$1"; commit=6d194531e1e5876d5d1a0641ce3ca7dae23f94ad
git init -q "$work"
cd "$work"
git remote add origin https://github.com/ggml-org/llama.cpp.git
git fetch -q --depth 1 origin "$commit"
git checkout -q --detach FETCH_HEAD
test "$(git rev-parse HEAD)" = "$commit"
bash build-xcframework.sh ios-sim > ../llama-simulador.log 2>&1 || { tail -40 ../llama-simulador.log; exit 1; }
dest="$root/Vendor/SwiftLlama/Artifacts/llama-b11985.xcframework"
mv "$dest" "$work/publicado.xcframework"
ditto build-apple/llama.xcframework "$dest"
ls "$dest"
