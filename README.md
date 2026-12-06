# VESPER Nueva

Asistente para iPhone que corre **todo en el dispositivo**: un modelo GGUF (por ejemplo Gemma 4 E4B) vía llama.cpp, sin internet, sin cuentas y sin APIs pagas.

Paso 1 (esta versión, 0.1.0): chat de texto con streaming, botón Detener, varias charlas guardadas en el iPhone, importación de modelos desde Archivos y Configuración. Sin herramientas, voz ni memoria todavía; VESPER lo dice con honestidad.

- Arquitectura y privacidad: [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md)
- Pruebas de aceptación en el iPhone: [docs/PRUEBAS_PASO1.md](docs/PRUEBAS_PASO1.md)
- Licencias de terceros: [LICENCIAS.md](LICENCIAS.md)

## Compilar

El CI (GitHub Actions, `macos-26`) corre `swift test`, prepara llama.cpp b11985 verificado por SHA-256 (`Scripts/prepare-swiftllama.sh`), genera el proyecto con XcodeGen y produce un IPA **sin firmar** (artefacto, 7 días).

Pruebas de lógica en cualquier máquina con Swift 5.9+:

```
swift test
```

Antes de cada push: `bash Scripts/escaneo-previo.sh` (secretos y datos personales en árbol e historial).
