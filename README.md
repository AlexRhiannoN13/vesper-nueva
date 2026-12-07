# VESPER Nueva

Asistente para iPhone que corre **todo en el dispositivo**: un modelo GGUF (por ejemplo Gemma 4 E4B) vía llama.cpp, sin internet, sin cuentas y sin APIs pagas.

Versión 0.10.10, paso 10: conversación por voz en su pantalla, por turnos o interrumpiendo. El dictado del campo no manda solo. En el + hay Pensar+, Imágenes y Archivos. Varias fotos se numeran y no se mandan si no entran en el contexto. PDF y TXT se leen en el iPhone. La solapa Imágenes sigue en el inicio. Paso 3 (0.3.0): «Pensar antes de responder» con el modo real de Gemma 4, «Retomar» respuestas interrumpidas y fecha y hora del iPhone en cada mensaje. Paso 2 (0.2.0): pieles, voz del iPhone (leer en voz alta y dictado sin internet), flechita de la cabecera y arreglo del teclado. Paso 1 (0.1.0): chat de texto con streaming, botón Detener, varias charlas guardadas en el iPhone, importación de modelos desde Archivos y Configuración. Sin memoria, sin adjuntos y sin herramientas todavía; VESPER lo dice con honestidad.

- Arquitectura y privacidad: [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md)
- Pruebas de aceptación en el iPhone: [paso 1](docs/PRUEBAS_PASO1.md) · [paso 2](docs/PRUEBAS_PASO2.md) · [paso 3](docs/PRUEBAS_PASO3.md) · [paso 4](docs/PRUEBAS_PASO4.md) · [paso 5](docs/PRUEBAS_PASO5.md)
- Licencias de terceros: [LICENCIAS.md](LICENCIAS.md)

## Compilar

El CI (GitHub Actions, `macos-26`) corre `swift test`, prepara llama.cpp b11985 verificado por SHA-256 (`Scripts/prepare-swiftllama.sh`), genera el proyecto con XcodeGen y produce un IPA **sin firmar** (artefacto, 7 días).

Pruebas de lógica en cualquier máquina con Swift 5.9+:

```
swift test
```

Antes de cada push: `bash Scripts/escaneo-previo.sh` (secretos y datos personales en árbol e historial).
