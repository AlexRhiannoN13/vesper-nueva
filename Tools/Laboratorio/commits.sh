#!/usr/bin/env bash
# En qué commit de Hugging Face está hoy cada archivo del catálogo, y si su SHA-256 sigue siendo el nuestro. Para fijar las direcciones.
set -euo pipefail
aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
python3 -I - "$aqui/Core/ModelCatalog.swift" <<'P' | while read -r repo file sha; do
import re, sys
for repo, file, sha in re.findall(r'repo: "([^"]+)", commit: "[^"]+", file: "([^"]+)".*?sha256: "([0-9a-f]{64})"', open(sys.argv[1], encoding="utf8").read(), re.S): print(repo, file, sha)
P
  h="$(curl -sI "https://huggingface.co/$repo/resolve/main/$file" | tr -d '\r' | tr 'A-Z' 'a-z')"
  commit="$(sed -n 's/^x-repo-commit: //p' <<< "$h")"; tag="$(sed -n 's/^x-linked-etag: "\(.*\)"/\1/p' <<< "$h")"; size="$(sed -n 's/^x-linked-size: //p' <<< "$h")"
  echo "RESULTADO $repo $file commit=$commit bytes=$size $([[ "$tag" == "$sha" ]] && echo igual || echo "DISTINTO $tag")"
done
