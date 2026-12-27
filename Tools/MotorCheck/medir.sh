#!/usr/bin/env bash
# Compila y corre el motor de la 0.10.17 y el de esta rama con el mismo guion. Uso: medir.sh <modelos> <carpeta nueva de trabajo>
set -euo pipefail
models="$1"; work="$2"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
base="${LINEA_BASE:-6671fc9}"
out="$work/salida"; mkdir -p "$out"

armar() { # nombre, raíz del código, carpeta con main.swift
  local pkg="$work/$1"
  mkdir -p "$pkg/Sources/Motor"
  cp "$2"/Core/*.swift "$pkg/Sources/Motor/"
  cp "$2/App/Engine/LlamaEngine.swift" "$2/App/Engine/GenerationProbe.swift" "$pkg/Sources/Motor/"
  cp "$root/Tools/MotorCheck/$3"/*.swift "$root"/Tools/MotorCheck/comun/*.swift "$pkg/Sources/Motor/"
  cat > "$pkg/Package.swift" <<PKG
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Motor", platforms: [.macOS(.v14)],
  dependencies: [.package(name: "swift-llama-cpp", path: "$root/Vendor/SwiftLlama")],
  targets: [.executableTarget(name: "Motor", dependencies: [.product(name: "SwiftLlama", package: "swift-llama-cpp")],
    linkerSettings: [.linkedLibrary("sqlite3")])])
PKG
  (cd "$pkg" && swift build -c release > "$out/$1-compila.log" 2>&1) || { grep -E "error:" "$out/$1-compila.log" | sort -u | head -40; tail -5 "$out/$1-compila.log"; exit 1; }
}

mkdir -p "$work/fuente-antes"
git -C "$root" archive "$base" Core App | tar -x -C "$work/fuente-antes"
armar motor-antes "$work/fuente-antes" antes
armar motor-ahora "$root" ahora

# La memoria: mismo código que la app, con los motores de Apple de esta Mac y con el GGUF de embeddings.
mem="$work/memoria"
mkdir -p "$mem/Sources/Motor"
cp "$root"/Core/*.swift "$mem/Sources/Motor/"
cp "$root"/App/Engine/{LlamaEngine,GenerationProbe,EmbeddingEngine,AuxiliaryModel,BackupBox,PageReader,DocumentReader,ChatPersistence}.swift "$root"/Tools/MotorCheck/comun/DeviceInfo.swift "$root/Tools/MemoriaCheck/main.swift" "$mem/Sources/Motor/"
cp "$work/motor-ahora/Package.swift" "$mem/Package.swift"
if (cd "$mem" && swift build -c release > "$out/memoria-compila.log" 2>&1); then
  "$mem/.build/release/Motor" "$models/multilingual-e5-small-q8_0.gguf" 2> "$out/memoria.err" > "$out/MEMORIA.txt" || echo "memoria" >> "$out/FALLAS"
  cat "$out/MEMORIA.txt"
else
  grep -E "error:" "$out/memoria-compila.log" | sort -u | head -40; echo "memoria" >> "$out/FALLAS"
fi

correr() { # paquete modelo salida [modo]
  echo "== $1 $2 ${4:-}"
  "$work/$1/.build/release/Motor" "$models/$2" "$out/$3.json" ${4:-} > "$out/$3.log" 2>&1 || { echo "FALLÓ $3"; tail -25 "$out/$3.log"; echo "$3" >> "$out/FALLAS"; }
}
for m in qwen3.5-0.8b gemma-4-E2B-it; do
  correr motor-antes "$m.gguf" "$m-antes"
  correr motor-ahora "$m.gguf" "$m-ahora" normal
  correr motor-ahora "$m.gguf" "$m-ahora-compacta" compacta
  correr motor-ahora "$m.gguf" "$m-ahora-sin-reposo" sin-reposo
done
correr motor-ahora gemma-4-E2B-it.gguf gemma-4-E2B-it-ahora-ventana-entera ventana-entera
correr motor-ahora gemma-4-E2B-it.gguf gemma-4-E2B-it-ahora-gpu gpu
python3 "$root/Tools/MotorCheck/tabla.py" "$out" | tee "$out/RESULTADOS.md"
# Todo lo medido queda también en el registro de la corrida.
for f in "$out"/*.json; do echo "=== $(basename "$f")"; cat "$f"; echo; done
if [[ -f "$out/FALLAS" ]] && grep -v gpu "$out/FALLAS" | grep -q .; then exit 1; fi
