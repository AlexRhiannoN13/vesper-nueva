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
| 1 | Caché KV | Medido con Gemma 4 12B, Qwen 3.5 9B, Qwen 3.8 9B, Qwen 3.5 0.8B y Gemma 4 E2B, antes y ahora (ver Mediciones) |
| 2 | Ruteo sin falsos positivos | Listo, con batería de frases en `swift test` |
| 3 | SQLite | Listo: migración, base dañada y guardado parcial probados |
| 4 | Textos y SecretGuard | Listo |
| 5 | Memoria semántica | Medido: Granite 278M encuentra 15 de 16 en la batería que no se usó para ajustar, 0 de 10 de más |
| 6 | Compactación | Medido con modelos reales: después de resumir, el dato del principio se contesta bien |
| 7 | KV compacta y memoria | Medido; en 4096 la caché compacta ahorra poco, sirve en contextos largos |
| 8 | Memoria propuesta | Listo |
| 9 | Voz por frases y eco | Compilado; eco y audio solo se pueden probar en el iPhone |
| 10 | Separar AppModel | Listo: `AppModel` separado por tema, PDF fuera de la pantalla |
| 11 | Ruteo estructurado | Medido con modelos reales; las propuestas de más se corrigieron en la validación |
| 12 | Lectura de páginas y OCR | Listo; lectura real y OCR comprobados en CI |
| 13 | Copia cifrada | Listo; ida y vuelta, frase equivocada y archivo alterado comprobados en CI |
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

- `[memoria]` o `[solo memoria]`: `memoria.yml`, con los modelos de embeddings, el respaldo, la migración, el OCR y la lectura de una página real.
- `[solo grandes]`: `grandes.yml`, el motor de la app en Linux con los modelos del iPhone (Gemma 4 12B IQ3_XXS, Qwen 3.5 9B y Qwen 3.8 9B Q4_K_M). No entran en las Mac de CI.
- `[solo forma]`: `forma.yml`, compara dónde poner la hora y los recuerdos en Qwen.
- El IPA de Actions dura 7 días, el máximo del repositorio.

## Encontrado probando, y corregido

- Un modelo de 0.8B dijo «Guardé una alerta» sin que la app hubiera hecho nada. Ahora los pedidos claros de recordatorio no dependen del modelo (`ToolRouter.direct`) y la app aclara las acciones falsas (`ActionClaim`).
- Wikipedia guarda código con «>» dentro de los atributos y se colaba como texto (`PageText`).
- Sin modelo de frases, nombrar un grupo no siempre alcanzaba para traer su ficha; vuelve a alcanzar, como en la 0.10.17.
- Qwen3-Embedding 0.6B se descartó: lento y trae recuerdos de más.

- Con Qwen, repetir el mismo párrafo al comienzo de cada mensaje lo enredaba y gastaba caché: el día va en el sistema y la hora solo cuando hace falta (`NativePrompt`). El pensamiento apagado se cierra como en su plantilla oficial.
- «Necesito que me despiertes a las 7» no proponía la alarma, y «ayer saqué una foto» proponía una imagen con Gemma E2B (`ToolRouter.validate`).
- Los resúmenes copiaban la hora del momento (`SummaryBuilder`).

## Mediciones (CI, no iPhone)

Turnos 2 en adelante del mismo guion. Los de 9B y 12B, en Linux con 4 núcleos; los chicos, en Mac virtual con CPU.

| Modelo | Tokens procesados antes | ahora | Primera palabra antes | ahora | Corrida |
|---|---|---|---|---|---|
| Gemma 4 12B IQ3_XXS | 1433 | 857 | 14,2 s | 9,9 s | 52110444233 |
| Qwen 3.8 9B Q4_K_M | 6105 | 456 | 15,1 s | 1,4 s | 52110444233 |
| Qwen 3.5 9B Q4_K_M | 5946 | 456 | 22,9 s | 2,2 s | 52110444233 |
| Qwen 3.5 0.8B Q4_K_M | 3810 | 244 | 52,5 s | 3,4 s | 52102877752 |
| Gemma 4 E2B Q4_K_M | 1060 | 556 | 54,0 s | 26,4 s | 52102877752 |

## Entrega

IPA de la corrida 52112810077 (commit `0d76a2c`); después solo cambió documentación.

## Próximo paso

Pruebas en el iPhone (`docs/PRUEBAS_0.11.0.md`).
