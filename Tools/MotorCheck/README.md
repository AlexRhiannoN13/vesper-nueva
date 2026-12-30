# MotorCheck

Mide el motor real de VESPER con modelos GGUF reales en máquinas de GitHub Actions, con el **mismo guion** para la 0.11.0
(código del commit `04edb4a`, sin tocar, con su propio llama.cpp b11985) y para esta rama (b13368, el mismo commit que la v1.2.0).
Compila `Core/` y `App/Engine/{LlamaEngine,Drafter}.swift` tal como están.

- `comun/`: guion de la charla, formato de salida y un `DeviceInfo` para macOS y Linux.
- `ahora/`: cómo se le pide el guion al motor. `antes/` quedó de la comparación de la 0.11.0 con la 0.10.17.
- `modelos.sh`: baja los modelos y comprueba SHA-256. No quedan en el repositorio ni en el IPA.
- `medir.sh` (Mac) y `linux.sh` (Linux, para los modelos grandes): arman los dos paquetes, corren y dejan JSON y tabla.
- `../Laboratorio/escritura.sh`: velocidad al escribir, con y sin borrador, con el mismo texto a temperatura 0.

Cómo repetirlo: `[motor]`, `[grandes]` o `[solo lab:escritura/12b]` en el mensaje del commit de esta rama.

Son números de una máquina de GitHub, **no de un iPhone**. Lo que sí se traslada es cuántos tokens hay que procesar en cada
turno y cuántos acierta el borrador: eso no depende del aparato. Cuánto se gana en velocidad sí depende.
