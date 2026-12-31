#!/usr/bin/env bash
# El motor de la app (LlamaEngine.swift, el mismo archivo) en Linux, antes (0.11.0) y ahora, para los modelos que no entran en las Mac de CI.
# Uso: linux.sh <modelo.gguf> <carpeta nueva de trabajo> [guion|escritura|vuelta] [acelerador.gguf]
set -euo pipefail
model="$1"; work="$2"; que="${3:-guion}"; drafter="${4:--}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
base="${LINEA_BASE:-04edb4a}"; out="$work/salida"; mkdir -p "$out"
llama_ahora=7b923e60af99239b876f33c192b736623ab573cf   # v1.2.0, el mismo commit que usa la app
llama_antes=6d194531e1e5876d5d1a0641ce3ca7dae23f94ad   # b11985, el de la 0.11.0
envoltura=d2750c52f5310596fede783ad1122c66cbd30855
traer() { git init -q "$1"; git -C "$1" fetch -q --depth 1 "$2" "$3"; git -C "$1" checkout -q --detach FETCH_HEAD; test "$(git -C "$1" rev-parse HEAD)" = "$3"; }
traer "$work/envoltura" https://github.com/pgorzelany/swift-llama-cpp.git "$envoltura"
motor() { # carpeta, commit
  traer "$work/$1" https://github.com/ggml-org/llama.cpp.git "$2"
  (cd "$work/$1" && cmake -B b -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_MTMD=ON -DLLAMA_OPENSSL=OFF -DMTMD_VIDEO=OFF > "$out/$1-cmake.log" 2>&1 \
    && cmake --build b -j4 --target llama mtmd > "$out/$1-make.log" 2>&1) || { cat "$out/$1-cmake.log" "$out/$1-make.log" | grep -v "^\[" | tail -n 30; exit 1; }
  mkdir -p "$work/$1-libs"; find "$work/$1/b" -name '*.so*' -exec cp -P {} "$work/$1-libs/" \;
}
motor llama-ahora "$llama_ahora"
if [[ "$que" == guion ]]; then motor llama-antes "$llama_antes"; fi

armar() { # nombre, raíz del código, carpeta con main.swift, carpeta de llama.cpp
  local pkg="$work/$1" llama="$work/$4" libs="$work/$4-libs"
  mkdir -p "$pkg/Sources/Motor" "$pkg/Sources/SwiftLlama" "$pkg/Sources/llama"
  cp "$2"/Core/*.swift "$2/App/Engine/LlamaEngine.swift" "$2/App/Engine/GenerationProbe.swift" "$pkg/Sources/Motor/"
  if [[ -f "$2/App/Engine/Drafter.swift" ]]; then cp "$2/App/Engine/Drafter.swift" "$pkg/Sources/Motor/"; fi
  cp "$3"/*.swift "$root"/Tools/MotorCheck/comun/*.swift "$pkg/Sources/Motor/"
  for f in LlamaBackend LlamaBatch LlamaChatMessage LlamaContext LlamaContextUsage LlamaError LlamaMemory LlamaModel LlamaLoraAdapter LlamaSampler LlamaSamplingConfig LlamaGrammarConfig LlamaRepetitionPenaltyConfig; do cp "$work/envoltura/Sources/SwiftLlama/$f.swift" "$pkg/Sources/SwiftLlama/"; done
  # El registro del envoltorio usa OSLog, que no existe en Linux. Solo junta mensajes de error.
  printf 'enum LlamaLog {\n    static func marker() -> UInt64 { 0 }\n    static func diagnostics(since: UInt64) -> String? { nil }\n}\n' > "$pkg/Sources/SwiftLlama/LlamaLog.swift"
  sed -i 's/^    let modelPointer:/    public let modelPointer:/' "$pkg/Sources/SwiftLlama/LlamaModel.swift"
  sed -i 's/^    let contextPointer:/    public let contextPointer:/' "$pkg/Sources/SwiftLlama/LlamaContext.swift"
  sed -i '/public func setWarmup(/d' "$pkg/Sources/SwiftLlama/LlamaContext.swift"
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
  (cd "$pkg" && swift build -c release -Xcc -I"$llama/include" -Xcc -I"$llama/ggml/include" -Xcc -I"$llama/tools/mtmd" -Xlinker -L"$libs" -Xlinker -rpath -Xlinker "$libs" > "$out/$1-compila.log" 2>&1) \
    || { grep -E "error:" "$out/$1-compila.log" | sed "s/\x1b\[[0-9;]*m//g" | sort -u | cut -c1-240 | head -50; tail -n 3 "$out/$1-compila.log"; return 1; }
}
n="$(basename "$model" .gguf)"; fallas=0
if [[ "$que" != guion ]]; then
  armar "motor-$que" "$root" "$root/Tools/Laboratorio/$que" llama-ahora
  free -g | head -2; lscpu | grep "Model name"
  # Dos motores en la misma CPU: sin esto, los hilos de uno esperan girando y le roban tiempo al otro. En el iPhone trabaja la GPU.
  export OMP_WAIT_POLICY=passive
  "$work/motor-$que/.build/release/Motor" "$model" "$drafter" "$out/$n-$que.json" "${TOPE:-160}" > "$out/$n-$que.log" 2>&1 || { echo FALLÓ; tail -n 40 "$out/$n-$que.log"; fallas=1; }
  grep -E "buffer size|n_outputs_max|n_rs_seq|^RESULTADO" "$out/$n-$que.log" | awk '!v[$0]++' | head -40 || true
  if [[ -f "$out/$n-$que.json" && -f "$root/Tools/Laboratorio/$que/tabla.py" ]]; then python3 -I "$root/Tools/Laboratorio/$que/tabla.py" "$out/$n-$que.json"; fi
  exit $fallas
fi
mkdir -p "$work/fuente-antes"; git -C "$root" archive "$base" Core App Tools/MotorCheck | tar -x -C "$work/fuente-antes"
armar motor-antes "$work/fuente-antes" "$work/fuente-antes/Tools/MotorCheck/ahora" llama-antes
armar motor-ahora "$root" "$root/Tools/MotorCheck/ahora" llama-ahora
free -g | head -2
correr() { # paquete salida [modo]
  echo "== $1 $n ${3:-} $(date -u +%H:%M)"
  "$work/$1/.build/release/Motor" "$model" "$out/$2.json" ${3:-} > "$out/$2.log" 2>&1 || { echo "FALLÓ $2"; tail -n 25 "$out/$2.log"; fallas=1; }
  if [[ -f "$out/$2.json" ]]; then echo "=== $2.json"; cat "$out/$2.json"; echo; fi
}
correr motor-antes "$n-antes" sin-regresion
correr motor-ahora "$n-ahora" normal
correr motor-ahora "$n-ahora-compacta" compacta
grep -hE "buffer size" "$out/$n-antes.log" "$out/$n-ahora.log" | awk '!v[$0]++' | head -40 || true
python3 "$root/Tools/MotorCheck/tabla.py" "$out"
exit $fallas
