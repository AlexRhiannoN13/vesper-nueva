#!/usr/bin/env bash
# Escaneo de secretos y datos personales antes de cada push.
# Uso: bash Scripts/escaneo-previo.sh            (árbol de trabajo + todo el historial de git)
# Instalar como hook:  ln -sf ../../Scripts/escaneo-previo.sh .git/hooks/pre-push
#
# Los patrones de datos personales NO viven en el repo (serían justamente lo que queremos ocultar):
# se leen de .privado/patrones.txt (ignorado por git), una expresión regular por línea.
set -euo pipefail
ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
SECRETS='(sk-[A-Za-z0-9_-]{16,}|sk_live_|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_|xox[abpors]-|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|-----BEGIN [A-Z ]*PRIVATE KEY|api[_-]?key[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"']{8,}|token[[:space:]]*=[[:space:]]*["'"'"'][^"'"'"']{8,}|password[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"']{4,}|/home/[a-z]+/|/Users/[A-Za-z]+/)'
fail=0
# Inventados de las pruebas, que quedaron en el historial: el número 5555-1234 y una clave que es el abecedario. Solo esos: se borran del renglón y se vuelve a mirar.
example() { sed -E -e 's/\+?54[ -]?9?[ -]?11[ -]?5555-1234//g' -e 's/apiKey = \\"sk-abcdefghijklmnopqrstuvwxyz\\"//g' /tmp/vn_scan.txt | grep -E -e "$1" > /tmp/vn_scan2.txt; local left=$?; mv /tmp/vn_scan2.txt /tmp/vn_scan.txt; return $left; }
check() { # $1 = descripción, $2 = regex
  if git grep -nIE -e "$2" -- . ':!Scripts/escaneo-previo.sh' >/tmp/vn_scan.txt 2>/dev/null && example "$2"; then
    echo "✗ $1 en el árbol:"; cat /tmp/vn_scan.txt; fail=1
  fi
  local revs; revs=$(git rev-list --all 2>/dev/null || true)
  if [[ -n "$revs" ]] && git grep -nIE -e "$2" $revs -- . ':!Scripts/escaneo-previo.sh' >/tmp/vn_scan.txt 2>/dev/null && example "$2"; then
    echo "✗ $1 en el historial:"; cut -c1-200 /tmp/vn_scan.txt; fail=1
  fi
}
check "Posible secreto" "$SECRETS"
check "Posible email" '[A-Za-z0-9._%+-]+@[A-Za-z][A-Za-z0-9-]*\.[A-Za-z]{2,}'
check "Posible teléfono" '\+?54[ -]?9?[ -]?11[ -]?[0-9]{4}[ -]?[0-9]{4}'
if [[ -f .privado/patrones.txt ]]; then
  while IFS= read -r p; do
    [[ -z "$p" || "$p" == \#* ]] && continue
    check "Dato personal (patrón local)" "$p"
  done < .privado/patrones.txt
else
  echo "Aviso: falta .privado/patrones.txt; solo se buscaron secretos, emails y teléfonos."
fi
if git ls-files | grep -Ei '\.(gguf|mlpackage|p12|mobileprovision|pem|key)$|(^|/)\.env' ; then
  echo "✗ Archivo que no debería estar versionado"; fail=1
fi
if [[ $fail -ne 0 ]]; then echo "Escaneo FALLÓ: no hagas push."; exit 1; fi
echo "Escaneo limpio: sin secretos ni datos personales."
