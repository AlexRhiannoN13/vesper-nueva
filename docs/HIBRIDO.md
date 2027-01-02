# VESPER híbrida: modelos del iPhone y de afuera

Una sola VESPER, una sola charla y una sola memoria. El modelo que contesta es una pieza que se cambia: la personalidad, los recuerdos, los permisos y el registro de gastos son de la app.

## Plan y versiones
| Versión | Qué trae |
|---|---|
| 0.14.0 | Proveedores, claves en el Llavero, modos Local y Manual, permisos por proveedor, topes y registro de gastos |
| 0.15.0 | Modos Automático e Híbrido, seguir con otro proveedor si uno falla, usar primero los créditos que vencen antes |

Con los modelos de afuera apagados (como viene) no cambia nada de la 0.13.0.

## Cómo elige
| Modo | Qué hace |
|---|---|
| Local | Todo en el iPhone. Ni siquiera mira a los proveedores |
| Manual | Contesta el modelo que elegiste. Si no puede, el iPhone, y lo dice |
| Automático | Mide el pedido por su forma, en el iPhone y sin modelo, y decide |
| Híbrido | Como Automático. Además, el modelo del iPhone resume la charla antes de mandar: viajan ese resumen y los dos últimos mensajes |

Solo elige entre los proveedores que autorizaste en su ficha («VESPER lo puede elegir sola»). En orden:

1. **Se queda en el iPhone** si no hay conexión, si trae una foto, si parece tener una clave, si es personal y ese proveedor no puede recibir recuerdos, o si es simple.
2. **Va afuera** si es difícil o no entra en el modelo del iPhone. Lo intermedio va según la preferencia: con «Equilibrio», si hay un crédito que vence en 10 días o menos, o si el iPhone está caliente o con poca batería.
3. **A cuál:** uno que alcance para el pedido; después el crédito que vence antes, tu prioridad, el más barato y el más rápido.
4. **Si falla antes de escribir,** sigue con otro proveedor autorizado, hasta tres, y al final el iPhone. Si falla después de escribir algo, no se reintenta: se pagaría dos veces.

Qué tan capaz es un modelo se estima por su precio, que es lo único que todos publican. Por eso conviene marcar favoritos: si hay, elige solo entre ellos.

En ningún modo se usa un modelo al que no se le pueda poner techo a lo que piensa, salvo sin pensar o con tu permiso en Manual.

## Piezas
Todo lo de `Core/Hybrid` es Swift con Foundation y SQLite. No sabe de pantallas, de iOS ni de llama.cpp: compila y se prueba también en Linux.

| Archivo | Qué hace |
|---|---|
| `Provider.swift` | Proveedores, permisos, topes, modos. Todo lo que elige la persona, sin claves |
| `ModelInfo.swift` | Lista de modelos de cada proveedor y tabla de precios con fecha |
| `ProviderWire.swift` | Arma el pedido y lee la respuesta. Cuatro formatos: Messages, Responses, Chat Completions y Gemini |
| `ProviderClient.swift` | La red: respuesta de a pedazos, sin caché, sin cookies y sin seguir redirecciones, para que una clave no termine en otro lugar |
| `ProviderFailure.swift` | Qué falló, si se pudo haber cobrado y cuánto esperar |
| `RemoteContext.swift` | Arma lo mínimo que viaja según los permisos, y deja constancia de qué se mandó |
| `SpendLedger.swift`, `Funds.swift`, `Money.swift` | Libro de gastos, saldos y topes |
| `TaskGauge.swift`, `Router.swift` | Cuán difícil es el pedido y quién conviene que conteste |
| `PhoneBrief.swift` | El resumen que hace el iPhone para el modo Híbrido: cuándo conviene y qué se tapa |
| `HybridRunner.swift` | Une todo: aparta la plata, manda, escucha, anota |
| `RemoteAskCost.swift` | «Otro modelo» con el mismo control de gasto, la regla para los que piensan sin freno y el límite de clave de OpenRouter |
| `RouteStamp.swift` | De dónde salió una respuesta |

La app pone el resto: `ProviderKeys.swift` (Llavero y conexión), `AppModel+Hybrid.swift`, `ProvidersScreen.swift` y `CostsScreen.swift`.

### Para llevarlo a otro proyecto
`HybridRunner.run` pide tres cosas de afuera: cómo leer una clave, si se canceló y dónde mostrar el texto. En Apple se copia `Core/Hybrid` y se completa eso. En Python (Juno) o en una PC se reescribe con las mismas reglas: `Tests/…/Hybrid*Tests.swift` dice qué tiene que cumplir cada pieza y `Scripts/apis-simuladas.py` sirve igual para probarlo, porque es Python sin dependencias. Por ahora no se tocó ningún otro proyecto.

## Qué viaja
Siempre: la personalidad compartida (sin las reglas propias del iPhone), la fecha y la pregunta. Lo demás depende de cada proveedor:

| Dato | De fábrica |
|---|---|
| Mensajes anteriores | 6 |
| Resumen de lo más viejo de la charla | Sí |
| Recuerdos que vengan al caso | No |
| Pedazos de otras charlas | No |
| Indicaciones privadas | No |
| Texto de archivos | No |
| Fotos | Solo si ese proveedor tiene el permiso y el modelo las puede mirar |
| Lo que la app leyó de tu Calendario y Recordatorios | Nunca en la charla. Una tarea la puede mirar si se lo permitís al crearla |

Antes de mandar se revisa que no haya algo con forma de clave o de tarjeta. Debajo de cada respuesta se puede ver qué se mandó.

Los mensajes anteriores viajan como se ven en la charla. Si una respuesta del iPhone contó algo de un archivo o de un recuerdo, eso es parte de la charla. El resumen, que no se ve, no viaja si incluye un archivo y ese proveedor no puede recibirlos.

## Cargar un proveedor
Al guardar la clave, VESPER la comprueba, lo prende y lee los modelos que esa clave puede usar, con sus precios: los que informa el proveedor o los de la tabla de la app. No gasta tokens. La lista se renueva al abrir el selector si tiene más de un día. La ficha muestra junto todo lo que falta. En Manual, si el elegido no puede contestar, el encabezado del chat lo dice antes de mandar y lleva adonde se arregla.

Si el nombre se escribe a mano, «GPT-Sol 6.2» y `gpt-6.2-sol` son el mismo modelo.

## Gastos
1. Se calcula lo máximo que puede costar la consulta: la entrada por su precio más caro y la respuesta entera.
2. Si no entra en algún tope o en el saldo anotado, no se manda. Si alcanza achicando la respuesta, se achica.
3. Se aparta ese máximo en el libro **antes** de mandar.
4. Al terminar se anota lo real: lo que informó el proveedor; si no informó, lo que dan sus números de tokens; si tampoco, el máximo apartado.
5. Si la app se cierra en el medio, lo apartado queda contado como gastado.
6. Si el libro no abre, no sale nada.
7. Si uno falla y se prueba con otro, todo junto tiene que entrar en el tope por consulta.
8. Un modelo del que nadie publica el precio se puede usar en Manual contándolo caro (US$ 10 y 50 por millón; los «pro», 30 y 180), hasta que escribas el suyo. En Automático e Híbrido no entra.
9. Por omisión, sin saldo anotado no se manda. En la ficha alcanza con escribir un número; OpenRouter informa lo que le queda a la clave y eso se usa solo. «Usarlo sin anotar el saldo» lo deja frenado por los topes, y necesita uno por mes.
10. Un proveedor propio empieza como «Saldo o crédito»: «Sin costo» se elige a mano, porque ahí no hay topes.

El libro es `hibrido.sqlite`, aparte de `vesper.sqlite`: por eso se puede volver a la 0.13.0 sin perder charlas. Guarda números y nombres de modelos, nunca el texto.

VESPER no compra saldo ni activa recargas: no hay código que lo haga. Que la cuenta de un proveedor tenga la recarga automática apagada se mira en su web.

## Claves
- En el Llavero de iOS, solo para este dispositivo y con el teléfono desbloqueado. No van al respaldo de VESPER ni a iCloud.
- Cada clave queda atada a la dirección para la que se guardó. Si la dirección cambia, no viaja al lugar nuevo.
- No aparecen en el diagnóstico, en el historial ni en los mensajes de error: lo que devuelve un proveedor no se muestra tal cual.
- Un servidor intermediario no hace falta para uso personal: la clave va directo del Llavero al proveedor. Haría falta si la app se compartiera con otras personas, porque una clave propia no se puede repartir dentro de una app.

## Los proveedores
Mirado en sus documentos oficiales el 2 de enero de 2027. Los precios de la tabla llevan esa fecha y se pueden corregir en la app.

| | Formato | Costo que informa | Saldo con una clave común |
|---|---|---|---|
| Anthropic | Messages | Tokens, con caché aparte | No |
| OpenAI | Responses, sin guardar | Tokens | No |
| xAI | Responses, sin guardar | Costo exacto | No; pide clave de administración |
| Google Gemini | Propio | Tokens | No |
| Cerebras | Chat Completions | Tokens | No |
| Groq | Chat Completions | Tokens | No; cobra por mes |
| OpenRouter | Chat Completions | Costo exacto | No; sí el límite de la clave, lo que le queda y lo usado, que VESPER muestra al verificar |
| Propio | Chat Completions | Si informa tokens | No |

Un proveedor que hable como OpenAI se agrega desde la app. Uno con formato propio necesita una versión nueva.

## Límites
- La marca que deja la agenda en el iPhone existe desde la 0.14.0. En una charla más vieja, ese texto es un mensaje común y puede viajar entre los anteriores.
- El resumen del iPhone tapa correos, teléfonos y documentos por su forma, y se le pide al modelo que no ponga datos de otras personas. Un nombre o una dirección escrita en palabras puede pasar: es una ayuda y no una garantía.
- Una respuesta que el iPhone escribió con tus recuerdos es parte de la charla. Si autorizás mensajes anteriores, puede viajar entre ellos.
- xAI no deja ponerle techo a lo que el modelo piensa. Por eso VESPER le pide que no piense, y si ese modelo no puede, no lo manda. En su ficha se puede permitir igual para Manual, con la advertencia de que puede costar más que el tope.
- El saldo es una cuenta de la app: no ve lo que se gaste por otro lado.
- «Otro modelo», en un servidor de internet, usa el mismo registro y los mismos topes desde la 0.15.0. Pide el precio, o que marques que no cobra. En tu red sigue igual que siempre.
- Ningún proveedor real se probó todavía: todo lo automático corre contra APIs simuladas. Falta una consulta real por proveedor, con la clave puesta en la app.
