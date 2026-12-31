# Pruebas de la 0.12.0 en el iPhone

Lo que GitHub no puede comprobar. En orden: si algo falla temprano, lo de abajo no hace falta.

## 1. Instalar
1. En la 0.11.0: Configuración, crear un respaldo y guardarlo en Archivos.
2. Instalá el IPA encima, con la misma firma. No borres la app: borrarla borra las charlas y los modelos.
3. Abrila y fijate que estén las charlas, las fichas y los modelos.

## 2. Velocidad al escribir
Con el teléfono sin funda, frío y desenchufado. Configuración, Diagnóstico, «Medir generaciones».
1. Con el modelo que ya usás, sin acelerador: tres preguntas en la misma charla. Anotá los tok/s.
2. Modelos, «Bajar uno probado»: el acelerador de tu Gemma 4 (con el 12B son 323 MB). Repetí las tres preguntas.
3. Los Qwen de 9B no necesitan bajar nada: el acelerador viene adentro. Modelos, la tarjeta del modelo: dice cuánto midió con y sin acelerador. Si dice «en espera», acá no rinde y no se usa.
4. Diez minutos seguidos de charla: anotá si baja la velocidad y si el teléfono se calienta más o menos que con la 0.11.0.
5. Para comparar de verdad, Configuración, «Escribir de a varias palabras» apagado, y lo mismo otra vez.
6. Exportá el JSON de mediciones.

## 3. Memoria del teléfono
1. Con Gemma 4 12B y acelerador, contexto 4096: tiene que cargar. Si la app se cierra sola, quitá el acelerador y contame.
2. Mandá una foto con el modelo que tenga visión.

## 4. Volver
1. En una charla larga, salí de la app, abrí varias pesadas (cámara, juegos) hasta que iOS cierre VESPER, y volvé. El primer mensaje tiene que arrancar casi como si no se hubiera cerrado.
2. Mientras escribe, bajá el Centro de control y volvé: tiene que seguir sola, sin «Retomar».
3. Mientras escribe, bloqueá la pantalla: ahí sí queda «Retomar».
4. Mandá un archivo o un texto largo y salí de la app antes de que empiece a contestar. Volvé y mandá otro mensaje: tiene que contestar normal. En la 0.11.0 el motor podía quedar trabado hasta reabrir la app.

## 5. Memoria, agenda y cuentas
1. «¿De qué hablamos ayer?», «¿qué te conté la semana pasada del auto?», «¿de qué hablamos el 3 de enero?» (sin charlas ese día: tiene que decir que no hay).
2. «¿Qué tengo mañana?», «¿a qué hora es el turno del dentista?», «¿qué recordatorios tengo?». La primera vez pide permiso.
3. «¿Cuánto es el 21% de 48.350?», «¿cuántos días faltan para el 25 de mayo?».

## 6. Siri y Botón de acción
1. Atajos: tienen que aparecer «Preguntarle a VESPER» y «Conversar con VESPER».
2. Ajustes, Botón de acción, Atajo, «Conversar».

## 7. Otro modelo (solo si querés)
Agentes, «Otro modelo». Con una PC en la misma red: `llama-server -m modelo.gguf --host 0.0.0.0 --port 8080`, y en VESPER la dirección de la PC. En una respuesta, el botón del servidor muestra qué se manda antes de mandarlo.

## Volver a la 0.11.0
Instalá el IPA de la 0.11.0 encima, sin borrar la app. La base de datos es la misma y no se pierden charlas. Lo nuevo (aceleradores, dirección del servidor) queda ignorado.
