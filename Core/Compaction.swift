import Foundation

/// Resumen de la parte vieja de una charla. Los mensajes originales no se borran.
struct ThreadSummary: Codable, Equatable, Sendable {
    var text: String
    /// Último mensaje incluido. Lo que viene después entra textual.
    var throughID: String
    var messages: Int
    /// Datos que el resumen no traía y que la app sumó copiados de la charla.
    var kept: [String] = []

    /// Turno de sistema que va justo después de la persona. No cambia entre mensajes: no rompe la caché.
    var block: String {
        var out = "Resumen de lo hablado antes en esta charla (\(messages) mensajes, lo hizo la app). Usalo como contexto; si falta un detalle, decilo.\n" + text
        if !kept.isEmpty { out += "\nDatos textuales: " + kept.joined(separator: " · ") }
        return out
    }
}

/// Cuándo y cuánto compactar.
enum CompactionPlan {
    /// Se compacta antes de que falte lugar, y de una vez una parte grande: así pasa pocas veces.
    static let trigger = 0.72
    static let keepShare = 0.38
    static let minimumTurns = 4

    /// - Parameters: tokens = costo de cada mensaje del historial (en orden); fixed = sistema y resumen; budget = lugar para el prompt.
    /// - Returns: cuántos mensajes del principio pasan al resumen. 0 = no hace falta.
    static func cut(tokens: [Int], roles: [PromptMessage.Role], fixed: Int, budget: Int) -> Int {
        guard tokens.count == roles.count, tokens.count > minimumTurns else { return 0 }
        let total = tokens.reduce(0, +)
        guard Double(fixed + total) > Double(budget) * trigger else { return 0 }
        let target = Int(Double(budget) * keepShare)
        var kept = 0
        var start = tokens.count
        while start > 0, kept + tokens[start - 1] <= target { start -= 1; kept += tokens[start] }
        // Siempre quedan textuales los dos últimos intercambios, y lo que queda empieza con la persona.
        start = min(start, tokens.count - minimumTurns)
        while start > 0, roles[start] != .user { start -= 1 }
        return start
    }
}

enum CompactionPrompt {
    /// El modelo ya tiene la charla en contexto: solo se agrega este pedido, así casi no hay que procesar nada.
    static func request(maxWords: Int) -> String {
        """
        Tarea interna de la app, no es un mensaje de la persona. Resumí la charla de arriba para poder seguirla más adelante sin releerla.
        Escribí en tercera persona, en español, como lista de líneas que empiezan con «- ». Máximo \(maxWords) palabras.
        Incluí solo lo que se dijo: quién es quién, datos, nombres, números, fechas, decisiones, gustos, lo que quedó pendiente y en qué tema están.
        Copiá nombres y números exactos. No agregues opiniones, no saludes y no inventes nada.
        """
    }
}

/// Lo que un resumen no puede perder: nombres propios, números, fechas y lo que la persona puso entre comillas.
enum KeyFacts {
    static func extract(from messages: [PromptMessage]) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for message in messages where message.role == .user {
            // Un archivo pegado traería cientos de nombres: solo interesa lo que escribió la persona.
            let typed = message.content.components(separatedBy: "\n\nArchivo ").first ?? message.content
            for sentence in sentences(typed) where isFactual(sentence) {
                if seen.insert(SecretGuard.fold(sentence)).inserted { out.append(sentence) }
            }
        }
        return out
    }

    private static func sentences(_ text: String) -> [String] {
        text.split(whereSeparator: { "\n!?".contains($0) }).flatMap { $0.components(separatedBy: ". ") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿¡.,;"))) }
            .filter { (6...220).contains($0.count) }
    }

    private static func isFactual(_ sentence: String) -> Bool {
        let folded = SecretGuard.fold(sentence)
        guard !anchors(sentence).isEmpty else { return false }
        return !RequestShape.asksSomething(RequestShape.lead(RequestShape.words(folded)))
    }

    /// Las palabras que identifican el dato: números y nombres propios que no abren la frase.
    static func anchors(_ sentence: String) -> [String] {
        let pieces = sentence.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return pieces.enumerated().compactMap { index, word in
            if word.contains(where: \.isNumber) { return SecretGuard.fold(word) }
            guard index > 0, word.count >= 3, let first = word.first, first.isUppercase else { return nil }
            return SecretGuard.fold(word)
        }
    }

    /// Frases de la persona cuyos nombres o números no aparecen en el resumen.
    static func missing(in summary: String, from messages: [PromptMessage]) -> [String] {
        let present = Set(RequestShape.words(summary))
        return extract(from: messages).filter { sentence in !anchors(sentence).allSatisfy(present.contains) }
    }
}

enum SummaryBuilder {
    static let maxKept = 14
    static let maxKeptCharacters = 900

    /// Limpia lo que escribió el modelo y le suma lo que se le escapó. `nil` si no sirve: en ese caso no se compacta.
    static func build(raw: String, previous: ThreadSummary?, evicted: [PromptMessage], throughID: String) -> ThreadSummary? {
        let visible = ReplySanitizer.parse(raw, streaming: false).visible
        var seen: Set<String> = []
        let lines = visible.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !saysTheClock($0) && seen.insert(SecretGuard.fold($0)).inserted }
        let text = lines.joined(separator: "\n")
        guard text.count >= 20 else { return nil }
        // Lo que la app ya venía cuidando sigue, salvo que el resumen nuevo ya lo diga.
        let present = Set(RequestShape.words(text))
        var kept = (previous?.kept ?? []).filter { !KeyFacts.anchors($0).allSatisfy(present.contains) }
        for fact in KeyFacts.missing(in: text, from: evicted) where !kept.contains(fact) { kept.append(fact) }
        // Si hay demasiados, valen más los últimos; todos siguen en la charla y en la memoria semántica.
        var budget = maxKeptCharacters
        var chosen: [String] = []
        for fact in kept.reversed() {
            guard chosen.count < maxKept, fact.count <= budget else { break }
            budget -= fact.count
            chosen.insert(fact, at: 0)
        }
        return ThreadSummary(text: text, throughID: throughID, messages: (previous?.messages ?? 0) + evicted.count, kept: chosen)
    }

    /// «La hora actual es 18:00» en un resumen es falso apenas pasa un minuto.
    private static func saysTheClock(_ line: String) -> Bool {
        let folded = SecretGuard.fold(line)
        return ["hora actual", "fecha actual", "fecha de hoy", "hoy es "].contains(where: folded.contains)
    }
}
