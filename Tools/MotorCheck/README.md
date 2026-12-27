# MotorCheck

Mide el motor real de VESPER con modelos GGUF reales en un Mac de GitHub Actions, con el **mismo guion** para la 0.10.17
(código del commit `6671fc9`, sin tocar) y para esta rama. Compila `Core/` y `App/Engine/LlamaEngine.swift` tal como están.

- `comun/`: guion de la charla, formato de salida y un `DeviceInfo` para macOS.
- `antes/` y `ahora/`: cómo se le pide lo mismo a cada versión.
- `modelos.sh`: baja los modelos y comprueba SHA-256. No quedan en el repositorio ni en el IPA.
- `medir.sh`: arma los dos paquetes, corre y deja JSON y tabla en la carpeta de salida.

Son números de un runner de GitHub (CPU de un Mac virtual), **no de un iPhone**. Lo que sí se traslada es cuántos tokens
hay que procesar en cada turno: eso no depende del aparato.
