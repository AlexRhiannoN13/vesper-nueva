# Continuidad de VESPER Nueva 0.11.0

Este documento permite retomar el trabajo sin depender de la memoria de nadie. Se actualiza en cada bloque.

## Reglas que no se tocan

- Rama `vesper-0.11.0`, creada desde la 0.10.17 (`6671fc9`). `main` no se modifica.
- Mismo bundle id y misma carpeta de datos: se instala encima de la 0.10.17 sin perder nada.
- Chat, memoria y voz siguen siendo locales. Usan internet solo la búsqueda y las imágenes de FLUX, como antes.
- Ninguna mejora de rendimiento se declara sin medición. Una medición en la Mac de CI no es una medición en el iPhone.
- Se conservan funciones, pieles y modelos: Gemma 4 E2B, E4B, 12B y Qwen.

## Estado por punto

| # | Punto | Estado |
|---|---|---|
| 1 | Caché KV | Motor nuevo escrito; falta compilar y medir |
| 2 | Ruteo sin falsos positivos | Lógica y batería de frases escritas |
| 3 | SQLite | Base, migración y pruebas escritas; falta conectar la app |
| 4 | Textos y SecretGuard | Persona y SecretGuard listos; faltan README y pantallas |
| 5 | Memoria semántica | Lógica lista; falta el motor de vectores |
| 6 | Compactación | Lógica lista; falta conectarla |
| 7 | KV compacta y memoria | Plan de carga listo; falta medir |
| 8 | Memoria propuesta | Lógica lista; falta la interfaz |
| 9 | Voz por frases y eco | Cola de frases lista; falta el audio |
| 10 | Separar AppModel | Pendiente |
| 11 | Ruteo estructurado | Lógica lista; falta conectarlo |
| 12 | Lectura de páginas y OCR | Extracción y citas listas; falta el lector |
| 13 | Copia cifrada | Formato listo; falta cifrado y pantalla |
| 14 | Permiso de memoria y segundo plano | Investigado; ver decisiones |

## Decisiones

- **Caché con modelos híbridos:** Qwen 3.5 no permite recortar la caché; se guardan estados parciales y se vuelve a ellos. Gemma 4 usa ventana deslizante y aplica la misma regla que llama-server.
- **Lo que cambia en cada turno** (reloj, memoria, notas) va pegado al último mensaje y nunca en el comienzo del prompt.
- **Pensar no se apaga solo** al usar memoria o búsqueda: cambiaba los primeros tokens y tiraba la caché entera.
- **Migración:** los JSON de la 0.10.17 se copian a SQLite en una transacción, se releen y se comparan. Los originales quedan guardados; solo los borra la persona.
- **Una acción que propone el modelo siempre pide confirmación.** Las reglas directas siguen como antes.
- **La web entra como dato** dentro del turno de la persona, con citas que la app valida.
- **Segundo plano con GPU:** iOS no lo ofrece en iPhone según las pruebas publicadas; se consulta en ejecución y queda Retomar.
- **IPA principal sin permisos especiales**, porque una firma gratuita puede rechazarlos.

## Cómo se prueba

- `swift test`: lógica, en Linux y macOS (trabajo `core` de CI).
- Trabajo `ipa`: compila la app y publica el IPA sin firmar.
- Trabajo `motor`: a mano o con `[motor]` en el commit. Corre la 0.10.17 y la 0.11.0 con los mismos modelos y el mismo guion (`Tools/MotorCheck`).

## Próximo paso

Dejar verde `core`, conectar el motor nuevo a la app y medir.
