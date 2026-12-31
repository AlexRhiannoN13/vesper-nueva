# Continuidad de VESPER Nueva 0.12.0

Para retomar el trabajo sin depender de la memoria de nadie. La versión anterior está en `CONTINUIDAD_0.11.0.md`.

## Reglas que no se tocan
- Rama `vesper-0.12.0`, creada desde `vesper-0.11.0` (`04edb4a`). `main` y `vesper-0.11.0` no se modifican. Sin PR ni merge.
- Mismo bundle id y misma carpeta de datos: se instala encima sin perder nada, y se puede volver a la 0.11.0 de la misma forma.
- No se quita ninguna función.
- Ninguna mejora se declara sin medición, y cada medición nombra modelo, tamaño, cuantización y máquina. Una máquina de GitHub no es un iPhone.
- Nada sale del iPhone sin que la persona lo pida. Un servicio con cuenta, clave o pago lo decide Alex.

## Estado
| Tema | Estado |
|---|---|
| llama.cpp v1.2.0 (b13368) | Hecho |
| Escribir de a varios tokens: repetición, acelerador de Gemma 4 y capas propias de Qwen 9B | Hecho; se mide en CI. La ganancia en el iPhone falta medirla |
| Menos RAM al escribir (`n_outputs_max`) | Hecho |
| Volver rápido a la charla | Hecho |
| Pausa con el Centro de control | Hecho; solo se comprueba en el iPhone |
| Trabajo en reposo según calor y batería | Hecho |
| Recuerdos por fecha | Hecho |
| Agenda, cuentas y almanaque | Hecho |
| Siri, Atajos y Botón de acción | Hecho; solo se comprueba en el iPhone |
| Bajar modelos probados | Hecho; la descarga en segundo plano solo se comprueba en el iPhone |
| Otro modelo en un servidor propio | Hecho, apagado de fábrica |

## Mediciones
Todas en máquinas de GitHub y en CPU. Ninguna en un iPhone. La velocidad cambia de una máquina a otra: solo se comparan filas de la misma corrida. Lo que sí se traslada es cuántos tokens acierta el borrador, los tamaños de memoria y los aciertos.

| Qué | Modelo | Antes | Ahora | Corrida |
|---|---|---|---|---|
| Memoria de trabajo del motor | Qwen 3.8 9B Q4_K_M | 529 MB | 116 MB | `52872010071`, `[grandes]` |
| Respuestas correctas del guion | Qwen 3.8 9B Q4_K_M | 12 de 12 | 12 de 12 | `52872010071` |
| Primera palabra al volver a una charla | Gemma 4 E2B Q4_K_M | 1159 ms | 303 ms | `lab:vuelta/e2b` |
| Primera palabra al volver a una charla | Qwen 3.5 0.8B Q4_K_M | 969 ms | 104 ms | `lab:vuelta/qwen08` |
| Recuerdos ajenos en 98 preguntas que no los piden | Granite 278M Q8_0 | 65 | 26 | `RecallQualityTests` |
| Recuerdo buscado, en 122 preguntas | Granite 278M Q8_0 | 116 | 115 | `RecallQualityTests` |
| Recuerdo buscado, en primer lugar | Granite 278M Q8_0 | 102 | 107 | `RecallQualityTests` |
| Charla vieja buscada, en primer lugar, en 30 preguntas | Granite 278M Q8_0 | 30 | 29 | `testOldChats` |
| Otras charlas arrastradas en esas 30 / en 30 ajenas | Granite 278M Q8_0 | 15 / 3 | 1 / 1 | `testOldChats` |

### Capas de predicción de Qwen 9B
| Modelo | Borradores | Acierto | Tokens por vuelta | tok/s en CPU (sin borrador) |
|---|---|---|---|---|
| Qwen 3.5 9B Q4_K_M | 1 | 78 % | 1,78 | 5,85 (5,94) |
| Qwen 3.5 9B Q4_K_M | 3 | 45 % | 2,35 | 4,58 (5,94) |
| Qwen 3.8 9B Q4_K_M | 1 | 77 % | 1,77 | 5,58 (5,84) |
| Qwen 3.8 9B Q4_K_M | 3 | 45 % | 2,34 | 4,42 (5,84) |

En CPU no se gana: verificar dos tokens cuesta casi el doble que uno. En una GPU cuesta bastante menos, y ahí está la ganancia posible, **sin medir**. Por eso la app mide sola: usa lo que conviene en ese teléfono y, si en 400 vueltas no sumó, deja de cargar el acelerador (`DraftLog.worthLoading`) y prueba de nuevo cada tanto.

## Cómo se prueba
- `swift test` en cada push (trabajo `core`), y `[solo lab:core]` para correrlo sin esperar a la Mac.
- `[solo lab:escritura/12b]` (o `e4b-qat`, `e2b-qat`, `e2b`, `qwen35`, `qwen38`, `qwen08`): velocidad al escribir con y sin borrador, y repaso token por token. Se pueden pedir varios separados por comas.
- `[grandes]`, `[motor]`: el guion de charla, 0.11.0 contra esta rama, cada una con su llama.cpp.
- `[solo lab:vuelta/e2b]`: guardar lo leído, cerrar y volver. `[solo lab:hibrido]`: «Otro modelo» contra un `llama-server` real. `[solo lab:cabeceras]`: qué GGUF de Qwen traen capas de predicción.
- `[memoria]`, `[simulador]`, `[forma]`: como en la 0.11.0.
- No hay Swift en la máquina de trabajo: todo se compila en GitHub.
- Las Mac de GitHub con Apple Silicon (`macos-26`) pueden no aparecer: cancela a los 15 minutos. Por eso se usa `macos-26-intel`, con el mismo Xcode 26.6; el IPA es igual, para arm64.

## Próximos pasos, por valor
1. Medir en el iPhone (`PRUEBAS_0.12.0.md`) y ajustar con esos números.
2. Reconocedor de voz nuevo de iOS 26 (`SpeechTranscriber`), como opción.
3. Un juego de pruebas de memoria más grande con charlas largas.
