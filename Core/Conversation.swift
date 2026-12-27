import Foundation

/// Cómo sigue la charla hablada. Arranca en turnos: ella termina, y recién ahí se escucha.
enum ConversationMode: String, Equatable, CaseIterable, Sendable {
    case turns, interrupt

    var label: String {
        switch self {
        case .turns: return "Turnos"
        case .interrupt: return "Interrumpir"
        }
    }
}

enum ConversationPhase: Equatable, Sendable {
    case listening, thinking, speaking
}

/// Lo que la pantalla muestra. Cambiar de modo no borra `draft` ni `spoken`.
struct ConversationSnapshot: Equatable, Sendable {
    var mode: ConversationMode
    var phase: ConversationPhase
    /// Lo que se está transcripto y todavía no se mandó.
    var draft: String
    /// Lo que ella está diciendo (o lo último que dijo en este ciclo).
    var spoken: String
    var sent: Int

    static let opened = ConversationSnapshot(mode: .turns, phase: .listening, draft: "", spoken: "", sent: 0)
}

enum ConversationEffect: Equatable, Sendable {
    case listen
    case stopListening
    case send(String)
    case haltReply
    case read(String)
}

enum ConversationInput: Equatable, Sendable {
    case partial(String)
    case utteranceEnded(String)
    case voiceDuringReply(String)
    case replyReady(String)
    case replyEmpty
    /// 0.11: ya hay una primera frase completa; empieza a leer mientras el resto se escribe.
    case replyStarted(String)
    /// Creció lo que ella va a decir (para mostrarlo y para reconocer su propia voz).
    case replyGrew(String)
    case readFinished
    case setMode(ConversationMode)
    case farewell(String)
    case hangUp
}

enum ConversationMachine {
    static func step(_ snapshot: ConversationSnapshot, _ input: ConversationInput) -> (ConversationSnapshot, [ConversationEffect]) {
        var s = snapshot
        switch input {
        case .partial(let text):
            guard s.phase == .listening else { return (s, []) }
            s.draft = text
            return (s, [])

        case .utteranceEnded(let text):
            guard s.phase == .listening else { return (s, []) }
            let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !said.isEmpty else { return (s, [.listen]) }
            s.draft = ""
            s.phase = .thinking
            s.sent += 1
            return (s, [.stopListening, .send(said)])

        case .voiceDuringReply(let text):
            guard s.mode == .interrupt, s.phase == .thinking || s.phase == .speaking else { return (s, []) }
            let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !said.isEmpty else { return (s, []) }
            s.draft = said
            s.phase = .listening
            return (s, [.haltReply, .listen])

        case .replyReady(let text):
            guard s.phase == .thinking else { return (s, []) }
            let visible = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !visible.isEmpty else {
                s.phase = .listening
                return (s, [.listen])
            }
            s.spoken = visible
            s.phase = .speaking
            if s.mode == .turns { return (s, [.stopListening, .read(visible)]) }
            return (s, [.listen, .read(visible)])

        case .replyStarted(let text):
            guard s.phase == .thinking else { return (s, []) }
            let visible = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !visible.isEmpty else { return (s, []) }
            s.spoken = visible
            s.phase = .speaking
            return (s, s.mode == .turns ? [.stopListening] : [.listen])

        case .replyGrew(let text):
            guard s.phase == .speaking else { return (s, []) }
            s.spoken = text
            return (s, [])

        case .replyEmpty:
            guard s.phase == .thinking else { return (s, []) }
            s.phase = .listening
            return (s, [.listen])

        case .readFinished:
            guard s.phase == .speaking else { return (s, []) }
            s.phase = .listening
            return (s, [.listen])

        case .setMode(let mode):
            let previous = s.mode
            s.mode = mode
            guard previous != mode else { return (s, []) }
            switch s.phase {
            case .listening:
                return (s, [])
            case .speaking, .thinking:
                return (s, mode == .interrupt ? [.listen] : [.stopListening])
            }

        case .farewell(let text):
            s.draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
            s.phase = .listening
            return (s, [.haltReply, .stopListening])

        case .hangUp:
            return (s, [.stopListening, .haltReply])
        }
    }
}

/// El reconocimiento no cierra solo. Si el texto ya no cambia, el turno se manda.
enum TurnEnd {
    static let silence: TimeInterval = 1.4

    static func due(since lastChange: Date, now: Date, draft: String, listening: Bool) -> Bool {
        guard listening else { return false }
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return now.timeIntervalSince(lastChange) >= silence
    }
}

/// Una voz que ya está en lo que ella dice no es una interrupción: es el parlante.
enum EchoGuard {
    /// Si la frase es mayormente la de ella, no corta. Una corrección corta sí.
    private static let corrections: Set<String> = ["no", "para", "basta", "espera", "corta", "callate", "che", "mal", "malo"]

    static func shouldInterrupt(heard: String, spoken: String) -> Bool {
        let heardWords = words(heard)
        guard !heardWords.isEmpty else { return false }
        let spokenWords = words(spoken)
        if spokenWords.isEmpty { return heardWords.joined().count >= 2 }
        let novel = heardWords.filter { !isEchoWord($0, in: spokenWords) }
        if novel.isEmpty { return false }
        if heardWords.count == 1 { return heardWords[0].count >= 2 }
        if novel.contains(where: { corrections.contains($0) }) { return true }
        let tail = Array(heardWords.suffix(4))
        let tailNovel = tail.filter { !isEchoWord($0, in: spokenWords) && $0.count >= 3 }
        if tailNovel.count >= 2 { return true }
        let echoCount = heardWords.count - novel.count
        if echoCount * 2 >= heardWords.count { return false }
        return novel.contains { $0.count >= 3 }
    }

    /// Saca el tramo de ella al principio o al final. Lo que dijiste vos queda.
    static func onlyYours(heard: String, spoken: String) -> String {
        let heardWords = words(heard)
        guard !heardWords.isEmpty else { return "" }
        let spokenWords = words(spoken)
        guard !spokenWords.isEmpty else { return heard.trimmingCharacters(in: .whitespacesAndNewlines) }
        let prefix = leadingEcho(heardWords, spokenWords)
        let dropHead = prefix >= 3 ? prefix : 0
        let rest = Array(heardWords.dropFirst(dropHead))
        let suffix = trailingEcho(rest, spokenWords)
        let dropTail = suffix >= 3 ? suffix : 0
        let kept = rest.dropLast(dropTail)
        guard !kept.isEmpty else { return "" }
        return kept.joined(separator: " ")
    }

    static func tokens(_ text: String) -> [String] { words(text) }

    private static func leadingEcho(_ heard: [String], _ spoken: [String]) -> Int {
        var best = 0
        guard !spoken.isEmpty else { return 0 }
        for start in 0..<spoken.count {
            var count = 0
            while count < heard.count, start + count < spoken.count, isEchoWord(heard[count], spoken[start + count]) {
                count += 1
            }
            if count > best { best = count }
        }
        return best
    }

    private static func trailingEcho(_ heard: [String], _ spoken: [String]) -> Int {
        guard heard.count > 1, !spoken.isEmpty else { return 0 }
        var best = 0
        for length in 1..<heard.count {
            let tail = Array(heard.suffix(length))
            if span(tail, isIn: spoken) { best = length }
        }
        return best
    }

    private static func span(_ needle: [String], isIn spoken: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= spoken.count else { return false }
        for start in 0...(spoken.count - needle.count) {
            var matches = true
            for index in 0..<needle.count where !isEchoWord(needle[index], spoken[start + index]) {
                matches = false
                break
            }
            if matches { return true }
        }
        return false
    }

    private static func isEchoWord(_ word: String, _ other: String) -> Bool {
        isEchoWord(word, in: [other])
    }

    private static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty }
    }

    private static func isEchoWord(_ word: String, in spoken: [String]) -> Bool {
        if spoken.contains(word) { return true }
        for other in spoken {
            if word.count >= 4, other.count >= 4, edits(word, other) <= 1 { return true }
            let short = min(word.count, other.count)
            if short >= 4, other.hasPrefix(word) || word.hasPrefix(other) { return true }
        }
        return false
    }

    private static func edits(_ a: String, _ b: String) -> Int {
        let left = Array(a), right = Array(b)
        var previous = Array(0...right.count)
        for (i, ca) in left.enumerated() {
            var current = [i + 1]
            for (j, cb) in right.enumerated() {
                let cost = ca == cb ? 0 : 1
                current.append(min(current[j] + 1, previous[j + 1] + 1, previous[j] + cost))
            }
            previous = current
        }
        return previous[right.count]
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// La conversación se cierra sola solo si los dos se despidieron, y después de que ella terminó de hablar.
enum Farewell {
    static let pause: TimeInterval = 3
    /// Al final de la respuesta. No se muestra y no se lee.
    static let mark = "⟦c⟧"
    /// Se suma al sistema solo mientras la conversación está abierta.
    static let instruction = "Si te despedís, terminá esa respuesta con ⟦c⟧ y nada después. Ese signo no se dice."

    /// El último mensaje de quien habla es corto y es una despedida. Una frase que solo nombra la palabra, no.
    static func userSaidGoodbye(_ text: String) -> Bool {
        let parts = EchoGuard.tokens(text)
        guard (1...4).contains(parts.count) else { return false }
        let fillers: Set<String> = ["eh", "ok", "bueno", "dale", "listo", "ya", "vesper", "gracias", "che"]
        let core = parts.filter { !fillers.contains($0) }
        guard !core.isEmpty else { return false }
        if core.allSatisfy(isBye) { return true }
        let joined = parts.joined(separator: " ")
        return joined == "hasta luego" || joined == "nos vemos"
    }

    static func containsMark(_ text: String) -> Bool { text.contains(mark) }

    static func visible(_ text: String) -> String {
        guard text.contains(mark) else { return text }
        return text.replacingOccurrences(of: mark, with: "")
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ella se despidió: hay marca, o el texto visible arranca como despedida.
    static func sheSaidGoodbye(_ text: String, marked: Bool = false) -> Bool {
        if marked || containsMark(text) { return true }
        let parts = EchoGuard.tokens(visible(text))
        guard !parts.isEmpty, parts.count <= 12 else { return false }
        let joined = parts.joined(separator: " ")
        if joined.hasPrefix("hasta luego") || joined.hasPrefix("nos vemos") { return true }
        return parts.prefix(2).contains(where: isBye)
    }

    /// Cerrar solo si el mensaje de quien habla es una despedida corta y ella también se despidió.
    static func shouldClose(user: String, reply: String, marked: Bool = false) -> Bool {
        userSaidGoodbye(user) && sheSaidGoodbye(reply, marked: marked)
    }

    /// En los 3 segundos, si hubo voz se sigue. Si no, se cierra.
    static func closes(voiceHeard: Bool) -> Bool { !voiceHeard }

    private static func isBye(_ token: String) -> Bool {
        token == "adios" || token == "bye" || token.range(of: #"^(chao|chau|ciao)+$"#, options: .regularExpression) != nil
    }
}
