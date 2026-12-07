import Foundation

/// Pieles visuales (solo diseño). Portadas del VESPER anterior: Obsidiana, Rose & Lavender (clara),
/// Dark Violet y Color Studio, más el catálogo de 6 acentos. Todo es lógica pura de colores (hex) para poder probarla;
/// `VesperKit` la convierte en `Color`.
enum SkinFamily: String, Codable, CaseIterable, Identifiable {
    case obsidian, rose, darkViolet, colorStudio
    var id: String { rawValue }

    var title: String {
        switch self {
        case .obsidian: return "Obsidiana"
        case .rose: return "Rose & Lavender"
        case .darkViolet: return "Dark Violet"
        case .colorStudio: return "Color Studio"
        }
    }

    var detail: String {
        switch self {
        case .obsidian: return "Negro absoluto y acento violeta."
        case .rose: return "Clara, rosa y lavanda."
        case .darkViolet: return "Fondos oscuros y superficies violetas."
        case .colorStudio: return "Base oscura. El color lo elegís vos."
        }
    }

    var isLight: Bool { self == .rose }
    /// Solo Color Studio deja elegir el acento; las otras pieles traen el suyo.
    var allowsAccentChoice: Bool { self == .colorStudio }

    /// Colores propios de la piel (los mismos del VESPER anterior). Lo que no figura hereda de Obsidiana.
    var overrides: [String: UInt32] {
        switch self {
        case .obsidian:
            return [:]
        case .rose:
            return ["bg": 0xFBF7F8, "card": 0xFFFFFF, "raised": 0xF7F1F4, "mine": 0xEFE3EA, "text": 0x2A2030, "muted": 0x7A6B78,
                    "send": 0xC46B8A, "venus": 0xB57EDC, "ok": 0x1F8A5B, "warn": 0xB7791F, "danger": 0xB4234A]
        case .darkViolet:
            return ["bg": 0x100818, "card": 0x1C1030, "raised": 0x281544, "mine": 0x33205A, "text": 0xF6F1FB, "muted": 0xB7A9C9,
                    "venus": 0xA78BFA, "ok": 0x7DFFC3, "danger": 0xFF8FA3]
        case .colorStudio:
            return ["bg": 0x071016, "card": 0x0E1A22, "raised": 0x14303A, "mine": 0x1B3A46, "text": 0xFFFFFF, "muted": 0x9BB0BA,
                    "send": 0x2DE2F5, "ok": 0x5EF2B8, "danger": 0xFF8B8B]
        }
    }
}

struct AccentChoice: Identifiable, Hashable {
    let id: String
    let name: String
    let primary: UInt32
    let secondary: UInt32
}

enum AccentCatalog {
    static let all: [AccentChoice] = [
        .init(id: "violet", name: "Violeta", primary: 0x8B5CF6, secondary: 0xC4B5FD),
        .init(id: "lavender", name: "Lavanda", primary: 0xA78BFA, secondary: 0xE9D5FF),
        .init(id: "rose", name: "Rosa", primary: 0xC46B8A, secondary: 0xE7B4C8),
        .init(id: "cyan", name: "Cian", primary: 0x2DE2F5, secondary: 0x7AEEF8),
        .init(id: "amber", name: "Ámbar", primary: 0xE2B15A, secondary: 0xF3D7A1),
        .init(id: "green", name: "Verde", primary: 0x3DDC97, secondary: 0x9CEBC6)
    ]
    static let defaultID = "violet"
    static func choice(_ id: String) -> AccentChoice { all.first { $0.id == id } ?? all[0] }
}

/// Contraste WCAG entre dos colores hex.
enum Contrast {
    static func luminance(_ hex: UInt32) -> Double {
        func lin(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin((hex >> 16) & 0xFF) + 0.7152 * lin((hex >> 8) & 0xFF) + 0.0722 * lin(hex & 0xFF)
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func mix(_ a: UInt32, with b: UInt32, _ t: Double) -> UInt32 {
        func ch(_ s: Int) -> UInt32 {
            let x = Double((a >> s) & 0xFF), y = Double((b >> s) & 0xFF)
            return UInt32((x + (y - x) * t).rounded())
        }
        return (ch(16) << 16) | (ch(8) << 8) | ch(0)
    }

    /// Acerca `color` a blanco (piel oscura) o a negro (piel clara) solo lo necesario para llegar a `minimum` contra
    /// todos los fondos. Si ya cumple, no lo toca.
    static func ensure(_ color: UInt32, against backgrounds: [UInt32], minimum: Double, light: Bool) -> UInt32 {
        func worst(_ c: UInt32) -> Double { backgrounds.map { ratio(c, $0) }.min() ?? 21 }
        if worst(color) >= minimum { return color }
        let target: UInt32 = light ? 0x000000 : 0xFFFFFF
        var t = 0.0
        while t < 1 {
            t += 0.02
            let c = mix(color, with: target, t)
            if worst(c) >= minimum { return c }
        }
        return target
    }
}

/// Colores resueltos de una piel + acento. `venus`/`send` son colores de relleno (estrella, botones, degradés);
/// `venusText`/`sendText`/`muted`/`ok`/`warn`/`danger` son los que se usan como texto y garantizan contraste 4,5:1
/// sobre fondo, tarjeta y superficie elevada.
struct SkinTokens: Equatable {
    static let requiredKeys = ["bg", "card", "raised", "mine", "text", "muted", "send", "venus", "venusText", "sendText", "ok", "warn", "danger"]
    static let minTextContrast = 4.5

    let family: SkinFamily
    let accentID: String
    let values: [String: UInt32]

    var isLight: Bool { family.isLight }
    func hex(_ key: String) -> UInt32 { values[key] ?? 0 }

    static func resolve(family: SkinFamily, accentID: String) -> SkinTokens {
        var map = SkinFamily.obsidian.overrides
        map["bg"] = 0x000000; map["card"] = 0x0B0B0E; map["raised"] = 0x141419; map["mine"] = 0x23232B
        map["text"] = 0xF5F5F7; map["muted"] = 0x9E9EAD; map["send"] = 0x8FD1F5; map["venus"] = 0x9E8CFF
        map["ok"] = 0x66D99E; map["warn"] = 0xFAC05C; map["danger"] = 0xFA737F
        for (k, v) in family.overrides { map[k] = v }
        // Color Studio: el acento elegido pinta la estrella y los degradés (violeta = el de fábrica, como antes).
        if family.allowsAccentChoice {
            let accent = AccentCatalog.choice(accentID)
            if accent.id != AccentCatalog.defaultID { map["venus"] = accent.primary }
        }
        let surfaces = [map["bg"]!, map["card"]!, map["raised"]!]
        let light = family.isLight
        func fix(_ key: String, from source: String? = nil) {
            map[key] = Contrast.ensure(map[source ?? key]!, against: surfaces, minimum: minTextContrast, light: light)
        }
        fix("venusText", from: "venus"); fix("sendText", from: "send")
        for k in ["muted", "ok", "warn", "danger"] { fix(k) }
        let valid = AccentCatalog.all.contains { $0.id == accentID } ? accentID : AccentCatalog.defaultID
        return SkinTokens(family: family, accentID: valid, values: map)
    }
}

/// Apariencia elegida. Se guarda en UserDefaults y se aplica en vivo.
struct AppearanceSettings: Codable, Equatable {
    var family: SkinFamily = .obsidian
    var accentID: String = AccentCatalog.defaultID

    static let key = "vesper.nueva.appearance.v1"

    func clamped() -> AppearanceSettings {
        var c = self
        if !AccentCatalog.all.contains(where: { $0.id == c.accentID }) { c.accentID = AccentCatalog.defaultID }
        return c
    }

    var tokens: SkinTokens { SkinTokens.resolve(family: family, accentID: accentID) }

    static func load(_ defaults: UserDefaults) -> AppearanceSettings {
        guard let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(AppearanceSettings.self, from: data) else {
            return AppearanceSettings()
        }
        return s.clamped()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(clamped()) { defaults.set(data, forKey: Self.key) }
    }
}

/// Preferencias de la interfaz que se guardan (flechita del chat y el nombre del globo).
struct InterfacePrefs: Codable, Equatable {
    /// `true` = la fila del modelo (nombre · Local · estado) está visible, como en el VESPER anterior.
    var modelRowOpen: Bool = true
    /// Vacío muestra «Vos».
    var userName: String = ""

    var chatName: String {
        let clean = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Vos" : String(clean.prefix(24))
    }

    static let key = "vesper.nueva.interface.v1"

    static func load(_ defaults: UserDefaults) -> InterfacePrefs {
        guard let data = defaults.data(forKey: key), let p = try? JSONDecoder().decode(InterfacePrefs.self, from: data) else { return InterfacePrefs() }
        return p
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

extension InterfacePrefs {
    private enum CodingKeys: String, CodingKey { case modelRowOpen, userName }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modelRowOpen = try c.decodeIfPresent(Bool.self, forKey: .modelRowOpen) ?? true
        userName = try c.decodeIfPresent(String.self, forKey: .userName) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(modelRowOpen, forKey: .modelRowOpen)
        try c.encode(userName, forKey: .userName)
    }
}
