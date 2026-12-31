import Foundation

/// Ajustes de voz. Solo voces del iPhone: sin red, sin servicios pagos.
struct VoiceSettings: Codable, Equatable {
    /// Voz para LEER respuestas. `nil` = la mejor voz en español instalada.
    var readVoiceID: String? = nil
    /// Velocidad de lectura (escala de AVSpeechUtterance: 0,5 es la normal).
    var rate: Double = VoiceSettings.defaultRate
    /// Leer cada respuesta sola apenas termina. Apagado de fábrica.
    var autoRead: Bool = false
    /// Reservado para «voz para conversar» (paso 6). Todavía no tiene pantalla ni se usa en ningún lado.
    var conversationVoiceID: String? = nil

    /// Dictar con el reconocedor de iOS 26. nil: el de siempre.
    var modernDictation: Bool? = nil

    static let rateRange = 0.3...0.6
    static let defaultRate = 0.5
    static let key = "vesper.nueva.voice.v1"

    func clamped() -> VoiceSettings {
        var c = self
        if !c.rate.isFinite { c.rate = Self.defaultRate }
        c.rate = min(Self.rateRange.upperBound, max(Self.rateRange.lowerBound, c.rate))
        c.rate = (c.rate * 100).rounded() / 100
        if c.readVoiceID?.isEmpty == true { c.readVoiceID = nil }
        return c
    }

    static func load(_ defaults: UserDefaults) -> VoiceSettings {
        guard let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(VoiceSettings.self, from: data) else { return VoiceSettings() }
        return s.clamped()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(clamped()) { defaults.set(data, forKey: Self.key) }
    }

    /// «Lenta» / «Normal» / «Rápida» con el valor.
    static func rateTitle(_ rate: Double) -> String {
        let name = rate < 0.45 ? "Lenta" : (rate > 0.55 ? "Rápida" : "Normal")
        return "\(name) · \(String(format: "%.2f", rate).replacingOccurrences(of: ".", with: ","))"
    }

    static let sampleText = "Hola, soy VESPER. Así suena esta voz cuando te leo una respuesta."
}

enum VoiceQuality: Int, Comparable, Codable {
    case basic = 0, enhanced = 1, premium = 2
    static func < (a: VoiceQuality, b: VoiceQuality) -> Bool { a.rawValue < b.rawValue }
    var title: String {
        switch self {
        case .basic: return "básica"
        case .enhanced: return "mejorada"
        case .premium: return "premium"
        }
    }
}

/// Descripción de una voz instalada (sin depender de AVFoundation, para poder probarla en Linux).
struct VoiceInfo: Equatable, Identifiable {
    var id: String
    var name: String
    var language: String
    var quality: VoiceQuality
}

enum VoiceCatalog {
    /// es-AR, es-419 y es-ES primero; después el resto del español.
    static let preferredLanguages = ["es-AR", "es-419", "es-ES"]

    static func isSpanish(_ language: String) -> Bool {
        let l = language.lowercased().replacingOccurrences(of: "_", with: "-")
        return l == "es" || l.hasPrefix("es-")
    }

    static func normalized(_ language: String) -> String { language.replacingOccurrences(of: "_", with: "-") }

    static func languageRank(_ language: String) -> Int {
        let n = normalized(language).lowercased()
        if let i = preferredLanguages.firstIndex(where: { $0.lowercased() == n }) { return i }
        return preferredLanguages.count
    }

    /// Solo voces en español, ordenadas: región preferida, mejor calidad, nombre.
    static func spanish(_ all: [VoiceInfo]) -> [VoiceInfo] {
        all.filter { isSpanish($0.language) }.sorted {
            let ra = languageRank($0.language), rb = languageRank($1.language)
            if ra != rb { return ra < rb }
            if $0.quality != $1.quality { return $0.quality > $1.quality }
            let c = $0.name.localizedCompare($1.name)
            if c != .orderedSame { return c == .orderedAscending }
            return $0.id < $1.id
        }
    }

    /// La voz elegida si sigue instalada; si no, la primera de la lista ordenada (la mejor de la región preferida).
    static func resolve(selected: String?, in voices: [VoiceInfo]) -> VoiceInfo? {
        let list = spanish(voices)
        if let selected, let v = list.first(where: { $0.id == selected }) { return v }
        return list.first
    }

    static func languageTitle(_ code: String) -> String {
        switch normalized(code) {
        case "es-AR": return "Español (Argentina)"
        case "es-419": return "Español (Latinoamérica)"
        case "es-ES": return "Español (España)"
        case "es-MX": return "Español (México)"
        case "es-US": return "Español (EE. UU.)"
        case "es-CL": return "Español (Chile)"
        case "es-CO": return "Español (Colombia)"
        default: return normalized(code)
        }
    }
}

/// Idiomas que se prueban para dictar sin internet, en este orden.
enum DictationLocales {
    static let candidates = ["es-AR", "es-419", "es-MX", "es-ES", "es-US", "es-CL", "es-CO"]
}

/// Texto que se le da a la voz. Solo sale texto YA visible: se vuelve a pasar por el mismo limpiador de respuestas
/// (por si algún marcador del modelo hubiera llegado hasta acá) y se sacan símbolos de Markdown que sonarían raro.
enum SpeechText {
    static func prepare(_ visible: String) -> String? {
        var s = ReplySanitizer.parse(visible, streaming: false).visible
        // Las citas [1] se ven, no se dicen.
        s = Citations.removed(s)
        // Enlaces [texto](url) → texto
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // Bloques y símbolos de formato
        s = s.replacingOccurrences(of: "```", with: " ")
        for mark in ["**", "__", "`", "~~"] { s = s.replacingOccurrences(of: mark, with: "") }
        s = s.replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?m)^\s*[\*\-•]\s+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "*", with: "")
        s = s.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

/// Lo que iOS puede autorizar para dictar y conversar. El audio no sale del iPhone.
enum AudioPermit: Equatable {
    case microphone
    case speech

    var title: String {
        switch self {
        case .microphone: return "Micrófono"
        case .speech: return "Reconocimiento de voz"
        }
    }
}

enum AudioPermitState: Equatable {
    case allowed
    case blocked
    case notAsked

    var label: String {
        switch self {
        case .allowed: return "Permitido"
        case .blocked: return "Bloqueado"
        case .notAsked: return "Sin pedir"
        }
    }

    /// Si iOS ya lo bloqueó, no se puede volver a preguntar: se abre Ajustes.
    var needsSettings: Bool { self == .blocked }

    static func canAsk(_ states: [AudioPermitState]) -> Bool { states.contains(.notAsked) }
    static func anyBlocked(_ states: [AudioPermitState]) -> Bool { states.contains(.blocked) }
}
