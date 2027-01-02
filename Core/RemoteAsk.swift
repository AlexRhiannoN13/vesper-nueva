import Foundation

/// Preguntarle a otro modelo, en un servidor que elige la persona (una PC en su casa o un servicio). Viene apagado.
/// Nada se manda solo: cada envío muestra antes el texto exacto y a dónde va, y espera un toque.
struct RemoteSettings: Codable, Equatable, Sendable {
    var enabled = false
    /// «http://192.168.0.10:8080» o «https://…». Se le agrega /v1/chat/completions si hace falta.
    var address = ""
    var model = ""
    /// Cuántos mensajes anteriores se ofrecen incluir. 0 = solo la pregunta.
    var history = 0
    /// Está en internet y no cobra.
    var free: Bool? = nil
    /// Cuánto cobra, por millón de tokens.
    var priceIn: Money? = nil
    var priceOut: Money? = nil

    static let key = "vesper.nueva.remote.v1"

    static func load(_ defaults: UserDefaults) -> RemoteSettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RemoteSettings.self, from: $0) } ?? RemoteSettings()
    }
    func save(_ defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    var ready: Bool { enabled && (try? RemoteAsk.endpoint(address)) != nil }
}

/// Lo que se va a mandar. La pantalla muestra esto mismo: no hay nada más.
struct RemoteDraft: Equatable, Sendable {
    var host: String
    var local: Bool
    var messages: [PromptMessage]
    var preview: String { messages.map { ($0.role == .user ? "Vos: " : "VESPER: ") + $0.content }.joined(separator: "\n\n") }
}

enum RemoteAsk {
    static let system = "Respondé en español rioplatense, claro y directo. Si no sabés algo, decilo."

    static func endpoint(_ raw: String) throws -> URL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VesperError("sin_direccion", "Falta la dirección del servidor.") }
        if !text.contains("://") { text = (isLocal(host(of: "http://" + text)) ? "http://" : "https://") + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw VesperError("direccion_invalida", "Esa dirección no sirve. Ejemplo: http://192.168.0.10:8080")
        }
        // Sin cifrar, solo dentro de casa.
        guard scheme == "https" || isLocal(host) else { throw VesperError("sin_cifrar", "Fuera de tu red solo se puede con https.") }
        if !parts.path.hasSuffix("/chat/completions") { parts.path += (parts.path.hasSuffix("/v1") ? "" : "/v1") + "/chat/completions" }
        guard let url = parts.url else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        return url
    }

    private static func host(of text: String) -> String { URLComponents(string: text)?.host ?? "" }

    static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "::1" || h.hasSuffix(".local") || h.hasPrefix("fe80:") || h.hasPrefix("fd") && h.contains(":") { return true }
        let n = h.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        // 100.64/10 es la red privada de Tailscale y parecidas.
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 169 && n[1] == 254) || (n[0] == 100 && (64...127).contains(n[1]))
    }

    /// Solo la pregunta y, si se eligió, los mensajes anteriores. Las indicaciones privadas, las fichas, los archivos y las fotos no van nunca.
    static func draft(question: String, before: [ChatMessage], settings: RemoteSettings) throws -> RemoteDraft {
        let url = try endpoint(settings.address)
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { throw VesperError("vacio", "No hay nada para preguntar.") }
        let past = settings.history <= 0 ? [] : before.compactMap { m -> PromptMessage? in
            guard m.role != .notice, m.interruption == nil else { return nil }
            let text = m.role == .assistant ? ReplySanitizer.parse(m.text, streaming: false).visible : m.text
            return text.isEmpty ? nil : PromptMessage(role: m.role == .user ? .user : .assistant, content: String(text.prefix(4000)))
        }.suffix(settings.history)
        let messages = past + [PromptMessage(role: .user, content: asked)]
        guard !messages.contains(where: { SecretGuard.isSecret($0.content) }) else {
            throw VesperError("clave_a_la_vista", "Ahí hay algo que parece una clave o una tarjeta. No lo mando.")
        }
        let host = url.host ?? ""
        return RemoteDraft(host: host, local: isLocal(host), messages: Array(messages))
    }

    static func body(_ draft: RemoteDraft, model: String, maxTokens: Int = 1500) throws -> Data {
        var list: [[String: String]] = [["role": "system", "content": system]]
        list += draft.messages.map { ["role": $0.role == .user ? "user" : "assistant", "content": $0.content] }
        return try JSONSerialization.data(withJSONObject: ["model": model.isEmpty ? "default" : model, "messages": list, "stream": true, "max_tokens": maxTokens], options: [.sortedKeys])
    }

    enum Piece: Equatable { case text(String), done, failed(String), nothing }

    /// Un renglón de la respuesta en vivo («data: {…}»).
    static func piece(_ line: String) -> Piece {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else { return .nothing }
        let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if raw == "[DONE]" { return .done }
        guard let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { return .nothing }
        if let error = json["error"] { return .failed(((error as? [String: Any])?["message"] as? String) ?? "\(error)") }
        guard let choice = (json["choices"] as? [[String: Any]])?.first else { return .nothing }
        let content = (choice["delta"] as? [String: Any])?["content"] as? String ?? (choice["message"] as? [String: Any])?["content"] as? String
        return content.map { $0.isEmpty ? .nothing : .text($0) } ?? .nothing
    }

    static func explain(status: Int, host: String) -> String {
        switch status {
        case 401, 403: return "\(host) no aceptó la clave."
        case 404: return "\(host) contestó, pero ahí no hay un modelo que hable este idioma (falta /v1/chat/completions)."
        case 429: return "\(host) dice que se llegó al límite. Probá más tarde."
        case 500...: return "\(host) tuvo un problema interno (\(status))."
        default: return "\(host) contestó con un error (\(status))."
        }
    }
}
