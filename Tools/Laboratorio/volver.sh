#!/usr/bin/env bash
# Instalar encima una versión anterior y después otra vez la nueva: ¿se abren los datos? volver.sh <carpeta> <rama anterior>
# Usa el código de verdad de las dos. Prueba lo guardado, no las pantallas.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
rama="${2:-vesper-0.15.0}"; aqui="$PWD/Tools/Laboratorio/volver"; export VOLVER="$1/datos"; mkdir -p "$VOLVER"
sudo apt-get update -qq && sudo apt-get install -y -qq libsqlite3-dev > /dev/null
git worktree add -q "$1/anterior" "origin/$rama"
correr() { cp "$aqui/$2" "$1/Tests/VesperNuevaCoreTests/VolverTests.swift"; (cd "$1" && swift test --filter VolverTests 2>&1) | tee "$VOLVER.log" | grep -E "error|REGRESO|Executed|failed" | cut -c1-400; grep -q "Executed 1 test, with 0 failures" "$VOLVER.log"; }
echo "== La nueva escribe"; correr "$PWD" Ida.swift
echo "== La anterior ($rama) abre, usa y guarda"; correr "$1/anterior" Vuelta.swift
echo "== La nueva vuelve a abrir"; correr "$PWD" Regreso.swift
echo "RESULTADO volver a $rama: aprobado"
