import Foundation

/// «Retomar» una respuesta cortada. No se guarda el estado interno del motor (la memoria KV): se RECONSTRUYE el
/// contexto (sistema + historial + el texto ya confirmado como comienzo del turno del modelo) y el modelo sigue
/// desde ahí. La continuación puede no ser idéntica a lo que habría escrito sin el corte.
enum ResumePlan: Equatable {
    /// Sigue la respuesta: el texto confirmado va como prefijo del turno del modelo (sin turno nuevo).
    case continueAnswer(prefix: String)
    /// No había texto visible (se cortó pensando o antes de empezar): se vuelve a generar desde cero
    /// (con pensamiento, si está encendido). El pensamiento perdido no se puede recuperar.
    case restart

    static func plan(for message: ChatMessage) -> ResumePlan {
        let confirmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return confirmed.isEmpty ? .restart : .continueAnswer(prefix: confirmed)
    }

    /// Solo se puede retomar la ÚLTIMA respuesta de la charla y solo si quedó marcada como interrumpida.
    static func canResume(_ message: ChatMessage, in thread: ChatThread) -> Bool {
        guard message.role == .assistant, message.interruption != nil else { return false }
        let last = thread.messages.last { $0.role != .notice }
        return last?.id == message.id
    }
}

enum ResumeMerge {
    /// Mínimo de caracteres para considerar que el modelo REPITIÓ el final del texto confirmado.
    static let minOverlap = 12
    static let maxOverlap = 400

    /// Une el texto confirmado con lo nuevo que generó el modelo (crudo, con posibles marcadores).
    /// Garantías: el texto confirmado queda intacto al principio; si el modelo repite el final (o todo) del texto
    /// confirmado, la repetición se descarta; nunca se duplica.
    static func combine(confirmed: String, continuationRaw: String, streaming: Bool) -> String {
        let base = confirmed.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = String(continuationRaw.prefix { $0 == " " || $0 == "\n" || $0 == "\t" })
        var body = String(continuationRaw.dropFirst(lead.count))
        var separator = lead.contains("\n") ? (lead.filter { $0 == "\n" }.count >= 2 ? "\n\n" : "\n") : (lead.isEmpty ? "" : " ")

        // Mientras llega, lo poco que hay puede ser el comienzo de una repetición: se espera un poco antes de mostrarlo.
        if streaming && body.count < 24 && !body.isEmpty && base.contains(body.prefix(min(body.count, minOverlap))) {
            return base
        }
        let visibleBody = ReplySanitizer.parse(body, streaming: streaming).visible
        if visibleBody.hasPrefix(base) && !base.isEmpty {
            // Volvió a empezar la respuesta entera: se queda solo con lo que sigue.
            body = String(visibleBody.dropFirst(base.count))
            let l2 = String(body.prefix { $0 == " " || $0 == "\n" })
            separator = l2.isEmpty ? "" : (l2.contains("\n") ? "\n" : " ")
            body = String(body.dropFirst(l2.count))
            return join(base, separator, body)
        }
        var cleaned = visibleBody
        let limit = min(maxOverlap, cleaned.count, base.count)
        if limit >= minOverlap {
            for k in stride(from: limit, through: minOverlap, by: -1) {
                let head = String(cleaned.prefix(k))
                if base.hasSuffix(head) {
                    cleaned = String(cleaned.dropFirst(k))
                    let l2 = String(cleaned.prefix { $0 == " " || $0 == "\n" })
                    separator = l2.isEmpty ? "" : (l2.contains("\n") ? "\n" : " ")
                    cleaned = String(cleaned.dropFirst(l2.count))
                    break
                }
            }
        }
        return join(base, separator, cleaned)
    }

    private static func join(_ base: String, _ sep: String, _ tail: String) -> String {
        let t = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return base }
        if base.isEmpty { return t }
        return base + sep + t
    }
}

/// Cuenta, token a token, cuántos tokens generó el modelo DENTRO del pensamiento y cuándo apareció el primer texto
/// visible. Solo usa lo que da el motor (cada pedazo de texto y el reloj); nada estimado.
struct ThinkingMeter {
    private(set) var thinkingTokens = 0
    private(set) var tokens = 0
    private(set) var inThought: Bool
    private(set) var firstVisibleMs: Int?
    private var raw = ""
    private var pendingMarker = false
    private let openedInPrompt: Bool

    init(startsInThought: Bool = false) {
        inThought = startsInThought
        openedInPrompt = startsInThought
    }

    /// - Parameters: piece = texto del token (con marcadores especiales), elapsedMs = desde que empezó el motor.
    mutating func add(piece: String, elapsedMs: Int) {
        tokens += 1
        raw += piece
        let was = inThought
        if piece.contains(">") || pendingMarker || piece.contains("<") || (was && piece.contains("\n")) || tokens == 1 {
            let r = ReplySanitizer.parse(raw, streaming: true, startsInThought: openedInPrompt)
            inThought = r.thoughtOpen
            pendingMarker = piece.contains("<") && !piece.contains(">")
            if firstVisibleMs == nil && !r.visible.isEmpty { firstVisibleMs = elapsedMs }
        } else if !inThought && firstVisibleMs == nil && !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            firstVisibleMs = elapsedMs
        }
        if was || inThought { thinkingTokens += 1 }
    }

    /// Tokens que van al cierre del pensamiento cuando llega a su tope.
    mutating func forceClose(token: String = "<channel|>") { inThought = false; raw += token }

    var answerTokens: Int { tokens - thinkingTokens }
}
