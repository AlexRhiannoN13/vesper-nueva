# Pruebas de aceptación · Paso 1 (en el iPhone)

Marcá cada una con ✅ / ❌ y anotá lo que viste.

## Instalación e inicio
1. Instalar el IPA con iloader. Abre en modo oscuro, con la estrella Venus y la tarjeta «VESPER Chat».
2. El menú ☰ muestra solo Modelos, Configuración y Editar interfaz.
3. «Editar interfaz»: cambiar título/subtítulo de la tarjeta, ocultarla y volver a mostrarla, «Orden original». Cerrar y abrir la app: se conserva.

## Modelos
4. Sin modelos, el chat muestra «Ir a Modelos» y no deja enviar.
5. Importar **Gemma 4 E4B** (Q4_K_M) desde Archivos: se ve el progreso y queda «En uso».
6. Importar **Gemma 4 12B IQ3_XXS** (bartowski, 5,15 GB): queda en la lista con su tamaño; aparece «Gemma 4 grande».
7. Elegir uno u otro con «Usar este»; el chat muestra el nombre del modelo activo.
8. Importar un archivo que no es GGUF: aviso claro, no se agrega.
9. Borrar un modelo pide confirmación y libera el espacio.

## Chat
10. Con E4B: «Hola, ¿quién sos?» → responde en castellano rioplatense, dice que corre en el iPhone y que no tiene herramientas.
11. El texto aparece mientras se escribe; nunca se ven `<|channel>`, `thought`, `<turn|>` ni el pensamiento.
12. Al terminar, la respuesta **no desaparece ni cambia** respecto de lo que se vio en vivo. Nunca aparece «el modelo no devolvió texto» si hubo respuesta en pantalla.
13. Debajo: «N+M tok · X tok/s». Anotar tok/s del E4B y del 12B.
14. Repetir 10–13 con el **12B** (contexto 4096).
15. Detener a mitad: queda lo escrito con « · detenida».
16. «¿Qué hora es?» / «Poné una alarma»: dice que todavía no puede; no inventa haberlo hecho.
17. Chat nuevo, volver a una charla anterior desde «Charlas», borrar una charla deslizando.
18. Cerrar la app a la fuerza y abrir: las charlas siguen.
19. Pasar a segundo plano mientras responde: se corta con aviso, sin colgarse.

## Configuración
20. Cambiar contexto (2048/4096/8192) y GPU: el siguiente mensaje recarga el modelo.
21. Máximo de respuesta y temperatura cambian; una respuesta cortada muestra « · cortada por el máximo».
22. Indicaciones privadas (por ejemplo un apodo): VESPER las tiene en cuenta; no aparecen en Diagnóstico.
23. Diagnóstico: solo eventos con tokens, tok/s, códigos y nombre del modelo; ningún texto de charla.
24. «Este iPhone»: memoria disponible y estado térmico; anotar térmico después de 5 respuestas con el 12B.
