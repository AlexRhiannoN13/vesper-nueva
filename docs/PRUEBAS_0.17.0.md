# Pruebas de la 0.17.0 en el iPhone

Se suma a `PRUEBAS_0.16.0.md`. Se instala encima. Suma **Tareas**: encargos por etapas que dirige Claude, y las respuestas con formato.

## Sin gastar nada
1. Menú, Tareas: si falta la clave o el saldo de Anthropic, lo dice y lleva a arreglarlo.
2. En el chat, una respuesta con negritas, lista, tabla y código se ve armada. El código tiene su botón de copiar.

## Con consultas reales (gasta del saldo que ya tengas, hasta el límite que pongas)
3. Crear una tarea corta con un límite de US$ 0,50 y un archivo de texto adjunto: «Resumí este archivo y guardalo como resumen.md».
4. Mirar el plan, los pasos, los ayudantes con su modelo y su costo.
5. Pausarla y seguirla: termina la vuelta en curso, que ya está paga, y se detiene. «Cortar ya» no espera, pero esa vuelta se cuenta por lo máximo que podía costar. Cerrar la app en el medio y volver: queda en pausa y sigue desde el último paso.
6. Con «Proponer recordatorios y eventos» prendido, pedir un recordatorio: tiene que esperar tu sí.
7. Salir de la app con una tarea andando: en iOS 26 puede seguir un rato con su aviso en pantalla. Si iOS no lo deja, queda en pausa.

8. Con un archivo largo puede decir que la vuelta no entra en tu tope por consulta: «Permitir vueltas más caras» lo cambia solo para esa tarea, sin pasar de su límite.

## Límites
- Con la app cerrada no trabaja. iOS decide cuánto tiempo le da de fondo.
- Los ayudantes solo leen. Escribir archivos, tocar la agenda o la memoria queda para el director, y lo último pide permiso cada vez.
- Dirige solo Claude. Los ayudantes también son modelos de Claude, más baratos.
- Las imágenes no están entre las herramientas de una tarea.

## Para volver atrás
Instalar encima el IPA de la 0.16.0. Las tareas quedan guardadas y vuelven a verse al instalar la 0.17.0 de nuevo.
