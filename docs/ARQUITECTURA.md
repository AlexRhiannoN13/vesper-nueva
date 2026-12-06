# VESPER Nueva · Arquitectura

## Principio

Todo corre en el iPhone. Sin internet, sin cuentas, sin APIs pagas. Ningún botón decorativo ni función simulada: si algo no existe todavía, la app no lo muestra y VESPER lo dice.

## Capas

| Carpeta | Qué hay | Se prueba |
|---|---|---|
| `Core/` | Lógica pura, sin UIKit/SwiftUI ni llama.cpp: limpiador de respuestas (Gemma 4), plantilla de prompt, recorte de historial, charlas, ajustes, registro de modelos, lector de cabecera GGUF, diseño del inicio, diagnóstico con redacción. | `swift test` (Linux y macOS) |
| `App/Engine/` | `LlamaEngine` (actor sobre llama.cpp b11985), `AppModel` (estado de la app), `DeviceInfo`. | En el iPhone (`docs/PRUEBAS_PASO1.md`) |
| `App/Design/` | `VesperKit`: colores Obsidiana, estrella Venus, tarjetas, botones, fondo. Copiado del VESPER anterior (solo diseño). | — |
| `App/Shell/` | Inicio (tarjeta Chat + menú ☰ + «Editar interfaz»), Chat, Modelos, Configuración. | En el iPhone |

### Navegación

El VESPER anterior no tenía barra de pestañas real: tenía un inicio con tarjetas y un menú ☰ arriba a la derecha. Se mantiene ese diseño. `Core/Features.swift` es la lista única de módulos: agregar **Memoria** o **Voz** es sumar un `case` (título, ícono, color, si va en el inicio o en el menú) y su pantalla en `RootView.screen(for:)`. No hay tarjetas de relleno.

## Paso a paso

1. **Paso 1 (0.1.0):** chat GGUF con streaming, Detener, charlas guardadas, importar modelos (E4B y 12B), Configuración, diagnóstico de metadatos.
2. Memoria (recuerdos explícitos, editables y borrables).
3. Voz.
4. Herramientas reales (fecha/hora, alarmas…), cada una con su prueba.

## Motor

- llama.cpp b11985 por `swift-llama-cpp` (commit fijo) y XCFramework verificado por SHA-256 (`Scripts/prepare-swiftllama.sh`).
- Gemma 4: plantilla propia (`Gemma4Template`) con el pensamiento **apagado**: sin `<|think|>`; en los modelos grandes (12B) se pre-llena un bloque de pensamiento vacío. Otros modelos usan la plantilla del propio GGUF.
- Contexto 4096 de fábrica (también para el 12B); si no entra, se prueba 4096 y 2048 y se avisa. GPU (Metal) encendida.
- Se reutiliza el prefijo de KV entre turnos. Parada por fin de turno, máximo de tokens, Detener, contexto lleno o segundo plano.
- Modelos probados en un iPhone real: Gemma 4 E4B Q4_K_M y Gemma 4 12B IQ3_XXS (bartowski, 5,15 GB). Ambos se importan desde Archivos y se elige el activo en Modelos.

### Un solo limpiador (causa raíz del «el modelo no devolvió texto» de ASTRA)

En ASTRA la interfaz mostraba los pedazos en vivo y al terminar los **reemplazaba** por el texto de otro limpiador nativo que solo conocía `<think>`/ChatML; con el formato de Gemma 4 (`<|channel>thought … <channel|>respuesta`) ese texto final quedaba vacío. En VESPER Nueva:

1. Hay **un solo** limpiador (`Core/ReplySanitizer.swift`) para el streaming y para el texto final; siempre analiza el crudo acumulado completo.
2. Una prueba verifica que el texto final mostrado es igual al análisis final de la concatenación de los pedazos (`testFinalEqualsSanitizedConcatenationOfStreamedPieces`).
3. `finalVisible` nunca reemplaza una respuesta ya mostrada por un final vacío (`testNonEmptyStreamIsNeverReplacedByEmptyFinal`).

Si de verdad no hubo respuesta, la app lo dice con un aviso propio (no lo inventa VESPER): «se quedó pensando», «detuviste», «segundo plano» o «el modelo no devolvió texto».

## Privacidad

- **Datos locales, solo en el sandbox de la app:** charlas (`chats.json`), registro de modelos (`models.json`) y modelos (`Models/`, excluidos del backup de iCloud) en Application Support/VESPER-Nueva. Ajustes en UserDefaults.
- **Nada personal en el repositorio:** la persona base de VESPER es pública y genérica. Las personalizaciones privadas se escriben en Configuración → «Indicaciones privadas» y viven solo en el iPhone.
- **Sin claves en el código.** Si algún paso futuro necesitara una, va al Llavero de iOS o a secretos cifrados de GitHub; nunca al repo.
- **Diagnóstico solo con metadatos:** tipo de evento, código de error, nombre de modelo saneado, tokens, tok/s y milisegundos. No existe un campo de texto libre; `Redactor` reemplaza lo que no cumpla el formato (pruebas en `DiagnosticsTests`).
- **Exportar es explícito:** no hay exportación automática ni envío a ningún lado; cualquier exportación futura será un botón con etiqueta clara y opt-in.
- **Escaneo previo al push:** `Scripts/escaneo-previo.sh` busca secretos, emails, teléfonos y patrones personales (estos últimos desde `.privado/patrones.txt`, que no se versiona) en el árbol y en todo el historial.

## Seguridad del repositorio y CI

- Workflow solo con `push` a `main` y `workflow_dispatch` (nunca `pull_request`/`pull_request_target`).
- `permissions: contents: read` a nivel global; `persist-credentials: false`; sin secretos.
- Acciones fijadas por SHA: `actions/checkout` v4.2.2 y `actions/upload-artifact` v4.6.2.
- Artefactos con retención de 7 días. IPA sin firmar; se valida bundle id, versión, ícono y que no haya ningún `.gguf` adentro.
- Configuración del repo: aprobación de workflows para todo colaborador externo, permisos por defecto de solo lectura, sin wiki ni projects.

## Riesgos conocidos

- Sin el entitlement de memoria ampliada (el IPA sin firmar + iloader quizá no lo transporte). En un iPhone real el 12B arrancó bien igual; si apareciera un cierre por memoria con contexto alto, volver a 4096 o evaluar el método `ldid` de ASTRA R0.11.
