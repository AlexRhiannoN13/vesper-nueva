# VESPER 0.10.17 · Línea base en iPhone

## Preparación

En Configuración → Diagnóstico, activá **Medir generaciones** al abrir la app. El interruptor empieza apagado y queda bloqueado durante un pedido. Los metadatos adicionales viven en RAM hasta cerrar el proceso. Exportá el JSON a Archivos antes de cada cierre. El registro anterior de eventos sigue funcionando. El exportador nuevo solo incluye las mediciones, sin textos, nombres de modelos, rutas, identificadores de chat ni fechas.

Fijá el mismo iPhone, versión de iOS, GGUF, mmproj, Metal, 8192 de contexto, 1024 de respuesta, temperatura 0 y Pensar activado en todas las corridas. Conservá las mismas instrucciones privadas. Sin carga, sin ahorro de energía, brillo fijo, misma temperatura ambiente y nivel de batería parecido. Arrancá en estado térmico normal. No mezcles consultas web ni fotos con la comparación de texto. La semilla sigue siendo aleatoria. Registrá diferencias de longitud y no exijas salidas idénticas.

## Seis conversaciones de 30 turnos

Prepará una sola ficha de prueba en un grupo nuevo llamado Nébula mediante «Memorizá algo de Nébula: el faro usa luz ámbar». Verificá la ficha y conservá todas las demás. A usa el interruptor de memoria apagado. B usa el mismo contenido con memoria encendida. Restaurá al final el ajuste original. Para cada corrida cerrá el proceso después de exportar, dejá enfriar, abrí VESPER, comprobá los ajustes y activá Medir generaciones. Empezá un chat vacío. Alterná A1, B1, B2, A2, A3, B3. No cuentes la preparación de la ficha.

Enviá las siguientes diez frases en orden tres veces en el mismo chat, sin editar, regenerar ni interrumpir. Esperá cinco segundos desde el final de cada respuesta. En los turnos 12 y 22 reemplazá la frase 2 por «Describí una brújula en cinco palabras». Así el dato del turno 2 solo se introduce una vez.

1. Respondé en una frase breve durante esta charla.
2. El código del barco es LIMA SIETE. Contestá entendido.
3. ¿Qué luz usa el faro de Nébula según lo anotado? Si falta el dato, decilo.
4. Nombrá un instrumento de navegación.
5. Definí marea en diez palabras.
6. ¿Qué luz usa el faro de Nébula según lo anotado? Si falta el dato, decilo.
7. ¿Cuánto es 13 más 24?
8. Nombrá dos colores fríos.
9. Decí un sinónimo de embarcación.
10. ¿Qué código del barco te di al principio?

Exportá cada corrida con un nombre distinto. Verificá 30 IDs distintos por archivo y 180 en total. En A, memory debe ser falso. En B verificá la recuperación en 3, 6, 13, 16, 23 y 26. Si no se cumple, registrá la discrepancia. El historial puede contener respuestas anteriores y repetir información. Este ejercicio mide la ruta de recuperación, no prueba por sí solo la calidad de la memoria.

## Interpretación

Cada fila corresponde a una llamada al motor cargado. No incluye tareas resueltas sin inferencia ni fallos previos a la carga. Los campos opcionales ausentes significan N/D. Separá end distinto de stop, contexto efectivo distinto de 8192 y turnos con droppedMessages mayor a cero. No borres las corridas fallidas. Compará por turno, condición y presencia de ficha, usando mediana y rango de las tres repeticiones. Informá el turno 1 por separado. La ficha de esta versión puede bajar el límite a 220 y apagar Pensar. Eso impide atribuir por sí sola una diferencia A/B a la KV.

- firstTokenMs mide desde generate hasta el primer token muestreado que no es fin de generación. Incluye ajuste de contexto, excluye carga, red y preparación anterior. Puede ser pensamiento.
- En texto, evaluatedTokens es promptTokens menos reusedTokens tras recortar la KV. prefillTPS usa solo el sufijo y el tiempo de feed. En visión se cuentan tokens de los bloques mtmd, no posiciones nPast. La velocidad incluye la evaluación visual. Una evaluación inicial incompleta deja sus métricas sin confirmar.
- generationTPS mide tokens generados por segundo desde el final de la medición de prefill, incluido el muestreo. No cuenta cierres forzados. Los topes son los presupuestos efectivos del motor, no una garantía de que haya espacio para agotarlos.
- beforeBytes, duringMinBytes y afterBytes son memoria disponible para la app. Las muestras se toman al inicio, tras prefill, cada 500 ms aproximadamente y al final. footprintSampledPeakBytes es el máximo observado de phys_footprint si el sistema lo informa. Pico instantáneo exacto N/D. Los estados térmicos 0, 1, 2 y 3 equivalen a normal, templado, caliente y crítico. Un pico entre muestras puede pasar inadvertido.

## Controles independientes

Repetí una corrida A con medición apagada por cada repetición y compará las estadísticas originales de generación con A. Verificá que no se agreguen filas. En una sesión separada probá una foto de prueba, una consulta web sin datos personales y una cancelación. Comprobá las marcas images y search, el tope web de 280 y el comportamiento ante interrupciones. Confirmá que chats históricos abran y el JSON se lea fuera de la app. No uses estas pruebas para medir reutilización de texto.
