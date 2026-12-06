import Foundation

/// Lo que existe de verdad en la app. Cada paso del plan suma un caso acá y aparece solo en el inicio y en el menú.
/// Regla: nada decorativo. Si una función no existe todavía, no tiene mosaico ni entrada de menú.
enum Feature: String, CaseIterable, Codable {
    case chat
    case models
    case settings
    // Paso 2: case voice · Paso 4: case memory · cuando tengan contenido real: controlCenter, notifications.

    var title: String {
        switch self {
        case .chat: return "VESPER Chat"
        case .models: return "Modelos"
        case .settings: return "Configuración"
        }
    }

    var subtitle: String {
        switch self {
        case .chat: return "Charlá con VESPER, entera en tu iPhone y sin internet."
        case .models: return "Importá un GGUF desde Archivos y elegí cuál usar."
        case .settings: return "Contexto, largo de respuesta, temperatura y el iPhone."
        }
    }

    var symbol: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .models: return "cpu"
        case .settings: return "gearshape"
        }
    }

    var accentHex: UInt32 {
        switch self {
        case .chat: return 0x9E8CFF
        case .models: return 0x22D3EE
        case .settings: return 0xB4B4C3
        }
    }

    /// Tiene mosaico en el inicio.
    var onHome: Bool { self == .chat }
    /// Tiene entrada en el menú ☰ de arriba a la derecha.
    var inMenu: Bool { self == .models || self == .settings }

    static var homeFeatures: [Feature] { allCases.filter(\.onHome) }
    /// Orden del menú: las secciones y, al final (separado), «Editar interfaz».
    static var menuFeatures: [Feature] { allCases.filter(\.inMenu) }
}
