#!/usr/bin/env bash
# Valida la app compilada y arma el IPA sin firmar.
# Uso: empaquetar-ipa.sh <VesperNueva.app> <carpeta de trabajo> <carpeta de salida>
set -euo pipefail
app="$1"; work="$2"; out="$3"
: "${APP_VERSION:?}" "${APP_BUILD:?}"
dato() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }
test -d "$app"
test -f "$app/$(dato CFBundleExecutable)"
test "$(dato CFBundleIdentifier)" = "com.redskystudios.vespernueva"
test "$(dato CFBundleShortVersionString)" = "$APP_VERSION"
test "$(dato CFBundleVersion)" = "$APP_BUILD"
dato NSMicrophoneUsageDescription | grep -q "convers"
dato NSSpeechRecognitionUsageDescription | grep -q "convers"
test -f "$app/AppIcon60x60@2x.png"
if find "$app" -name '*.gguf' | grep -q .; then echo "ERROR: hay un modelo dentro de la app"; exit 1; fi
name="VESPER_NUEVA_${APP_VERSION//./_}_SIN_FIRMAR.ipa"
mkdir -p "$work/Payload"
cp -R "$app" "$work/Payload/"
(cd "$work" && /usr/bin/zip -qry "$out/$name" Payload)
/usr/bin/unzip -t "$out/$name" > /dev/null
shasum -a 256 "$out/$name"
ls -l "$out/$name"

# Variante opcional: la misma app, con el permiso de memoria ampliada anotado en una firma local (ad hoc, sin certificado).
# Sirve solo si la herramienta que la instala conserva ese permiso al firmar. La principal es la de arriba.
extra="$work/ampliada"
mkdir -p "$extra/Payload"
cp -R "$app" "$extra/Payload/"
copy="$extra/Payload/$(basename "$app")"
if [[ -d "$copy/Frameworks" ]]; then
  find "$copy/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 | xargs -0 -n1 codesign --force --sign -
fi
codesign --force --sign - --entitlements "$(dirname "${BASH_SOURCE[0]}")/memoria-ampliada.entitlements" "$copy"
codesign -d --entitlements - --xml "$copy" 2>/dev/null | grep -q increased-memory-limit
big="VESPER_NUEVA_${APP_VERSION//./_}_OPCIONAL_MEMORIA_AMPLIADA.ipa"
(cd "$extra" && /usr/bin/zip -qry "$out/$big" Payload)
/usr/bin/unzip -t "$out/$big" > /dev/null
shasum -a 256 "$out/$big"
