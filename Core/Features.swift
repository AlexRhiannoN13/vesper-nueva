import Foundation

/// Lo que existe de verdad en la app. Cada paso del plan suma un caso acá y aparece solo en el inicio y en el menú.
/// Regla: nada decorativo. Si una función no existe todavía, no tiene mosaico ni entrada de menú.
enum Feature: String, CaseIterable, Codable {
    case chat
    case images
    case agents
    case memory
    case models
    /// 0.14: modelos de afuera y lo que cuestan.
    case providers
    case costs
    /// 0.19: proyectos con sus archivos, sus decisiones, sus charlas y sus tareas.
    case studio
    /// 0.17: encargos por etapas que dirige Claude.
    case tasks
    case settings
    // La voz no tiene mosaico propio.

    var title: String {
        switch self {
        case .chat: return "VESPER Chat"
        case .images: return "Imágenes"
        case .agents: return "Agentes"
        case .models: return "Modelos"
        case .settings: return "Configuración"
        case .memory: return "Memoria"
        case .providers: return "Proveedores"
        case .costs: return "Gastos"
        case .tasks: return "Tareas"
        case .studio: return "Studio"
        }
    }

    var subtitle: String {
        switch self {
        case .chat: return "Charlá con VESPER. El chat corre entero en tu iPhone."
        case .images: return "Creá imágenes y videos. Si algo cuesta, lo ves antes de crear."
        case .agents: return "Especialistas que la app ejecuta. El modelo solo dice el resultado."
        case .models: return "Importá un GGUF desde Archivos y elegí cuál usar."
        case .settings: return "Contexto, largo de respuesta, temperatura y el iPhone."
        case .memory: return "Lo que vos guardás. Aparece en la charla si viene al caso, y se ve de dónde salió."
        case .providers: return "Modelos de afuera, con tu clave. Apagados hasta que los prendas: VESPER sigue siendo la misma y sigue andando sin internet."
        case .tasks: return "Encargos largos por etapas: se ven trabajar, se pausan y se retoman."
        case .studio: return "Proyectos separados: cada uno con sus archivos, lo decidido, sus charlas y sus tareas."
        case .costs: return "Cuánto llevás gastado, qué saldo queda y los topes que no se pasan."
        }
    }

    var symbol: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .images: return "photo.on.rectangle.angled"
        case .agents: return "person.2.fill"
        case .models: return "cpu"
        case .settings: return "gearshape"
        case .memory: return "books.vertical.fill"
        case .providers: return "network"
        case .costs: return "dollarsign.circle"
        case .tasks: return "checklist"
        case .studio: return "folder.badge.gearshape"
        }
    }

    var accentHex: UInt32 {
        switch self {
        case .chat: return 0x9E8CFF
        case .images: return 0xF0A35E
        case .agents: return 0xE2B15A
        case .models: return 0x22D3EE
        case .settings: return 0xB4B4C3
        case .memory: return 0x7DCEA0
        case .providers: return 0x8FB8FF
        case .costs: return 0x9AD27A
        case .tasks: return 0xC8A2F0
        case .studio: return 0x6FD3C7
        }
    }

    var onHome: Bool { self == .chat || self == .images || self == .agents || self == .settings || self == .memory }
    /// Tiene entrada en el menú ☰ de arriba a la derecha.
    var inMenu: Bool { self == .tasks || self == .agents || self == .models || self == .providers || self == .costs || self == .settings || self == .studio }

    static var homeFeatures: [Feature] { allCases.filter(\.onHome) }
    /// Orden del menú: las secciones y, al final (separado), «Editar interfaz».
    static var menuFeatures: [Feature] { allCases.filter(\.inMenu) }
}
