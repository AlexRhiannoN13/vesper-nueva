import Foundation

/// Cuándo el chat sigue el final solo. La pantalla lo usa; las pruebas fijan la regla.
enum ScrollFollow {
    /// Si el final de la charla está a esta distancia (puntos) o menos, el usuario está abajo.
    static let slack: Double = 64

    static func isNearTail(distanceFromTail: Double, slack: Double = ScrollFollow.slack) -> Bool {
        distanceFromTail <= slack
    }

    /// Seguir la última línea solo si ya estaba abajo y no está eligiendo burbujas.
    /// Si subió a leer, o está copiando, no se lo arrastra.
    static func shouldFollowTail(wasNearTail: Bool, choosingMessages: Bool) -> Bool {
        wasNearTail && !choosingMessages
    }
}

/// El mismo interruptor «Pensar antes de responder» de Configuración, también en el «+» del chat.
enum ThinkingSwitch {
    /// Se puede cambiar salvo que haya una respuesta en curso, o que ya se sepa que el modelo no piensa.
    /// `supported == nil` es «todavía no se comprobó»: no se pone gris.
    static func isEnabled(busy: Bool, supported: Bool?) -> Bool {
        !busy && supported != false
    }
}

enum ChatCopyAuthor: String, Equatable, Sendable {
    case user, assistant, notice

    var label: String {
        switch self {
        case .user: return "Vos"
        case .assistant: return "VESPER"
        case .notice: return "Aviso"
        }
    }
}

/// Una burbuja lista para copiar. `text` es el texto visible (ya limpio): acá no se vuelve a interpretar el modelo.
struct ChatCopyLine: Equatable, Sendable {
    var id: String
    var author: ChatCopyAuthor
    var text: String
}

enum ChatCopy {
    /// Portapapeles, en el orden de la charla (no en el orden de los toques).
    /// No agrega tokens, tok/s ni pensamiento: solo el texto que ya se veía.
    static func text(_ lines: [ChatCopyLine]) -> String {
        lines.compactMap { line -> String? in
            let body = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            return "\(line.author.label):\n\(body)"
        }.joined(separator: "\n\n")
    }
}

/// Burbujas elegidas para copiar. El conjunto no tiene orden: el orden lo da la charla.
struct BubbleSelection: Equatable, Sendable {
    private(set) var ids: Set<String> = []

    var isEmpty: Bool { ids.isEmpty }
    var count: Int { ids.count }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    mutating func toggle(_ id: String) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
    }

    /// Arrastrar suma; no saca las que ya estaban.
    mutating func insert(_ id: String) { ids.insert(id) }

    func coversAll(_ all: [String]) -> Bool {
        !all.isEmpty && all.allSatisfy { ids.contains($0) }
    }

    /// Si ya estaban todas, no deja ninguna. Si no, elige todas.
    mutating func toggleAll(_ all: [String]) {
        if coversAll(all) { ids = [] } else { ids = Set(all) }
    }

    func ordered(_ lines: [ChatCopyLine]) -> [ChatCopyLine] {
        lines.filter { ids.contains($0.id) }
    }
}
