import Foundation

/// Cuánto se le pide que piense.
enum Effort: String, Codable, CaseIterable, Sendable {
    case none, minimal, low, medium, high, xhigh, max
}

/// Un modelo de afuera, con lo que se sabe de él. Lo que no se sabe queda en `nil`: no se inventa.
struct ModelInfo: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var context: Int? = nil
    var maxOutput: Int? = nil
    var price: Price? = nil
    /// Niveles de esfuerzo que acepta, del menor al mayor. `nil`: no se sabe, y entonces no se le manda nada.
    var efforts: [Effort]? = nil
    /// Piensa antes de contestar, y eso se cobra.
    var thinks: Bool? = nil
    /// El largo máximo que se le pide también frena lo que piensa. Si es falso, el costo no se puede acotar antes.
    var capsThinking = true
    var retires: String? = nil

    /// El esfuerzo más bajo que acepta.
    var least: Effort? { efforts?.first }

    func closest(to wanted: Effort) -> Effort? {
        guard let efforts, !efforts.isEmpty else { return nil }
        if efforts.contains(wanted) { return wanted }
        let order = Effort.allCases, target = order.firstIndex(of: wanted) ?? 0
        return efforts.min { abs((order.firstIndex(of: $0) ?? 0) - target) < abs((order.firstIndex(of: $1) ?? 0) - target) }
    }
}

/// Precios y límites que los proveedores publican pero no informan por la API. Mirados el 2/1/2027 en su documentación.
/// Cuando el proveedor sí los informa, mandan los suyos; y la persona puede escribir el que quiera.
enum ModelTable {
    static let checked = "2027-01-02"

    private struct Row {
        var price: Price
        var context: Int?
        var maxOutput: Int?
        var efforts: [Effort]?
    }

    private static func row(_ input: Double, _ cached: Double?, _ write: Double?, _ output: Double, context: Int? = nil, out: Int? = nil,
                            long: (from: Int, input: Double, cached: Double, output: Double)? = nil, efforts: [Effort]? = nil) -> Row {
        var price = Price(input: .usd(input), output: .usd(output), cached: cached.map(Money.usd), cacheWrite: write.map(Money.usd), source: .table, checked: checked)
        if let long {
            price.longFrom = long.from
            price.longInput = .usd(long.input)
            price.longCached = .usd(long.cached)
            price.longOutput = .usd(long.output)
        }
        return Row(price: price, context: context, maxOutput: out, efforts: efforts)
    }

    private static let upToMax: [Effort] = [.low, .medium, .high, .xhigh, .max]
    private static let threeLevels: [Effort] = [.low, .medium, .high]

    private static let rows: [ProviderKind: [String: Row]] = [
        .anthropic: [
            "claude-fable-5-2": row(8, 0.20, 10, 40), "claude-fable-5-1": row(10, 0.25, 12.5, 50), "claude-fable-5": row(10, 1, 12.5, 50),
            "claude-opus-5-6": row(4, 0.20, 5, 20), "claude-opus-5-5": row(4, 0.20, 5, 20), "claude-opus-5": row(5, 0.5, 6.25, 25),
            "claude-opus-4-8": row(5, 0.5, 6.25, 25), "claude-opus-4-7": row(5, 0.5, 6.25, 25), "claude-opus-4-6": row(5, 0.5, 6.25, 25),
            "claude-opus-4-5": row(5, 0.5, 6.25, 25),
            "claude-sonnet-5-6": row(2, 0.10, 2.5, 10), "claude-sonnet-5-5": row(2, 0.10, 2.5, 10), "claude-sonnet-5": row(2, 0.20, 2.5, 10),
            "claude-sonnet-4-6": row(3, 0.30, 3.75, 15),
            "claude-haiku-5-5": row(0.10, 0.01, 0.125, 0.50, long: (100_000, 0.50, 0.05, 2.50)), "claude-haiku-4-5": row(1, 0.10, 1.25, 5)
        ],
        .openai: [
            "gpt-6.3-astra": row(8, 0.40, 10, 40, context: 1_050_000, out: 128_000, long: (272_000, 16, 0.80, 60), efforts: upToMax),
            "gpt-6.2-sol": row(2, 0.10, 2.5, 10, context: 1_050_000, out: 128_000, long: (272_000, 4, 0.20, 15), efforts: upToMax),
            "gpt-6.1-terra": row(1, 0.05, 1.25, 5, context: 1_050_000, out: 128_000, long: (272_000, 2, 0.10, 7.5), efforts: [.none] + upToMax),
            "gpt-6-luna": row(0.10, 0.01, 0.125, 0.50, context: 1_050_000, out: 128_000, long: (272_000, 0.20, 0.02, 0.75), efforts: [.none] + upToMax),
            "chat-latest": row(5, 0.50, nil, 30)
        ],
        .xai: [
            "grok-4.7": row(2, 0.50, nil, 6, context: 500_000, long: (200_000, 4, 1, 12), efforts: [.low, .medium, .high, .xhigh]),
            "grok-4.6": row(2, 0.50, nil, 6, context: 500_000, long: (200_000, 4, 1, 12), efforts: [.low, .medium, .high, .xhigh]),
            "grok-4.5": row(2, 0.30, nil, 6, context: 500_000, long: (200_000, 4, 0.60, 12), efforts: threeLevels),
            "grok-4.3": row(1.25, 0.20, nil, 2.5, context: 1_000_000, long: (200_000, 2.5, 0.40, 5), efforts: [.none, .low, .medium]),
            "grok-4.20-0309-non-reasoning": row(1.25, 0.20, nil, 2.5, context: 1_000_000, long: (200_000, 2.5, 0.40, 5)),
            "grok-4.20-0309-reasoning": row(1.25, 0.20, nil, 2.5, context: 1_000_000, long: (200_000, 2.5, 0.40, 5))
        ],
        // Gemini 4 cobra por guardar en su caché desde el 12/1/2027, y no informa cuánto guardó: se cuenta toda la entrada a ese precio.
        .gemini: [
            "gemini-4-carbon": row(4, 0.20, 5, 20, efforts: threeLevels), "gemini-4-neon": row(3, 0.15, 3.75, 15, efforts: [.low, .medium, .high, .xhigh]),
            "gemini-4-hydrogen": row(1.5, 0.075, 1.875, 7.5, efforts: [.low, .medium, .high, .xhigh]),
            "gemini-helium": row(1.5, 0.075, 1.875, 7.5, efforts: [.minimal, .low, .medium, .high, .xhigh]),
            "gemini-3.8-flash": row(1.5, 0.15, nil, 7.5, efforts: threeLevels), "gemini-3.6-flash": row(1.5, 0.15, nil, 7.5, efforts: [.minimal] + threeLevels),
            "gemini-3.5-flash-lite": row(0.30, 0.03, nil, 2.5, efforts: [.minimal] + threeLevels), "gemini-3.1-flash-lite": row(0.25, 0.025, nil, 1.5),
            "gemini-3.1-pro-preview": row(2, 0.20, nil, 12, long: (200_000, 4, 0.40, 18), efforts: threeLevels),
            "gemini-3-flash-preview": row(0.50, 0.05, nil, 3), "gemini-2.5-flash-lite": row(0.10, 0.01, nil, 0.40)
        ],
        .cerebras: [
            "gpt-oss-120b": row(0.35, nil, nil, 0.75, context: 131_072, out: 40_000, efforts: threeLevels),
            "qwen-3.8-27b": row(0.99, nil, nil, 1.49, context: 131_072, out: 40_000, efforts: [.none] + threeLevels),
            "inkling-2-small": row(0.19, nil, nil, 1.50, context: 262_144, out: 40_000, efforts: [.none, .minimal] + upToMax)
        ],
        .groq: [
            "openai/gpt-oss-120b": row(0.33, 0.17, nil, 0.71, context: 131_072, out: 65_536, efforts: threeLevels),
            "openai/gpt-oss-20b": row(0.17, 0.09, nil, 0.36, context: 131_072, out: 65_536, efforts: threeLevels),
            "qwen/qwen3.8-27b": row(0.80, nil, nil, 4, context: 131_072, out: 16_384, efforts: [.none] + threeLevels)
        ]
    ]

    /// Por nombre exacto, o con la fecha de la versión al final («claude-opus-4-5-20251101»). Nunca por parecido.
    private static func find(_ kind: ProviderKind, _ id: String) -> Row? {
        guard let table = rows[kind] else { return nil }
        if let exact = table[id] { return exact }
        guard let tail = id.range(of: #"-(20\d{6}|20\d{2}-\d{2}-\d{2})$"#, options: .regularExpression) else { return nil }
        return table[String(id[..<tail.lowerBound])]
    }

    /// Completa lo que el proveedor no dijo.
    static func complete(_ info: ModelInfo, kind: ProviderKind) -> ModelInfo {
        var out = info
        if let row = find(kind, info.id) {
            // Un precio de lista sin el recargo por guardar en caché o por pedido largo se completa con la tabla.
            if var price = out.price {
                if price.source == .provider, price.input == row.price.input, price.output == row.price.output {
                    price.cacheWrite = price.cacheWrite ?? row.price.cacheWrite
                    price.cached = price.cached ?? row.price.cached
                    if price.longFrom == nil {
                        price.longFrom = row.price.longFrom
                        price.longInput = row.price.longInput
                        price.longCached = row.price.longCached
                        price.longOutput = row.price.longOutput
                    }
                    out.price = price
                }
            } else { out.price = row.price }
            out.context = out.context ?? row.context
            out.maxOutput = out.maxOutput ?? row.maxOutput
            out.efforts = out.efforts ?? row.efforts
        }
        if kind == .xai {
            // xAI aclara que el máximo de salida no frena el pensamiento: solo los que pueden no pensar tienen costo acotado.
            out.thinks = out.thinks ?? !out.id.contains("non-reasoning")
            out.capsThinking = out.id.contains("non-reasoning") || out.efforts?.first == Effort.none
        }
        if kind == .gemini || kind == .openai || kind == .anthropic { out.thinks = out.thinks ?? (out.efforts.map { $0.first != Effort.none }) }
        return out
    }
}

/// La lista de modelos que devuelve cada proveedor.
enum ModelList {
    struct Page: Equatable {
        var models: [ModelInfo]
        /// Cómo pedir la página que sigue.
        var next: String? = nil
    }

    /// Qué se pide para ver los modelos. Con la clave, además comprueba que sirva. No gasta tokens.
    static func path(_ kind: ProviderKind, next: String? = nil) -> (path: String, query: [String: String]) {
        switch kind {
        case .anthropic: return ("/models", ["limit": "1000"].merging(next.map { ["after_id": $0] } ?? [:]) { a, _ in a })
        case .gemini: return ("/models", ["pageSize": "1000"].merging(next.map { ["pageToken": $0] } ?? [:]) { a, _ in a })
        case .xai: return ("/language-models", [:])
        case .openrouter: return ("/models/user", [:])
        default: return ("/models", [:])
        }
    }

    static func parse(_ kind: ProviderKind, _ data: Data) throws -> Page {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw VesperError("lista_invalida", "La lista de modelos llegó en un formato que no entiendo.") }
        // Algunos servidores devuelven la lista pelada.
        let root = json as? [String: Any] ?? [:]
        guard let list = root["data"] as? [[String: Any]] ?? root["models"] as? [[String: Any]] ?? json as? [[String: Any]] else {
            throw VesperError("lista_invalida", "La lista de modelos llegó en un formato que no entiendo.")
        }
        var models: [ModelInfo] = []
        var seen = Set<String>()
        for row in list {
            guard let info = one(kind, row), !info.id.isEmpty, info.id.count <= 200, seen.insert(info.id).inserted else { continue }
            models.append(ModelTable.complete(info, kind: kind))
        }
        var next: String?
        if kind == .anthropic, root["has_more"] as? Bool == true { next = root["last_id"] as? String }
        if kind == .gemini { next = (root["nextPageToken"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        return Page(models: models, next: next)
    }

    private static func one(_ kind: ProviderKind, _ row: [String: Any]) -> ModelInfo? {
        guard let raw = row["id"] as? String ?? row["name"] as? String else { return nil }
        switch kind {
        case .anthropic:
            var info = ModelInfo(id: raw, name: row["display_name"] as? String ?? raw)
            info.context = whole(row["max_input_tokens"])
            info.maxOutput = whole(row["max_tokens"])
            info.retires = row["retires_at"] as? String
            if let can = row["capabilities"] as? [String: Any], let effort = can["effort"] as? [String: Any] {
                let levels = Effort.allCases.filter { supported(effort[$0.rawValue]) }
                if !levels.isEmpty { info.efforts = levels }
            }
            return info
        case .gemini:
            guard (row["supportedGenerationMethods"] as? [String])?.contains("generateContent") ?? true else { return nil }
            let id = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
            guard isText(id) else { return nil }
            var info = ModelInfo(id: id, name: row["displayName"] as? String ?? id)
            info.context = whole(row["inputTokenLimit"])
            info.maxOutput = whole(row["outputTokenLimit"])
            info.thinks = row["thinking"] as? Bool
            return info
        case .xai:
            if let out = row["output_modalities"] as? [String], !out.contains("text") { return nil }
            var info = ModelInfo(id: raw, name: raw)
            info.context = whole(row["context_length"])
            // Centavos de dólar por cada cien millones de tokens.
            func rate(_ key: String) -> Money? { whole(row[key]).map { Money(nano: Int64($0) * 100_000) } }
            if let input = rate("prompt_text_token_price"), let output = rate("completion_text_token_price"), output > .zero {
                var price = Price(input: input, output: output, cached: rate("cached_prompt_text_token_price"))
                if let from = whole(row["long_context_threshold"]), from > 0, let long = rate("prompt_text_token_price_long_context"), long > .zero {
                    price.longFrom = from
                    price.longInput = long
                    price.longOutput = rate("completion_text_token_price_long_context")
                    price.longCached = rate("cached_prompt_text_token_price_long_context")
                }
                info.price = price
            }
            return info
        case .openrouter:
            let shape = row["architecture"] as? [String: Any]
            if let out = shape?["output_modalities"] as? [String], !out.contains("text") { return nil }
            var info = ModelInfo(id: raw, name: row["name"] as? String ?? raw)
            info.context = whole(row["context_length"])
            info.maxOutput = whole((row["top_provider"] as? [String: Any])?["max_completion_tokens"])
            info.price = price(perToken: row["pricing"] as? [String: Any])
            if let thought = row["reasoning"] as? [String: Any] {
                info.thinks = thought["default_enabled"] as? Bool ?? true
                let levels = (thought["supported_efforts"] as? [String] ?? []).compactMap(Effort.init(rawValue:))
                if !levels.isEmpty { info.efforts = Effort.allCases.filter { levels.contains($0) && !($0 == Effort.none && thought["mandatory"] as? Bool == true) } }
            }
            return info
        case .cerebras:
            var info = ModelInfo(id: raw, name: raw)
            let limits = row["limits"] as? [String: Any]
            info.context = whole(limits?["max_context_length"])
            info.maxOutput = whole(limits?["max_completion_tokens"])
            info.price = price(perToken: row["pricing"] as? [String: Any])
            return info
        case .groq:
            if row["active"] as? Bool == false { return nil }
            guard isText(raw) else { return nil }
            var info = ModelInfo(id: raw, name: raw)
            info.context = whole(row["context_window"])
            info.maxOutput = whole(row["max_completion_tokens"])
            return info
        case .openai:
            guard isText(raw) else { return nil }
            return ModelInfo(id: raw, name: raw)
        case .custom:
            var info = ModelInfo(id: raw, name: raw)
            info.context = whole(row["context_length"]) ?? whole(row["context_window"]) ?? whole((row["meta"] as? [String: Any])?["n_ctx_train"])
            info.price = price(perToken: row["pricing"] as? [String: Any])
            return info
        }
    }

    private static func supported(_ value: Any?) -> Bool {
        (value as? Bool) ?? ((value as? [String: Any])?["supported"] as? Bool) ?? false
    }

    private static func price(perToken raw: [String: Any]?) -> Price? {
        func rate(_ key: String) -> Money? { (raw?[key] as? String).flatMap(Money.perMillion(perToken:)) }
        guard let input = rate("prompt"), let output = rate("completion") else { return nil }
        var made = Price(input: input, output: output, cached: rate("input_cache_read"), cacheWrite: rate("input_cache_write"))
        if let once = (raw?["request"] as? String).flatMap(Double.init), once > 0 { made.request = .usd(once) }
        // Un precio que sube desde cierto largo.
        for rule in raw?["overrides"] as? [[String: Any]] ?? [] {
            guard let from = whole(rule["min_prompt_tokens"]) else { continue }
            func higher(_ key: String) -> Money? { (rule[key] as? String).flatMap(Money.perMillion(perToken:)) }
            made.longFrom = from
            made.longInput = higher("prompt") ?? input
            made.longOutput = higher("completion") ?? output
            made.longCached = higher("input_cache_read")
        }
        return made
    }

    /// Un número entero, venga como venga.
    static func whole(_ value: Any?) -> Int? {
        if value is Bool, !(value is Int) { return nil }
        if let number = value as? Int { return number }
        if let number = value as? Double, number.isFinite, abs(number) < 1e15 { return Int(number) }
        if let text = value as? String { return Int(text) }
        return nil
    }

    private static let other = ["embed", "tts", "whisper", "transcri", "audio", "realtime", "image", "moderation", "sora", "dall-e", "veo", "imagen", "guard", "speech",
                                "lyria", "computer-use", "robotics", "aqa", "babbage", "davinci", "instruct", "search", "live", "orpheus"]
    private static func isText(_ id: String) -> Bool { let low = id.lowercased(); return !other.contains { low.contains($0) } }
}
