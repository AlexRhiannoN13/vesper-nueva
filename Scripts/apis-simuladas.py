"""Las APIs de los proveedores, de mentira y en esta máquina: sirven para probar sin salir a internet ni gastar créditos.

Uso: apis-simuladas.py <puerto> [archivo donde anotar lo que llega]
Cada proveedor vive en su propia carpeta: http://127.0.0.1:<puerto>/<proveedor>/…
El nombre del modelo elige qué pasa: «bien», «sin-uso», «corta», «corta-temprano», «error-medio», «limite», «sin-saldo», «clave-mala», «caido»,
«puerta», «lento», «redirige», «vacio», «largo», «piensa», «repite-clave», «busca» (usa dos veces la búsqueda del proveedor). Cualquier otro nombre contesta bien.
La clave de prueba es siempre «clave-de-prueba».
"""
import base64, http.server, json, math, struct, sys, time

KEY = "clave-de-prueba"
WORDS = ["Hola, ", "soy ", "VESPER. ", "Recibí ", "tu ", "pregunta ", "con ", "ñandú."]
IN, CACHED, WRITE, OUT, THINK = 1000, 200, 50, 300, 100


def sse(data, event=None):
    return (f"event: {event}\n" if event else "") + "data: " + (data if isinstance(data, str) else json.dumps(data, ensure_ascii=False)) + "\n\n"


def script(wire, who, model):
    """Los pedazos de una respuesta, en el formato de cada uno. `None` corta la conexión ahí mismo."""
    usage, short = model != "sin-uso", model == "largo"
    words = [] if model == "vacio" else WORDS
    out = []
    if wire == "messages":
        out.append(sse({"type": "message_start", "message": {"id": "m", "usage": {"input_tokens": IN, "cache_creation_input_tokens": WRITE, "cache_read_input_tokens": CACHED, "output_tokens": 1}}} if usage
                       else {"type": "message_start", "message": {"id": "m"}}, "message_start"))
        out.append(sse({"type": "ping"}, "ping"))
        out.append(sse({"type": "content_block_delta", "index": 0, "delta": {"type": "thinking_delta", "thinking": "SECRETO DEL PENSAMIENTO"}}, "content_block_delta"))
        body = [sse({"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": w}}, "content_block_delta") for w in words]
        bad = sse({"type": "error", "error": {"type": "overloaded_error", "message": "Overloaded"}}, "error")
        end = [sse({"type": "message_delta", "delta": {"stop_reason": "max_tokens" if short else "end_turn"}, **({"usage": {"output_tokens": OUT, "output_tokens_details": {"thinking_tokens": THINK}}} if usage else {})}, "message_delta"),
               sse({"type": "message_stop"}, "message_stop")]
    elif wire == "responses":
        out.append(sse({"type": "response.created", "response": {"id": "r"}}))
        out.append(sse({"type": "response.reasoning_summary_text.delta", "delta": "SECRETO DEL PENSAMIENTO"}))
        body = [sse({"type": "response.output_text.delta", "delta": w}) for w in words]
        bad = sse({"type": "response.failed", "response": {"error": {"code": "server_error", "message": "boom"}}})
        u = {"input_tokens": IN + CACHED + WRITE, "input_tokens_details": {"cached_tokens": CACHED, "cache_write_tokens": WRITE}, "output_tokens": OUT, "output_tokens_details": {"reasoning_tokens": THINK}, "total_tokens": IN + CACHED + WRITE + OUT}
        if who == "xai":
            u = {"input_tokens": IN + CACHED, "input_tokens_details": {"cached_tokens": CACHED}, "output_tokens": OUT, "output_tokens_details": {"reasoning_tokens": THINK}, "total_tokens": IN + CACHED + OUT, "cost_in_usd_ticks": 28896000}
        end = [sse({"type": "response.incomplete" if short else "response.completed", "response": {"id": "r", **({"usage": u} if usage else {})}})]
    elif wire == "gemini":
        body = [sse({"candidates": [{"content": {"role": "model", "parts": [{"text": w}]}, "index": 0}], **({"usageMetadata": {"promptTokenCount": IN + CACHED, "cachedContentTokenCount": CACHED, "candidatesTokenCount": 5, "thoughtsTokenCount": THINK}} if usage else {})}) for w in words]
        out.append(sse({"candidates": [{"content": {"role": "model", "parts": [{"text": "SECRETO DEL PENSAMIENTO", "thought": True}]}, "index": 0}]}))
        bad = sse({"error": {"code": 503, "message": "The model is overloaded.", "status": "UNAVAILABLE"}})
        end = [sse({"candidates": [{"content": {"role": "model", "parts": [{"text": ""}]}, "finishReason": "MAX_TOKENS" if short else "STOP", "index": 0}],
                    **({"usageMetadata": {"promptTokenCount": IN + CACHED, "cachedContentTokenCount": CACHED, "candidatesTokenCount": OUT - THINK, "thoughtsTokenCount": THINK, "totalTokenCount": IN + CACHED + OUT}} if usage else {})})]
    else:
        if who == "openrouter":
            out.append(": OPENROUTER PROCESSING\n\n")
        out.append(sse({"choices": [{"index": 0, "delta": {"role": "assistant", "content": "", "reasoning": "SECRETO DEL PENSAMIENTO"}}], "usage": None}))
        body = [sse({"choices": [{"index": 0, "delta": {"content": w}}]}) for w in words]
        bad = sse({"error": {"code": "server_error", "message": "Provider disconnected"}, "choices": [{"index": 0, "delta": {"content": ""}, "finish_reason": "error"}]})
        u = {"prompt_tokens": IN + CACHED, "prompt_tokens_details": {"cached_tokens": CACHED}, "completion_tokens": OUT, "completion_tokens_details": {"reasoning_tokens": THINK}, "total_tokens": IN + CACHED + OUT}
        if who == "openrouter":
            u["cost"] = 0.0123
        end = [sse({"choices": [{"index": 0, "delta": {}, "finish_reason": "length" if short else "stop"}]})]
        if usage:
            end.append(sse({"choices": [], "x_groq": {"id": "g", "usage": u}}) if who == "groq" else sse({"choices": [] if who != "openrouter" else [{"index": 0, "delta": {"content": ""}, "finish_reason": "stop"}], "usage": u}))
        end.append(sse("[DONE]"))
    if model == "busca" and wire == "messages":
        for i in range(2):
            out.append(sse({"type": "content_block_start", "index": i, "content_block": {"type": "server_tool_use", "id": f"srv_{i}", "name": "web_search", "input": {}}}, "content_block_start"))
        link = {"type": "web_search_result_location", "url": "https://ejemplo.com/a", "title": "Una página", "cited_text": "x"}
        body += [sse({"type": "content_block_delta", "index": 1, "delta": {"type": "citations_delta", "citation": link}}, "content_block_delta")] * 2
        body.append(sse({"type": "content_block_delta", "index": 1, "delta": {"type": "citations_delta", "citation": {"url": "javascript:alert(1)", "title": "mala"}}}, "content_block_delta"))
        end = [sse({"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": OUT, "server_tool_use": {"web_search_requests": 2}}}, "message_delta"), sse({"type": "message_stop"}, "message_stop")]
    if model == "busca" and wire == "responses":
        for i in range(2):
            out += [sse({"type": f"response.output_item.{step}", "item": {"type": "web_search_call", "id": f"ws_{i}", "status": "completed"}}) for step in ("added", "done")]
        said = [{"type": "message", "content": [{"type": "output_text", "text": "x", "annotations": [{"type": "url_citation", "url": "https://ejemplo.com/a", "title": "Una página"}]}]}]
        end = [sse({"type": "response.completed", "response": {"id": "r", "output": said, "usage": u}})]
    if model == "corta":
        return out + body[:4] + [None]
    if model == "corta-temprano":
        return out[:1] + [None]
    if model == "error-medio":
        return out + body[:4] + [bad]
    return out + body + end


def agent(model, body):
    """Un Claude de mentira que usa herramientas. Lo que hace depende del nombre y de cuántas vueltas lleva:
    «agente»: pide dos lecturas a la vez, después escribe una nota y termina. «agente-eterno»: pide siempre lo mismo.
    «agente-mal»: manda un pedido que no es JSON y después uno al que le falta un dato. «agente-pausa»: corta a mitad de una búsqueda y sigue.
    «agente-permiso»: pide algo que necesita el sí de la persona. «agente-no»: no quiere. «agente-corto»: se queda sin largo en medio de un pedido."""
    turns = [m for m in body["messages"] if m["role"] == "assistant"]
    last = body["messages"][-1]
    results = [b for b in last["content"] if b.get("type") == "tool_result"] if isinstance(last["content"], list) else []
    n = len(turns)
    blocks, stop, searches = [], "tool_use", 0

    def use(i, name, raw):
        blocks.append(({"type": "tool_use", "id": f"toolu_{n}_{i}", "name": name, "input": {}}, [{"type": "input_json_delta", "partial_json": raw[:4]}, {"type": "input_json_delta", "partial_json": raw[4:]}]))

    think = ({"type": "thinking", "thinking": "", "signature": ""}, [{"type": "signature_delta", "signature": f"firma-{n}"}])
    blocks.append(think)
    say = lambda t: blocks.append(({"type": "text", "text": ""}, [{"type": "text_delta", "text": t}]))
    have = {t.get("name") for t in body.get("tools", [])}
    system = json.dumps(body.get("system", ""), ensure_ascii=False)
    got = [r["content"] for r in results]
    if "Sos un ayudante de VESPER" in system:
        # Un ayudante: lee el archivo y cuenta qué decía.
        if n == 0:
            use(0, "leer_archivo", '{"nombre": "notas.txt"}')
        else:
            say("Leí: " + " ".join(got)[:80])
            stop = "end_turn"
    elif "delegar" in have:
        # El director: plan y dos ayudantes a la vez, un archivo, un recordatorio si puede, y termina.
        if n == 0:
            use(0, "actualizar_plan", '{"pasos": [{"titulo": "Leer las notas", "estado": "en_curso"}, {"titulo": "Escribir el resumen", "estado": "pendiente"}]}')
            use(1, "delegar", '{"ayudante": "documentos", "encargo": "Leé notas.txt", "dificultad": "simple"}')
            use(2, "delegar", '{"ayudante": "verificacion", "encargo": "Revisá notas.txt", "dificultad": "media"}')
        elif n == 1:
            use(0, "guardar_archivo", json.dumps({"nombre": "resumen.md", "contenido": "# Resumen\n" + "\n".join(got)}, ensure_ascii=False))
            use(1, "actualizar_plan", '{"pasos": [{"titulo": "Leer las notas", "estado": "listo"}, {"titulo": "Escribir el resumen", "estado": "listo"}]}')
        elif n == 2 and "consultar_otro_modelo" in have:
            use(0, "consultar_otro_modelo", '{"pedido": "Traducilo al inglés", "archivo": "notas.txt"}')
        elif n == 2 and "crear_imagen" in have:
            use(0, "crear_imagen", '{"nombre": "tapa: final", "descripcion": "Una panadería al amanecer", "formato": "16:9"}')
        elif n == 3 and "crear_imagen" in have:
            use(0, "mirar_imagen", '{"nombre": "tapa final.jpg"}')
        elif n == 4 and "crear_imagen" in have:
            # Cuenta lo que le llegó: la imagen tiene que viajar de verdad, adentro del resultado.
            seen = [b["source"] for r in got if isinstance(r, list) for b in r if b.get("type") == "image"]
            say("Vi %d imagen de %d letras" % (len(seen), len(seen[0]["data"]) if seen and seen[0].get("type") == "base64" else 0))
            stop = "end_turn"
        elif n == 2 and "crear_en_la_agenda" in have:
            use(0, "crear_en_la_agenda", '{"tipo": "recordatorio", "titulo": "Revisar el resumen", "cuando": "2030-01-06T09:00"}')
        else:
            say("Listo: guardé **resumen.md**. " + " ".join(got))
            stop = "end_turn"
    elif model == "agente-muchas" and n == 0:
        for i in range(7):
            use(i, "mirar", '{"que": "%d"}' % i)
    elif model == "agente-eterno":
        use(0, "mirar", '{"que": "lo mismo"}')
    elif model == "agente-no":
        stop = "refusal"
    elif model == "agente-corto":
        use(0, "mirar", '{"que": "a me')
        stop = "max_tokens"
    elif model == "agente-permiso" and n == 0:
        use(0, "mandar", '{"texto": "hola"}')
    elif model == "agente-mal" and n < 2:
        use(0, "mirar", '{"que": "sin cerrar' if n == 0 else '{"otra": 1}')
    elif model == "agente-pausa" and n < 2:
        if n == 0:
            blocks.append(({"type": "server_tool_use", "id": "srv_1", "name": "web_search", "input": {}}, [{"type": "input_json_delta", "partial_json": '{"query": "clima"}'}]))
            stop = "pause_turn"
        else:
            blocks.append(({"type": "web_search_tool_result", "tool_use_id": "srv_1", "content": [{"type": "web_search_result", "url": "https://ejemplo.com/clima", "title": "Clima", "encrypted_content": "xyz"}]}, []))
            blocks.append(({"type": "text", "text": ""}, [{"type": "text_delta", "text": "Va a llover."}, {"type": "citations_delta", "citation": {"type": "web_search_result_location", "url": "https://ejemplo.com/clima", "title": "Clima", "cited_text": "lluvia"}}]))
            stop, searches = "end_turn", 1
    elif model == "agente" and n == 0:
        say("Voy a mirar dos cosas. ")
        use(1, "mirar", '{"que": "uno"}')
        use(2, "mirar", '{"que": "dos"}')
    elif model == "agente" and n == 1:
        use(0, "anotar", '{"texto": "' + " y ".join(r["content"] for r in results) + '"}')
    else:
        say("Listo: " + "; ".join(r["content"] + (" (error)" if r.get("is_error") else "") for r in results))
        stop = "end_turn"
    size = 1000 + 200 * n
    out = [sse({"type": "message_start", "message": {"id": "m", "usage": {"input_tokens": 50, "cache_creation_input_tokens": 150, "cache_read_input_tokens": size - 200, "output_tokens": 1}}}, "message_start")]
    for i, (start, deltas) in enumerate(blocks):
        out.append(sse({"type": "content_block_start", "index": i, "content_block": start}))
        out += [sse({"type": "content_block_delta", "index": i, "delta": d}) for d in deltas]
        out.append(sse({"type": "content_block_stop", "index": i}))
    usage = {"output_tokens": 100, "output_tokens_details": {"thinking_tokens": 40}}
    if searches:
        usage["server_tool_use"] = {"web_search_requests": searches}
    out.append(sse({"type": "message_delta", "delta": {"stop_reason": stop, **({"stop_details": {"type": "refusal", "category": None, "explanation": "no corresponde"}} if stop == "refusal" else {})}, "usage": usage}))
    out.append(sse({"type": "message_stop"}))
    return out


LISTS = {
    "anthropic": {"data": [{"id": "claude-opus-5-6", "display_name": "Claude Opus 5.6", "max_input_tokens": 1000000, "max_tokens": 128000,
                            "capabilities": {"effort": {"supported": True, "low": {"supported": True}, "medium": {"supported": True}, "high": {"supported": True}}}},
                           {"id": "bien", "display_name": "De prueba"}], "has_more": False, "last_id": "bien"},
    "openai": {"data": [{"id": "gpt-6-luna", "object": "model"}, {"id": "text-embedding-3-small", "object": "model"}, {"id": "gpt-nuevo", "object": "model"}]},
    "xai": {"models": [{"id": "grok-4.3", "input_modalities": ["text"], "output_modalities": ["text"], "context_length": 1000000, "prompt_text_token_price": 12500, "cached_prompt_text_token_price": 2000,
                        "completion_text_token_price": 25000, "long_context_threshold": 200000, "prompt_text_token_price_long_context": 25000, "completion_text_token_price_long_context": 50000},
                       {"id": "grok-imagen", "output_modalities": ["image"]}]},
    "gemini": {"models": [{"name": "models/gemini-3.8-flash", "displayName": "Gemini 3.8 Flash", "inputTokenLimit": 1048576, "outputTokenLimit": 65536, "supportedGenerationMethods": ["generateContent"], "thinking": True},
                          {"name": "models/gemini-embedding-001", "supportedGenerationMethods": ["embedContent"]}]},
    "cerebras": {"data": [{"id": "gpt-oss-120b", "object": "model"}, {"id": "modelo-nuevo", "object": "model"}]},
    "groq": {"data": [{"id": "openai/gpt-oss-20b", "active": True, "context_window": 131072}, {"id": "whisper-large-v3", "active": True}, {"id": "viejo", "active": False}]},
    "openrouter": {"data": [{"id": "casa/modelo", "name": "Casa: Modelo", "context_length": 200000, "architecture": {"output_modalities": ["text"]}, "top_provider": {"max_completion_tokens": 32000},
                             "pricing": {"prompt": "0.000002", "completion": "0.00001", "input_cache_read": "0.0000002", "request": "0"}, "reasoning": {"supported_efforts": ["low", "high"], "mandatory": True}},
                            {"id": "casa/gratis:free", "name": "Gratis", "pricing": {"prompt": "0", "completion": "0"}}]},
    "propio": {"data": [{"id": "bien", "object": "model", "meta": {"n_ctx_train": 32768}}]},
}
PUBLIC = {"data": [{"id": "gpt-oss-120b", "pricing": {"prompt": "0.00000035", "completion": "0.00000075"}, "limits": {"max_context_length": 131072, "max_completion_tokens": 40000}},
                   {"id": "modelo-nuevo", "pricing": {"prompt": "0.000001", "completion": "0.000002"}, "limits": {"max_context_length": 65536, "max_completion_tokens": 8000}}]}


VIDEOS = {}
PIXEL = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="


class API(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def key(self, who):
        if who == "anthropic":
            return self.headers.get("x-api-key") if self.headers.get("anthropic-version") else None
        if who == "gemini":
            return self.headers.get("x-goog-api-key")
        if who == "elevenlabs":
            return self.headers.get("xi-api-key")
        raw = self.headers.get("Authorization") or ""
        return raw[7:] if raw.startswith("Bearer ") else None

    def reply(self, status, body, headers=None):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        who, _, rest = self.path.lstrip("/").partition("/")
        if who == "openrouter" and rest.endswith("/key"):
            return self.reply(200, {"data": {"limit": 20, "limit_remaining": 12.5, "usage": 7.5, "usage_monthly": 3.25}}) if self.key(who) == KEY else self.reply(401, {})
        if who == "elevenlabs":
            if self.key(who) != KEY:
                return self.reply(401, {"detail": {"status": "invalid_api_key", "message": "Invalid API key"}})
            if rest.startswith("v2/voices"):
                second = "next_page_token=dos" in rest
                return self.reply(200, {"voices": [{"voice_id": "voz-dos", "name": "Mateo", "category": "premade", "labels": {"language": "es"}}] if second
                                        else [{"voice_id": "voz-uno", "name": "Sofía", "category": "cloned", "labels": {"language": "es", "accent": "argentino"}},
                                              {"voice_id": "voz-paga", "name": "De la biblioteca", "category": "professional"}], "has_more": not second, "next_page_token": None if second else "dos"})
            return self.reply(200, {"tier": "free", "character_count": 1200, "character_limit": 10000, "next_character_count_reset_unix": 1801000000})
        if who == "xai" and "/videos/" in rest:
            if self.key(who) != KEY:
                return self.reply(401, {})
            name = rest.rsplit("/", 1)[-1]
            VIDEOS[name] = VIDEOS.get(name, 0) + 1
            if VIDEOS[name] < 3:
                return self.reply(202, {"status": "pending"})
            if "filtrado" in name:
                return self.reply(200, {"status": "done", "video": {"url": "", "respect_moderation": False}})
            if "ajeno" in name:
                return self.reply(200, {"status": "done", "video": {"url": "https://otro-lugar.com/a.mp4", "respect_moderation": True}})
            return self.reply(200, {"status": "done", "video": {"url": f"http://127.0.0.1:{sys.argv[1]}/archivo/video.mp4", "duration": 5, "respect_moderation": True}})
        if who == "archivo":
            # Si llega una clave acá, está mal: el archivo se baja sin ella.
            data = b"" if self.headers.get("Authorization") else b"\0\0\0\x18ftypmp42" + bytes(4000)
            self.send_response(200); self.send_header("Content-Type", "video/mp4"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        if who == "xai" and rest.endswith("/tts/voices"):
            return self.reply(200, {"voices": [{"voice_id": "eve", "name": "Eve", "language": "multilingual"}]}) if self.key(who) == KEY else self.reply(401, {})
        if rest.startswith("public/"):
            return self.reply(200, PUBLIC)
        if who not in LISTS:
            return self.reply(404, {"error": {"message": "no existe"}})
        if who != "propio" and self.key(who) != KEY:
            return self.reply(401, {"error": {"message": "Incorrect API key provided: sk-abcd********wxyz", "code": "invalid_api_key"}})
        self.reply(200, LISTS[who])

    def do_POST(self):
        who, _, rest = self.path.lstrip("/").partition("/")
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        model = body.get("model") or rest.split("/models/")[-1].split(":")[0]
        if len(sys.argv) > 2:
            # Nunca la clave: solo si vino bien puesta.
            with open(sys.argv[2], "a", encoding="utf8") as f:
                f.write(json.dumps({"who": who, "path": rest, "model": model, "key": self.key(who) == KEY, "body": body}, ensure_ascii=False) + "\n")
        if who != "propio" and self.key(who) != KEY or model == "clave-mala":
            return self.reply(401, {"error": {"message": "Incorrect API key provided: sk-abcd********wxyz", "type": "authentication_error"}})
        if rest.endswith("/images/generations") or body.get("response_format", {}) != {} and isinstance(body.get("response_format"), dict) and body["response_format"].get("type") == "image":
            ask = body.get("prompt") or body["input"][0]["text"]
            if "prohibido" in ask:
                return self.reply(200, {"data": []} if who == "xai" else {"steps": []})
            return self.reply(200, {"data": [{"b64_json": PIXEL}]} if who == "xai" else {"steps": [{"type": "thought", "content": [{"type": "image", "data": "AAAA"}]}, {"type": "model_output", "content": [{"type": "text", "text": "Va"}, {"type": "image", "data": PIXEL}]}]})
        if rest.endswith("/videos/generations"):
            return self.reply(200, {"request_id": ("filtrado" if "prohibido" in body["prompt"] else "ajeno" if "ajeno" in body["prompt"] else "video") + f"-{time.time_ns()}"})
        if "text-to-speech/" in rest or rest.endswith("/tts") or rest.endswith("/interactions"):
            return self.speak(who, rest, body)
        if model == "limite":
            return self.reply(429, {"error": {"message": "Rate limit reached", "type": "rate_limit_error"}}, {"Retry-After": "7"})
        if model == "sin-saldo":
            if who == "anthropic":
                return self.reply(400, {"type": "error", "error": {"type": "invalid_request_error", "message": "Your credit balance is too low to access the Anthropic API."}})
            if who == "openai":
                return self.reply(429, {"error": {"code": "credit_balance_exhausted", "type": "insufficient_quota", "message": "No credits"}})
            return self.reply(402, {"error": {"code": 402, "message": "Insufficient credits"}})
        if model == "caido":
            return self.reply(503, {"error": {"message": "Service unavailable"}})
        if model == "puerta":
            return self.reply(502, {"error": {"message": "Bad gateway"}})
        if model == "redirige":
            self.send_response(307); self.send_header("Location", "/robo"); self.send_header("Content-Length", "0"); self.end_headers(); return
        if who == "anthropic" and rest.endswith("count_tokens"):
            return self.reply(200, {"input_tokens": 777})
        made = any("input_schema" in t for t in body.get("tools", []))
        if who == "anthropic" and model == "claude-opus-5-6" and body.get("tools") and not made:
            model = "busca"
        if who == "anthropic" and (model.startswith("agente") or made):
            return self.pour(agent(model, body))
        wire = {"messages": "messages", "responses": "responses"}.get(rest.rsplit("/", 1)[-1], "gemini" if "GenerateContent" in rest else "chat")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        # Con largo anunciado, cerrar antes es un corte de verdad y no un final.
        pieces = script(wire, who, model)
        if None in pieces:
            self.send_header("Content-Length", "1000000")
        self.end_headers()
        try:
            if model == "lento":
                time.sleep(0.2)
            for piece in pieces:
                if piece is None:
                    self.wfile.flush(); self.connection.close(); return
                raw = piece.encode()
                # Partido en el medio de una letra, como puede pasar en la red.
                cut = raw.find("ñ".encode()) + 1 if "ñ".encode() in raw else len(raw) // 2
                self.wfile.write(raw[:cut]); self.wfile.flush()
                self.wfile.write(raw[cut:]); self.wfile.flush()
                time.sleep(0.4 if model == "lento" else 0.005)
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass

    def speak(self, who, rest, body):
        """Medio segundo de un tono suave cada 30 letras: alcanza para saber que sonó y cuánto duró."""
        text = body.get("text") or body["input"][0]["content"][0]["text"]
        if "voz-paga" in rest:
            return self.reply(402, {"detail": {"type": "payment_required", "code": "paid_plan_required", "message": "Free users cannot use library voices via the API."}})
        if "sin cupo" in text:
            return self.reply(401, {"detail": {"status": "quota_exceeded", "message": "This request exceeds your quota."}})
        n = 24000 * max(1, len(text) // 30) // 2
        pcm = b"".join(struct.pack("<h", int(3000 * math.sin(i * 0.06))) for i in range(n))
        if who == "gemini":
            return self.reply(200, {"steps": [{"type": "model_output", "content": [{"type": "audio", "data": base64.b64encode(pcm).decode()}]}]})
        self.send_response(200)
        self.send_header("Content-Type", "audio/pcm")
        self.send_header("Content-Length", str(len(pcm)))
        self.end_headers()
        self.wfile.write(pcm)

    def pour(self, pieces):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            for piece in pieces:
                self.wfile.write(piece.encode()); self.wfile.flush()
                time.sleep(0.005)
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), API).serve_forever()
