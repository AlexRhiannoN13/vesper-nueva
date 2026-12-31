# VESPER Nueva · Arquitectura

## Principio

La charla, la memoria y la voz corren en el iPhone, sin cuentas. Usan internet solo la búsqueda y las imágenes de FLUX, a pedido y con las claves de cada persona si hacen falta. Ningún botón decorativo ni función simulada: si algo no existe todavía, la app no lo muestra y VESPER lo dice.

## Capas

| Carpeta | Qué hay | Se prueba |
|---|---|---|
| `Core/` | Lógica pura, sin UIKit/SwiftUI ni llama.cpp: limpiador de respuestas (Gemma 4), plantilla de prompt, recorte de historial, charlas, ajustes, registro de modelos, lector de cabecera GGUF, diseño del inicio, diagnóstico con redacción. | `swift test` (Linux y macOS) |
| `App/Engine/` | `LlamaEngine` (actor sobre llama.cpp b13368 (v1.2.0)), `AppModel` (estado de la app), `DeviceInfo`. | En el iPhone (`docs/PRUEBAS_PASO1.md`) |
| `App/Design/` | `VesperKit`: colores Obsidiana, estrella Venus, tarjetas, botones, fondo. Copiado del VESPER anterior (solo diseño). | — |
| `App/Shell/` | Inicio (tarjeta Chat + menú ☰ + «Editar interfaz»), Chat, Modelos, Configuración. | En el iPhone |

### Navegación

El VESPER anterior no tenía barra de pestañas real: tenía un inicio con tarjetas y un menú ☰ arriba a la derecha. Se mantiene ese diseño. `Core/Features.swift` es la lista única de módulos: agregar **Memoria** o **Voz** es sumar un `case` (título, ícono, color, si va en el inicio o en el menú) y su pantalla en `RootView.screen(for:)`. No hay tarjetas de relleno.

## Paso a paso

1. **Paso 1 (0.1.0):** chat GGUF con streaming, Detener, charlas guardadas, importar modelos (E4B y 12B), Configuración, diagnóstico de metadatos.
2. **Paso 2 (0.2.0, build 2):** pieles, voz (leer en voz alta y dictado local), flechita de la cabecera y arreglo del teclado. Ver «Cambios de la build 2».
3. **Paso 3 (0.3.0, build 3):** «Pensar antes de responder», «Retomar» y fecha y hora en cada mensaje. Ver «Cambios de la build 3».
4. **Paso 4 (0.4.1, build 4):** igual que 0.4.0, y en el «+» el interruptor se llama Pensar+. Ver «Cambios de la build 4». Sin memoria.
5. **0.5.2, estable.** Pensar+ vuelve al comportamiento de la 0.4. Se conserva solo el corte de la 0.5.1: si el pensamiento no llega a la respuesta, se detiene. La verificación exhaustiva quedó cerrada y no sigue. No cambia el modo normal, la temperatura ni el tope de pensamiento.
6. **0.6.0.** Solapa Imágenes: FLUX.2 klein con la clave de Cloudflare en el Llavero, o Image Playground. La configuración queda guardada.
7. **0.7.1.** Varias fotos en el mismo mensaje, si el modelo tiene mmproj, y un PDF o TXT.
8. **0.8.1, paso 8.** El límite de fotos se cuenta con el mmproj antes de mandar, con la marca real del proyector, junto con el sistema, la charla y el texto. Si no entran, no se guarda el mensaje. La charla se acomoda al lugar que queda después de las fotos. Varios PDF y TXT, con el corte exacto. Formato de resumen medido por la app. Al copiar, [Foto 1] y [Archivo: nombre].
9. **0.9.8, paso 9.** Conversación. No corta al oír «chau». Cierra solo si el último mensaje de quien habla es corto y es una despedida, y VESPER también se despidió (una marca ⟦c⟧ al final, que no se muestra ni se lee; si falta pero los dos se despidieron, igual vale). Recién cuando termina de decirlo abre el micrófono y espera 3 segundos. Si hay voz, sigue la misma charla. Si no, corta. «Le dije chau a mi vieja» no es una despedida. El dictado del campo sigue sin mandar solo. Todo en el iPhone.
10. **0.10.0, paso 10.** Agenda. Si el pedido es claro, la app pone la alarma, el evento en Calendario o el recordatorio, y VESPER solo confirma el recibo. Si falta un dato, pregunta y no dice que ya lo hizo. En Configuración, al bajar, una flecha chica arriba a la izquierda vuelve sin tener que subir. Sin memoria todavía.
11. **0.10.1.** La alarma suena de verdad (AlarmKit), aunque el iPhone esté en silencio y aunque VESPER esté abierta. Si el iPhone no deja esa alarma, queda un aviso y el recibo lo dice. Calendario y Recordatorios no cambian.
12. **0.10.2.** Mover una reunión (de las 15 a las 16) desplaza el evento y conserva la duración: queda 16:00–17:00, no 15:00–16:00. Un recordatorio puede ir sin alerta, con alerta a la hora, o urgente; urgente sin hora no inventa una alarma. La flecha de Configuración usa el desplazamiento real del scroll.
13. **0.10.3.** El nombre es el texto entre comillas, o lo que sigue a «que diga» / «con el nombre». «Al mediodía» es las 12.
14. **0.10.4.** El nombre también se entiende sin comillas («que se llame», «ir de compras»). Las horas se pueden decir con palabras.
15. **0.10.5.** La confirmación de la agenda no la escribe el modelo. La app deja en la charla «Listo…» o «No quedó…» después de ejecutar. Crear, mover y la alerta no cambiaron.
16. **0.10.6.** «Cambia el horario de Ir de compras para las 12» mueve ese evento por el nombre, aunque no diga «turno». La duración se conserva. Si la frase no es un pedido de agenda, el modelo no puede decir «Listo».
17. **0.10.7.** Menú Agentes, una sola tarjeta: Agenda, el mismo lector de la 0.10.6. «Activo» solo después de un «Listo» real. Apagada, no recibe pedidos y la app dice que no puso nada. No consulta ni borra.
18. **0.10.8.** En el inicio, Agentes queda al lado de Imágenes y Ajustes en la fila de abajo: Ajustes abre la misma Configuración. «Creame una imagen de…» usa el motor ya guardado (FLUX o Apple) y deja el archivo en el chat y en Imágenes. El modelo no la crea.
19. **0.10.9.** Un pedido largo («Generá una imagen de…», más de ochenta palabras) también lo toma la app. El botón de probar Imágenes usa el mismo color que el de Agenda.
20. **0.10.10.** La confirmación de una imagen es una línea, sin el prompt. En el chat, tocarla la abre y se puede guardar. «Guardar en Fotos» pasa a «Guardando…» y después «Guardada». El nombre del globo se cambia en Ajustes. La estrella de VESPER va adentro del globo, pegado a la izquierda.
21. **0.10.11.** «Crear una imagen cinematográfica de…» (sin el «imagen de») también lo toma la app. Si no, el modelo copiaba un «Listo» viejo y no había imagen.
22. **0.10.12.** Agente Búsqueda. «Busca…» lo hace la app. Brave, con la clave en el Llavero y un switch. Apagado, Wikipedia y DuckDuckGo, sin clave. «Listo» solo si hay enlaces reales. El modelo no inventa resultados.
23. **0.10.13.** La búsqueda contrasta fechas y aparta la nota que no coincide. Gemma contesta en prosa, sin listar. Abajo, «Busqué en internet» abre las fuentes y el aviso de la que quedó desfasada. Agenda e Imágenes no cambian.
24. **0.10.14.** Solapa Memoria. «Memorizar» o «Memorizá algo de Mora» guarda una ficha en ese grupo y no pisa las anteriores. También se crea a mano. En la charla entra solo el pedazo que pega con la pregunta. El switch apaga lectura y escritura sin borrar. Agenda, búsqueda e imágenes no cambian.
25. **0.10.15.** Solo Qwen 3.5. Con Pensar apagado, el `<think>` queda cerrado en el prompt y responde directo. Prendido, el tope se cierra con `</think>`, no con el de Gemma. Gemma no cambia.
26. **0.10.16.** El mismo cierre vale para Qwen 3.8 (el 9B Q4_K_M). El 3.5 y Gemma no cambian.
27. **0.10.17.** Medir generaciones y exportar el diagnóstico.
28. **0.11.0.** Motor, memoria, datos, voz y búsqueda nuevos. Ver «Cambios de la 0.11.0».
29. **0.12.0.** Escribe de a varias palabras, usa menos RAM, vuelve rápido a la charla y recuerda por fechas. Ver «Cambios de la 0.12.0».

## Motor

- llama.cpp b13368 (v1.2.0) por `swift-llama-cpp` (commit fijo) y XCFramework verificado por SHA-256 (`Scripts/prepare-swiftllama.sh`).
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

- **Datos locales, solo en el sandbox de la app:** charlas, fichas e índice de memoria (`vesper.sqlite`; hasta la 0.10.17, `chats.json` y `memory.json`), registro de modelos (`models.json`) y modelos (`Models/`, excluidos del backup de iCloud) en Application Support/VESPER-Nueva. Ajustes en UserDefaults.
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

## Cambios de la build 2 (0.2.0)

### Pieles (solo visual)
- `Core/Appearance.swift`: `SkinFamily` (Obsidiana, Rose & Lavender clara, Dark Violet, Color Studio), `AccentCatalog` (6 acentos) y `SkinTokens.resolve`, con los mismos colores del VESPER anterior. Solo Color Studio deja elegir el acento.
- Contraste: los colores que se usan como **texto** (`muted`, `ok`, `warn`, `danger`, `venusText`, `sendText`) se ajustan solo lo necesario para llegar a 4,5:1 sobre fondo, tarjeta y superficie elevada (`Contrast.ensure`). Los rellenos (`venus`, `send`) no cambian y el texto sobre ellos es negro sólido (`VK.onAccent`). Una prueba recorre **todas las pieles × todos los acentos**.
- Diferencia con el VESPER anterior: ahí la piel clara tenía grises y rosas de bajo contraste (3:1 y menos) y detalles fijos (sombra, borde, campo de texto, tarjeta del inicio) pensados para fondo negro. Acá esos detalles dependen de la piel (`VK.edgeHigh`, `VK.shadow`, `VK.field`, `VK.heroFill`, `VK.onAvatar`).
- Aplicación en vivo: `VK` lee la piel activa (`VK.apply`) y la raíz usa `.id(skinKey)`; la pila de navegación vive en `RootView.path` (afuera del `id`), así que cambiar de piel desde Configuración no te saca de Configuración. `preferredColorScheme` sigue a la piel (claro solo en Rose & Lavender).
- Se guarda en UserDefaults (`vesper.nueva.appearance.v1`).

### Voz (solo iOS local, sin red ni APIs pagas)
- `App/Engine/SpeechReader.swift`: `AVSpeechSynthesizer`. Sesión de audio `.playback`/`.spokenAudio` con `duckOthers`; se libera con `notifyOthersOnDeactivation`. Se corta al salir del chat, al enviar otro mensaje, al elegir/crear charla, al pasar a segundo plano y antes de dictar.
- `Core/Voice.swift`: `VoiceSettings` (voz para leer, velocidad 0,30–0,60, leer solo: apagado de fábrica; `conversationVoiceID` reservado para el paso 6, sin pantalla ni uso), `VoiceCatalog` (solo español; es-AR, es-419, es-ES primero; calidad), `SpeechText.prepare`.
- **Qué se lee:** solo el texto visible y limpio. `SpeechText.prepare` lo vuelve a pasar por `ReplySanitizer` (el mismo limpiador de siempre) y saca símbolos de Markdown. Si no queda nada, no hay botón.
- La muestra de voz (`preview`) usa un `AVSpeechUtterance` aparte: no toca `VoiceSettings`.
- `App/Engine/Dictation.swift`: `SFSpeechRecognizer` con `requiresOnDeviceRecognition = true`. Prueba es-AR, es-419, es-MX, es-ES, es-US, es-CL, es-CO y usa el primero con reconocimiento local disponible; si ninguno, avisa y **no dicta** (no hay camino por la red). El texto va al campo; se envía a mano. Permisos de micrófono y reconocimiento con textos en castellano en `Info.plist`.
- **Privacidad:** `DiagEvent.Kind` suma `speechStarted/speechFailed/dictationStarted/dictationFailed`, solo con un código (`lectura_manual`, `en_el_iphone`, `sin_dictado_local`…) y milisegundos. No existe campo de texto; `Redactor.code` reemplaza cualquier texto que se cuele. Pruebas en `DiagnosticsTests`.

### Flechita de la cabecera
- `InterfacePrefs.modelRowOpen` (UserDefaults): pliega/muestra la fila «modelo · Local · estado». Mismo ícono (`chevron.down` que gira) y mismo comportamiento que en el VESPER anterior.

### Teclado
- Causa raíz: `VKKeyboardDismiss` usaba `ToolbarItemGroup(placement: .keyboard)`. En iOS 26 esa barra se dibuja como un botón de vidrio flotante («Listo») que cambia de lugar según el teclado (letras, numérico, barra de sugerencias/pegado) y tapa el compositor.
- Arreglo: se eliminó la barra de teclado de todo el proyecto. `VKKeyboardDismiss` ahora solo hace `scrollDismissesKeyboard(.interactively)`. El botón para cerrar el teclado es un elemento normal **dentro** del compositor (Chat), dentro de la tarjeta (Indicaciones privadas) o en un `safeAreaInset` al pie de la hoja (editores del inicio): ocupa su propio lugar, no flota y no puede tapar enviar ni el micrófono.

### Versión
0.2.0 (build 2). El CI verifica versión, build y los dos textos de permisos.

## Cambios de la build 3 (0.3.0)

### Pensar antes de responder (modo real de Gemma 4)
- **Evidencia de las plantillas oficiales** (`chat_template.jinja` de google/gemma-4-E4B-it y google/gemma-4-12B-it):
  - Las dos: `{%- if enable_thinking is defined and enable_thinking -%} {{- '<|think|>\n' -}}` justo después de abrir el primer `<|turn>system\n`.
  - Las dos: la macro `strip_thinking` saca `<|channel>…<channel|>` de los turnos del modelo en el historial.
  - Solo la del 12B: en el comienzo del turno del modelo agrega `<|channel>thought\n<channel|>` (bloque de pensamiento vacío) **solo si `not enable_thinking`**. La del E4B nunca lo agrega. Es la única diferencia entre los dos archivos.
- `Gemma4Template.render(..., thinking:)` reproduce eso: con pensamiento, el primer turno de sistema empieza con `<|think|>\n` y **no** se pone el bloque vacío. No es una instrucción en el prompt. Una prueba compara contra la plantilla oficial (paridad) con y sin pensamiento.
- Al cargar el modelo, `ThinkingSupport.evaluate` lee la plantilla que trae el GGUF (`tokenizer.chat_template`) y exige que tenga `<|think|>` y que `<|think|>`, `<|channel>` y `<channel|>` sean tokens únicos del vocabulario. Si no, Configuración dice por qué y el interruptor queda deshabilitado. El interruptor (`EngineSettings.thinking`) arranca apagado y se guarda; las configuraciones viejas se leen igual.
- **El pensamiento no se muestra nunca:** el streaming, el texto guardado, lo copiado y lo leído en voz alta pasan por el mismo `ReplySanitizer`; `ChatThread.promptHistory` limpia los turnos viejos con `stripThinking` + `ReplySanitizer`, así el historial no lleva pensamiento.
- **Métricas reales:** `ThinkingMeter` cuenta token a token cuántos van dentro del pensamiento y cuántos son respuesta, y el tiempo hasta el primer texto visible (desde que empieza la generación, con el proceso del prompt incluido). Debajo de cada respuesta: «pensó N tok · respuesta M tok · 1.ª palabra X s de Y s».
- **Presupuesto (`GenerationBudget`):** la respuesta conserva siempre su «Máximo de respuesta». Con pensamiento se suma un tope aparte: `min(4096, max(512, contexto/4))` (1024 con 4096, 2048 con 8192). Al prompt le queda `contexto − (respuesta + pensamiento) − 32`. Si el pensamiento llega a su tope sin cerrarse, el motor mete el token real `<channel|>` y sigue con la respuesta (se marca «pensamiento cortado en su tope»). Así la respuesta nunca se queda sin lugar por pensar.
- Estado en pantalla: «Cargando el modelo…», «Procesando el mensaje…», «Pensando… N tok · X s» (cifras del motor) y «Escribiendo…». Sin barras de progreso inventadas.

### Retomar
- Cada respuesta nueva se guarda marcada como interrumpida («app_cerrada») desde el principio y el texto visible se guarda cada ~1,5 s. Al pasar a segundo plano se guarda en el acto («segundo_plano»). Si termina bien, la marca se borra. Así, al volver (también después de que iOS o el usuario cierren la app) queda «Respuesta interrumpida» con el botón **Retomar**.
- Solo se puede retomar la **última** respuesta de la charla (`ResumePlan.canResume`).
- **Cómo sigue:** el historial hasta antes de esa respuesta + el texto ya confirmado como **comienzo del turno del modelo** (prefill: `<|turn>model\n` + texto; sin turno nuevo). El modelo sigue desde ahí y `ResumeMerge.combine` agrega solo lo nuevo: si el modelo repite el final ya escrito (solapamiento de 12 a 400 caracteres) o reescribe todo desde el principio, se descarta lo repetido. El texto confirmado nunca se borra.
- **Con pensamiento:** si ya había texto visible, el prefill lleva antes el bloque de pensamiento vacío (`<|channel>thought\n<channel|>`) y el modelo sigue la respuesta sin volver a pensar. Si se cortó mientras pensaba (nada visible), se genera de nuevo desde cero (y vuelve a pensar si está encendido): el pensamiento a medias nunca se guarda.
- **Importante:** retomar **rearma el contexto**; no es el estado guardado del motor (la caché KV no se guarda en disco). La continuación puede no ser idéntica a lo que habría escrito sin la interrupción.
- El botón Detener sigue como antes: se corta con aviso (o queda lo escrito), sin Retomar.

### Fecha y hora en cada mensaje
- La app (no el modelo, no es una herramienta) arma en el momento de enviar: «Fecha y hora actuales del iPhone (las pone la app en este mensaje): sábado 5 de diciembre de 2026, 22:20, hora de Buenos Aires (UTC-3).» (`ClockLine`, formato es-AR con la zona del iPhone).
- **Dónde va:** como turno de sistema propio justo antes del último mensaje del usuario, no dentro del primer sistema. Motivo: el motor reutiliza lo ya procesado (caché KV) mientras el comienzo del prompt sea igual; si la hora cambiara el primer turno, cada mensaje recalcularía toda la charla. No se guarda en la charla ni pasa al historial: cada mensaje lleva solo la hora de ese momento.
- La persona dice que use ese dato para fecha, día u hora y que nunca invente otra.
- El diagnóstico no la registra (solo metadatos).

### Contexto
- Configuración tiene «Usar 8192» a un toque. Cuando el `PromptBuilder` deja afuera mensajes viejos, aparece un **aviso dentro del chat** (no un cartel que se va) cada vez que el número crece, con la sugerencia de 8192.

### Pruebas
- `Build3Tests`: plantilla con pensamiento (paridad, sin bloque vacío, sin pensamiento en el historial, limpiador), `ThinkingMeter`, `ResumePlan`/`ResumeMerge` (prefill, sin duplicar, reescritura completa), `ClockLine` con relojes y zonas fijas, aviso de mensajes viejos.

### Versión
0.3.0 (build 3). Protocolo de pruebas en `docs/PRUEBAS_PASO3.md`.

## Cambios de la build 4 (0.4.0)

Solo interfaz. No cambia la temperatura, el prompt base ni los parámetros del modelo. No hay memoria: eso va en su propia build.

### Scroll
- Causa raíz: cada cambio de `streamingText` y de la cantidad de mensajes hacía `scrollTo("fin")` sin mirar dónde estaba el usuario, así que no se podía leer para arriba mientras VESPER escribía.
- `ScrollFollow`: se sigue el final solo si ya se estaba abajo (a 64 puntos o menos) y no se están eligiendo burbujas. El dedo y la inercia de después cuentan como del usuario; el crecimiento del texto, no.
- Si subís, aparece una flecha «Ir a la última línea». Enviar un mensaje o abrir otra charla vuelve a bajar.

### «+» con Pensar
- El botón «+» del compositor abre el mismo interruptor `settings.thinking` que Configuración. Gris si hay una respuesta en curso o si el modelo cargado no admite pensar (`ThinkingSwitch`). Si todavía no se cargó, no se pone gris: se comprueba con la plantilla, igual que la tarjeta.
- No hay botón de adjuntar. Eso es la build de adjuntos.

### Elegir burbujas
- Mantener apretado entra en selección (también «Elegir varias» en accesibilidad). Toque para sumar o sacar. Arrastrar sobre los círculos suma, no saca. «Todas» / «Ninguna».
- Copiar y Compartir arman el texto en el orden de la charla (`ChatCopy`): «Vos», «VESPER» o «Aviso». Los avisos no se firman como si los hubiera dicho VESPER. No se copian cifras del motor ni pensamiento: entra el mismo texto visible de la burbuja.
- Con una sola burbuja, «Seleccionar parte del texto» abre el selector del sistema.
- No hay papelera: borrar mensajes no existe en esta build y no se simula.
- Nada de esto se anota en Diagnóstico.

### Pruebas
- `Build4Tests`: umbral del scroll, no seguir si se está leyendo o eligiendo, cuándo el interruptor queda gris, orden de copiado, «Todas», arrastre que no desmarca, avisos etiquetados como «Aviso».

### Versión
0.4.0 (build 4). Protocolo en el iPhone: `docs/PRUEBAS_PASO4.md`.

## Cambios de la 0.11.0

### Quién hace qué
| Archivo | Tarea |
|---|---|
| `AppModel.swift` | Estado publicado. Sin lógica de trabajo. |
| `AppModel+Models` | Importar, elegir y cargar modelos. |
| `AppModel+Chats` | Abrir, cambiar y borrar charlas. |
| `AppModel+Requests` | Reglas directas, herramientas y propuestas. |
| `AppModel+Replies` | Armar y generar una respuesta. |
| `AppModel+Idle` | Índice, resumen y adelanto con la app quieta. |
| `AppModel+Data` | Respaldo y ciclo de vida. |
| `ChatPersistence` | Única puerta a la base, en su cola. |
| `MemoryEngine`, `EmbeddingEngine` | Recordar y vectores. |
| `AuxiliaryModel` | Clasificar y proponer: modelo de Apple o GGUF con gramática. |
| `PageReader`, `DocumentReader` | Páginas web y archivos (con OCR). |
| `DuplexAudio` | Hablar y escuchar con cancelación de eco. |

### Caché del motor
- Lo que cambia en cada mensaje (hora, recuerdos, indicaciones de búsqueda, despedida) va pegado al último mensaje (`TurnContext`). El comienzo queda igual y se reutiliza.
- Pensar ya no se apaga solo con memoria o búsqueda: cambiaba el primer turno y tiraba toda la caché.
- Gemma 4 tiene ventana deslizante y Qwen 3.5 un estado que no se puede deshacer. En los dos casos se guarda un punto antes del mensaje nuevo y se vuelve a él (`PrefixReuse`, `LlamaEngine.rewind`). Si no se puede volver de forma segura, se procesa de nuevo.
- Con la app quieta, la última respuesta queda procesada tal como va a entrar en el próximo mensaje (`settle`). Se corta apenas se escribe.
- Los pedidos internos (`auxiliary`) se apoyan en la charla y al terminar vuelven atrás.
- `LoadPlan` mira la memoria libre antes de crear el contexto: primero baja a caché q8_0 y después achica el contexto.

### Datos
- `vesper.sqlite` (WAL). Se escribe solo lo que cambió (`ArchiveDiff`). El texto de los archivos va en su tabla. Las charlas que no están abiertas no ocupan memoria.
- Migración: una transacción, se relee todo y se compara; si algo no coincide, no se escribe nada. `chats.json` y `memory.json` quedan de copia hasta que la persona los borre. Si se vuelve a la 0.10.17 y se escribe ahí, al regresar se suman esos mensajes.
- Si la base no abre, la sesión se guarda en archivos aparte y se suma después.

### Memoria
- Cada ficha y cada intercambio es una unidad del índice, con texto completo (FTS5) y vector. `MemoryRecall.rank` mezcla ambos y descarta lo que no viene al caso.
- Vectores: GGUF de embeddings si se importó uno; si no, las frases en español de iOS; si no, el modelo de contexto de iOS; si no, solo palabras.
- Consolidar nunca redacta: une oraciones que ya existen o deja la ficha nueva. La vieja se puede recuperar.

### Resumen
- Antes de llenar el contexto, la parte vieja pasa a un resumen que escribe el modelo. La app agrega textuales las frases con nombres y números que el resumen no trajo (`KeyFacts`). Los mensajes originales no se tocan.

### Ruteo
1. Reglas directas, solo para pedidos claros. 2. Si el mensaje huele a pedido, el modelo devuelve un JSON de forma fija. 3. La app comprueba que cada dato esté en el mensaje, vuelve a leer la hora con el lector de siempre y pregunta. Nada se ejecuta sin un sí.

### Web
- Solo https a nombres públicos, sin cookies ni JavaScript, con tope de 2 MB y 9 segundos; las redirecciones pasan por el mismo control. El texto entra marcado como dato. La app borra las citas que no apuntan a una fuente.

### Respaldo
- AES-256-GCM, clave por PBKDF2-SHA256 con 600.000 vueltas y sal al azar. Restaurar suma; no pisa.

### Lo que iOS no da
- **GPU en segundo plano:** iOS 26 la ofrece solo donde `BGTaskScheduler.supportedResources` incluye `.gpu`; las pruebas publicadas en iPhone 15 Pro y 16 Pro dieron que no. Por eso la pantalla no se apaga mientras responde y sigue «Retomar».
- **Más memoria (`increased-memory-limit`):** depende de con qué se firme. El IPA principal va sin el permiso para que instale con cualquier firma.

## Cambios de la 0.12.0

### Quién hace qué
| Archivo | Tarea |
|---|---|
| `Core/Drafting.swift` | `DraftPace` mide y elige cuántos tokens proponer; `EchoDraft` propone repitiendo lo ya escrito. |
| `App/Engine/Drafter.swift` | Los dos aceleradores: `Drafter` (Gemma 4, archivo aparte, `gemma4-assistant`) y `HeadDrafter` (las capas de predicción que ya vienen dentro del GGUF de Qwen 3.5 y 3.8 de 9B). |
| `Core/KVSnapshot.swift` | Ficha de lo ya leído de una charla, para volver rápido. |
| `Core/IdlePlan.swift` | Qué trabajo se adelanta según calor, batería y modo de bajo consumo. |
| `Core/PastTalk.swift` | «¿De qué hablamos el martes?»: fecha, tema y nota. |
| `Core/AgendaAsk.swift` | «¿Qué tengo mañana?»: qué leer y cómo contestarlo. |
| `Core/ExactFacts.swift` | Cuentas y almanaque exactos. |
| `Core/RemoteAsk.swift`, `RemoteRunner`, `RemoteViews` | Otro modelo en un servidor propio. |
| `Core/ModelCatalog.swift`, `ModelDownloader` | Archivos probados, con SHA-256. |

### Escribir de a varios tokens
- Un borrador propone los próximos tokens y el modelo grande los comprueba en un solo lote. En cada lugar se muestrea igual que siempre; si coincide con lo propuesto, se sigue; si no, vale lo muestreado y se tira el resto. Lo que se escribe lo decide siempre el modelo grande.
- Tres fuentes: repetir lo que siguió la última vez que aparecieron estos cuatro tokens (sin archivo, sirve al copiar o citar), el acelerador de Gemma 4, que lee la caché del grande y no escribe en ella; y las capas de predicción de Qwen.
- Las de Qwen tienen su propia caché: hay que mostrarles cada token que lee el grande, junto con lo que el grande «pensaba» en el anterior (`llama_set_embeddings_nextn` sin máscara). `HeadDrafter.follow` lo junta y lo procesa pegado a la próxima pregunta, para no pagar una vuelta aparte. Cuesta una capa más de las 32 al leer y una caché de una capa; si no hay memoria de sobra, no se activan.
- `DraftPace` aprende en el iPhone tres cosas: cuánto tarda una vuelta con cada cantidad de propuestos (no es una recta: hay chips que hacen cuatro casi al costo de dos), cuánto tarda el borrador, y cuántas veces acierta cuando dice estar así de seguro. Un token se propone solo si lo que se espera ganar por milisegundo supera lo que ya se viene logrando. Así se suelta al copiar o listar y se frena en la charla libre, palabra por palabra. Si no rinde, queda escribiendo de a uno, como en la 0.11.0.
- Gemma vuelve atrás borrando de la caché. Qwen 3.5 y 3.8 usan `n_rs_seq` (copias del estado de los últimos tokens).
- A temperatura 0 el texto puede no ser idéntico letra por letra: el tamaño del lote cambia el redondeo de punto flotante, y en un empate gana otro token. `Tools/Laboratorio/escritura` repasa cada token de a uno y dice cuán cerca estaba.

### RAM
- `n_outputs_max`: el motor reservaba lugar para las probabilidades de todo un lote de 512 tokens. Ahora reserva las que usa (una, más las del borrador).

### Volver rápido
- Al pasar a segundo plano se guarda en disco lo ya leído de la charla (`llama_state_seq_save_file`). Si iOS cerró la app, al volver se trae en vez de leer todo de nuevo. Se usa solo si coinciden motor, archivo del modelo, charla, indicaciones, contexto y precisión. Se borra al borrar la charla o el modelo, queda fuera de la copia de iCloud y se apaga en Configuración.

### Interrupciones
- Con el Centro de control, un cartel o una llamada encima, la app queda «inactiva»: antes se cortaba la respuesta; ahora el motor espera y sigue. Solo se corta de verdad en segundo plano, donde iOS no deja usar la GPU.

### Memoria por fechas
- La fecha la lee `PastTalk` sin el modelo. Con fecha, se buscan solo las charlas de ese período; el tema ordena adentro. Si no hay nada, la nota le dice al modelo que no hay nada, para que no invente.

### Recuerdos de más
- `AskKind` mira la forma de la pregunta. Un saludo no busca nada. Una de cultura general («¿qué es pilates?») necesita más parecido para traer una ficha, salvo que nombre un grupo de la memoria. Con esos datos se volvieron a elegir los umbrales de Granite para las fichas (`cardFloor`, `cardCeiling`); los de las charlas no cambiaron.
- Granite Embedding 278M Q8_0, cinco baterías inventadas (122 preguntas propias, 98 ajenas), en GitHub. Antes: 116 encontradas, 102 en primer lugar, 65 ajenas con recuerdos de más, 2,4 fichas por pregunta. Ahora: 115, 107, 26 y 1,4. Los números se eligieron con las tres primeras baterías; las otras dos se escribieron para comprobarlos.
- Se compararon EmbeddingGemma 300M, Harrier 270M y e5 small. EmbeddingGemma encuentra lo mismo que Granite, no trae menos de más y tarda casi el doble: queda Granite. Los otros dos rinden menos.
- `RecallQualityTests` repite esa cuenta en cada push con los parecidos guardados, sin bajar el modelo.

### Agenda, cuentas
- La respuesta sobre la agenda la arma la app con lo que devuelve EventKit. Los títulos pueden ser de otra persona: van en un renglón y cortados.
- Las cuentas y las fechas se calculan con `Decimal` y `Calendar`, y van como nota del turno.

### Lo que dejó la revisión del código
- El motor ya no manda trabajo a la GPU con la app en segundo plano mientras lee un mensaje largo. Metal no se recupera de ese error: si pasa, la próxima carga arma el motor de nuevo.
- La agenda y «¿de qué hablamos?» solo contestan si la pregunta es sobre eso. Las pruebas tienen una lista de frases de todos los días que no tienen que atrapar.
- Las descargas se mueven a su lugar en vez de copiarse: no hace falta el doble de espacio. Cada dirección apunta a un commit fijo. iOS no despierta la app con el teléfono bloqueado.
- La clave de «Otro modelo» es de un servidor: si se cambia la dirección, no viaja al nuevo.
- Borrar una charla la borra también de la memoria del motor.

### Otro modelo (parte híbrida)
- Apagado de fábrica. Manda solo lo que muestra la hoja, a la dirección que escribió la persona, después de tocar Enviar. Nunca van las indicaciones privadas, la memoria, los archivos ni las fotos. Fuera de la red de casa exige https; no sigue desvíos; la clave va en el Llavero; si el texto parece tener una clave o una tarjeta, no sale.
- No hay ruteo automático: decidir solo qué es «difícil» y qué es «privado» falla en los dos sentidos, y el costo de un error de privacidad no se deshace.
