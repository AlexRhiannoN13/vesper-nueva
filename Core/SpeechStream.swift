import Foundation

/// Corta una respuesta que todavía se está escribiendo en frases que ya se pueden leer en voz alta.
/// Solo entrega texto cerrado: una frase a medias nunca se lee.
struct SentenceChunker: Equatable, Sendable {
    /// Cuánto del texto visible ya se entregó.
    private(set) var consumed = 0
    private var first = true
    /// La primera frase puede ser corta (así empieza antes); las demás se juntan para que la voz no suene entrecortada.
    static let minimumFirst = 12
    static let minimum = 28
    /// Sin puntuación, se corta en una coma o un espacio antes de este largo.
    static let maximum = 220

    init() {}

    private static let abbreviations: Set<String> = ["sr", "sra", "dr", "dra", "ing", "lic", "av", "avda", "etc", "ej", "p", "pág", "pag", "núm", "num", "aprox", "ud", "uds", "vs"]

    /// - Parameter visible: todo el texto limpio hasta ahora. Si se achicó o cambió lo ya leído, no repite nada.
    mutating func feed(_ visible: String) -> [String] {
        let chars = Array(visible)
        guard chars.count > consumed else { return [] }
        var out: [String] = []
        var start = consumed
        var index = start
        while index < chars.count {
            let c = chars[index]
            let length = index - start + 1
            let needed = first ? Self.minimumFirst : Self.minimum
            var closes = false
            if ".!?…".contains(c) {
                // Hace falta ver lo que sigue: «3.5», «etc.», «...» no cierran.
                guard index + 1 < chars.count else { break }
                let next = chars[index + 1]
                closes = next.isWhitespace && !(c == "." && Self.isAbbreviation(chars, endingAt: index))
            } else if c == "\n" {
                closes = true
            } else if length >= Self.maximum, c == "," || c == ";" || c == ":" || c.isWhitespace {
                closes = index + 1 < chars.count
            }
            if closes {
                let piece = String(chars[start...index]).trimmingCharacters(in: .whitespacesAndNewlines)
                if piece.count >= needed || (c == "\n" && piece.count >= Self.minimumFirst) {
                    out.append(piece)
                    first = false
                    start = index + 1
                }
            }
            index += 1
        }
        consumed = start
        return out
    }

    /// Lo que quedó sin cerrar cuando terminó la respuesta.
    mutating func finish(_ visible: String) -> String? {
        var pieces = feed(visible)
        let chars = Array(visible)
        if chars.count > consumed {
            let tail = String(chars[consumed...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { pieces.append(tail) }
        }
        consumed = chars.count
        let joined = pieces.joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    private static func isAbbreviation(_ chars: [Character], endingAt dot: Int) -> Bool {
        var start = dot
        while start > 0, chars[start - 1].isLetter || chars[start - 1].isNumber { start -= 1 }
        let word = String(chars[start..<dot]).lowercased()
        if word.isEmpty { return true }
        if abbreviations.contains(word) { return true }
        // «1. Primero»: el número de una lista no es una frase.
        return word.allSatisfy(\.isNumber) && word.count <= 2 && (start == 0 || chars[start - 1] == "\n")
    }
}

/// Cola de frases de una respuesta hablada. Termina cuando la respuesta se cerró y se leyó todo.
struct SpeechQueue: Equatable, Sendable {
    private(set) var waiting: [String] = []
    private(set) var speaking: String?
    private(set) var spoken = ""
    private(set) var closed = false
    var chunker = SentenceChunker()

    init() {}

    var isDone: Bool { closed && waiting.isEmpty && speaking == nil }
    var isEmpty: Bool { waiting.isEmpty && speaking == nil && spoken.isEmpty }

    mutating func feed(_ visible: String) { waiting += chunker.feed(visible) }

    mutating func close(_ visible: String) {
        if let tail = chunker.finish(visible) { waiting.append(tail) }
        closed = true
    }

    /// La próxima frase, si no hay otra sonando.
    mutating func next() -> String? {
        guard speaking == nil, !waiting.isEmpty else { return nil }
        let piece = waiting.removeFirst()
        speaking = piece
        spoken += spoken.isEmpty ? piece : " " + piece
        return piece
    }

    mutating func finishedSpeaking() { speaking = nil }

    /// Se interrumpió: lo que faltaba no se lee.
    mutating func cancel() {
        waiting = []
        speaking = nil
        closed = true
    }
}
