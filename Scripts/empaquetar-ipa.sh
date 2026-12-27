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
