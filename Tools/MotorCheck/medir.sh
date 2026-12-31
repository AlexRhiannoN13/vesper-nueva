#!/usr/bin/env bash
# Compila y corre el motor de la 0.11.0 (con su llama.cpp) y el de esta rama con el mismo guion. Uso: medir.sh <modelos> <carpeta nueva de trabajo> [memoria|qwen|gemma|gemma-variantes|todo]
set -euo pipefail
models="$1"; work="$2"; parte="${3:-todo}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
base="${LINEA_BASE:-04edb4a}"
out="$work/salida"; mkdir -p "$out"

armar() { # nombre, raíz del código, carpeta con main.swift. Cada raíz usa su propio Vendor.
  local pkg="$work/$1"
  mkdir -p "$pkg/Sources/Motor"
  cp "$2"/Core/*.swift "$pkg/Sources/Motor/"
  cp "$2/App/Engine/LlamaEngine.swift" "$2/App/Engine/GenerationProbe.swift" "$pkg/Sources/Motor/"
  if [[ -f "$2/App/Engine/Drafter.swift" ]]; then cp "$2/App/Engine/Drafter.swift" "$pkg/Sources/Motor/"; fi
  # Las Mac de CI tienen 3 núcleos y la app deja 2 libres: quedaría en un hilo. Se usan todos, igual en las dos versiones.
  sed -i '' 's/activeProcessorCount - 2/activeProcessorCount/' "$pkg/Sources/Motor/LlamaEngine.swift"
  cp "$3"/*.swift "$root"/Tools/MotorCheck/comun/*.swift "$pkg/Sources/Motor/"
  cat > "$pkg/Package.swift" <<PKG
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Motor", platforms: [.macOS(.v14)],
  dependencies: [.package(name: "swift-llama-cpp", path: "$2/Vendor/SwiftLlama")],
  targets: [.executableTarget(name: "Motor", dependencies: [.product(name: "SwiftLlama", package: "swift-llama-cpp")],
    linkerSettings: [.linkedLibrary("sqlite3")])])
PKG
  (cd "$pkg" && swift build -c release > "$out/$1-compila.log" 2>&1) || { grep -E "error:" "$out/$1-compila.log" | sort -u | head -40; tail -5 "$out/$1-compila.log"; exit 1; }
}

if [[ "$parte" != memoria ]]; then
  mkdir -p "$work/fuente-antes"
  git -C "$root" archive "$base" Core App Scripts Tools/MotorCheck | tar -x -C "$work/fuente-antes"
  bash "$work/fuente-antes/Scripts/prepare-swiftllama.sh" > "$out/antes-prepara.log" 2>&1 || { tail -20 "$out/antes-prepara.log"; exit 1; }
  armar motor-antes "$work/fuente-antes" "$work/fuente-antes/Tools/MotorCheck/ahora"
fi
armar motor-ahora "$root" "$root/Tools/MotorCheck/ahora"

if [[ "$parte" == memoria || "$parte" == todo ]]; then
# La memoria: mismo código que la app, con los motores de Apple de esta Mac y con el GGUF de embeddings.
mem="$work/memoria"
mkdir -p "$mem/Sources/Motor"
cp "$root"/Core/*.swift "$mem/Sources/Motor/"
cp "$root"/App/Engine/{LlamaEngine,Drafter,GenerationProbe,EmbeddingEngine,AuxiliaryModel,BackupBox,PageReader,DocumentReader,ChatPersistence}.swift "$root"/Tools/MotorCheck/comun/DeviceInfo.swift "$root/Tools/MemoriaCheck/main.swift" "$mem/Sources/Motor/"
cp "$work/motor-ahora/Package.swift" "$mem/Package.swift"
if (cd "$mem" && swift build -c release > "$out/memoria-compila.log" 2>&1); then
  "$mem/.build/release/Motor" "$models"/memoria-*.gguf 2> "$out/memoria.err" > "$out/MEMORIA.txt" || echo "memoria" >> "$out/FALLAS"
  cat "$out/MEMORIA.txt"
else
  grep -E "error:" "$out/memoria-compila.log" | sort -u | head -40; echo "memoria" >> "$out/FALLAS"
fi
fi

correr() { # paquete modelo salida [modo]
  echo "== $1 $2 ${4:-}"
  "$work/$1/.build/release/Motor" "$models/$2" "$out/$3.json" ${4:-} > "$out/$3.log" 2>&1 || { echo "FALLÓ $3"; tail -25 "$out/$3.log"; echo "$3" >> "$out/FALLAS"; }
  # Cada resultado queda en el registro apenas sale: si la corrida se corta, lo hecho no se pierde.
  if [[ -f "$out/$3.json" ]]; then echo "=== $3.json"; cat "$out/$3.json"; echo; fi
}
comparar() { correr motor-antes "$1.gguf" "$1-antes" sin-regresion; correr motor-ahora "$1.gguf" "$1-ahora" normal; }
variantes() { correr motor-ahora "$1.gguf" "$1-ahora-compacta" compacta; correr motor-ahora "$1.gguf" "$1-ahora-sin-reposo" sin-reposo; }
q=qwen3.5-0.8b; g=gemma-4-E2B-it
case "$parte" in
  qwen) comparar $q; variantes $q ;;
  gemma) comparar $g ;;
  gemma-variantes) variantes $g; correr motor-ahora $g.gguf $g-ahora-ventana-entera ventana-entera; correr motor-ahora $g.gguf $g-ahora-gpu gpu ;;
  todo) comparar $q; variantes $q; comparar $g; variantes $g ;;
esac
python3 "$root/Tools/MotorCheck/tabla.py" "$out" | tee "$out/RESULTADOS.md"
if [[ -f "$out/FALLAS" ]] && grep -v gpu "$out/FALLAS" | grep -q .; then exit 1; fi
