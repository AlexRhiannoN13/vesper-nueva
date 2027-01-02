# Continuidad de VESPER Nueva 0.22.0

Rama `vesper-0.22.0`, salida de `vesper-0.20.0`, con la `vesper-0.21.0` adentro. En una tarea, Claude le pasa lo sencillo a un modelo de otro proveedor.

- `Core/Claude/TaskPeer.swift`: a quién, con qué permisos (`TaskPeer.blocked`) y la consulta (`TaskPeerCall`). Usa el `HybridRunner` de la charla, así que valen los mismos topes y el mismo libro, anotado con la tarea y el agente «consulta».
- Lo elige la persona (`TaskPermits.peer`). Los permisos se miran otra vez cada vez que arranca la tarea.
- El costo sale del libro por el identificador del pedido (`SpendLedger.spent`), así una repetición después de una pausa también cuenta.
- La app se prueba con `[solo simulador/reparto]`.

# 0.21.0

Rama `vesper-0.21.0`, build 48, salida de `vesper-0.20.0` (`ff4ce28`). Solo toca el motor del iPhone: velocidad y espera. Sale de la primera medición real, del 2 de enero.

**Medido en el iPhone de Alex** (iPhone18,2, iOS 27.3.1, 0.20.0, enchufado, Gemma 4 12B IQ3_XXS, contexto 4096, sin el acelerador puesto): escribe a 8,0 y 6,9 tokens por segundo según el grupo de textos, lee a 116, primera palabra 3,0 s, 1,33 GB usados y 5,11 GB libres, de normal a templado. El informe decía «+15 %» a favor del acelerador, pero acertó 3 tokens en toda la prueba: no puede ser mérito suyo. El orden viejo (con, sin, sin, con) supone que el calor crece parejo, y el teléfono en cambio arranca rápido y se frena.

**Segunda medición, mismo teléfono y modelo, con su acelerador** (a batería, de templado a caliente): Charla 8,5 con y 7,6 sin; Resumir 13,6 y 6,9; Razonar 14,5 y 6,8; total 11,5 y 7,1 (+63 %). Acertó 595 de 1226. En la GPU proponer de más cuesta poco, así que propone más y acierta menos que en las Mac de GitHub, y aun así gana. Charla gana poco: es el texto menos previsible y además el primero de la prueba vieja, cuando todavía estaba aprendiendo. El informe nuevo separa los aciertos por texto y trae los milisegundos por vuelta, para decidir si conviene proponer más de 5.

- **Prueba de velocidad por parejas** (`Core/PhoneTest.swift`): cada texto va dos veces seguidas, con y sin, después de uno que no cuenta. Si unas parejas suben y otras bajan, dice «Sin diferencia clara». Sin acelerador puesto, no compara. Agrega la velocidad texto por texto, la primera carga aparte de las demás y lo que tarda en prepararse la GPU (`GPUNotes`, `EngineLog`).
- **Preparar mientras escribís** (`prepareWhileTyping`): a la segunda letra carga el modelo y lee sus indicaciones. Encendido de fábrica, con su llave en Ayudas. No corre si contesta un modelo de afuera, con el iPhone caliente ni en ahorro de batería fuerte. El diagnóstico anota `adelantado_al_escribir`.
- **El acelerador en la tarjeta del modelo:** si a un Gemma 4 le falta, el botón para bajarlo está ahí mismo.

Prueba en el simulador: `solo simulador/escribiendo`. Lo que sigue es de la 0.20.0.

# 0.20.0

Rama `vesper-0.20.0`, salida de `vesper-0.19.0`. Las tareas miran fotos y crean imágenes.

- `Core/Claude/TaskPicture.swift`: en la conversación guardada queda una marca con el archivo y sus tokens; los bytes se ponen recién al mandar.
- `crear_imagen` es una herramienta que espera el sí. El modelo y el tamaño los elige la persona (`TaskPermits.pictures`); el director solo describe.
- El gasto sale de `CloudMediaRunner` a nombre de la tarea: cuenta en su límite.
- La app se prueba con `[solo simulador/imagen]`.
- Una hoja que abre otra (Studio, Tareas, conectar la PC) lo hace en `onDismiss`, no con una espera fija: en un teléfono ocupado la espera no alcanzaba.
- Es la versión que se entrega: trae lo de la 0.16.0 a la 0.19.0, que quedan como paradas intermedias con su propia rama.
- Recorridos aprobados sobre esta rama: `opus`, `tareas`, `crear`, `imagen`. Las pruebas de pantalla comparten `go`, `press`, `write`, `focus` y `clear` en `UITests/CharlaReal.swift`; al fallar dicen qué se veía.

# 0.19.0

Rama `vesper-0.19.0`, salida de `vesper-0.18.0`. Suma Studio y el atajo para conectar la PC.

- `Core/Projects.swift`: el proyecto, su carpeta (`Studio/<id>/`) y qué parte lee un modelo para cada pregunta. Los pedazos de archivos se eligen por palabras, en el iPhone y sin costo.
- `App/Engine/AppModel+Studio.swift`: une el proyecto con las charlas y las tareas. Lo que hace una tarea vuelve al proyecto con otro nombre si ya había uno igual.
- Dos permisos: el del proyecto («Puede salir del iPhone») y el de archivos de cada proveedor. Hacen falta los dos para que viaje un pedazo de archivo.
- `Core/Hybrid/PCServer.swift`: arma la dirección de Ollama, llama.cpp o LM Studio. Queda como un proveedor más.
- La app se prueba con `[solo simulador/studio]`.

# 0.18.0

Rama `vesper-0.18.0`, salida de `vesper-0.17.0`. Suma voces de afuera, imágenes y videos.

- `Core/Hybrid/CloudVoice.swift`: servicios de voz, precios, pedidos y `CloudVoiceRunner`, que aparta y anota el gasto por frase.
- `App/Engine/CloudVoiceBox.swift`: pide la frase que sigue mientras suena la anterior. Si algo falla, `SpeechReader` y `ConversationSession` siguen con la voz del iPhone.
- ElevenLabs es un proveedor aparte (`HybridSettings.eleven`): no aparece entre los que contestan.
- `Core/Hybrid/CloudMedia.swift`: imágenes y videos. Un video pendiente queda guardado en el libro de gastos y se retira sin pagar de nuevo.
- La app se prueba con `[solo simulador/crear]`.

# 0.17.0

Rama `vesper-0.17.0`, salida de `vesper-0.16.0`. Suma las tareas por etapas.

- `Core/Claude/AgentEngine.swift`: el ciclo de un agente con Claude: manda, corre herramientas, guarda después de cada paso y respeta tope, tiempo y vueltas.
- `Core/Claude/Director.swift`: qué herramientas recibe el director y qué puede cada ayudante. Un ayudante solo lee.
- `Core/Claude/TaskDesk.swift`: lleva una tarea entera y la guarda en `Tareas/<id>/tarea.json`. No sabe nada de pantallas.
- `App/Engine/AppModel+Tasks.swift`: las manos de verdad y el pedido de tiempo a iOS.
- Una dirección solo se abre si salió en una búsqueda o la escribió la persona.
- `Core/Markdown.swift` arma los bloques; `App/Design/MarkdownView.swift` los dibuja.
- La app se prueba con `[solo simulador/tareas]`.

# 0.16.0

Rama `vesper-0.16.0`, salida de `vesper-0.15.0`. Prepara a Claude Opus 5.6. El plan por versiones está en `PLAN_OPUS.md`.

- `Core/Hybrid/NativeTools.swift`: qué herramientas ofrece cada proveedor, por modelo. Agregar una es sumar una fila ahí y su forma en `ProviderWire`.
- `Core/Hybrid/Forecast.swift`: perfiles de gasto y cuánto alcanza el saldo al ritmo actual.
- El tope se aparta con el peor caso: tokens, pensamiento y cada uso de una herramienta que se cobra aparte.
- Para Claude: el historial solo crece, los bloques de pensamiento vuelven tal cual, y las marcas de caché van en lo que no cambia.
- La app se prueba con `[solo simulador/opus]`.

# 0.15.0

Rama `vesper-0.15.0`, salida de `vesper-0.14.0`. Suma los modos Automático e Híbrido. Cómo elige está en `HIBRIDO.md`.

**La 0.14.0 está entregada:** código `fa8fd3d`, IPA en la corrida 53265085781. En el simulador (Mac Intel de GitHub, Qwen 3.5 0.8B Q4_K_M, sin iPhone) pasaron `ProveedoresTests` (53263828420) y `RecorridoTests` (53263839190).

# 0.14.0

Rama `vesper-0.14.0`, salida de `vesper-0.13.0`, que ya está entregada y no se toca. Suma modelos de afuera: el diseño, las reglas de gasto y los límites están en `HIBRIDO.md`.

- La lógica se prueba con `Scripts/probar-logica.sh`, que levanta las APIs simuladas. Sin ellas, `HybridServerTests` se saltea.
- La app se prueba con `[solo simulador/proveedores]` en el commit.
- `BrainMode.offered` dice qué modos se ven: en la 0.14.0, Local y Manual.
- Nunca se llamó a un proveedor real desde las pruebas.

Lo de abajo es de la 0.13.0 y sigue valiendo.

# 0.13.0
Rama `vesper-0.13.0`, salida de `vesper-0.12.0`, que ya está entregada y no se toca. Lo que suma:
- **«Probar este iPhone»** (`Core/PhoneTest.swift`, `AppModel+PhoneTest.swift`): doce textos fijos, en el orden con, sin, sin, con acelerador, para que el calor pese igual. Deja un informe para copiar. Con esos números de Alex se decide lo siguiente. Antes de medir guarda lo ya leído de la charla abierta (`keepRead`), para no releerla después.
- **Dictado de iOS 26** (`ModernEar.swift`): opcional, apagado de fábrica. Solo se comprueba en el iPhone.
- **Ruteo corto:** si el mensaje no es un pedido, el modelo contesta `{"accion":"ninguna"}`. Con Qwen 3.5 y 3.8 9B Q4_K_M: 6 de 6 pedidos útiles, 0 de más (`058f247`). Con Gemma 4 12B IQ3_XXS: 6 de 6 y 1 de más, «me acordé de que mañana juega Boca»; esa frase ya no llega al modelo.
- **Galería y fotos del chat con miniaturas** (`RowCache.thumbnail`). Tocar una foto sigue abriendo la original.

**Pruebas en el simulador** (Mac Intel de GitHub, Qwen 3.5 0.8B Q4_K_M, sin iPhone): `RecorridoTests` pasó entero en `0742eb5` (job 163953184502), `CharlaLargaTests` en `da9bd09` y `VueltaTests` en `be419f4` (job 163971923260): después de cerrar la app retomó 348 de 409 tokens, y después de la prueba de velocidad 374 de 393. Se repite con `solo simulador/vuelta`.

**Entregada:** código `be419f4`, IPA en la corrida 52960498843.

**La espera de varios minutos en la primera respuesta del simulador** venía de llama.cpp: al abrir compila sus funciones para la placa gráfica, aunque en el simulador el modelo corra en el procesador. Las pruebas la saltean con `GGML_METAL_DEVICES=0`. En el iPhone la placa sí se usa, así que esa preparación existe. El paquete oficial de llama.cpp trae esas funciones como texto y las compila en el teléfono; iOS debería guardarlas para la próxima vez (sin medir). «Probar este iPhone» informa cuánto tarda en cargar: si es mucho, la mejora es armar un paquete propio con `default.metallib` y `ggml-tensor.metallib` ya compilados.

El próximo paso depende de los números del iPhone. Lo de abajo es de la 0.12.0 y sigue valiendo.

# 0.12.0

Para retomar el trabajo sin depender de la memoria de nadie. La versión anterior está en `CONTINUIDAD_0.11.0.md`.

## Reglas que no se tocan
- Rama `vesper-0.12.0`, creada desde `vesper-0.11.0` (`04edb4a`). `main` y `vesper-0.11.0` no se modifican. Sin PR ni merge.
- Mismo bundle id y misma carpeta de datos: se instala encima sin perder nada, y se puede volver a la 0.11.0 de la misma forma.
- No se quita ninguna función.
- Ninguna mejora se declara sin medición, y cada medición nombra modelo, tamaño, cuantización y máquina. Una máquina de GitHub no es un iPhone.
- Nada sale del iPhone sin que la persona lo pida. Un servicio con cuenta, clave o pago lo decide Alex.

## Estado
| Tema | Estado |
|---|---|
| llama.cpp v1.2.0 (b13368) | Hecho |
| Escribir de a varios tokens: repetición, acelerador de Gemma 4 y capas propias de Qwen 9B | Hecho; se mide en CI. La ganancia en el iPhone falta medirla |
| Menos RAM al escribir (`n_outputs_max`) | Hecho |
| Volver rápido a la charla | Hecho |
| Pausa con el Centro de control | Hecho; solo se comprueba en el iPhone |
| Trabajo en reposo según calor y batería | Hecho |
| Recuerdos por fecha | Hecho |
| Agenda, cuentas y almanaque | Hecho |
| Siri, Atajos y Botón de acción | Hecho; solo se comprueba en el iPhone |
| Bajar modelos probados | Hecho; la descarga en segundo plano solo se comprueba en el iPhone |
| Otro modelo en un servidor propio | Hecho, apagado de fábrica |

## Mediciones
Todas en máquinas de GitHub y en CPU. Ninguna en un iPhone. La velocidad cambia de una máquina a otra: solo se comparan filas de la misma corrida. Lo que sí se traslada es cuántos tokens acierta el borrador, los tamaños de memoria y los aciertos.

| Qué | Modelo | Antes | Ahora | Corrida |
|---|---|---|---|---|
| Memoria que reserva el motor para calcular | Qwen 3.5 y 3.8 9B Q4_K_M | 529 MB | 116 MB | `52872010071` |
| Memoria que reserva el motor para calcular | Gemma 4 12B IQ3_XXS | 555 MB | 133 MB | `52872010071` |
| Respuestas correctas del guion | Gemma 4 12B IQ3_XXS; Qwen 3.5 y 3.8 9B Q4_K_M | 12 de 12 | 12 de 12 | `52872010071` |
| Pedidos bien entendidos (ruteo) | Gemma 4 12B; Qwen 3.5 y 3.8 9B | sin medir | 10, 10 y 9 de 10. En una de dos corridas el 3.8 ofreció un recordatorio de más | `52872010071` |
| Primer token, promedio de los turnos 2 a 12 | Gemma 4 12B / Qwen 3.5 9B / 3.8 9B | 9807 / 1479 / 1178 ms | 9643 / 1436 / 1168 ms | 12B: `52872010071`; Qwen: `52880046361` |
| Primera palabra al volver a una charla | Gemma 4 E2B Q4_K_M | 1159 ms | 303 ms | `lab:vuelta/e2b` |
| Primera palabra al volver a una charla | Qwen 3.5 0.8B Q4_K_M | 969 ms | 104 ms | `lab:vuelta/qwen08` |
| Recuerdos ajenos en 98 preguntas que no los piden | Granite 278M Q8_0 | 65 | 26 | `RecallQualityTests` |
| Recuerdo buscado, en 122 preguntas | Granite 278M Q8_0 | 116 | 115 | `RecallQualityTests` |
| Recuerdo buscado, en primer lugar | Granite 278M Q8_0 | 102 | 107 | `RecallQualityTests` |
| Charla vieja buscada, en primer lugar, en 30 preguntas | Granite 278M Q8_0 | 30 | 29 | `lab:parecidos`, batería 9 |
| Otras charlas arrastradas en esas 30 / en 30 ajenas | Granite 278M Q8_0 | 15 / 3 | 1 / 1 | `lab:parecidos`, batería 9 |
| Lo mismo con 280 charlas guardadas: en primer lugar | Granite 278M Q8_0 | 26 de 30 | 29 de 30 | `testOldChats` |
| Lo mismo con 280 charlas: arrastradas / preguntas ajenas con recuerdos | Granite 278M Q8_0 | 30 / 6 | 7 / 1 | `testOldChats` |

Recorrido completo en el simulador, aprobado: trabajo `163796725815` (`b23eb26`; el código de la app es el de `5466feb`). Con una charla de 240 mensajes, seis pasadas piden entre 5,6 y 6,9 s de procesador en Mac de GitHub con Intel, y reabierta tres veces la pantalla contesta en 0,3 a 0,5 s. Esa corrida figura cancelada porque el guion no cerraba al final; las pruebas ya habían pasado.

Dos cosas en contra, para no contarlas de menos:
- **Las capas propias de Qwen ocupan:** entre 100 y 250 MB de pesos, según el archivo, más unos 80 MB de trabajo. Con ellas cargadas, el ahorro neto en un Qwen 9B queda en unos 80 a 230 MB; si descansan, vuelve a 413. En Linux la huella no sirve para comparar: la memoria reservada y no usada no cuenta, y la corrida nueva hace además el ruteo y el resumen. En el iPhone la GPU fija los bloques enteros, así que debería contar: **falta medirlo**.
- **También leen la pregunta.** Al principio eso retrasaba un 7 % el primer token; ahora la leen después de mostrarlo y la diferencia desapareció (corrida `52880046361`).

### Capas de predicción de Qwen 9B
| Modelo | Borradores | Acierto | Tokens por vuelta | tok/s en CPU (sin borrador) |
|---|---|---|---|---|
| Qwen 3.5 9B Q4_K_M | 1 | 78 % | 1,78 | 5,85 (5,94) |
| Qwen 3.5 9B Q4_K_M | 3 | 45 % | 2,35 | 4,58 (5,94) |
| Qwen 3.8 9B Q4_K_M | 1 | 77 % | 1,77 | 5,58 (5,84) |
| Qwen 3.8 9B Q4_K_M | 3 | 45 % | 2,34 | 4,42 (5,84) |

En CPU no se gana: verificar dos tokens cuesta casi el doble que uno. En una GPU cuesta bastante menos, y ahí está la ganancia posible, **sin medir**. Por eso la app mide sola: usa lo que conviene en ese teléfono y, si en 400 vueltas no sumó, deja de cargar el acelerador (`DraftLog.shouldLoad`) y prueba de nuevo cada diez aperturas.

### Acelerador de Gemma 4
| Modelo y máquina | Sin acelerador | Lo que elige la app | Al resumir | Acierto con 1 |
|---|---|---|---|---|
| E2B Q4_K_M, EPYC 7763 | 14,71 tok/s | 14,77 | 14,49 → 16,63 | 55 % |
| 12B IQ3_XXS, Xeon 6975P, política anterior | 1,81 tok/s | 1,78 | 1,83 → 1,77 | 74 % (con 3: 53 %, 2,32 tokens por vuelta) |
| 12B IQ3_XXS, Xeon 8370C, política actual | 1,25 tok/s | 1,21 | sin medir aparte | 91 % en lo que propone sola, 1,41 tokens por vuelta |
| E4B QAT, EPYC 7763 | 8,52 tok/s | 7,86 | 8,73 → 8,64 | 57 % |
| E4B QAT, Xeon 8573C, siempre 3 | 7,29 tok/s | 8,13 | 7,22 → 10,90 | 63 % |

Las primeras respuestas con un modelo nuevo salen más lentas, porque ahí prueba cantidades: 9,72 contra 13,86 tok/s en la primera de la corrida del E2B. Lo aprendido queda guardado.

## Cómo se prueba
- `swift test` en cada push (trabajo `core`), y `[solo lab:core]` para correrlo sin esperar a la Mac.
- `[solo lab:escritura/12b]` (o `e4b-qat`, `e2b-qat`, `e2b`, `qwen35`, `qwen38`, `qwen08`): velocidad al escribir con y sin borrador, y repaso token por token. Se pueden pedir varios separados por comas.
- `[grandes]`, `[motor]`: el guion de charla, 0.11.0 contra esta rama, cada una con su llama.cpp.
- `[solo lab:vuelta/e2b]`: guardar lo leído, cerrar y volver. `[solo lab:hibrido]`: «Otro modelo» contra un `llama-server` real. `[solo lab:cabeceras]`: qué GGUF de Qwen traen capas de predicción.
- `[memoria]`, `[simulador]`, `[forma]`: como en la 0.11.0.
- No hay Swift en la máquina de trabajo: todo se compila en GitHub.
- Las Mac de GitHub con Apple Silicon (`macos-26`) pueden no aparecer: cancela a los 15 minutos. Por eso se usa `macos-26-intel`, con el mismo Xcode 26.6; el IPA es igual, para arm64.

- El simulador de GitHub (Mac Intel, todo en CPU) tarda minutos en dar la primera respuesta después de instalar: el motor escribe en unos 40 s y el resto es espera. En la 0.11.0 también pasaba (141,6 s en una Mac con Apple Silicon). Desde `1ba45b0` la consulta a iOS por el motor de memoria va en un hilo aparte y no puede demorar una respuesta.

- `[solo simulador/recorrido]`: solo el recorrido, sin la charla larga.
- `[solo simulador/charla-antes]`: lo mismo con la pantalla del chat de `1ba45b0`, para comparar.
- `[solo simulador/charla]`: solo la pantalla del chat con 240 mensajes, sin modelo. Mide el procesador que pide quieta y al recorrerla, y que responda después de cerrar y reabrir.
- **La pantalla del chat no guarda en `@State` nada que salga de medir las filas.** Hasta `3ef2055` (y en la 0.11.0) lo hacía siempre: cada medida redibujaba la charla entera, y al reabrir una charla larga el hilo principal podía no terminar nunca (corrida `52891263153`). Ahora se mide solo al elegir burbujas, y lo caro de cada fila queda en `RowCache`.

## Próximos pasos, por valor
1. Medir en el iPhone (`PRUEBAS_0.12.0.md`) y ajustar con esos números.
2. Reconocedor de voz nuevo de iOS 26 (`SpeechTranscriber`), como opción.
3. Un juego de pruebas de memoria con charlas de muchos mensajes: el de 280 charlas tiene un intercambio en cada una.
