import Foundation

/// Un modelo de afuera que se podría usar ahora, con todo lo que hace falta para compararlo.
struct RouteCandidate: Equatable, Sendable {
    var provider: ProviderConfig
    var model: ModelInfo
    /// Lo máximo que puede costar esta consulta.
    var ceiling: Money
    /// En cuántos días vence el crédito con el que se pagaría. `nil`: no vence o no hace falta.
    var expiresIn: Int?
    /// Segundos medidos hasta terminar una respuesta mediana. `nil`: todavía no se usó.
    var seconds: Double?
    /// 1 a 5.
    var tier: Int { ModelTier.of(model) }
}

/// Qué tan capaz parece un modelo. No hay una medida común entre proveedores: se usa su precio de salida, que es lo único que todos publican.
/// Los favoritos de la persona pesan más que esto.
enum ModelTier {
    static func of(_ model: ModelInfo) -> Int {
        guard let price = model.price else { return 1 }
        switch price.output.usd {
        case ..<0.4: return 1
        case ..<2: return 2
        case ..<8: return 3
        case ..<18: return 4
        default: return 5
        }
    }
}

/// Lo que se sabe del iPhone en este momento.
struct RouteState: Equatable, Sendable {
    /// Hay un modelo importado para contestar acá.
    var hasLocal = true
    /// Con esto la app tendría que esforzar un iPhone que ya está caliente o sin batería.
    var strained = false
    var connected = true
    /// El pedido no entra en el contexto del modelo del iPhone.
    var tooLongForLocal = false
    /// La respuesta necesita recuerdos.
    var needsMemory = false
    /// El pedido trae archivos o fotos.
    var hasFiles = false
}

enum RouteDecision: Equatable, Sendable {
    case local(String)
    /// En orden de preferencia. Si el primero falla antes de escribir, sigue el próximo.
    case remote([RouteCandidate], String)
    case blocked(String)
}

enum Router {
    /// Un crédito que vence en menos de esto se usa también para lo intermedio.
    static let soon = 10

    /// - Parameters:
    ///   - candidates: los que ya pasaron el control de gasto.
    ///   - refused: por qué no pasó ninguno, si no pasó ninguno.
    static func choose(_ task: TaskGauge, settings: HybridSettings, state: RouteState, candidates: [RouteCandidate], refused: String? = nil) -> RouteDecision {
        func stay(_ why: String) -> RouteDecision { state.hasLocal ? .local(why) : .blocked("Esto lo tendría que contestar el iPhone (\(why)) y no hay un modelo importado.") }
        guard settings.mode != .local else { return stay("modo Local") }
        guard settings.online else { return stay("los modelos de afuera están apagados") }
        if task.secret { return stay("hay algo que parece una clave") }
        guard state.connected else { return stay("sin conexión") }

        if settings.mode == .manual {
            guard let first = candidates.first else {
                let why = refused ?? "No hay un modelo de afuera elegido."
                return settings.fallbackLocal && state.hasLocal ? .local(why) : .blocked(why)
            }
            return .remote([first], "lo elegiste vos")
        }

        // Lo que no puede viajar se queda, salvo que a ese proveedor se lo hayan permitido.
        var usable = candidates
        if state.hasFiles { usable = usable.filter(\.provider.share.files) }
        if state.needsMemory || task.personal { usable = usable.filter(\.provider.share.memory) }
        guard !usable.isEmpty else {
            if candidates.isEmpty { return stay(refused ?? "ningún proveedor autorizado disponible") }
            return stay(state.hasFiles ? "trae archivos y no autorizaste mandarlos" : "es personal y no autorizaste mandar recuerdos")
        }

        let expiring = usable.contains { ($0.expiresIn ?? .max) <= soon }
        var level = task.level
        var why = task.why
        if state.tooLongForLocal { level = .hard; why = "no entra en el modelo del iPhone" }
        let goes: Bool
        if !state.hasLocal { goes = true } else {
            switch level {
            case .hard: goes = true
            case .medium: goes = settings.preference == .quality || (settings.preference == .balanced && (expiring || state.strained))
            case .simple: goes = false
            }
        }
        guard goes else { return stay("\(level.title): \(why)") }
        if level == .medium, expiring { why += ", y hay crédito por vencer" }

        let wanted = needed(level, settings.preference)
        return .remote(ranked(usable, wanted: wanted), "\(level.title): \(why)")
    }

    static func needed(_ level: TaskGauge.Level, _ preference: RoutePreference) -> Int {
        let base = level == .hard ? 4 : level == .medium ? 3 : 2
        return min(5, max(1, base + (preference == .quality ? 1 : preference == .saving ? -1 : 0)))
    }

    /// 1. Que alcance. 2. El crédito que vence antes. 3. La prioridad que puso la persona. 4. Lo más barato. 5. Lo más rápido.
    static func ranked(_ list: [RouteCandidate], wanted: Int) -> [RouteCandidate] {
        // Dentro de cada proveedor, los favoritos dejan afuera al resto.
        let chosen = list.filter { $0.provider.favorites.isEmpty || $0.provider.favorites.contains($0.model.id) }
        func urgency(_ c: RouteCandidate) -> Int { guard let days = c.expiresIn else { return 3 }; return days <= soon ? 0 : days <= 35 ? 1 : 2 }
        func short(_ c: RouteCandidate) -> Int { max(0, wanted - c.tier) }
        let sorted = chosen.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if short(x) != short(y) { return short(x) < short(y) }
            if urgency(x) != urgency(y) { return urgency(x) < urgency(y) }
            if urgency(x) < 2, x.expiresIn != y.expiresIn { return (x.expiresIn ?? .max) < (y.expiresIn ?? .max) }
            if x.provider.priority != y.provider.priority { return x.provider.priority < y.provider.priority }
            if x.ceiling != y.ceiling { return x.ceiling < y.ceiling }
            if x.seconds != y.seconds { return (x.seconds ?? .infinity) < (y.seconds ?? .infinity) }
            return a.offset < b.offset
        }.map(\.element)
        // El suplente es de otro proveedor: si uno se cayó, su otro modelo tampoco anda.
        var seen = Set<String>()
        return Array(sorted.filter { seen.insert($0.provider.id).inserted }.prefix(3))
    }
}

/// Cuánto se aparta y qué largo se pide, para que entre en el tope por consulta.
struct SpendQuote: Equatable, Sendable {
    var maxOutput: Int
    var ceiling: Money
    /// Se pidió menos de lo configurado para no pasar el tope.
    var trimmed = false
    /// Cuántas veces puede usar las herramientas del proveedor.
    var uses = 0
    /// Había herramientas prendidas y no entraban en el tope.
    var toolless = false

    /// Lugar para pensar, aparte de la respuesta. Cuanto más se le pide, más necesita: si no alcanza, no llega a contestar.
    static func thinkingRoom(_ effort: Effort?) -> Int {
        switch effort {
        case Effort.none?: return 0
        case nil, .minimal, .low: return 4096
        case .medium: return 8192
        case .high: return 16_384
        case .xhigh: return 32_768
        case .max: return 48_000
        }
    }
    /// Cuando el proveedor no frena lo que el modelo piensa, se aparta esto. Es una estimación: no es una garantía.
    static let looseThinking = 24_000
    static let least = 400
    /// Cuántas veces se dejan usar en una consulta, si entra en el tope.
    static let mostUses = 4

    static func make(_ provider: ProviderConfig, _ model: ModelInfo, prompt: RemotePrompt, answer: Int, effort: Effort?, settings: HybridSettings, tools: [NativeTool.Offer] = []) -> Result<SpendQuote, SpendBlock> {
        let thinks = (model.thinks ?? false) && effort != Effort.none
        var most = answer + (thinks ? thinkingRoom(effort) : 0)
        if let limit = model.maxOutput { most = min(most, limit) }
        let input = prompt.ceilingTokens
        if let context = model.context { most = min(most, max(least, context - prompt.roughTokens - 200)) }
        guard provider.billing.chargesMoney else { return .success(SpendQuote(maxOutput: most, ceiling: .zero, uses: tools.isEmpty ? 0 : mostUses)) }
        guard let price = provider.prices[model.id] ?? model.price else {
            return .failure(SpendBlock(reason: .noPrice, message: "No sé cuánto cobra \(provider.name) por \(model.name). Escribí el precio en Proveedores para usarlo" + (provider.kind == .custom ? ", o elegí «Sin costo» en su ficha si es tuyo y no cobra." : ".")))
        }
        let loose = thinks && !model.capsThinking ? looseThinking : 0
        var uses = tools.isEmpty ? 0 : mostUses
        let page = tools.map(\.tokens).max() ?? 0, each = tools.map(\.each).max() ?? .zero
        // Con herramientas el proveedor vuelve a leer todo en cada paso, con lo que trajo la anterior: se cuenta la suma.
        func ceiling(_ out: Int) -> Money {
            price.worst(input: (0...uses).reduce(0) { $0 + input + $1 * page }, output: out + loose) + Money(nano: each.nano * Int64(uses))
        }
        let caps = [provider.budget.perRequest, settings.budget.perRequest].compactMap { $0 }
        if let cap = caps.min() { while uses > 0, ceiling(min(most, thinks ? 1500 : least)) > cap { uses -= 1 } }
        var quote = SpendQuote(maxOutput: most, ceiling: ceiling(most), uses: uses, toolless: !tools.isEmpty && uses == 0)
        guard let cap = caps.min(), quote.ceiling > cap else { return .success(quote) }
        // Se acorta la respuesta hasta que entre. Con pensamiento, abajo de cierto largo no llega a contestar.
        let floor = thinks ? 1500 : least
        var low = floor, high = most
        guard ceiling(floor) <= cap, floor <= most else {
            return .failure(SpendBlock(reason: .perRequest, message: "Con \(model.name) esta consulta podría costar \(ceiling(min(floor, most)).text) o más, y tu tope por consulta es \(cap.text)."))
        }
        while low < high {
            let middle = (low + high + 1) / 2
            if ceiling(middle) <= cap { low = middle } else { high = middle - 1 }
        }
        quote = SpendQuote(maxOutput: low, ceiling: ceiling(low), trimmed: true, uses: uses, toolless: quote.toolless)
        return .success(quote)
    }
}
