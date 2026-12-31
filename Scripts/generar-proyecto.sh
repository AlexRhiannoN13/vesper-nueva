#!/usr/bin/env bash
# Genera el proyecto de Xcode con el binario oficial de XcodeGen, fijado por SHA-256.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
t="$(mktemp -d)"; trap 'rm -rf "${t:?}"' EXIT
curl --fail --location --silent --show-error --retry 6 --retry-all-errors --output "$t/x.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.45.0/xcodegen.zip
echo "fb55d430229e0c00c4c354e682f2ac86f413f28468fbf83cd8b85d0a703a0fdb  $t/x.zip" | shasum -a 256 -c -
unzip -q "$t/x.zip" -d "$t"
"$t/xcodegen/bin/xcodegen" generate
