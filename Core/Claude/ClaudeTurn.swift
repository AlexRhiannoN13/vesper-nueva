import Foundation

/// Una herramienta que Claude puede pedir. La ejecuta la app, no Claude.
struct ClaudeTool: Codable, Equatable, Sendable {
    var name: String
    var about: String
    var schema: JSONValue

    var json: JSONValue {
        ["name": .string(name), "description": .string(about), "input_schema": schema, "eager_input_streaming": true]
    }
}

/// Las que corren en los servidores de Anthropic. Formas miradas en su documentación el 2/1/2027.
/// Se usan las versiones básicas: en las nuevas, `max_uses` no cuenta todo, y sin eso no hay tope.
enum ClaudeServerTool: String, Codable, CaseIterable, Sendable {
    case search, fetch

    func json(maxUses: Int) -> JSONValue {
        switch self {
        case .search: return ["type": "web_search_20250305", "name": "web_search", "max_uses": .int(Int64(maxUses))]
        case .fetch: return ["type": "web_fetch_20250910", "name": "web_fetch", "max_uses": .int(Int64(maxUses)), "max_content_tokens": .int(Int64(ClaudeServerTool.pageTokens)), "citations": ["enabled": true]]
        }
    }
    static let pageTokens = 12_000
    /// US$ 10 cada mil búsquedas. Leer una página no se cobra aparte: entran sus tokens.
    var priceEach: Money { self == .search ? .usd(0.01) : .zero }
}

/// Un pedido a Claude con la conversación entera. Lo que ya se mandó no se toca: solo se agrega al final.
struct ClaudeCall: Sendable {
    var model: String
    var system: String
    var tools: [ClaudeTool] = []
    var server: [(tool: ClaudeServerTool, uses: Int)] = []
    var messages: [JSONValue]
    var maxTokens: Int
    var effort: Effort?
    /// Marca el comienzo fijo y el final para no pagar entera la misma entrada en cada vuelta.
    var cache = true

    var body: JSONValue {
        var out: JSONValue = ["model": .string(model), "max_tokens": .int(Int64(maxTokens)), "stream": true, "messages": .array(messages)]
        let mark: JSONValue = ["type": "ephemeral"]
        if !system.isEmpty {
            var block: JSONValue = ["type": "text", "text": .string(system)]
            if cache { block["cache_control"] = mark }
            out["system"] = .array([block])
        }
        if cache { out["cache_control"] = mark }
        // Siempre en el mismo orden: van antes que todo lo demás.
        let all = tools.sorted { $0.name < $1.name }.map(\.json) + server.sorted { $0.tool.rawValue < $1.tool.rawValue }.map { $0.tool.json(maxUses: $0.uses) }
        if !all.isEmpty { out["tools"] = .array(all) }
        if let effort, effort != .none, effort != .minimal { out["output_config"] = ["effort": .string(effort.rawValue)] }
        return out
    }

    /// Lo mismo, para preguntar cuántos tokens son. Esa consulta no se cobra.
    var countBody: JSONValue {
        var out = body
        for key in ["max_tokens", "stream"] { out[key] = nil }
        return out
    }
}

/// Un turno de Claude, leído en vivo. Guarda cada bloque como llegó, para devolverlo igual en la vuelta siguiente.
struct ClaudeReader {
    enum Event: Equatable, Sendable {
        case text(String)
        case thinking
        /// Empezó a usar algo de los servidores de Anthropic: «Buscando: …».
        case server(String)
        case usage(TokenUse)
        case done
        case failed(ProviderFailure)
    }
    enum Stop: String, Codable, Sendable { case end, tools, length, paused, refusal, full, unknown }
    struct Call: Equatable, Sendable {
        var id: String
        var name: String
        var input: JSONValue
        /// Lo que escribió, si no era JSON.
        var broken: String? = nil
    }

    let name: String
    private(set) var blocks: [JSONValue] = []
    private(set) var use = TokenUse()
    private(set) var heardUse = false
    private(set) var stop: Stop?
    private(set) var refusal: String?
    /// Búsquedas que sí se cobran.
    private(set) var searches = 0
    private(set) var ended = false
    private var partial: [Int: String] = [:]
    private var place: [Int: Int] = [:]
    private var broken: [String: String] = [:]

    init(name: String = "Anthropic") { self.name = name }

    /// El turno entero, para agregarlo a la conversación.
    var message: JSONValue { ["role": "assistant", "content": .array(blocks)] }
    var text: String { blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined() }
    /// Lo que pidió que haga la app. Vale solo si terminó justamente para eso: un pedido cortado no se ejecuta.
    var calls: [Call] {
        guard stop == .tools else { return [] }
        return blocks.compactMap { block in
            guard block["type"]?.string == "tool_use", let id = block["id"]?.string, let name = block["name"]?.string else { return nil }
            return Call(id: id, name: name, input: block["input"] ?? [:], broken: broken[id])
        }
    }
    /// Las páginas que citó, sin repetir.
    var sources: [(title: String, url: String)] {
        var seen = Set<String>()
        return blocks.flatMap { $0["citations"]?.array ?? [] }.compactMap { c in
            guard let url = c["url"]?.string, url.hasPrefix("https://") || url.hasPrefix("http://"), seen.insert(url).inserted else { return nil }
            return (c["title"]?.string ?? url, url)
        }
    }

    mutating func read(_ line: String) -> [Event] {
        guard line.hasPrefix("data:"), let json = JSONValue(text: String(line.dropFirst(5))) else { return [] }
        switch json["type"]?.string {
        case "message_start":
            return json["message"]?["usage"].map { [hear($0)] } ?? []
        case "content_block_start":
            guard let index = json["index"]?.int, let block = json["content_block"] else { return [] }
            place[index] = blocks.count
            blocks.append(block)
            if block["type"]?.string == "text", let first = block["text"]?.string, !first.isEmpty { return [.text(first)] }
            return block["type"]?.string == "thinking" ? [.thinking] : []
        case "content_block_delta":
            guard let index = json["index"]?.int, let at = place[index], let delta = json["delta"] else { return [] }
            func grow(_ key: String, _ more: String?) { blocks[at][key] = .string((blocks[at][key]?.string ?? "") + (more ?? "")) }
            switch delta["type"]?.string {
            case "text_delta":
                let more = delta["text"]?.string ?? ""
                grow("text", more)
                return more.isEmpty ? [] : [.text(more)]
            case "thinking_delta": grow("thinking", delta["thinking"]?.string); return [.thinking]
            case "signature_delta": grow("signature", delta["signature"]?.string); return []
            case "input_json_delta": partial[index, default: ""] += delta["partial_json"]?.string ?? ""; return []
            case "citations_delta":
                if let one = delta["citation"] { blocks[at]["citations"] = .array((blocks[at]["citations"]?.array ?? []) + [one]) }
                return []
            default: return []
            }
        case "content_block_stop":
            guard let index = json["index"]?.int, let at = place[index] else { return [] }
            if let raw = partial.removeValue(forKey: index), !raw.isEmpty {
                if let input = JSONValue(text: raw), input.object != nil { blocks[at]["input"] = input } else {
                    blocks[at]["input"] = [:]
                    if let id = blocks[at]["id"]?.string { broken[id] = raw }
                }
            }
            if blocks[at]["type"]?.string == "server_tool_use" {
                let input = blocks[at]["input"]
                return [.server(input?["query"]?.string.map { "Buscando: \($0)" } ?? input?["url"]?.string.map { "Leyendo \($0)" } ?? "Usando una herramienta")]
            }
            return []
        case "message_delta":
            var out: [Event] = []
            if let usage = json["usage"] { use.complete = true; out.append(hear(usage)) }
            if let why = json["delta"]?["stop_reason"]?.string {
                switch why {
                case "end_turn", "stop_sequence": stop = .end
                case "tool_use": stop = .tools
                case "max_tokens": stop = .length
                case "pause_turn": stop = .paused
                case "refusal": stop = .refusal
                case "model_context_window_exceeded": stop = .full
                default: stop = .unknown
                }
                refusal = json["delta"]?["stop_details"]?["explanation"]?.string
            }
            return out
        case "message_stop":
            ended = true
            return [.done]
        case "error":
            return [.failed(.midway(json["error"]?.foundation, name: name))]
        default: return []
        }
    }

    /// Se cerró la conexión sin el final.
    mutating func closed() -> Event {
        if ended { return .done }
        ended = true
        return .failed(ProviderFailure(reason: blocks.isEmpty ? .empty : .lost, charge: .unknown, message: blocks.isEmpty ? "\(name) no devolvió nada." : "Se cortó la conexión con \(name).", code: "sin_cierre"))
    }

    private mutating func hear(_ raw: JSONValue) -> Event {
        // Los totales se pisan, no se suman.
        if let n = raw["input_tokens"]?.int { use.input = n }
        if let n = raw["cache_read_input_tokens"]?.int { use.cached = n }
        if let n = raw["cache_creation_input_tokens"]?.int { use.cacheWrite = n }
        if let n = raw["output_tokens"]?.int { use.output = n }
        if let n = raw["output_tokens_details"]?["thinking_tokens"]?.int { use.reasoning = n }
        if let n = raw["server_tool_use"]?["web_search_requests"]?.int { searches = n }
        heardUse = true
        return .usage(use)
    }
}

extension JSONValue {
    /// Para lo que todavía habla con `JSONSerialization`.
    var foundation: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let v): return v
        case .int(let v): return Int(v)
        case .double(let v): return v
        case .string(let v): return v
        case .array(let v): return v.map(\.foundation)
        case .object(let v): return v.mapValues(\.foundation)
        }
    }
}
