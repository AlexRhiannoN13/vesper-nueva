# Continuidad de VESPER Nueva 0.11.0

Este documento permite retomar el trabajo sin depender de la memoria de nadie. Se actualiza en cada bloque.

## Reglas que no se tocan

- Rama `vesper-0.11.0`, creada desde la 0.10.17 (`6671fc9`). `main` no se modifica.
- Mismo bundle id y misma carpeta de datos: se instala encima de la 0.10.17 sin perder nada.
- Chat, memoria y voz siguen siendo locales. Usan internet solo la búsqueda y las imágenes de FLUX, como antes.
- Ninguna mejora de rendimiento se declara sin medición. Una medición en la Mac de CI no es una medición en el iPhone.
- Se conservan funciones, pieles y modelos: Gemma 4 E2B, E4B, 12B y Qwen.

## Estado por punto

| # | Punto | Estado |
|---|---|---|
| 1 | Caché KV | Conectado y compilado; midiendo en CI (`motor.yml`) |
| 2 | Ruteo sin falsos positivos | Listo, con batería de frases en `swift test` |
| 3 | SQLite | Listo: migración, base dañada y guardado parcial probados |
| 4 | Textos y SecretGuard | Listo |
| 5 | Memoria semántica | Conectado; umbrales provisionales hasta tener `MemoriaCheck` |
| 6 | Compactación | Conectado; falta la medición con modelo real |
| 7 | KV compacta y memoria | Conectado; falta la medición |
| 8 | Memoria propuesta | Listo |
| 9 | Voz por frases y eco | Compilado; eco y audio solo se pueden probar en el iPhone |
| 10 | Separar AppModel | Listo: `AppModel` separado por tema, PDF fuera de la pantalla |
| 11 | Ruteo estructurado | Conectado; falta la batería con modelo real |
| 12 | Lectura de páginas y OCR | Listo; lectura real y OCR se comprueban en `MemoriaCheck` |
| 13 | Copia cifrada | Listo; ida y vuelta se comprueba en `MemoriaCheck` |
| 14 | Permiso de memoria y segundo plano | IPA opcional generado; segundo plano con GPU no lo ofrece iOS en iPhone |

## Decisiones

- **Caché con modelos híbridos:** Qwen 3.5 no permite recortar la caché; se guardan estados parciales y se vuelve a ellos. Gemma 4 usa ventana deslizante y aplica la misma regla que llama-server.
- **Lo que cambia en cada turno** (reloj, memoria, notas) va pegado al último mensaje y nunca en el comienzo del prompt.
- **Pensar no se apaga solo** al usar memoria o búsqueda: cambiaba los primeros tokens y tiraba la caché entera.
- **Migración:** los JSON de la 0.10.17 se copian a SQLite en una transacción, se releen y se comparan. Los originales quedan guardados; solo los borra la persona.
- **Una acción que propone el modelo siempre pide confirmación.** Las reglas directas siguen como antes.
- **La web entra como dato** dentro del turno de la persona, con citas que la app valida.
- **Segundo plano con GPU:** iOS no lo ofrece en iPhone según las pruebas publicadas; se consulta en ejecución y queda Retomar.
- **IPA principal sin permisos especiales**, porque una firma gratuita puede rechazarlos.

## Cómo se prueba

- `swift test`: lógica, en Linux y macOS (trabajo `core` de CI).
- Trabajo `ipa`: compila la app y publica el IPA sin firmar.
- Trabajo `motor`: a mano o con `[motor]` en el commit. Corre la 0.10.17 y la 0.11.0 con los mismos modelos y el mismo guion (`Tools/MotorCheck`).

- `simulador.yml` (`[simulador]` o `[solo simulador]`): la app real en el simulador con un modelo real y datos de la 0.10.17.
- `[solo motor]` y `[solo simulador]` evitan compilar el IPA. GitHub cancela los trabajos de Mac que esperan mucho en la fila; se vuelven a lanzar con otro commit.

## Próximo paso

Leer la salida de `motor.yml`, ajustar `EmbeddingProfile`, cerrar el recorrido del simulador y volver a generar el IPA.
