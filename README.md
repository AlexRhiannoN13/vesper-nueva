# VESPER Nueva

Asistente para iPhone. La charla, la memoria y la voz corren **en el dispositivo**: un modelo GGUF (por ejemplo Gemma 4 E4B) con llama.cpp, sin cuentas.

**Qué usa internet, y solo cuando lo pedís:** la búsqueda (Brave con tu clave, o Wikipedia y DuckDuckGo, y las páginas de los resultados) las imágenes de FLUX (con tu clave de Cloudflare), bajar un modelo de la lista (Hugging Face) y, si lo prendés, «Otro modelo»: una pregunta a un servidor que elegís vos, después de ver el texto y tocar Enviar. Desde la 0.14.0, también los modelos de «Proveedores», si los prendés: vienen apagados. Nada más sale del iPhone.

Versión 0.15.0 (rama `vesper-0.15.0`):

- **Automático:** lo simple y lo personal, en el iPhone. Lo difícil, al proveedor autorizado que mejor convenga, usando primero los créditos que vencen antes.
- **Híbrido:** lo mismo, pero el iPhone resume la charla antes de mandar: viaja menos y cuesta menos.
- **Topes sin huecos:** «Otro modelo» pasa por el mismo control de gasto, y un modelo que piensa sin freno se usa sin pensar o con tu permiso.
- **Suplentes:** si un proveedor no contesta, sigue otro autorizado o el iPhone.

Lo que ya estaba en la 0.14.0:

- **Modelos de afuera, opcionales:** Anthropic, OpenAI, Cerebras, xAI, Google Gemini, Groq, OpenRouter y servidores propios compatibles con OpenAI, en la misma charla y con la misma personalidad. Modos Local y Manual.
- **Gasto con freno:** aparta lo máximo que puede costar antes de mandar, con topes por consulta, día, mes y proveedor. Muestra el costo de cada respuesta.
- **Permisos:** cada proveedor recibe solo lo que le autorizás. Las claves van al Llavero.

Lo que ya estaba en la 0.13.0:

- **Prueba de velocidad:** un toque en Configuración mide este iPhone con doce textos fijos, con acelerador y sin él, y deja un informe para copiar.
- **Pantalla más liviana:** la galería y las fotos del chat usan miniaturas.
- **Dictado de iOS 26:** opcional, en el iPhone y sin límite de un minuto. El de siempre sigue siendo el de fábrica.
- **Menos espera:** si un mensaje no es un pedido, el modelo lo resuelve en una palabra en vez de completar un formulario.

Lo que ya estaba en la 0.12.0:

- **Velocidad:** escribe de a varias palabras cuando rinde, con el acelerador de Gemma 4 o las capas de predicción que ya traen los Qwen de 9B. Lo mide y lo decide en cada iPhone.
- **Volver:** guarda lo ya leído de la charla y sigue sin releerla. El Centro de control ya no corta una respuesta.
- **Memoria:** «¿de qué hablamos el martes?» busca por fecha, y las preguntas de cultura general arrastran muchos menos recuerdos que no vienen al caso.
- **Herramientas:** lee la agenda y los recordatorios, hace cuentas exactas, y se abre con Siri, Atajos o el Botón de acción.

Lo que ya estaba en la 0.11.0:

- **Charla:** texto, fotos (con mmproj), PDF, TXT, MD, CSV, documentos escaneados y fotos de textos. Lo ya procesado se reutiliza entre mensajes y las charlas largas se resumen en vez de olvidarse.
- **Memoria:** fichas y charlas anteriores, buscadas por palabras y por significado. Se ve qué se consultó. La app puede proponer una ficha; se guarda solo si aceptás.
- **Agenda, búsqueda e imágenes:** las ejecuta la app. Si el pedido no es claro, el modelo propone y vos confirmás. La búsqueda lee las páginas y contesta con citas.
- **Voz:** habla mientras escribe. En «Interrumpir» usa la cancelación de eco del sistema.
- **Datos:** SQLite local, con migración desde la 0.10.17, y respaldo cifrado a mano.

- Arquitectura y privacidad: [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md)
- Pruebas de aceptación en el iPhone: [paso 1](docs/PRUEBAS_PASO1.md) · [paso 2](docs/PRUEBAS_PASO2.md) · [paso 3](docs/PRUEBAS_PASO3.md) · [paso 4](docs/PRUEBAS_PASO4.md) · [paso 5](docs/PRUEBAS_PASO5.md)
- Pruebas de la 0.11.0 en el iPhone: [docs/PRUEBAS_0.11.0.md](docs/PRUEBAS_0.11.0.md)
- Pruebas de la 0.12.0 en el iPhone: [docs/PRUEBAS_0.12.0.md](docs/PRUEBAS_0.12.0.md)
- Pruebas de la 0.13.0 en el iPhone: [docs/PRUEBAS_0.13.0.md](docs/PRUEBAS_0.13.0.md)
- Modelos de afuera, cómo está hecho: [docs/HIBRIDO.md](docs/HIBRIDO.md) · [pruebas de la 0.14.0](docs/PRUEBAS_0.14.0.md) · [de la 0.15.0](docs/PRUEBAS_0.15.0.md)
- Para retomar el trabajo: [docs/CONTINUIDAD.md](docs/CONTINUIDAD.md)
- Licencias de terceros: [LICENCIAS.md](LICENCIAS.md)

## Compilar

El CI (GitHub Actions, `macos-26-intel`) corre `swift test`, prepara llama.cpp b13368 (v1.2.0) verificado por SHA-256 (`Scripts/prepare-swiftllama.sh`), genera el proyecto con XcodeGen y produce un IPA **sin firmar** (artefacto, 7 días). Un segundo workflow, a mano o con `[motor]` en el commit, compara el motor de la 0.11.0 con el actual usando modelos reales (`Tools/MotorCheck`) y mide la memoria (`Tools/MemoriaCheck`).

Pruebas de lógica en cualquier máquina con Swift 5.9+:

```
swift test
```

Antes de cada push: `bash Scripts/escaneo-previo.sh` (secretos y datos personales en árbol e historial).
