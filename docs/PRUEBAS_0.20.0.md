# Pruebas de la 0.20.0 en el iPhone

Se suma a `PRUEBAS_0.19.0.md`. Se instala encima. Las tareas ahora miran fotos y capturas, y pueden crear imágenes.

## Sin gastar nada
1. Tareas, Crear una tarea: si Anthropic no tiene permiso para recibir fotos, lo dice. Con el permiso, aparece «Agregar fotos o capturas».
2. «Crear imágenes» aparece si xAI o Google Gemini tienen clave. Al prenderlo se ve el precio de cada una, y cambia con el modelo y el tamaño.

## Con consultas reales (gasta del saldo que ya tengas, hasta el límite que pongas)
3. Agregar una captura de pantalla y pedir «Decime qué mejorarías de esta pantalla».
4. Con «Crear imágenes» prendido, pedir «Hacé una tapa para mi recetario». Antes de crearla muestra la descripción entera y el precio, y espera tu sí.
5. Decir que no: la tarea sigue sin la imagen y lo cuenta.
6. Tocar la imagen en «Archivos»: se ve grande. Se comparte con el botón de al lado.

## Límites
- Un agente mira hasta 20 imágenes por tarea, porque cada vuelta las vuelve a leer y a pagar.
- Las imágenes de una tarea quedan en la tarea: no pasan solas a Studio ni a la galería.
- Una tarea no crea videos.
- Las fotos viajan achicadas a 1568 puntos de lado y sin lugar ni fecha.

## Para volver atrás
Instalar encima el IPA de la 0.19.0. Una tarea con imágenes se sigue viendo, pero sus imágenes se abren recién al volver a la 0.20.0.

Volver hasta la 0.14.0 con los datos de esta versión está comprobado con el código de las dos (`[solo lab:volver/vesper-0.15.0]`): charlas, gastos, saldos y ajustes se abren, y al regresar siguen. Una versión anterior no guarda lo que no conoce: después hay que prender otra vez el permiso de fotos, las herramientas de cada modelo y los topes de ElevenLabs.
