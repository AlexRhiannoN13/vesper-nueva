import Foundation

/// Una herramienta que ejecuta el proveedor en sus servidores. Se prende por modelo y viene apagada.
/// Formas, precios y topes mirados en la documentación de cada uno el 2/1/2027.
enum NativeTool: String, Codable, CaseIterable, Sendable, Identifiable {
    case search, pages, code, social
    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Buscar en la web"
        case .pages: return "Leer enlaces"
        case .code: return "Hacer cuentas con código"
        case .social: return "Buscar en X"
        }
    }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .pages: return "link"
        case .code: return "function"
        case .social: return "bubble.left.and.text.bubble.right"
        }
    }

    struct Offer: Equatable, Sendable {
        var tool: NativeTool
        /// Lo que se cobra aparte de los tokens, por uso.
        var each: Money
        /// Cuánto se aparta por uso en tokens de entrada, porque lo que trae también se cobra.
        var tokens: Int
        var detail: String
        /// El proveedor deja fijar cuántas veces la usa. Si no, el costo no tiene techo y hace falta el permiso de la ficha.
        var capped: Bool
    }

    /// Lo que se puede prender en un modelo. Lo que no está acá no se ofrece, y `missing` dice por qué.
    static func offers(_ kind: ProviderKind, _ model: String) -> [Offer] {
        let low = model.lowercased()
        switch kind {
        case .anthropic:
            guard low.hasPrefix("claude-") else { return [] }
            return [Offer(tool: .search, each: .usd(0.01), tokens: 12_000, detail: "US$ 0,01 por búsqueda, más los tokens de lo que trae. Con fuentes.", capped: true),
                    Offer(tool: .pages, each: .zero, tokens: 12_000, detail: "Abre los enlaces que estén en la charla. No se cobra aparte: entran sus tokens.", capped: true)]
        case .openai:
            guard low.hasPrefix("gpt-5") || low.hasPrefix("gpt-6") || low.hasPrefix("chat-latest") else { return [] }
            return [Offer(tool: .search, each: .usd(0.01), tokens: 12_000, detail: "US$ 0,01 por búsqueda, más los tokens de lo que trae. Con fuentes.", capped: true),
                    Offer(tool: .code, each: .usd(0.03), tokens: 2_000, detail: "US$ 0,03 por sesión. Corre en los servidores de OpenAI.", capped: true)]
        case .xai:
            guard low.hasPrefix("grok-4") else { return [] }
            return [Offer(tool: .search, each: .usd(0.005), tokens: 12_000, detail: "US$ 0,005 por búsqueda, más tokens. xAI no deja limitar cuántas hace.", capped: false),
                    Offer(tool: .social, each: .usd(0.05), tokens: 12_000, detail: "US$ 0,005 por publicación y 0,01 por perfil que lea. xAI no deja limitar cuántas.", capped: false),
                    Offer(tool: .code, each: .usd(0.005), tokens: 2_000, detail: "US$ 0,005 por uso. Corre en los servidores de xAI.", capped: false)]
        case .gemini:
            guard low.hasPrefix("gemini-") else { return [] }
            return [Offer(tool: .pages, each: .zero, tokens: 12_000, detail: "Abre hasta 20 enlaces de tu mensaje. Entran sus tokens, y Google no deja limitarlos.", capped: false),
                    Offer(tool: .code, each: .zero, tokens: 2_000, detail: "Corre en los servidores de Google. No se cobra aparte.", capped: false)]
        case .openrouter:
            return [Offer(tool: .search, each: .usd(0.007), tokens: 8_000, detail: "US$ 0,007 por búsqueda, más tokens. OpenRouter corta al llegar al máximo apartado.", capped: true),
                    Offer(tool: .pages, each: .zero, tokens: 12_000, detail: "Abre enlaces. No se cobra aparte: entran sus tokens.", capped: true)]
        case .groq, .cerebras, .custom: return []
        }
    }

    /// Lo que el proveedor tiene y VESPER todavía no ofrece.
    static func missing(_ kind: ProviderKind) -> String? {
        switch kind {
        case .anthropic: return "Ejecutar código queda afuera por ahora: Anthropic guarda ese espacio hasta 30 días y no deja poner un tope por consulta."
        case .openai: return "Buscar en archivos queda afuera: hay que subirlos y cobran por guardarlos cada día."
        case .gemini: return "La búsqueda de Google queda afuera por ahora: obliga a mostrar un bloque propio de Google y no deja limitar cuántas hace."
        case .groq: return "Groq tiene búsqueda y código en algunos modelos, pero no publica cuánto cobra por eso. Sin precio no hay tope, así que no se ofrece."
        case .cerebras: return "Cerebras no tiene herramientas propias."
        case .custom: return "Un servidor propio no informa qué herramientas tiene."
        case .xai, .openrouter: return nil
        }
    }

    /// Las prendidas que de verdad se pueden mandar.
    static func active(_ provider: ProviderConfig, _ model: String) -> [Offer] {
        let on = provider.tools[model] ?? []
        return offers(provider.kind, model).filter { on.contains($0.tool) && ($0.capped || provider.loose) }
    }
}

/// Una foto o un PDF que viaja entero.
struct RemoteMedia: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case jpeg, pdf }
    var kind: Kind
    var base64: String
    var name = ""
    /// Cota de tokens. Cada proveedor cuenta distinto: se usa una que los cubre a todos.
    var ceiling: Int

    static func photoCeiling(width: Int, height: Int) -> Int { max(1_600, width * height / 500) }
    static let pageCeiling = 5_000
}

extension ModelInfo {
    /// Puede mirar fotos. `nil`: no se sabe, y entonces no se le mandan.
    func seesPhotos(_ kind: ProviderKind) -> Bool {
        if let sees { return sees }
        let low = id.lowercased()
        switch kind {
        case .anthropic: return low.hasPrefix("claude-")
        case .openai: return ["gpt-4o", "gpt-4.1", "gpt-5", "gpt-6", "chat-latest"].contains { low.hasPrefix($0) }
        case .gemini: return low.hasPrefix("gemini-")
        case .xai: return low.hasPrefix("grok-4") && !low.contains("code")
        case .cerebras: return ["qwen-3.8-27b", "inkling-2-small"].contains(low)
        case .groq, .openrouter, .custom: return false
        }
    }
    /// Lee PDF enteros, con sus gráficos y tablas.
    func readsPDF(_ kind: ProviderKind) -> Bool { [.anthropic, .openai, .gemini].contains(kind) && seesPhotos(kind) }
}
