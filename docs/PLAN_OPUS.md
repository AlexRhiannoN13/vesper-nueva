# Opus 5.6 como cerebro: plan por versiones

Cada versión se instala sobre la anterior, conserva los datos y tiene su informe. Ninguna prueba llama a un proveedor de verdad: se usan APIs simuladas.

## 0.16.0: Opus y los créditos

- Anthropic completo para charlar: lista de modelos y sus capacidades, cuánto piensa, respuesta en vivo, cancelar, caché de lo que se repite, fotos, PDF enteros, búsqueda y lectura de enlaces con máximo de usos, rechazos, prueba de la clave sin gastar.
- Herramientas de cada proveedor, por modelo y apagadas de fábrica. Una sin precio publicado o sin forma de limitarla no se ofrece, o pide un permiso aparte.
- Créditos: anotado a mano, calculado o informado por el proveedor; proyección hasta la renovación; gasto por modelo, modo, agente y tarea; tres perfiles. Subir un tope siempre se pregunta.

Decisiones:
- La caché marca las instrucciones y lo ya charlado, nunca la pregunta de ahora. La charla que viaja avanza de a media ventana para que el comienzo se repita.
- Con herramientas del proveedor, el máximo se calcula sumando todas las relecturas posibles.
- No se usa el reemplazo automático de modelo del servidor: rompería el tope. Si Opus no quiere contestar, sigue el del iPhone.
- Se usan las versiones básicas de búsqueda y lectura de Anthropic: en las nuevas el máximo de usos no cubre todo.

## 0.17.0: director de agentes

- Una tarea por etapas: Opus planifica, ejecuta herramientas de verdad y reparte a ayudantes más baratos. Un solo límite de gasto, vueltas y minutos para todos.
- Cada paso se guarda. Pausar, cerrar la app o quedarse sin límite no pierde lo hecho ni lo paga dos veces.
- Lo que sale del iPhone o no se puede deshacer pide el sí, uno por uno.

## Después

Memoria, interfaz, Studio, conexión con una PC; voces de ElevenLabs y de los proveedores; imágenes y videos con el costo a la vista antes de crear.
