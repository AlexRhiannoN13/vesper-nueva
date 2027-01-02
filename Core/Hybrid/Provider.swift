import Foundation

/// Cómo habla un proveedor por la red.
enum Wire: String, Codable, Sendable {
    /// `/v1/messages` de Anthropic.
    case messages
    /// `/v1/responses` de OpenAI y xAI.
    case responses
    /// `/chat/completions`, el formato que copian casi todos.
    case chat
    /// `streamGenerateContent` de Google.
    case gemini
}

/// Los proveedores que VESPER conoce. Uno nuevo que hable como OpenAI entra como `custom`, sin tocar el código.
enum ProviderKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case anthropic, openai, cerebras, xai, gemini, groq, openrouter, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .cerebras: return "Cerebras"
        case .xai: return "xAI"
        case .gemini: return "Google Gemini"
        case .groq: return "Groq"
        case .openrouter: return "OpenRouter"
        case .custom: return "Propio"
        }
    }

    /// Dirección de fábrica. Se puede cambiar desde la app si el proveedor se muda.
    var address: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .cerebras: return "https://api.cerebras.ai/v1"
        case .xai: return "https://api.grok.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .groq: return "https://api.groq.com/openai/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .custom: return ""
        }
    }

    var wire: Wire {
        switch self {
        case .anthropic: return .messages
        case .openai, .xai: return .responses
        case .gemini: return .gemini
        case .cerebras, .groq, .openrouter, .custom: return .chat
        }
    }

    /// Qué formas de cobro tienen sentido acá.
    var billings: [Billing] {
        switch self {
        case .anthropic, .openai, .cerebras, .xai, .openrouter: return [.prepaid]
        case .gemini: return [.prepaid, .free]
        // Primero la que frena: si la persona no elige nada, no se gasta sin control.
        case .groq: return [.postpaid, .free]
        case .custom: return [.prepaid, .postpaid, .free, .own]
        }
    }

    /// Qué dice cada uno sobre los datos (documentación mirada el 2/1/2027).
    var privacy: String {
        switch self {
        case .anthropic: return "No entrena con lo que mandás por la API. Algunos modelos guardan lo mandado 30 días."
        case .openai: return "No entrena con la API salvo que lo actives. Guarda registros de abuso hasta 30 días. VESPER pide que no guarde la respuesta."
        case .cerebras: return "Dice que no guarda lo que mandás ni lo que contesta."
        case .xai: return "No entrena sin permiso. Guarda los pedidos 30 días. VESPER pide que no guarde la respuesta."
        case .gemini: return "Con el plan pago no usa lo que mandás para mejorar sus productos. Con el plan gratis sí, y lo puede leer una persona."
        case .groq: return "No guarda lo que mandás de fábrica; puede guardar registros de fallas o abuso hasta 30 días."
        case .openrouter: return "Pasa tu mensaje a otra empresa. VESPER le pide usar solo las que no guardan datos para entrenar."
        case .custom: return "Depende de quién maneje ese servidor."
        }
    }

    /// Cómo se sabe el saldo.
    var balance: String {
        switch self {
        case .openrouter: return "Al verificar se ve el límite de esa clave y lo que le queda. El saldo de la cuenta pide una clave de administración, que VESPER no usa: anotalo a mano."
        case .xai: return "El saldo solo se puede pedir con una clave de administración, que VESPER no usa. Anotalo a mano."
        case .groq: return "Cobra después de usar, por mes. Lo gastado se ve en su web."
        case .custom: return "Anotalo a mano si cobra."
        default: return "No ofrece una forma de consultar el saldo con una clave común. Anotalo a mano."
        }
    }
}

/// Con qué se paga un proveedor. Decide qué tiene que haber antes de mandar algo.
enum Billing: String, Codable, Sendable, CaseIterable {
    /// Saldo cargado o crédito. Sin saldo anotado, no se manda nada.
    case prepaid
    /// Plan gratis del proveedor: si se pasa, rechaza; no cobra.
    case free
    /// Cobra después. Exige un tope mensual.
    case postpaid
    /// Un servidor propio, sin costo.
    case own

    var title: String {
        switch self {
        case .prepaid: return "Saldo o crédito"
        case .free: return "Plan gratis"
        case .postpaid: return "Cobra después"
        case .own: return "Sin costo"
        }
    }
    var chargesMoney: Bool { self == .prepaid || self == .postpaid }
}

/// Qué puede recibir un proveedor, además de la pregunta. Cada uno tiene la suya.
struct SharePolicy: Codable, Equatable, Sendable {
    /// Cuántos mensajes anteriores de esta charla.
    var history = 6
    /// El resumen de lo más viejo de esta charla.
    var summary = true
    /// Fichas de la memoria que vengan al caso.
    var memory = false
    /// Pedazos de otras charlas que vengan al caso.
    var pastChats = false
    /// «Indicaciones privadas».
    var notes = false
    /// Texto de los archivos adjuntos.
    var files = false
    /// Las fotos que adjuntes. Hace falta un modelo que las mire.
    var photos = false
    /// El PDF entero, con gráficos y tablas, en vez de solo su texto.
    var originals = false

    static let historyChoices = [0, 2, 4, 6, 10, 16, 24]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        history = min(40, max(0, (try? c.decodeIfPresent(Int.self, forKey: .history)) ?? nil ?? 6))
        summary = (try? c.decodeIfPresent(Bool.self, forKey: .summary)) ?? nil ?? true
        memory = (try? c.decodeIfPresent(Bool.self, forKey: .memory)) ?? nil ?? false
        pastChats = (try? c.decodeIfPresent(Bool.self, forKey: .pastChats)) ?? nil ?? false
        notes = (try? c.decodeIfPresent(Bool.self, forKey: .notes)) ?? nil ?? false
        files = (try? c.decodeIfPresent(Bool.self, forKey: .files)) ?? nil ?? false
        photos = (try? c.decodeIfPresent(Bool.self, forKey: .photos)) ?? nil ?? false
        originals = (try? c.decodeIfPresent(Bool.self, forKey: .originals)) ?? nil ?? false
    }
}

/// Topes de gasto. `nil` = sin ese tope.
struct Budget: Codable, Equatable, Sendable {
    var perRequest: Money? = nil
    var daily: Money? = nil
    var monthly: Money? = nil
}

/// Un proveedor tal como lo dejó la persona. La clave no está acá: vive en el Llavero.
struct ProviderConfig: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: ProviderKind
    var name: String
    var address: String
    /// Se puede usar.
    var enabled = false
    /// VESPER lo puede elegir sola en Automático y en Híbrido.
    var automatic = false
    /// 1 primero, 5 último.
    var priority = 3
    var billing: Billing
    var share = SharePolicy()
    var budget = Budget()
    /// Si hay favoritos, Automático elige solo entre ellos.
    var favorites: [String] = []
    /// Precios que escribió la persona.
    var prices: [String: Price] = [:]
    /// La persona aceptó, para este proveedor, consultas que pueden costar más que el tope.
    var loose = false
    /// La persona aceptó usarlo sin anotar el saldo: lo frenan solo los topes.
    var unfunded = false
    /// Herramientas del proveedor prendidas en cada modelo.
    var tools: [String: [NativeTool]] = [:]
    /// Cuánto piensa cada modelo, si se eligió uno distinto del general.
    var efforts: [String: Effort] = [:]

    init(kind: ProviderKind, id: String? = nil, name: String? = nil, address: String? = nil) {
        self.id = id ?? (kind == .custom ? "propio-" + UUID().uuidString.prefix(8).lowercased() : kind.rawValue)
        self.kind = kind
        self.name = name ?? kind.title
        self.address = address ?? kind.address
        billing = kind.billings[0]
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(ProviderKind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? kind.title
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? kind.address
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil ?? false
        automatic = (try? c.decodeIfPresent(Bool.self, forKey: .automatic)) ?? nil ?? false
        priority = min(5, max(1, (try? c.decodeIfPresent(Int.self, forKey: .priority)) ?? nil ?? 3))
        let saved = (try? c.decodeIfPresent(Billing.self, forKey: .billing)) ?? nil
        let allowed = kind.billings
        billing = saved.flatMap { allowed.contains($0) ? $0 : nil } ?? allowed[0]
        share = (try? c.decodeIfPresent(SharePolicy.self, forKey: .share)) ?? nil ?? SharePolicy()
        budget = (try? c.decodeIfPresent(Budget.self, forKey: .budget)) ?? nil ?? Budget()
        favorites = (try? c.decodeIfPresent([String].self, forKey: .favorites)) ?? nil ?? []
        loose = (try? c.decodeIfPresent(Bool.self, forKey: .loose)) ?? nil ?? false
        unfunded = (try? c.decodeIfPresent(Bool.self, forKey: .unfunded)) ?? nil ?? false
        tools = (try? c.decodeIfPresent([String: [NativeTool]].self, forKey: .tools)) ?? nil ?? [:]
        efforts = (try? c.decodeIfPresent([String: Effort].self, forKey: .efforts)) ?? nil ?? [:]
        prices = (try? c.decodeIfPresent([String: Price].self, forKey: .prices)) ?? nil ?? [:]
    }

    /// La base validada: https afuera de casa, sin usuario ni parámetros. Es la misma regla de «Otro modelo».
    func base() throws -> URL {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("/") { text.removeLast() }
        // `endpoint` comprueba todo y devuelve la dirección del chat: de ahí se vuelve a la base.
        // Sin camino («http://192.168.0.10:8080») se supone /v1; con camino, va tal como se escribió.
        let path = text.components(separatedBy: "://").last.map { $0.contains("/") } ?? false
        let chat = try RemoteAsk.endpoint(path && !text.hasSuffix("/chat/completions") ? text + "/chat/completions" : text)
        let raw = chat.absoluteString
        guard let url = URL(string: String(raw.dropLast("/chat/completions".count))) else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        return url
    }

    var host: String { (try? base())?.host ?? "" }
    var isLocal: Bool { RemoteAsk.isLocal(host) }

    /// A qué lugar pertenece la clave. Si cambia la dirección, la clave anterior no viaja al lugar nuevo.
    var keyPlace: String? {
        guard let url = try? base(), let host = url.host else { return nil }
        return "\(id)|\(url.scheme ?? "")://\(host.lowercased()):\(url.port ?? 0)"
    }
    var needsKey: Bool { kind != .custom }
}

struct ModelRef: Codable, Hashable, Sendable {
    var provider: String
    var model: String
}

/// Quién contesta.
enum BrainMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case local, manual, automatic, hybrid
    static let offered = BrainMode.allCases
    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: return "Local"
        case .manual: return "Manual"
        case .automatic: return "Automático"
        case .hybrid: return "Híbrido"
        }
    }
    var symbol: String {
        switch self {
        case .local: return "iphone"
        case .manual: return "hand.point.up.left"
        case .automatic: return "wand.and.stars"
        case .hybrid: return "arrow.triangle.branch"
        }
    }
    var detail: String {
        switch self {
        case .local: return "Todo en el iPhone. No sale nada."
        case .manual: return "Contesta siempre el modelo que elijas."
        case .automatic: return "Lo simple y lo personal, en el iPhone. Lo difícil, al proveedor autorizado que mejor convenga."
        case .hybrid: return "Como Automático, pero antes de mandar algo el iPhone resume la charla, así viaja menos y cuesta menos."
        }
    }
}

enum RoutePreference: String, Codable, CaseIterable, Sendable {
    case saving, balanced, quality
    var title: String { self == .saving ? "Ahorro" : self == .balanced ? "Equilibrio" : "Calidad" }
}

/// Todo lo que la persona eligió sobre modelos de afuera. Sin claves.
struct HybridSettings: Codable, Equatable, Sendable {
    /// Llave general. Apagada de fábrica: no sale nada.
    var online = false
    var mode = BrainMode.local
    /// El modelo de afuera elegido en Manual.
    var picked: ModelRef? = nil
    var providers: [ProviderConfig] = ProviderKind.allCases.filter { $0 != .custom }.map { ProviderConfig(kind: $0) }
    /// Topes de todos los proveedores juntos.
    var budget = Budget(perRequest: .usd(0.15), daily: .usd(1), monthly: .usd(10))
    /// Avisar al llegar a esta parte de un tope.
    var alertAt = 0.8
    /// Si el de afuera falla, contesta el del iPhone.
    var fallbackLocal = true
    var preference = RoutePreference.balanced
    /// Largo máximo de la respuesta, sin contar lo que piensa.
    var maxAnswer = 2048
    /// Cuánto de la charla puede viajar, en tokens aproximados.
    var maxContext = 6000
    /// Cuánto se le pide que piense a un modelo de afuera. Lo que piensa se cobra.
    var effort = Effort.low
    /// ElevenLabs solo hace voz: tiene su clave, su saldo y sus topes, pero no aparece entre los que contestan.
    var eleven = HybridSettings.elevenLabs
    /// Su saldo son letras, no plata: se lee solo de la cuenta. Acá manda un tope por mes, bajo de fábrica.
    static var elevenLabs: ProviderConfig {
        var out = ProviderConfig(kind: .custom, id: "elevenlabs", name: "ElevenLabs", address: "https://api.elevenlabs.io/v1")
        out.unfunded = true
        out.budget.monthly = .usd(5)
        return out
    }
    /// Leer con una voz de afuera también cuando contesta el iPhone. Apagado: en Local no sale nada.
    var voiceInLocal = false

    static let key = "vesper.nueva.hybrid.v1"
    static let answerChoices = [512, 1024, 2048, 4096, 8192]
    static let contextChoices = [2000, 4000, 6000, 12000, 24000]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HybridSettings()
        online = (try? c.decodeIfPresent(Bool.self, forKey: .online)) ?? nil ?? false
        mode = (try? c.decodeIfPresent(BrainMode.self, forKey: .mode)) ?? nil ?? .local
        picked = (try? c.decodeIfPresent(ModelRef.self, forKey: .picked)) ?? nil
        // Uno que no se entienda no arrastra a los demás.
        let saved = ((try? c.decodeIfPresent([Loose<ProviderConfig>].self, forKey: .providers)) ?? nil ?? []).compactMap(\.value)
        var seen = Set<String>()
        providers = saved.filter { seen.insert($0.id).inserted }
        for known in d.providers where !seen.contains(known.id) { providers.append(known) }
        budget = (try? c.decodeIfPresent(Budget.self, forKey: .budget)) ?? nil ?? d.budget
        alertAt = min(1, max(0.1, (try? c.decodeIfPresent(Double.self, forKey: .alertAt)) ?? nil ?? 0.8))
        fallbackLocal = (try? c.decodeIfPresent(Bool.self, forKey: .fallbackLocal)) ?? nil ?? true
        preference = (try? c.decodeIfPresent(RoutePreference.self, forKey: .preference)) ?? nil ?? .balanced
        maxAnswer = min(8192, max(256, (try? c.decodeIfPresent(Int.self, forKey: .maxAnswer)) ?? nil ?? d.maxAnswer))
        effort = (try? c.decodeIfPresent(Effort.self, forKey: .effort)) ?? nil ?? .low
        if let saved = (try? c.decodeIfPresent(ProviderConfig.self, forKey: .eleven)) ?? nil, saved.id == d.eleven.id { eleven = saved }
        voiceInLocal = (try? c.decodeIfPresent(Bool.self, forKey: .voiceInLocal)) ?? nil ?? false
        maxContext = min(64000, max(1000, (try? c.decodeIfPresent(Int.self, forKey: .maxContext)) ?? nil ?? d.maxContext))
    }

    private struct Loose<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    static func load(_ defaults: UserDefaults) -> HybridSettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(HybridSettings.self, from: $0) } ?? HybridSettings()
    }
    func save(_ defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    func provider(_ id: String) -> ProviderConfig? { providers.first { $0.id == id } ?? (id == eleven.id ? eleven : nil) }

    /// Con quién se paga una voz.
    func payer(_ service: VoiceService) -> ProviderConfig? {
        switch service {
        case .elevenlabs: return eleven
        case .xai: return providers.first { $0.kind == .xai }
        case .gemini: return providers.first { $0.kind == .gemini }
        }
    }

    /// Un proveedor propio se saca de la lista; uno conocido vuelve a como viene de fábrica, apagado.
    mutating func remove(_ id: String) {
        guard let index = providers.firstIndex(where: { $0.id == id }) else { return }
        if providers[index].kind == .custom { providers.remove(at: index) } else { providers[index] = ProviderConfig(kind: providers[index].kind) }
        if picked?.provider == id { picked = nil; if mode == .manual { mode = .local } }
    }
}
