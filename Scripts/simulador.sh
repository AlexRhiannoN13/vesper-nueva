#!/usr/bin/env bash
# Compila la app para el simulador, siembra datos de la 0.10.17 y un modelo real, y corre el recorrido.
# Uso: simulador.sh <modelo.gguf> <carpeta nueva de trabajo> [clase de pruebas, para correr solo esa]
set -euo pipefail
model="$1"; work="$2"; solo="${3:-}"; mkdir -p "$work"
id=com.redskystudios.vespernueva
udid="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(rt, d["name"], d["udid"]) for rt, ds in json.load(sys.stdin)["devices"].items() if "iOS" in rt for d in ds if d["name"].startswith("iPhone")]
found.sort(key=lambda x: (x[0], "17 Pro Max" in x[1], "Pro" in x[1]))
print(found[-1][2])')"
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b > /dev/null
# Con una sola clase hay un tope de diez minutos: cortar la corrida desde afuera pierde el registro.
compilar() { perl -e 'alarm shift; exec @ARGV' "${tope:-6000}" xcodebuild -project VesperNueva.xcodeproj -scheme VesperNueva -skipMacroValidation -skipPackagePluginValidation -destination "id=$udid" -derivedDataPath "$work/dd" "$@"; }
compilar build-for-testing > "$work/build.log" 2>&1 || { grep -E "error:" "$work/build.log" | sort -u | head -40; tail -5 "$work/build.log"; exit 1; }
xcrun simctl install "$udid" "$(find "$work/dd/Build/Products" -name VesperNueva.app -maxdepth 2 | head -1)"
data="$(xcrun simctl get_app_container "$udid" "$id" data)/Library/Application Support/VESPER-Nueva"
mkdir -p "$data/Models"
cp "$model" "$data/Models/prueba-modelo.gguf"
python3 - "$data" "$model" <<'PY'
import json, os, sys
data, model = sys.argv[1:]
m = [{"id": "u1", "role": "user", "text": "Hola, soy un mensaje sembrado por la 0.10.17", "at": "2026-12-20T10:00:00Z"},
     {"id": "a1", "role": "assistant", "text": "Hola, ¿cómo va?", "at": "2026-12-20T10:00:05Z"}]
old = [{"id": f"v{i}", "role": "user" if i % 2 == 0 else "assistant", "text": f"mensaje viejo número {i}", "at": "2026-11-20T10:00:00Z"} for i in range(40)]
cuerpos = ["Sí.", "Dale, contame un poco más de eso.", "Lo más simple es separarlo en partes:\n\n- Primero lo urgente.\n- Después lo que se puede hacer sentado.\n- Al final, **lo que da fiaca**.",
           "La idea es que cada paso sirva solo. " * 9, "Esto quedaría así:\n\n```\nfor paso in lista:\n    hacer(paso)\n```\n\nY listo.", "Un párrafo.\n\nOtro párrafo más largo, para que la altura cambie de una burbuja a la otra y la lista tenga que calcularla.\n\n1. Uno\n2. Dos\n3. Tres"]
larga = [{"id": f"l{i}", "role": "user" if i % 2 == 0 else "assistant", "text": f"Paso {i}. " + cuerpos[(i * 7 + i // 5) % len(cuerpos)], "at": "2026-11-10T10:00:00Z"} for i in range(240)]
temas = ["Estoy armando una app de recetas y dudo entre guardar todo en el teléfono o en un servidor. ", "Guardarlo en el teléfono anda sin conexión y es más simple de mantener. Un servidor sirve si van a usarla varias personas. ",
         "Por ahora la uso yo solo, tengo 320 recetas con fotos y pesa unos 2 GB. ", "Entonces conviene el teléfono, con las fotos aparte y un respaldo cada semana. "]
mediana = [{"id": f"m{i}", "role": "user" if i % 2 == 0 else "assistant", "text": f"{temas[i % 4]}Nota {i}. " + temas[(i + 2) % 4], "at": "2026-10-15T10:00:00Z"} for i in range(12)]
json.dump({"threads": [{"id": "t3", "title": "Charla mediana", "createdAt": "2026-10-15T10:00:00Z", "updatedAt": "2026-10-15T10:00:00Z", "messages": mediana}, {"id": "t2", "title": "Charla larga", "createdAt": "2026-11-10T10:00:00Z", "updatedAt": "2026-11-10T10:00:00Z", "messages": larga}, {"id": "t1", "title": "Charla de antes", "createdAt": "2026-12-20T10:00:00Z", "updatedAt": "2026-12-20T10:00:05Z", "messages": m},
                       {"id": "t0", "title": "Otra más vieja", "createdAt": "2026-11-20T10:00:00Z", "updatedAt": "2026-11-20T10:00:00Z", "messages": old}], "activeID": "t1"},
          open(f"{data}/chats.json", "w"))
json.dump({"enabled": True, "groups": []}, open(f"{data}/memory.json", "w"))
json.dump({"entries": [{"id": "prueba", "name": "Qwen 3.5 0.8B", "fileName": "prueba-modelo.gguf", "bytes": os.path.getsize(model), "architecture": "qwen35", "addedAt": "2026-12-20T10:00:00Z"}],
           "activeID": "prueba"}, open(f"{data}/models.json", "w"))
PY
ajustes="$(printf '{"contextSize":4096,"maxOutputTokens":128,"temperature":0.2,"gpu":true,"customNote":"","thinking":false}' | xxd -p | tr -d '\n')"
xcrun simctl spawn "$udid" defaults write "$id" vesper.nueva.engine.v1 -data "$ajustes"
# «Otro modelo», contra un servidor de mentira en esta misma máquina que anota qué le llegó.
otro="$(printf '{"enabled":true,"address":"http://127.0.0.1:8099","model":"prueba","history":0}' | xxd -p | tr -d '\n')"
xcrun simctl spawn "$udid" defaults write "$id" vesper.nueva.remote.v1 -data "$otro"
python3 Scripts/servidor-de-prueba.py 8099 "$work/recibido.txt" & servidor=$!
# Proveedores de mentira: uno con precio, que cobra de un saldo, y uno sin costo que VESPER puede elegir sola. Apagado, como viene.
hibrido="$(python3 -c '
import json
precio = {"input": {"nano": 2_000_000_000}, "output": {"nano": 8_000_000_000}, "source": "person"}
print(json.dumps({"online": False, "mode": "local", "providers": [{"id": "propio-prueba", "kind": "custom", "name": "Servidor de prueba", "address": "http://127.0.0.1:8098/propio",
                  "enabled": True, "billing": "prepaid", "prices": {"bien": precio, "caido": precio}},
                 {"id": "propio-libre", "kind": "custom", "name": "Servidor propio", "address": "http://127.0.0.1:8098/propio", "enabled": True, "automatic": True, "billing": "own", "favorites": ["bien"]},
                 {"id": "anthropic", "kind": "anthropic", "name": "Anthropic", "address": "http://127.0.0.1:8098/anthropic/v1"},
                 {"id": "xai", "kind": "xai", "name": "xAI", "address": "http://127.0.0.1:8098/xai/v1"}],
                  "eleven": {"id": "elevenlabs", "kind": "custom", "name": "ElevenLabs", "address": "http://127.0.0.1:8098/elevenlabs/v1", "unfunded": True, "budget": {"monthly": {"nano": 5_000_000_000}}}}))' | xxd -p | tr -d '\n')"
xcrun simctl spawn "$udid" defaults write "$id" vesper.nueva.hybrid.v1 -data "$hibrido"
python3 Scripts/apis-simuladas.py 8098 "$work/apis.txt" & apis=$!
trap 'kill $servidor $apis 2>/dev/null || true' EXIT
for p in calendar reminders microphone; do xcrun simctl privacy "$udid" grant "$p" "$id" || true; done
# Con PILA=1, cada tanto dice qué está haciendo la app. Apagado de fábrica: mirar cuesta minutos de procesador y falsea los tiempos.
(
  [[ "${PILA:-}" == 1 ]] || exec sleep 7200
  for espera in ${solo:+50 30 30 30 45 45 60} 90 60 60 120 120 240 300 300 600; do
    sleep "$espera"; pid="$(pgrep -nx VesperNueva || true)"; [[ -n "$pid" ]] || continue
    sample "$pid" 1 -mayDie -file "$work/pila.txt" > /dev/null 2>&1 || true
    echo "== Qué hace la app, $(date +%T): $(ps -o %cpu,time,rss -p "$pid" | tail -1)"; python3 Scripts/pila.py "$work/pila.txt" || true
  done
) & mirador=$!
trap 'kill $servidor $apis $mirador 2>/dev/null || true' EXIT
code=0; [[ "$solo" == CharlaLargaTests ]] && tope=600
# A un archivo y no a una tubería: lo que xcodebuild deja corriendo la mantendría abierta después del tope.
: > "$work/test.log"
( tail -n +1 -F "$work/test.log" 2>/dev/null | grep --line-buffered -E "PANTALLA|TIEMPO|PROPUESTA|measured \[|error:|Test Case|crash" | grep --line-buffered -v '^objc' | awk '!seen[$0]++ { print substr($0, 1, 2000); fflush() }' ) & visor=$!
trap 'kill $servidor $apis $mirador $visor 2>/dev/null || true; pkill -P $visor 2>/dev/null || true' EXIT
compilar test-without-building -test-timeouts-enabled YES ${solo:+-only-testing:VesperNuevaUITests/$solo} > "$work/test.log" 2>&1 || code=$?
# A veces el simulador de GitHub ni siquiera arranca la prueba. Eso no dice nada de la app: se muestra por qué y se prueba una vez más.
if (( code != 0 )) && ! grep -q "Test Case .* started" "$work/test.log"; then
  echo "== La prueba no arrancó"; grep -v '^objc' "$work/test.log" | tail -25 | cut -c1-300
  xcrun simctl shutdown "$udid" || true; xcrun simctl boot "$udid" || true; xcrun simctl bootstatus "$udid" -b > /dev/null || true
  code=0; compilar test-without-building -test-timeouts-enabled YES ${solo:+-only-testing:VesperNuevaUITests/$solo} >> "$work/test.log" 2>&1 || code=$?
fi
sleep 3; pkill -P $visor 2>/dev/null || true; kill $visor $mirador 2>/dev/null || true
echo "== Lo que salió hacia el otro modelo"; cat "$work/recibido.txt" 2>/dev/null || echo nada
echo "== Lo que salió hacia los proveedores de mentira"; cat "$work/apis.txt" 2>/dev/null || echo nada
echo "== La clave no puede estar en ningún archivo de la app"
if grep -rlF "clave-de-prueba" "$(xcrun simctl get_app_container "$udid" "$id" data)" 2>/dev/null; then echo "ERROR: la clave quedó escrita"; code=1; else echo "no está"; fi
echo "== Lo que quedó en la base"
data="$(xcrun simctl get_app_container "$udid" "$id" data)/Library/Application Support/VESPER-Nueva"
ls "$data"; ls -l "$data/Motor" 2>/dev/null || true; cat "$data/Motor/charla.json" 2>/dev/null || true; echo
sqlite3 "$data/vesper.sqlite" "SELECT 'charlas', COUNT(*) FROM threads UNION ALL SELECT 'mensajes', COUNT(*) FROM messages UNION ALL SELECT 'fichas', COUNT(*) FROM memory_cards UNION ALL SELECT 'recuerdos', COUNT(*) FROM chunks UNION ALL SELECT 'con vector', COUNT(*) FROM chunks WHERE vector IS NOT NULL;"
sqlite3 "$data/vesper.sqlite" "SELECT role, substr(replace(text, char(10), ' '), 1, 160) FROM messages WHERE thread_id='t1' ORDER BY position;"
find "$HOME/Library/Logs/DiagnosticReports" -name 'VesperNueva*' -print -exec head -c 3000 {} \; 2>/dev/null || true
exit $code
