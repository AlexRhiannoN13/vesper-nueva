# Pruebas de la 0.16.0 en el iPhone

Se suma a `PRUEBAS_0.15.0.md`. Se instala encima. Prepara a Opus 5.6: herramientas del proveedor, fotos, PDF enteros, esfuerzo por modelo, caché y perfiles de gasto.

## Sin gastar nada
1. Proveedores, tocar Anthropic: está la tarjeta «Opus 5.6» con lo que falta (clave, saldo, permisos).
2. Con una clave guardada, «Probar sin gastar» le pregunta a Anthropic cuánto mide un «Hola». No cobra. No comprueba que haya crédito.
3. En la ficha de un modelo se prenden y apagan sus herramientas y se elige cuánto piensa. Lo que ese modelo no ofrece no aparece.
4. Proveedores, perfiles «Económico», «Equilibrado» y «Máxima potencia»: cambian esfuerzo y preferencia. Si un perfil pide subir el tope por consulta, pregunta antes.
5. Gastos: el corte del mes se ve por modelo, modo, agente o tarea, y dice cuánto alcanzaría al ritmo actual.

## Con consultas reales (gasta del saldo que ya tengas)
6. Con «Búsqueda» prendida en un modelo, preguntar algo de hoy: la respuesta trae las fuentes, y el costo suma lo que cobra cada búsqueda.
7. Permitir fotos a un proveedor, mandar una y preguntar qué se ve.
8. Permitir «El PDF entero», adjuntar un PDF con una tabla y preguntar por un número de la tabla.
9. Dos o tres preguntas seguidas en la misma charla con Opus: en el detalle de la respuesta tiene que aparecer texto leído de la caché, que sale mucho menos.

## Límites
- Anthropic guarda lo que recibe Opus 5.6 durante 30 días. La ficha lo dice.
- El envío de fotos y de PDF enteros está probado contra APIs simuladas, no con un proveedor real.
- El saldo de Anthropic no se puede leer con una clave común: se anota a mano.

## Para volver atrás
Instalar encima el IPA de la 0.15.0. Lo nuevo que no entiende, lo ignora.
