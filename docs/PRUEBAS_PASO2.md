# Pruebas de aceptación · Paso 2 (build 2, versión 0.2.0) en el iPhone

Marcá cada una con ✅ / ❌ y anotá lo que viste. Todo es local: sin internet y sin APIs pagas.

## A. Aspecto (pieles)
1. Configuración → «Aspecto»: aparecen 4 pieles (Obsidiana, Rose & Lavender, Dark Violet, Color Studio), cada una con su muestra. Obsidiana viene elegida y se ve igual que en la build 1.
2. Tocar cada piel: **cambia al instante, sin reiniciar**, y te quedás en Configuración (no te manda al inicio).
3. Cerrar la app a la fuerza y abrir: la piel elegida se conserva.
4. En **Color Studio** aparece «Color» con 6 acentos (Violeta, Lavanda, Rosa, Cian, Ámbar, Verde); elegir uno cambia la estrella y los degradés al instante y se recuerda. En las otras pieles esa fila no aparece.
5. **Rose & Lavender (piel clara) — legibilidad en TODAS las pantallas:** recorré Inicio, Chat, Charlas, Modelos, Configuración y las hojas «Editar interfaz». Todo texto se lee: títulos, textos grises, «VESPER» y «Vos» sobre las burbujas, estado (Listo / Con error), botones, el campo de «Indicaciones privadas», la tarjeta grande «VESPER Chat» del inicio y los íconos de color. Nada blanco sobre blanco ni negro sobre negro. La barra de estado y los menús del sistema también son claros.
6. Repetir 5 con Dark Violet y Color Studio (con un acento claro como Ámbar y uno oscuro como Violeta).
7. Volver a Obsidiana: negro absoluto, igual que antes.

## B. Leer en voz alta
8. Cada respuesta de VESPER tiene un altavoz. Tocar: lee; el ícono pasa a «detener»; tocar de nuevo: se calla.
9. Lo que se oye es **solo la respuesta**: nunca «thought», «channel», «turn», símbolos raros ni el pensamiento del modelo. Probar con el 12B y con el E4B.
10. Una respuesta con **negritas, listas y un enlace** se lee sin decir «asterisco», «numeral» ni la dirección del enlace.
11. Se corta sola al: salir del chat (volver al inicio), tocar «Chat nuevo», elegir otra charla, enviar otro mensaje y pasar la app a segundo plano.
12. Con el altavoz sonando, tocar el micrófono: la lectura se corta antes de dictar.
13. Si está sonando música de otra app, baja el volumen mientras lee y lo recupera al terminar.

## C. Configuración → Voz
14. «Leer respuestas automáticamente» viene **apagado**. Encenderlo: la siguiente respuesta se lee sola al terminar. Apagarlo: ya no. Con el chat cerrado (si la respuesta termina cuando estás en otra pantalla) **no** se lee.
15. «Voz para leer»: toca la fila y **se despliega** la lista. Solo voces en español, con es-AR, es-419 y es-ES primero; cada una muestra idioma y calidad (básica / mejorada / premium).
16. **Probar sin cambiar:** tocar el altavoz de una voz de la lista suena la muestra y la voz elegida (el tilde) **no cambia**. «Probar la voz actual» tampoco cambia nada. Tocar el nombre de una voz sí la elige y cierra la lista.
17. Probar una muestra y salir de Configuración: se corta.
18. Velocidad: el control va de Lenta a Rápida; se nota en la lectura y en la muestra.
19. Cerrar y abrir la app: voz elegida, velocidad y el interruptor siguen igual.
20. No existe ningún control de «voz para conversar», modo conversación ni interrupción (llegan en el paso 6).
21. Si no hay voces en español instaladas, la tarjeta lo dice y explica dónde bajarlas (no hay controles muertos).

## D. Dictado (micrófono del chat)
22. La primera vez pide permiso de **micrófono** y de **reconocimiento de voz**, con textos en castellano. Si los negás, aparece un aviso claro y no pasa nada más.
23. Tocar el micrófono, hablar: el texto aparece en el campo mientras hablás. Tocar de nuevo (o el botón se pone rojo mientras escucha): termina. **No se envía solo**: revisás, corregís y tocás enviar.
24. Si ya había texto escrito, lo dictado se agrega después.
25. **Modo avión (sin internet, sin Wi-Fi):** el dictado funciona igual.
26. Si el iPhone no tiene el dictado en español descargado, aparece el aviso «no tiene el dictado en español para usar sin internet… no manda tu voz a ningún servidor». **No** dicta usando la red.
27. Mandar el mensaje, salir del chat o pasar a segundo plano mientras dicta: corta el dictado.
28. Mientras VESPER responde, el micrófono está apagado (gris).

## E. Flechita de la cabecera
29. En la cabecera del chat hay una flechita chica. Tocarla: se pliega la fila «nombre del modelo · Local · Listo» y queda solo «VESPER · Chat» con el título de la charla. Tocar otra vez: vuelve.
30. Cerrar la app a la fuerza y abrir: la flechita queda como la dejaste.
31. Con la fila plegada, el estado del motor igual se entiende: al enviar el primer mensaje la app carga el modelo sin problemas.

## F. Teclado (el botón «Listo» flotante ya no existe)
32. **Teclado de letras:** tocar el campo del chat. Se ven el campo, el botón de cerrar teclado (flechita con teclado), el micrófono y el de enviar, sin que nada los tape. No aparece ningún «Listo» flotante.
33. **Teclado numérico:** en el campo del chat, cambiar a 123 (o 123 con símbolos). Igual: nada tapa enviar ni el micrófono.
34. **Con la barra de sugerencias / pegado:** copiar un texto en otra app, volver, tocar el campo para que aparezca la sugerencia de «Pegar» arriba del teclado. Ningún botón flota entre el compositor y el teclado ni tapa enviar.
35. El botón de cerrar teclado (dentro del compositor) cierra el teclado; arrastrar la conversación hacia abajo también.
36. Con una línea larga o varias líneas (hasta 6), los tres botones siguen alineados abajo a la derecha.
37. Configuración → «Indicaciones privadas»: al escribir aparece un botón de cerrar teclado **dentro de la tarjeta**, sin tapar nada.
38. Inicio → «Editar interfaz» → editar un mosaico o «Textos del inicio»: al escribir aparece un botón de cerrar teclado al pie de la hoja, sin tapar campos ni botones; «Guardar» y «Cancelar» se ven siempre.
39. Repetir 32–34 con la piel clara y con el teléfono en letra grande (Ajustes › Pantalla › Tamaño del texto).

## G. Privacidad
40. Configuración → «Diagnóstico»: después de leer y dictar solo hay líneas del tipo `speechStarted · lectura_manual`, `dictationStarted · en_el_iphone`, con códigos y milisegundos. **Nunca** el texto leído ni lo dictado.
41. Ninguna pantalla pide cuenta ni internet; con modo avión todo (chat, voz, dictado) funciona.

## Anotar
- tok/s del 12B y del E4B (igual que en la build 1; no debería cambiar).
- Si la piel clara tiene algún texto difícil de leer: pantalla y captura.
- Qué voces en español tiene instaladas el iPhone (nombre y calidad).
