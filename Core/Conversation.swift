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
    case readFinished
    case setMode(ConversationMode)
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
    static func shouldInterrupt(heard: String, spoken: String) -> Bool {
        let h = fold(heard)
        if h.count < 2 { return false }
        let s = fold(spoken)
        if s.isEmpty { return true }
        return !s.contains(h)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
