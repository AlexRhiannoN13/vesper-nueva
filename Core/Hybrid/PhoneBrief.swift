import Foundation

/// El resumen que el modelo del iPhone prepara antes de preguntarle a uno de afuera. Viaja en lugar de los mensajes viejos.
/// No se guarda en disco: si se cierra la app, se hace de nuevo.
struct PhoneBrief: Equatable, Sendable {
    var text: String
    /// Último mensaje incluido. Lo que viene después viaja textual.
    var throughID: String

    var block: String { "Resumen de lo hablado antes en esta charla, hecho por el iPhone. Usalo como contexto; si falta un detalle, pedilo.\n" + text }
}

enum BriefPlan {
    /// Por debajo de esto (en tokens aproximados) resumir no ahorra: se manda tal cual.
    static let worth = 600
    /// Los últimos mensajes van siempre textuales.
    static let verbatim = 2

    /// Lo máximo que el iPhone lee para resumir: más haría esperar y calentaría. Si no entra todo, vale lo último.
    static let reading = 2400

    /// Desde qué mensaje leer, para que entre en `room`. Empieza siempre con la persona.
    static func window(tokens: [Int], roles: [PromptMessage.Role], room: Int) -> Int {
        var start = tokens.count, used = 0
        while start > 0, used + tokens[start - 1] <= min(room, reading) { start -= 1; used += tokens[start] }
        while start < roles.count, roles[start] != .user { start += 1 }
        return start
    }

    enum Step: Equatable, Sendable {
        case none
        case use(PhoneBrief)
        /// Resumir los primeros `count` mensajes.
        case make(count: Int)
    }

    /// - Parameter before: la charla sin la pregunta actual.
    static func next(_ before: [(id: String, turn: PromptMessage)], saved: PhoneBrief?) -> Step {
        func size(_ part: ArraySlice<(id: String, turn: PromptMessage)>) -> Int { part.reduce(0) { $0 + RemotePrompt.rough($1.turn.content) } }
        if let saved, let last = before.firstIndex(where: { $0.id == saved.throughID }), size(before[(last + 1)...]) <= worth { return .use(saved) }
        guard before.count > verbatim, size(before[...]) > worth else { return .none }
        var count = before.count - verbatim
        while count > 0, before[count].turn.role != .user { count -= 1 }
        return count > 0 ? .make(count: count) : .none
    }
}

enum BriefPrompt {
    static func request(maxWords: Int) -> String {
        """
        Tarea interna de la app, no es un mensaje de la persona. Resumí la charla de arriba para otro modelo que va a contestar lo próximo y no la leyó.
        Escribí en tercera persona, en español, como lista de líneas que empiezan con «- ». Máximo \(maxWords) palabras.
        Incluí solo lo que hace falta para seguir el tema: de qué se trata, datos técnicos, números, decisiones y lo que quedó pendiente.
        No incluyas direcciones, teléfonos, documentos, correos, salud, plata ni datos de otras personas: si hacen falta, escribí «una persona».
        No agregues opiniones, no saludes y no inventes nada.
        """
    }
}

enum BriefCleaner {
    static let hidden = "[dato que quedó en el iPhone]"
    private static let shapes: [NSRegularExpression] = [
        #"[\w.+-]+@[\w-]+\.[\w.-]+"#,                                  // correo
        #"(?<!\$ )(?<![\d$.,])\d{2}\.\d{3}\.\d{3}(?!\d|[.,]\d)"#,                 // documento
        #"(?<![\d$.,/])(?!\d{4}-\d{2}-\d{2})\+?\d[\d ()-]{7,16}\d(?!\d|[.,/]\d)"#              // teléfono o número largo
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Limpia lo que escribió el modelo del iPhone y tapa lo que tenga forma de dato personal. `nil` si no sirve.
    /// Es una red de seguridad y no una garantía: un nombre o una dirección escrita en palabras puede pasar.
    static func brief(_ raw: String, throughID: String) -> PhoneBrief? {
        var seen = Set<String>()
        var text = ReplySanitizer.parse(raw, streaming: false).visible.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !SecretGuard.isSecret($0) && seen.insert(SecretGuard.fold($0)).inserted }.joined(separator: "\n")
        for shape in shapes { text = shape.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: hidden) }
        guard text.count >= 20 else { return nil }
        return PhoneBrief(text: String(text.prefix(2400)), throughID: throughID)
    }
}
