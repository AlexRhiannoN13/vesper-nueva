#!/usr/bin/env bash
# Wrapper Swift fijado + backend llama.cpp nuevo fijado por SHA-256.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DST="$ROOT/Vendor/SwiftLlama"
WRAPPER_COMMIT="d2750c52f5310596fede783ad1122c66cbd30855"
LLAMA_RELEASE="b13368" # el mismo commit que la v1.2.0
LLAMA_CHECKSUM="00ecc2c07b9f3c8fbbc428015e11757b431eec126ef8761b5f67dc18fa40fef6"
if [[ ! -f "$DST/Package.swift" ]]; then
  mkdir -p "$ROOT/Vendor"
  # El runner a veces tiene un llavero que pide usuario y corta la descarga pública.
  git -c credential.helper= init -q "$DST"
  git -C "$DST" -c credential.helper= remote add origin https://github.com/pgorzelany/swift-llama-cpp.git
  ok=0
  for _ in 1 2 3; do
    if git -C "$DST" -c credential.helper= fetch --quiet --depth 1 origin "$WRAPPER_COMMIT"; then
      ok=1
      break
    fi
    sleep 3
  done
  test "$ok" = 1
  git -C "$DST" -c credential.helper= checkout --quiet --detach FETCH_HEAD
fi
python3 - "$DST/Package.swift" "$LLAMA_RELEASE" "$LLAMA_CHECKSUM" <<'PY'
import pathlib, re, sys
path = pathlib.Path(sys.argv[1])
s = path.read_text()
for name, value in (("llamaVersion",sys.argv[2]),("llamaChecksum",sys.argv[3])):
    pat = r'(let ' + name + r' = ")[^"]+(")'
    assert len(re.findall(pat,s)) == 1, f"Missing or ambiguous {name}"
    s = re.sub(pat,lambda m:m.group(1)+value+m.group(2),s)
path.write_text(s)
print("SwiftLlama wrapper preserved; native llama.cpp backend",sys.argv[2])
model = pathlib.Path(sys.argv[1]).parent / "Sources/SwiftLlama/LlamaModel.swift"
context = pathlib.Path(sys.argv[1]).parent / "Sources/SwiftLlama/LlamaContext.swift"
for header in (model, context):
    text = header.read_text()
    updated = text.replace("\n    let modelPointer:", "\n    public let modelPointer:").replace("\n    let contextPointer:", "\n    public let contextPointer:")
    # llama.cpp v1 sacó esta función; la app nunca la usó.
    updated = re.sub(r"\n    public func setWarmup\(.*", "", updated)
    if updated != text:
        header.write_text(updated)
        print("Punteros públicos para visión:", header.name)
PY

# Las versiones recientes cambiaron la estructura del ZIP distribuido.
# Materializamos el XCFramework de forma local para evitar la resolución incorrecta de binaryTarget remoto.
FRAMEWORK="$DST/Artifacts/llama-$LLAMA_RELEASE.xcframework"
if [[ ! -f "$FRAMEWORK/Info.plist" ]]; then
  TEMP="$(mktemp -d)"
  trap 'rm -rf "$TEMP"' EXIT
  curl --fail --location --retry 6 --retry-all-errors --connect-timeout 30 --output "$TEMP/llama.zip" "https://github.com/ggml-org/llama.cpp/releases/download/$LLAMA_RELEASE/llama-$LLAMA_RELEASE-xcframework.zip"
  echo "$LLAMA_CHECKSUM  $TEMP/llama.zip" | shasum -a 256 -c -
  mkdir -p "$TEMP/unpacked" "$DST/Artifacts"
  unzip -q "$TEMP/llama.zip" -d "$TEMP/unpacked"
  SRC="$(find "$TEMP/unpacked" -type d -name '*.xcframework' -print -quit)"
  if [[ -z "$SRC" || ! -f "$SRC/Info.plist" ]]; then
    echo "ERROR: descarga sin XCFramework válido"; exit 1
  fi
  ditto "$SRC" "$FRAMEWORK"
fi
test -f "$FRAMEWORK/Info.plist"
echo "Validado XCFramework local: $FRAMEWORK"
