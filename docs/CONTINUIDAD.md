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
