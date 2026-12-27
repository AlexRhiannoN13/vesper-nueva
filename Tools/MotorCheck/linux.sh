#!/usr/bin/env bash
# El motor de la app (LlamaEngine.swift, el mismo archivo) en Linux, antes y ahora, para los modelos que no entran en las Mac de CI.
# Uso: linux.sh <modelo.gguf> <carpeta nueva de trabajo>
set -euo pipefail
model="$1"; work="$2"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
base="${LINEA_BASE:-6671fc9}"; out="$work/salida"; mkdir -p "$out"
llama=6d194531e1e5876d5d1a0641ce3ca7dae23f94ad   # b11985, el mismo commit que usa la app
envoltura=d2750c52f5310596fede783ad1122c66cbd30855
traer() { git init -q "$1"; git -C "$1" fetch -q --depth 1 "$2" "$3"; git -C "$1" checkout -q --detach FETCH_HEAD; test "$(git -C "$1" rev-parse HEAD)" = "$3"; }
traer "$work/llama" https://github.com/ggml-org/llama.cpp.git "$llama"
traer "$work/envoltura" https://github.com/pgorzelany/swift-llama-cpp.git "$envoltura"
(cd "$work/llama" && cmake -B b -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_MTMD=ON -DLLAMA_OPENSSL=OFF -DMTMD_VIDEO=OFF > "$out/cmake.log" 2>&1 \
  && cmake --build b -j4 --target llama mtmd > "$out/make.log" 2>&1) || { cat "$out/cmake.log" "$out/make.log" | grep -v "^\[" | tail -n 30; exit 1; }
libs="$work/libs"; mkdir -p "$libs"; find "$work/llama/b" -name '*.so*' -exec cp -P {} "$libs/" \;

armar() { # nombre, raíz del código, carpeta con main.swift
  local pkg="$work/$1"
  mkdir -p "$pkg/Sources/Motor" "$pkg/Sources/SwiftLlama" "$pkg/Sources/llama"
  cp "$2"/Core/*.swift "$2/App/Engine/LlamaEngine.swift" "$2/App/Engine/GenerationProbe.swift" "$pkg/Sources/Motor/"
  cp "$root/Tools/MotorCheck/$3"/*.swift "$root"/Tools/MotorCheck/comun/*.swift "$pkg/Sources/Motor/"
  for f in LlamaBackend LlamaBatch LlamaChatMessage LlamaContext LlamaContextUsage LlamaError LlamaMemory LlamaModel LlamaLoraAdapter LlamaSampler LlamaSamplingConfig LlamaGrammarConfig LlamaRepetitionPenaltyConfig; do cp "$work/envoltura/Sources/SwiftLlama/$f.swift" "$pkg/Sources/SwiftLlama/"; done
  # El registro del envoltorio usa OSLog, que no existe en Linux. Solo junta mensajes de error.
  printf 'enum LlamaLog {\n    static func marker() -> UInt64 { 0 }\n    static func diagnostics(since: UInt64) -> String? { nil }\n}\n' > "$pkg/Sources/SwiftLlama/LlamaLog.swift"
  sed -i 's/^    let modelPointer:/    public let modelPointer:/' "$pkg/Sources/SwiftLlama/LlamaModel.swift"
  sed -i 's/^    let contextPointer:/    public let contextPointer:/' "$pkg/Sources/SwiftLlama/LlamaContext.swift"
  # Se usan todos los núcleos, igual en las dos versiones; lo demás del motor queda como está.
  sed -i 's/activeProcessorCount - 2/activeProcessorCount/' "$pkg/Sources/Motor/LlamaEngine.swift"
  python3 - "$pkg/Sources/Motor/GenerationProbe.swift" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p, encoding="utf8").read()
s = s.replace("import Darwin\n", "")
s = re.sub(r"    private static func footprint\(\) -> UInt64\? \{.*?\n    \}\n", "    private static func footprint() -> UInt64? { UInt64(huellaMB() * 1_048_576) }\n", s, flags=re.S)
s = s.replace("ProcessInfo.processInfo.thermalState.rawValue", "0")
open(p, "w", encoding="utf8").write(s)
PY
  printf '#include "llama.h"\n#include "mtmd.h"\n#include "mtmd-helper.h"\n' > "$pkg/Sources/llama/todo.h"
  printf 'module llama [system] {\n  header "todo.h"\n  link "llama"\n  link "mtmd"\n  link "ggml"\n  link "ggml-base"\n  export *\n}\n' > "$pkg/Sources/llama/module.modulemap"
  cat > "$pkg/Package.swift" <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Motor", targets: [
  .systemLibrary(name: "llama"),
  .systemLibrary(name: "CSQLite"),
  .target(name: "SwiftLlama", dependencies: ["llama"]),
  .executableTarget(name: "Motor", dependencies: ["SwiftLlama", "llama", "CSQLite"])
])
PKG
  cp -R "$root/CSQLite" "$pkg/Sources/CSQLite"
  (cd "$pkg" && swift build -c release -Xcc -I"$work/llama/include" -Xcc -I"$work/llama/ggml/include" -Xcc -I"$work/llama/tools/mtmd" -Xlinker -L"$libs" -Xlinker -rpath -Xlinker "$libs" > "$out/$1-compila.log" 2>&1) \
    || { grep -E "error:" "$out/$1-compila.log" | sed "s/\x1b\[[0-9;]*m//g" | sort -u | cut -c1-240 | head -50; tail -n 3 "$out/$1-compila.log"; return 1; }
}
mkdir -p "$work/fuente-antes"; git -C "$root" archive "$base" Core App | tar -x -C "$work/fuente-antes"
armar motor-antes "$work/fuente-antes" antes; armar motor-ahora "$root" ahora
free -g | head -2
n="$(basename "$model" .gguf)"; fallas=0
correr() { # paquete salida [modo]
  echo "== $1 $n ${3:-} $(date -u +%H:%M)"
  "$work/$1/.build/release/Motor" "$model" "$out/$2.json" ${3:-} > "$out/$2.log" 2>&1 || { echo "FALLÓ $2"; tail -n 25 "$out/$2.log"; fallas=1; }
  if [[ -f "$out/$2.json" ]]; then echo "=== $2.json"; cat "$out/$2.json"; echo; fi
}
correr motor-antes "$n-antes"
correr motor-ahora "$n-ahora" normal
correr motor-ahora "$n-ahora-compacta" compacta
python3 "$root/Tools/MotorCheck/tabla.py" "$out"
exit $fallas
