import Foundation

/// Un pedido listo, sin la clave: la clave se pone recién al salir y no se guarda en ningún lado.
struct HTTPCall: Equatable, Sendable {
    var url: URL
    var method = "POST"
    var headers: [String: String] = [:]
    var body: Data? = nil
}

/// Lo que va a leer un modelo de afuera. Es igual para todos: por eso se puede cambiar de uno a otro en la misma charla.
struct RemotePrompt: Equatable, Sendable {
    var system: String
    /// Persona y VESPER, alternados, terminando en la persona.
    var turns: [PromptMessage]

    /// Cota segura de tokens: ninguno de estos modelos parte un byte en dos.
    var ceilingTokens: Int { 64 + system.utf8.count + turns.reduce(0) { $0 + $1.content.utf8.count + 16 } }
    /// Cálculo a ojo, para mostrar y para recortar.
    var roughTokens: Int { RemotePrompt.rough(system) + turns.reduce(0) { $0 + RemotePrompt.rough($1.content) + 4 } }
    static func rough(_ text: String) -> Int { (text.utf8.count + 2) / 3 }

    /// Empieza con la persona y nunca hay dos turnos seguidos del mismo lado: algunos proveedores lo rechazan.
    static func tidy(_ turns: [PromptMessage]) -> [PromptMessage] {
        var out: [PromptMessage] = []
        for turn in turns where turn.role != .system && !turn.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if out.isEmpty && turn.role == .assistant { continue }
            if let last = out.last, last.role == turn.role { out[out.count - 1].content += "\n\n" + turn.content } else { out.append(turn) }
        }
        return out
    }
}

enum ProviderWire {
    /// Cómo viaja la clave en cada uno.
    static func auth(_ kind: ProviderKind, key: String) -> [String: String] {
        switch kind {
        case .anthropic: return ["x-api-key": key]
        case .gemini: return ["x-goog-api-key": key]
        default: return ["Authorization": "Bearer \(key)"]
        }
    }

    private static func headers(_ kind: ProviderKind) -> [String: String] {
        kind == .anthropic ? ["anthropic-version": "2023-06-01"] : [:]
    }

    static func listCall(_ provider: ProviderConfig, next: String? = nil) throws -> HTTPCall {
        let (path, query) = ModelList.path(provider.kind, next: next)
        let base = try provider.base().absoluteString
        guard var parts = URLComponents(string: base + path) else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        return HTTPCall(url: url, method: "GET", headers: headers(provider.kind))
    }

    /// Cerebras publica precios y límites aparte, sin clave.
    static func publicListCall(_ provider: ProviderConfig) -> HTTPCall? {
        guard provider.kind == .cerebras, let base = try? provider.base(), let host = base.host, let scheme = base.scheme else { return nil }
        let port = base.port.map { ":\($0)" } ?? ""
        return URL(string: "\(scheme)://\(host)\(port)/public/v1/models").map { HTTPCall(url: $0, method: "GET") }
    }

    /// OpenRouter cuenta cuánto le queda a la clave. Los demás piden una clave de administración o solo lo muestran en su web.
    static func keyCall(_ provider: ProviderConfig) -> HTTPCall? {
        guard provider.kind == .openrouter, let base = try? provider.base() else { return nil }
        return URL(string: base.absoluteString + "/key").map { HTTPCall(url: $0, method: "GET", headers: headers(provider.kind)) }
    }

    /// - Parameter maxOutput: todo lo que puede escribir, con el pensamiento adentro.
    static func chatCall(_ provider: ProviderConfig, model: ModelInfo, prompt: RemotePrompt, maxOutput: Int, effort: Effort?) throws -> HTTPCall {
        let base = try provider.base().absoluteString
        var path: String
        var body: [String: Any]
        let level = effort?.rawValue
        func pair(_ role: String, _ text: String) -> [String: Any] { ["role": role, "content": text] }
        func plain(_ system: String) -> [[String: Any]] {
            (prompt.system.isEmpty ? [] : [pair(system, prompt.system)]) + prompt.turns.map { pair($0.role == .user ? "user" : "assistant", $0.content) }
        }
        switch provider.kind.wire {
        case .messages:
            path = "/messages"
            body = ["model": model.id, "max_tokens": maxOutput, "stream": true, "system": prompt.system,
                    "messages": prompt.turns.map { pair($0.role == .user ? "user" : "assistant", $0.content) }]
            if let level { body["output_config"] = ["effort": level] }
        case .responses:
            path = "/responses"
            body = ["model": model.id, "max_output_tokens": maxOutput, "stream": true, "store": false, "input": plain(provider.kind == .openai ? "developer" : "system")]
            if let level { body["reasoning"] = ["effort": level] }
        case .gemini:
            guard let safe = model.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))) else {
                throw VesperError("modelo_invalido", "Ese nombre de modelo no sirve.")
            }
            path = "/models/\(safe):streamGenerateContent?alt=sse"
            var config: [String: Any] = ["maxOutputTokens": maxOutput]
            if let level, effort != Effort.none { config["thinkingConfig"] = ["thinkingLevel": level] }
            body = ["contents": prompt.turns.map { ["role": $0.role == .user ? "user" : "model", "parts": [["text": $0.content]]] as [String: Any] },
                    "systemInstruction": ["parts": [["text": prompt.system]]], "generationConfig": config, "store": false]
        case .chat:
            path = "/chat/completions"
            body = ["model": model.id, "messages": plain("system"), "stream": true, "stream_options": ["include_usage": true]]
            // Los servidores propios viejos solo conocen el nombre anterior.
            body[provider.kind == .custom ? "max_tokens" : "max_completion_tokens"] = maxOutput
            if provider.kind == .openrouter {
                if let level { body["reasoning"] = ["effort": level] }
                var rules: [String: Any] = ["data_collection": "deny"]
                // Reparte entre empresas con precios distintos: ninguna puede pasar el precio con el que se apartó la plata.
                if let price = provider.prices[model.id] ?? model.price, !price.isFree { rules["max_price"] = ["prompt": price.input.usd, "completion": price.output.usd] }
                body["provider"] = rules
            } else if let level { body["reasoning_effort"] = level }
        }
        guard let url = URL(string: base + path) else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        var headers = headers(provider.kind)
        headers["Content-Type"] = "application/json"
        headers["Accept"] = "text/event-stream"
        return HTTPCall(url: url, headers: headers, body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]))
    }
}

enum StreamEvent: Equatable, Sendable {
    case text(String)
    /// Está pensando. El pensamiento no se muestra ni se guarda.
    case thinking
    case usage(TokenUse)
    /// Terminó bien: `stop` o `length`.
    case finished(String)
    case failed(ProviderFailure)
}

/// Lee la respuesta en vivo, renglón por renglón, en el idioma de cada proveedor.
struct StreamReader {
    let kind: ProviderKind
    let name: String
    private(set) var use = TokenUse()
    private(set) var heardUse = false
    private(set) var ended = false
    private var sawText = false
    /// El tipo del evento, si el servidor lo manda en su propio renglón.
    private var event = ""

    init(kind: ProviderKind, name: String) {
        self.kind = kind
        self.name = name
    }

    mutating func read(_ line: String) -> [StreamEvent] {
        if line.isEmpty { event = ""; return [] }
        if line.hasPrefix("event:") { event = line.dropFirst(6).trimmingCharacters(in: .whitespaces); return [] }
        guard line.hasPrefix("data:") else { return [] }
        let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if raw == "[DONE]" { return end(closing ?? "stop") }
        guard let json = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else { return [] }
        if event == "error" && kind.wire == .chat { return [.failed(.midway(json, name: name))] }
        switch kind.wire {
        case .messages: return messages(json)
        case .responses: return responses(json)
        case .gemini: return gemini(json)
        case .chat: return chat(json)
        }
    }

    private mutating func end(_ why: String) -> [StreamEvent] {
        guard !ended else { return [] }
        ended = true
        return [.finished(why)]
    }

    private mutating func heard(_ fresh: TokenUse) -> StreamEvent {
        use = fresh
        heardUse = true
        return .usage(fresh)
    }

    private mutating func say(_ text: String) -> [StreamEvent] {
        guard !text.isEmpty else { return [] }
        sawText = true
        return [.text(text)]
    }

    // MARK: Anthropic

    private mutating func messages(_ json: [String: Any]) -> [StreamEvent] {
        switch json["type"] as? String {
        case "message_start":
            guard let usage = (json["message"] as? [String: Any])?["usage"] as? [String: Any] else { return [] }
            return [heard(anthropic(usage, onto: TokenUse()))]
        case "content_block_delta":
            let delta = json["delta"] as? [String: Any]
            switch delta?["type"] as? String {
            case "text_delta": return say(delta?["text"] as? String ?? "")
            case "thinking_delta": return [.thinking]
            default: return []
            }
        case "message_delta":
            var out: [StreamEvent] = []
            if let usage = json["usage"] as? [String: Any] {
                var total = anthropic(usage, onto: use)
                total.complete = true
                out.append(heard(total))
            }
            if let why = (json["delta"] as? [String: Any])?["stop_reason"] as? String { out += end(why == "max_tokens" || why == "model_context_window_exceeded" ? "length" : why == "refusal" ? "refusal" : "stop") }
            return out
        case "message_stop": return end("stop")
        case "error": return [.failed(.midway(json["error"], name: name))]
        default: return []
        }
    }

    /// Los totales se pisan, no se suman. Lo guardado en caché viene aparte de la entrada.
    private func anthropic(_ raw: [String: Any], onto before: TokenUse) -> TokenUse {
        var out = before
        if let n = ModelList.whole(raw["input_tokens"]) { out.input = n }
        if let n = ModelList.whole(raw["cache_read_input_tokens"]) { out.cached = n }
        if let n = ModelList.whole(raw["cache_creation_input_tokens"]) { out.cacheWrite = n }
        if let n = ModelList.whole(raw["output_tokens"]) { out.output = n }
        if let n = ModelList.whole((raw["output_tokens_details"] as? [String: Any])?["thinking_tokens"]) { out.reasoning = n }
        return out
    }

    // MARK: OpenAI y xAI

    private mutating func responses(_ json: [String: Any]) -> [StreamEvent] {
        let type = json["type"] as? String ?? ""
        switch type {
        case "response.output_text.delta", "response.refusal.delta": return say(json["delta"] as? String ?? "")
        case "response.completed", "response.incomplete", "response.failed":
            let response = json["response"] as? [String: Any] ?? [:]
            var out: [StreamEvent] = []
            if let usage = response["usage"] as? [String: Any] { out.append(heard(openAI(usage, input: "input_tokens", output: "output_tokens"))) }
            if type == "response.failed" { return out + [.failed(.midway(response["error"], name: name))] }
            return out + end(type == "response.incomplete" ? "length" : "stop")
        case "error": return [.failed(.midway(json["error"] ?? json, name: name))]
        default: return type.hasPrefix("response.reasoning") ? [.thinking] : []
        }
    }

    /// En este formato lo guardado en caché ya está contado adentro de la entrada.
    private func openAI(_ raw: [String: Any], input: String, output: String) -> TokenUse {
        let inside = raw[input + "_details"] as? [String: Any] ?? raw["prompt_tokens_details"] as? [String: Any]
        let detail = raw[output + "_details"] as? [String: Any] ?? raw["completion_tokens_details"] as? [String: Any]
        var out = TokenUse(complete: true)
        out.cached = max(0, ModelList.whole(inside?["cached_tokens"]) ?? 0)
        out.cacheWrite = max(0, ModelList.whole(inside?["cache_write_tokens"]) ?? 0)
        out.input = max(0, (ModelList.whole(raw[input]) ?? 0) - out.cached - out.cacheWrite)
        out.output = max(0, ModelList.whole(raw[output]) ?? 0)
        out.reasoning = max(0, ModelList.whole(detail?["reasoning_tokens"]) ?? 0)
        // Si la suma no cierra, el pensamiento vino aparte: también se cobra.
        if let total = ModelList.whole(raw["total_tokens"]), out.reasoning > 0, total >= out.totalInput + out.output + out.reasoning { out.output += out.reasoning }
        if let ticks = ModelList.whole(raw["cost_in_usd_ticks"]) { out.reported = Money(nano: Int64((Double(ticks) / 10).rounded(.up))) }
        else if let cost = raw["cost"] as? Double ?? (raw["cost"] as? Int).map(Double.init), kind == .openrouter { out.reported = .usd(cost) }
        return out
    }

    // MARK: El formato de siempre

    private mutating func chat(_ json: [String: Any]) -> [StreamEvent] {
        var out: [StreamEvent] = []
        let groq = json["x_groq"] as? [String: Any]
        if let usage = json["usage"] as? [String: Any] ?? groq?["usage"] as? [String: Any] { out.append(heard(openAI(usage, input: "prompt_tokens", output: "completion_tokens"))) }
        if let error = json["error"], !(error is NSNull) { return out + [.failed(.midway(error, name: name))] }
        if let error = groq?["error"] as? String { return out + [.failed(.midway(error, name: name))] }
        guard let choice = (json["choices"] as? [[String: Any]])?.first else { return out }
        let delta = choice["delta"] as? [String: Any] ?? choice["message"] as? [String: Any]
        if let text = delta?["content"] as? String, !text.isEmpty { out += say(text) }
        else if ["reasoning", "reasoning_content"].contains(where: { !((delta?[$0] as? String) ?? "").isEmpty }) || delta?["reasoning_details"] is [Any] { out.append(.thinking) }
        // No se da por terminado acá: los números llegan después, en un pedazo aparte.
        if closing == nil, let why = choice["finish_reason"] as? String { closing = why == "length" ? "length" : "stop" }
        return out
    }
    /// Ya dijo que terminó, aunque todavía falte el cierre.
    private var closing: String?

    // MARK: Gemini

    private mutating func gemini(_ json: [String: Any]) -> [StreamEvent] {
        var out: [StreamEvent] = []
        if let usage = json["usageMetadata"] as? [String: Any] {
            var total = TokenUse()
            total.cached = ModelList.whole(usage["cachedContentTokenCount"]) ?? 0
            total.input = max(0, (ModelList.whole(usage["promptTokenCount"]) ?? 0) - total.cached) + (ModelList.whole(usage["toolUsePromptTokenCount"]) ?? 0)
            total.reasoning = ModelList.whole(usage["thoughtsTokenCount"]) ?? 0
            total.output = (ModelList.whole(usage["candidatesTokenCount"]) ?? 0) + total.reasoning
            out.append(heard(total))
        }
        if let error = json["error"] { return out + [.failed(.midway(error, name: name))] }
        if let blocked = (json["promptFeedback"] as? [String: Any])?["blockReason"] as? String, !blocked.isEmpty { use.complete = true; return out + end("refusal") }
        guard let candidate = (json["candidates"] as? [[String: Any]])?.first else { return out }
        for part in (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? [] {
            if part["thought"] as? Bool == true { out.append(.thinking) } else { out += say(part["text"] as? String ?? "") }
        }
        if let why = candidate["finishReason"] as? String, !why.isEmpty {
            use.complete = true
            if heardUse { out.append(.usage(use)) }
            out += end(why == "MAX_TOKENS" ? "length" : why == "STOP" ? "stop" : "refusal")
        }
        return out
    }

    // MARK: Cierre

    /// Se cerró la conexión. Si no había dicho que terminaba, la respuesta quedó cortada.
    mutating func closed() -> StreamEvent {
        if ended { return .finished("stop") }
        ended = true
        if let closing { return .finished(closing) }
        return .failed(ProviderFailure(reason: sawText ? .lost : .empty, charge: .unknown, message: sawText ? "Se cortó la conexión con \(name)." : "\(name) no devolvió nada.", code: "sin_cierre"))
    }
    var closingReason: String? { closing }
}
