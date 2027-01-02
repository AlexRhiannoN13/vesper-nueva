import Foundation

/// Los programas más comunes para correr modelos en una PC. Todos hablan el formato de OpenAI.
enum PCServer: String, CaseIterable, Sendable, Identifiable {
    case ollama, llamacpp, lmstudio, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ollama: return "Ollama"
        case .llamacpp: return "llama.cpp"
        case .lmstudio: return "LM Studio"
        case .other: return "Otro"
        }
    }
    var port: Int {
        switch self {
        case .ollama: return 11434
        case .llamacpp, .other: return 8080
        case .lmstudio: return 1234
        }
    }
    /// Qué hay que prender en la PC para que el iPhone llegue.
    var setup: String {
        switch self {
        case .ollama: return "En Ollama, prendé «Expose Ollama to the network» en Settings, o abrilo con OLLAMA_HOST=0.0.0.0. No pide clave: dejalo solo en tu red o detrás de una VPN."
        case .llamacpp: return "Abrí llama-server con --host 0.0.0.0 --port 8080 --api-key y una clave larga que inventes. Esa misma clave va acá."
        case .lmstudio: return "En LM Studio, pestaña Developer, prendé el servidor y «Serve on Local Network»."
        case .other: return "Sirve cualquier programa compatible con OpenAI que tenga /v1/models y /v1/chat/completions."
        }
    }

    /// De lo que escribió la persona («192.168.0.10», «mi-pc.local:9000», «https://casa.ejemplo.com») a la dirección entera. Afuera de casa exige https.
    func address(_ typed: String) throws -> String {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { throw VesperError("sin_direccion", "Falta la dirección de la PC.") }
        let secure = text.lowercased().hasPrefix("https://")
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty else { throw VesperError("direccion_invalida", "Esa dirección no sirve. Por ejemplo: 192.168.0.10") }
        if parts.port == nil, !secure { parts.port = port }
        if parts.path.isEmpty { parts.path = "/v1" }
        guard let made = parts.string else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        // La misma regla que para cualquier otro servidor.
        _ = try ProviderConfig(kind: .custom, address: made).base()
        return made
    }
}
