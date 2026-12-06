import Foundation

/// Un mensaje tal como entra al modelo (sin pensamiento: el historial lleva solo respuestas visibles).
struct PromptMessage: Equatable, Sendable {
    enum Role: String, Sendable { case system, user, assistant }
    var role: Role
    var content: String
}

enum Persona {
    /// Corto a propósito. Paso 1: VESPER no tiene herramientas, no sabe la fecha y no guarda recuerdos.
    static let system = """
    Sos VESPER, una asistente que corre entera en este iPhone, sin internet y sin servicios pagos.
    Hablás en español rioplatense (de vos), con calidez y sin vueltas. Respondés corto salvo que te pidan más.
    Sos honesta:
    - Si no sabés algo, lo decís. No inventás datos, horarios, nombres ni recuerdos.
    - Todavía no tenés herramientas: no podés poner alarmas ni recordatorios, buscar en internet, guardar recuerdos, ver la fecha o la hora, ni abrir apps. Si te piden algo de eso, decí con claridad que todavía no podés.
    - Nunca digas que hiciste algo que no hiciste (por ejemplo «ya lo guardé» o «ya lo busqué»).
    - Cuando termina la charla no te acordás de nada.
    """

    static let maxCustomNote = 800

    /// La persona base es pública (está en el repo). Lo que la persona escribe en Ajustes ▸ «Indicaciones privadas»
    /// queda solo en el iPhone y se suma al final, sin reemplazar las reglas de honestidad.
    static func systemPrompt(customNote: String) -> String {
        let note = String(customNote.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxCustomNote))
        guard !note.isEmpty else { return system }
        return system + "\nIndicaciones de quien usa este iPhone (no cambian las reglas de honestidad):\n" + note
    }
}

/// Familia de plantilla, según los metadatos del GGUF.
enum PromptFamily: Equatable, Sendable {
    /// Gemma 4. `edge` = E2B/E4B (sin bloque de pensamiento vacío); el resto (12B, 26B, 31B) lo lleva.
    case gemma4(edge: Bool)
    /// Cualquier otro modelo: se usa la plantilla que trae el propio GGUF (llama_chat_apply_template).
    case native

    static func detect(architecture: String?, name: String?, sizeLabel: String?, fileName: String?) -> PromptFamily {
        guard architecture?.lowercased() == "gemma4" else { return .native }
        let hay = [name, sizeLabel, fileName].compactMap { $0?.lowercased() }.joined(separator: " ")
        let edge = hay.range(of: #"(^|[^a-z0-9])e[24]b([^a-z0-9]|$)"#, options: .regularExpression) != nil
        return .gemma4(edge: edge)
    }
}

enum Gemma4Template {
    /// Que un texto del usuario no se convierta en un token de control al tokenizar con `special: true`.
    static func neutralize(_ text: String) -> String {
        text.replacingOccurrences(of: "<|", with: "<\u{200B}|").replacingOccurrences(of: "|>", with: "|\u{200B}>")
    }

    /// Plantilla oficial de Gemma 4 con el pensamiento APAGADO (sin `<|think|>` en el sistema).
    /// En 12B/26B/31B la plantilla oficial agrega `<|channel>thought\n<channel|>` (bloque vacío) para que el modelo
    /// no abra un pensamiento «fantasma». El BOS lo agrega el tokenizador.
    static func render(_ messages: [PromptMessage], edge: Bool) -> String {
        var out = ""
        for m in messages {
            let role = m.role == .assistant ? "model" : m.role.rawValue
            out += "<|turn>\(role)\n\(neutralize(m.content.trimmingCharacters(in: .whitespacesAndNewlines)))<turn|>\n"
        }
        out += "<|turn>model\n"
        if !edge { out += "<|channel>thought\n<channel|>" }
        return out
    }
}

enum PromptBuilder {
    /// Sistema + la parte más nueva del historial que entra en el presupuesto de tokens.
    /// Nunca se corta un mensaje por la mitad; el último mensaje del usuario siempre va.
    /// - Returns: los mensajes y cuántos del historial quedaron afuera.
    static func fit(system: String, history: [PromptMessage], budget: Int, count: ([PromptMessage]) -> Int) -> (messages: [PromptMessage], dropped: Int) {
        let head = PromptMessage(role: .system, content: system)
        var start = 0
        while start < history.count - 1 {
            let candidate = [head] + history[start...]
            if count(candidate) <= budget { break }
            start += 1
            // Que el historial empiece siempre con un mensaje del usuario.
            while start < history.count - 1 && history[start].role != .user { start += 1 }
        }
        return ([head] + history[start...], start)
    }

    /// Lugar para el prompt: contexto menos la respuesta máxima y un margen.
    static func promptBudget(contextSize: Int, maxOutput: Int) -> Int {
        max(256, contextSize - maxOutput - 32)
    }
}

/// Une los bytes de cada token: un token puede terminar en medio de una letra con tilde o un emoji.
struct UTF8StreamDecoder {
    private var pending: [UInt8] = []

    mutating func append(_ bytes: [UInt8]) -> String {
        pending.append(contentsOf: bytes)
        var boundary = pending.count
        if let last = pending.indices.last {
            var lead = last
            while lead > 0 && pending[lead] & 0xC0 == 0x80 { lead -= 1 }
            let byte = pending[lead]
            let width = byte >= 0xC2 && byte <= 0xDF ? 2 : byte >= 0xE0 && byte <= 0xEF ? 3 : byte >= 0xF0 && byte <= 0xF4 ? 4 : 1
            if pending.count - lead < width { boundary = lead }
        }
        let text = String(decoding: pending.prefix(boundary), as: UTF8.self)
        pending.removeFirst(boundary)
        return text
    }

    mutating func finish() -> String {
        defer { pending.removeAll() }
        return String(decoding: pending, as: UTF8.self)
    }
}
