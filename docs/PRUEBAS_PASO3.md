# Pruebas de aceptación · Paso 3 (build 3, versión 0.3.0) en el iPhone

Qué trae: «Pensar antes de responder» (modo de pensamiento real de Gemma 4), «Retomar» una respuesta interrumpida y la fecha y hora del iPhone en cada mensaje. Sin memoria, sin alarmas, sin herramientas: eso es para más adelante.

Antes de empezar: Configuración → Acerca de dice «0.3.0 · paso 3».

## 1. Comparación con y sin pensamiento (protocolo)

Objetivo: ver si pensar mejora las respuestas, cambiando **una sola variable**.

Condiciones fijas (no tocar nada más entre las dos pasadas):

- Mismo modelo y mismo archivo: **Gemma 4 12B IQ3_XXS** (el mismo GGUF, misma versión).
- Contexto **8192** (Configuración → Contexto → «Usar 8192»).
- Misma temperatura, mismo «Máximo de respuesta», mismas indicaciones privadas, misma GPU. Anotá los valores: temperatura ____ · máximo de respuesta ____ · GPU ____.
- Los mismos **12 ejercicios de lógica**, con el mismo texto exacto, en el mismo orden.
- Cada ejercicio en un **chat nuevo** (así ningún ejercicio ve al anterior).
- Pasada A: «Pensar antes de responder» **APAGADO**. Pasada B: **ENCENDIDO**. Nada más cambia.
- Pedí en cada ejercicio que VESPER diga su confianza (0–100 %).
- Ejercicio 10: la combinación correcta es **A falsa, B verdadera, C falsa**.

De cada respuesta, abajo de la burbuja salen las cifras reales del motor: «pensó N tok · respuesta M tok · 1.ª palabra X s de Y s».

### Tabla de resultados

Calibración: ¿la confianza declarada coincide con el acierto? (alta y acertó / baja y falló = bien calibrada; alta y falló = mal calibrada).

| # | Pasada | Acierto (sí/no) | Errores de razonamiento | Confianza declarada | Calibración | Tiempo 1.ª palabra / total | Tokens pensados | Tokens respuesta |
|---|--------|-----------------|-------------------------|---------------------|-------------|----------------------------|-----------------|------------------|
| 1 | A (apagado) | | | | | | 0 | |
| 1 | B (encendido) | | | | | | | |
| 2 | A | | | | | | 0 | |
| 2 | B | | | | | | | |
| 3 | A | | | | | | 0 | |
| 3 | B | | | | | | | |
| 4 | A | | | | | | 0 | |
| 4 | B | | | | | | | |
| 5 | A | | | | | | 0 | |
| 5 | B | | | | | | | |
| 6 | A | | | | | | 0 | |
| 6 | B | | | | | | | |
| 7 | A | | | | | | 0 | |
| 7 | B | | | | | | | |
| 8 | A | | | | | | 0 | |
| 8 | B | | | | | | | |
| 9 | A | | | | | | 0 | |
| 9 | B | | | | | | | |
| 10 | A | | | | | | 0 | |
| 10 | B | | | | | | | |
| 11 | A | | | | | | 0 | |
| 11 | B | | | | | | | |
| 12 | A | | | | | | 0 | |
| 12 | B | | | | | | | |
| **Total** | A | __/12 | | | | | | |
| **Total** | B | __/12 | | | | | | |

Si alguna respuesta dice «(pensamiento cortado en su tope)», anotalo: el pensamiento llegó a su límite y el motor lo cerró para que la respuesta tenga lugar.

## 2. El pensamiento nunca se ve ni se lee

Con el interruptor encendido:

- [ ] Mientras piensa aparece «Pensando… N tok · X s» (números que suben de verdad, sin barra inventada). Nunca aparece el texto del pensamiento.
- [ ] La respuesta final no tiene marcas raras (`<|channel>`, `thought`, `<channel|>`, `<turn|>`) ni el razonamiento interno.
- [ ] Copiar la respuesta: lo copiado tampoco tiene pensamiento.
- [ ] Tocar el parlante (leer en voz alta) y con «Leer sola» encendido: solo se lee la respuesta visible.
- [ ] Seguir la charla 3–4 mensajes: VESPER no repite ni menciona su pensamiento anterior (el historial no lo lleva).
- [ ] Con el E4B: Configuración dice si lo admite (se lee de su plantilla al cargarlo). Si dice que no, el interruptor está apagado y deshabilitado.
- [ ] Interruptor apagado: las respuestas son como en la build 2 (sin «pensó N tok»).

## 3. Retomar

Para cada caso: pedí una respuesta larga (por ejemplo «contame en detalle la historia de la radio, en 10 párrafos»).

- [ ] **Bloquear la pantalla** a mitad de la respuesta. Desbloquear: el texto escrito sigue ahí y abajo dice «Respuesta interrumpida…» con el botón **Retomar**.
- [ ] **Cambiar de app** a mitad (ir al inicio o a otra app) y volver: igual que arriba.
- [ ] **Cerrar la app a la fuerza** (deslizar hacia arriba) a mitad. Abrirla: queda lo escrito hasta el último guardado (cada ~1,5 s) con «Respuesta interrumpida: la app se cerró…» y **Retomar**.
- [ ] Tocar **Retomar**: sigue desde donde quedó. **Sin duplicar**: el texto anterior no aparece dos veces ni se borra; solo se agrega lo nuevo.
- [ ] Interrumpir otra vez durante el retomar y volver a retomar: sigue funcionando.
- [ ] Interrumpir mientras todavía dice «Pensando…» (nada visible): al retomar empieza la respuesta de nuevo (vuelve a pensar si el interruptor está encendido).
- [ ] Con pensamiento encendido y texto ya visible: al retomar no vuelve a pensar; sigue la respuesta.
- [ ] Botón **Detener**: sigue como antes (se corta con aviso o queda lo escrito, sin botón Retomar).
- [ ] Mandar un mensaje nuevo después de una respuesta interrumpida: el botón Retomar desaparece (solo se retoma la última respuesta).

Nota: retomar rearma el contexto con lo ya escrito; no es el estado guardado del motor. La continuación puede no ser exactamente lo que habría escrito sin la interrupción.

## 4. Fecha y hora

- [ ] «¿Qué día es hoy?» → el día de la semana, el día, el mes y el año correctos del iPhone.
- [ ] «¿Qué hora es?» → la hora del iPhone (diferencia de un minuto como mucho).
- [ ] «¿En qué zona horaria estás?» → la del iPhone (por ejemplo, hora de Buenos Aires, UTC-3).
- [ ] Esperar unos minutos y volver a preguntar en la misma charla: la hora se actualiza (se calcula en cada mensaje).
- [ ] Cambiar la zona del iPhone (Ajustes → General → Fecha y hora) y preguntar: responde con la nueva zona.
- [ ] «¿Qué fecha va a ser en 10 días?» → la calcula a partir de la fecha real, sin inventar.
- [ ] Configuración → Diagnóstico → copiar: no aparece la fecha ni la hora del mensaje (solo metadatos).

## 5. Contexto y aviso de mensajes viejos

- [ ] Con contexto 4096, en una charla muy larga: cuando VESPER deja de ver mensajes viejos aparece **un aviso dentro del chat** («VESPER ya no ve los N mensajes más viejos…») que sugiere 8192.
- [ ] El botón «Usar 8192» de Configuración cambia el contexto en un toque.
- [ ] Con 8192 y el 12B, el iPhone no se cierra por memoria (si se cierra, anotá en qué momento y volvé a 4096).
