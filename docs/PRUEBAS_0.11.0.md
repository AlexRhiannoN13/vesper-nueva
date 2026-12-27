# Pruebas de la 0.11.0 en el iPhone

Lo que CI no puede comprobar. Conviene crear antes una copia de seguridad del iPhone y no borrar la 0.10.17: esta se instala encima.

## 1. Instalar y migrar
1. Instalá el IPA encima de la 0.10.17, con la misma firma.
2. Abrila: tiene que avisar cuántas charlas, mensajes y fichas pasó.
3. Abrí tres charlas viejas, una con foto y otra con PDF. Tienen que estar completas.
4. Cerrala del todo y volvé a abrirla.

## 2. Velocidad y memoria
1. Configuración, Diagnóstico, «Medir generaciones».
2. En la misma charla mandá cinco mensajes seguidos, el tercero con una pregunta sobre una ficha.
3. Mirá «KV» y «evaluados»: desde el segundo mensaje, los evaluados tienen que ser pocos, también en el de la ficha.
4. Exportá el JSON. Si todavía tenés uno de la 0.10.17 con el mismo modelo, comparalos.
5. Contexto: probá el que sugiere la tarjeta. Si la app se cierra, volvé al anterior y anotá modelo y contexto.
6. Repetí con los que usás: Gemma 4 12B, Qwen 3.5 9B y Qwen 3.8 9B.

## 3. Memoria
0. En Modelos, abajo, mirá qué motor usa la memoria. Para probar el que mejor midió, importá «granite-embedding-278m-multilingual» Q8_0 (303 MB).
1. «Memorizá de Mora: le da miedo la oscuridad». Después, en otra charla: «¿por qué duerme con la luz prendida?».
2. Contá algo de otra charla con otras palabras y fijate si aparece «Consulté…».
3. Decí «mi primo Nico vive en Mendoza». Tiene que proponer anotarlo y no guardarlo solo.
4. Memoria, «Ordenar fichas», con dos fichas parecidas.

## 4. Pedidos
1. «No me dejes olvidar de pagar la luz mañana a las 10»: tiene que preguntar antes. Contestá «sí» y mirá Recordatorios.
   Si el modelo dice que guardó algo y no fue así, abajo tiene que aparecer una aclaración de la app.
2. «Ayer saqué una foto hermosa», «¿cómo pinta el finde?»: no tiene que crear ni buscar nada.
3. «Buscá cuándo juega River»: respuesta con [1], y abajo qué páginas leyó.

## 5. Voz
1. Conversación, Turnos: tiene que empezar a hablar antes de terminar de escribir.
2. Interrumpir, con el parlante fuerte: no tiene que cortarse sola con su propia voz. Interrumpila hablando.
3. Lo mismo con auriculares Bluetooth. Conectalos y desconectalos mientras habla.
4. Si se escucha baja o rara, apagá «Cancelar el eco» y contame.

## 6. Archivos
1. Un PDF escaneado y una foto de un texto impreso.
2. Crear un respaldo, restaurarlo, y probar con una frase equivocada: tiene que negarse sin cambiar nada.

## 7. Charla larga
1. Con contexto 4096, una charla de más de 40 mensajes con un dato al principio («el código es 7431»). Preguntalo al final.
2. Bloqueá la pantalla en medio de una respuesta, volvé y tocá Retomar.
