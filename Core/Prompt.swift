import Foundation

/// Un mensaje tal como entra al modelo (sin pensamiento: el historial lleva solo respuestas visibles).
struct PromptMessage: Equatable, Sendable {
    enum Role: String, Sendable { case system, user, assistant }
    var role: Role
    var content: String
}

enum Persona {
    /// Corto a propósito. La fecha, la hora y la agenda las pone la app; VESPER no las inventa.
    static let system = """
    Sos VESPER, una asistente que piensa y conversa entera en este iPhone. La charla y la memoria no salen de acá.
    \(core)
    """

    /// La del iPhone cuando la persona también usa modelos de afuera: ya no puede decir que nada sale.
    static let sharedSystem = """
    Sos VESPER, una asistente que vive en este iPhone. Esta respuesta la pensás acá; para otras te puede ayudar un modelo de afuera, y la app lo muestra debajo de cada una.
    \(core)
    """

    /// La misma VESPER cuando la ayuda un modelo de afuera: no puede decir que todo queda en el iPhone.
    static let remoteSystem = """
    Sos VESPER, la asistente personal de quien te escribe. La memoria, la agenda y las herramientas están en su iPhone; para esta respuesta te ayuda a pensar un modelo de afuera, y solo ves lo que la app te pasó.
    Tu identidad es VESPER, sin importar qué modelo haya contestado antes o conteste ahora. Si te preguntan qué modelo te ayuda, decí que la app lo muestra debajo de cada respuesta.
    \(core)
    """

    /// Lo que no cambia, conteste quien conteste.
    private static let core = """
    Hablás en español rioplatense (de vos), con calidez y sin vueltas. Respondés corto salvo que te pidan más.
    Sos honesta:
    - Si no sabés algo, lo decís. No inventás datos, horarios, nombres ni recuerdos.
    - La fecha de hoy y la «Fecha y hora actuales del iPhone» las pone la app. Para fecha, día u hora usá ESE dato tal cual; nunca inventes otra. Si no está, decí que no la sabés.
    - Alarmas, calendario, recordatorios, imágenes y búsquedas en internet los hace la app, no vos. Deja escrito «Listo», «No quedó» o «Todavía no». No la contradigas. Si no está, no se hizo.
    - Nunca digas que hiciste algo que no hiciste (por ejemplo «ya lo guardé» o «ya lo busqué»).
    - A veces la app te pasa recuerdos o el resumen de lo hablado antes. Usalos si vienen al caso. Si no te pasó nada sobre eso, decí que no lo tenés anotado.
    """

    static let maxCustomNote = 800

    /// La persona base es pública (está en el repo). Lo que la persona escribe en Ajustes ▸ «Indicaciones privadas»
    /// queda solo en el iPhone y se suma al final, sin reemplazar las reglas de honestidad.
    static func systemPrompt(customNote: String, shared: Bool = false) -> String {
        let system = shared ? sharedSystem : system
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

    static let thinkToken = "<|think|>"
    static let emptyThought = "<|channel>thought\n<channel|>"

    /// Plantilla oficial de Gemma 4 (`chat_template.jinja` de google/gemma-4-E4B-it y google/gemma-4-12B-it):
    /// - Pensamiento ENCENDIDO (`enable_thinking`): `<|think|>\n` al principio del primer turno de sistema, en E4B y 12B.
    /// - Pensamiento APAGADO: sin `<|think|>`. En el 12B (y 26B/31B) la plantilla agrega además el bloque vacío
    ///   `<|channel>thought\n<channel|>` después de `<|turn>model\n`; en E2B/E4B no.
    /// - Respuestas anteriores del modelo: sin pensamiento (`strip_thinking`).
    /// Extras de VESPER (no son de la plantilla oficial):
    /// - `clock`: turno de sistema con la fecha y hora, justo antes del último mensaje (así no se recalcula la charla).
    /// - `prefill`: «Retomar»: el turno del modelo empieza con el texto ya confirmado y el modelo sigue desde ahí.
    /// El BOS lo agrega el tokenizador.
    static func render(_ messages: [PromptMessage], edge: Bool, thinking: Bool = false, clock: String? = nil, prefill: String? = nil) -> String {
        var out = turns(messages, thinking: thinking, clock: clock)
        out += "<|turn>model\n"
        if let prefill {
            // Retomar una respuesta: se salta el pensamiento (bloque vacío) y se sigue el texto confirmado.
            // En E4B sin pensamiento la plantilla oficial no lleva bloque, así que tampoco se agrega.
            if !edge || thinking { out += emptyThought }
            out += neutralize(prefill)
        } else if !edge && !thinking {
            out += emptyThought
        }
        return out
    }

    /// Solo los turnos, sin abrir el del modelo. Es lo que se repite igual entre un mensaje y el siguiente.
    static func turns(_ messages: [PromptMessage], thinking: Bool, clock: String? = nil) -> String {
        var out = ""
        let lastIndex = messages.indices.last
        for (i, m) in messages.enumerated() {
            if let clock, i == lastIndex, m.role == .user, i > 0 {
                out += "<|turn>system\n\(neutralize(clock))<turn|>\n"
            }
            let role = m.role == .assistant ? "model" : m.role.rawValue
            var content = m.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if m.role == .assistant { content = stripThinking(content) }
            content = neutralize(content)
            if i == 0 && m.role == .system && thinking {
                out += "<|turn>system\n\(thinkToken)\n\(content)<turn|>\n"
            } else {
                out += "<|turn>\(role)\n\(content)<turn|>\n"
            }
        }
        return out
    }

    /// Igual que la macro `strip_thinking` de la plantilla oficial: saca todo `<|channel>…<channel|>` del texto.
    static func stripThinking(_ text: String) -> String {
        var result = ""
        for part in text.components(separatedBy: "<channel|>") {
            if let r = part.range(of: "<|channel>") { result += part[..<r.lowerBound] } else { result += part }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// ¿El modelo cargado admite el pensamiento real de Gemma 4? Se decide con la plantilla que trae el GGUF y con los
/// tokens especiales del vocabulario (no con el nombre del archivo).
enum ThinkingSupport: Equatable, Sendable {
    case supported
    case unsupported(String)

    var isSupported: Bool { self == .supported }

    static func evaluate(family: PromptFamily, chatTemplate: String?, isSingleToken: (String) -> Bool) -> ThinkingSupport {
        guard case .gemma4 = family else {
            return .unsupported("Este modelo no es Gemma 4; VESPER solo usa el pensamiento de Gemma 4.")
        }
        for token in [Gemma4Template.thinkToken, "<|channel>", "<channel|>"] where !isSingleToken(token) {
            return .unsupported("El vocabulario del modelo no tiene el token \(token).")
        }
        guard let template = chatTemplate, !template.isEmpty else {
            return .unsupported("El GGUF no trae su plantilla de chat; no se puede confirmar el modo de pensamiento.")
        }
        guard template.contains(Gemma4Template.thinkToken) else {
            return .unsupported("La plantilla de chat del GGUF no tiene el modo de pensamiento (<|think|>).")
        }
        return .supported
    }
}

/// Qwen 3.5 y 3.8 abren `<think>` solos, aunque Pensar esté apagado. No se usa en Gemma.
enum QwenThink {
    static let close = "</think>"

    static func matches(name: String?, fileName: String?) -> Bool {
        let hay = [name, fileName].compactMap { $0?.lowercased() }.joined(separator: " ")
        return hay.contains("qwen3.5") || hay.contains("qwen-3.5") || hay.contains("qwen3.8") || hay.contains("qwen-3.8")
    }

    /// Pensar apagado: el bloque queda cerrado y el modelo escribe la respuesta.
    static func suppress(_ prompt: String) -> String {
        let end = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if end.hasSuffix(close) { return prompt }
        // Con los renglones en blanco de la plantilla oficial de Qwen.
        if end.hasSuffix("<think>") { return end + "\n\n" + close + "\n\n" }
        return prompt + "<think>\n\n" + close + "\n\n"
    }

    /// La plantilla dejó el pensamiento abierto: lo que sigue es pensamiento, no la respuesta.
    static func opensThought(_ prompt: String) -> Bool {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("<think>")
    }
}

/// Presupuesto de salida. Con pensamiento, la respuesta conserva SIEMPRE su máximo (`maxAnswer`): el pensamiento
/// tiene su propio tope aparte. Si el pensamiento llega a su tope sin cerrarse, el motor lo cierra (`<channel|>`)
/// y sigue con la respuesta.
struct GenerationBudget: Equatable {
    var answer: Int
    var thinking: Int
    var total: Int { answer + thinking }
    var promptBudget: Int

    static func plan(contextSize: Int, maxAnswer: Int, thinking: Bool) -> GenerationBudget {
        let answer = max(64, maxAnswer)
        let think = thinking ? min(4096, max(512, contextSize / 4)) : 0
        let prompt = PromptBuilder.promptBudget(contextSize: contextSize, maxOutput: answer + think)
        return GenerationBudget(answer: answer, thinking: think, promptBudget: prompt)
    }
}

enum PromptBuilder {
    /// Sistema + la parte más nueva del historial que entra en el presupuesto de tokens.
    /// Nunca se corta un mensaje por la mitad; el último mensaje del usuario siempre va.
    /// - Returns: los mensajes y cuántos del historial quedaron afuera.
    /// Se busca por mitades: el costo baja al sacar mensajes, así que alcanza con unas pocas cuentas aunque la charla sea larguísima.
    static func fit(system: String, pinned: [PromptMessage] = [], history: [PromptMessage], budget: Int, count: ([PromptMessage]) -> Int) -> (messages: [PromptMessage], dropped: Int) {
        let head = [PromptMessage(role: .system, content: system)] + pinned
        guard history.count > 1 else { return (head + history, 0) }
        // Que el historial empiece siempre con un mensaje del usuario.
        let last = history.count - 1
        let starts = [0] + (1..<last).filter { history[$0].role == .user } + [last]
        func fits(_ start: Int) -> Bool { count(head + history[start...]) <= budget }
        if fits(0) { return (head + history, 0) }
        var low = 1, high = starts.count - 1
        while low < high {
            let middle = (low + high) / 2
            if fits(starts[middle]) { high = middle } else { low = middle + 1 }
        }
        return (head + history[starts[low]...], starts[low])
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
