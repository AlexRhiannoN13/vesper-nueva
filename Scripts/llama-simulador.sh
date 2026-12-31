#!/usr/bin/env bash
# El binario publicado de llama.cpp no trae la versión para el simulador. Acá se compila, con el mismo commit de b13368,
# solo para el recorrido de prueba. El IPA usa siempre el binario publicado y verificado.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$1"; commit=7b923e60af99239b876f33c192b736623ab573cf
dest="$root/Vendor/SwiftLlama/Artifacts/llama-b13368.xcframework"
# Compilarlo tarda unos 20 minutos en la Mac de GitHub: si quedó en la caché de este mismo commit, se usa ese.
if [[ -d "$work/build-apple/llama.xcframework" ]]; then rm -rf "${dest:?}"; ditto "$work/build-apple/llama.xcframework" "$dest"; ls "$dest"; exit 0; fi
git init -q "$work"
cd "$work"
git remote add origin https://github.com/ggml-org/llama.cpp.git
git fetch -q --depth 1 origin "$commit"
git checkout -q --detach FETCH_HEAD
test "$(git rev-parse HEAD)" = "$commit"
bash build-xcframework.sh ios-sim > ../llama-simulador.log 2>&1 || { tail -40 ../llama-simulador.log; exit 1; }
mv "$dest" "$work/publicado.xcframework"
ditto build-apple/llama.xcframework "$dest"
ls "$dest"
