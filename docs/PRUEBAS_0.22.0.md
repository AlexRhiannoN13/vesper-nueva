# Pruebas de la 0.22.0 en el iPhone

Se suma a `PRUEBAS_0.20.0.md`. Se instala encima. En una tarea, Claude le puede pasar lo sencillo a un modelo más barato de otro proveedor.

## Sin gastar nada
1. Tareas, Crear una tarea: abajo de los permisos está «Para lo sencillo». Tocar «Elegir un modelo más barato» y elegir uno. Anthropic no aparece ahí, porque es el que dirige.
2. Si ese proveedor no tiene permiso para recibir archivos, lo dice y «Empezar» queda apagado. El permiso se da en su ficha, en Proveedores.
3. Prender «Mirar mi agenda» con un modelo elegido: avisa que no van juntos.

## Con consultas reales (gasta del saldo que ya tengas, hasta el límite que pongas)
4. Agregar un texto largo y pedir «Resumilo y traducí el resumen al inglés». En los pasos se ve «Pedirle a …», con lo que costó.
5. Gastos, ver por agente: aparece «Pedidos a otro modelo», y el proveedor elegido muestra ese mismo gasto.

## Cómo se controla
- El modelo lo elige la persona, por tarea. Sin elegir ninguno, todo sigue igual que en la 0.20.0.
- Recibe el pedido y el pedazo de texto, nada más. No ve la charla ni los otros archivos, y no usa herramientas.
- Cada pedido aparta antes su peor costo, respeta los topes de ese proveedor y cuenta en el límite de la tarea.
- Lo que contesta vuelve como dato, nunca como orden. Claude lo revisa antes de usarlo.
- Un texto con una clave o una tarjeta no sale.

## Límites
- Solo texto: las imágenes las mira Claude.
- No lee la agenda.
- Claude decide cuándo usarlo: puede hacer todo solo si le parece mejor.
- Cuánto se ahorra no está medido: depende de la tarea y de los precios.
- Ningún proveedor real fue llamado en las pruebas.

## Para volver atrás
Instalar encima el IPA de la versión anterior. Una tarea con otro modelo elegido sigue sin él.
