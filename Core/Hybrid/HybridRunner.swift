import Foundation

/// Un intento listo: a quién, con qué texto y con cuánto apartado como máximo.
struct HybridAttempt: Sendable {
    var provider: ProviderConfig
    var model: ModelInfo
    var prompt: RemotePrompt
    var sent: SentReceipt
    var effort: Effort?
    var quote: SpendQuote
    var tools: [NativeTool.Offer] = []
}

struct WebSource: Codable, Equatable, Sendable { var title: String; var url: String }

/// Cómo salió una consulta afuera.
struct HybridReply: Equatable, Sendable {
    enum End: String, Sendable { case stop, length, refusal, cancelled, cut }
    var text: String
    var end: End
    var provider: String
    var providerName: String
    var model: String
    var modelName: String
    var use: TokenUse
    var cost: Money
    var state: SpendEntry.State
    var sent: SentReceipt
    var firstMs: Int?
    var totalMs: Int
    /// Por qué se cortó.
    var failure: ProviderFailure? = nil
    /// Los que se probaron antes y no contestaron.
    var missed: [String] = []
    /// Las páginas que citó.
    var sources: [WebSource] = []

    var tokensPerSecond: Double {
        guard let firstMs, totalMs > firstMs, use.output > 0 else { return 0 }
        return Double(use.output) * 1000 / Double(totalMs - firstMs)
    }
}

/// Hace la consulta: aparta la plata, manda, escucha, anota lo real y, si uno falla antes de escribir, sigue con el próximo.
/// No sabe nada de pantallas ni de llama.cpp: se puede llevar entero a otro proyecto.
final class HybridRunner: @unchecked Sendable {
    enum Outcome: Sendable {
        case reply(HybridReply)
        /// Nadie contestó. `text` explica por qué; la charla no perdió nada.
        case nobody(String, [ProviderFailure])
    }

    let ledger: SpendLedger
    private let client: ProviderClient
    private let patience: TimeInterval
    private let lock = NSLock()
    /// Hasta cuándo no conviene volver a probar cada proveedor.
    private var resting: [String: Date] = [:]

    init(ledger: SpendLedger, client: ProviderClient = ProviderClient(), patience: TimeInterval = ProviderClient.patience) {
        self.ledger = ledger
        self.client = client
        self.patience = patience
    }

    func isResting(_ provider: String, now: Date = Date()) -> Bool { lock.withLock { resting[provider].map { $0 > now } ?? false } }
    /// La persona cambió la clave, el saldo o tocó «Verificar»: se vuelve a probar.
    func wake(_ provider: String) { lock.withLock { resting[provider] = nil } }
    private func rest(_ provider: String, _ failure: ProviderFailure) {
        guard failure.cooldown > 0 else { return }
        lock.withLock { resting[provider] = Date().addingTimeInterval(failure.cooldown) }
    }

    /// - Parameters:
    ///   - key: la clave de un proveedor, leída recién en el momento de usarla.
    ///   - cancelled: la persona tocó Detener.
    ///   - onText: todo lo escrito hasta ahora.
    func run(_ attempts: [HybridAttempt], settings: HybridSettings, thread: String?, message: String?, task: String? = nil, agent: String? = nil, key: @Sendable (ProviderConfig) -> String?,
             cancelled: @Sendable () -> Bool, onStart: @Sendable (HybridAttempt) async -> Void, onTool: @Sendable (String) async -> Void = { _ in }, onText: @Sendable (String) async -> Void) async -> Outcome {
        var missed: [String] = []
        var failures: [ProviderFailure] = []
        /// Lo que ya pudieron cobrar los que no contestaron. Todo junto tiene que entrar en el tope por consulta.
        var spent = Money.zero
        for attempt in attempts {
            if cancelled() || Task.isCancelled { return .nobody("Detuviste la respuesta antes de mandarla.", failures) }
            let name = attempt.provider.name
            let secret = key(attempt.provider)
            if attempt.provider.needsKey, secret == nil { missed.append("Falta la clave de \(name)."); continue }
            if spent > .zero, let cap = [attempt.provider.budget.perRequest, settings.budget.perRequest].compactMap({ $0 }).min(), spent + attempt.quote.ceiling > cap {
                missed.append("No seguí con \(name) para no pasar tu tope por consulta.")
                continue
            }
            let call: HTTPCall
            do { call = try ProviderWire.chatCall(attempt.provider, model: attempt.model, prompt: attempt.prompt, maxOutput: attempt.quote.maxOutput, effort: attempt.effort, tools: attempt.tools, uses: attempt.quote.uses, ceiling: attempt.quote.ceiling) }
            catch { missed.append((error as? VesperError)?.message ?? "No pude armar el pedido para \(name)."); continue }
            // Nada sale sin su lugar apartado en el libro.
            let ticket: Int64
            switch ledger.reserve(attempt.provider, model: attempt.model.id, ceiling: attempt.quote.ceiling, settings: settings, thread: thread, message: message, task: task, agent: agent) {
            case .success(let id): ticket = id
            case .failure(let block): missed.append(block.message); continue
            }
            await onStart(attempt)
            var reply = await one(attempt, call: call, auth: secret.map { ProviderWire.auth(attempt.provider.kind, key: $0) } ?? [:], ticket: ticket, cancelled: cancelled, onTool: onTool, onText: onText)
            reply.failure = reply.failure?.hiding(secret)
            if let failure = reply.failure {
                rest(attempt.provider.id, failure)
                failures.append(failure)
                // Sin una letra escrita se puede seguir con otro. Con algo ya escrito no: se pagaría dos veces por lo mismo.
                if reply.text.isEmpty, reply.end != .cancelled {
                    missed.append(failure.message)
                    spent += reply.cost
                    // Contestó y no escribió nada, o no quiso: otro cobraría por lo mismo. Sigue el iPhone.
                    if failure.reason == .empty { break }
                    continue
                }
            }
            reply.missed = missed
            return .reply(reply)
        }
        return .nobody(missed.isEmpty ? "No hay un modelo de afuera disponible." : missed.joined(separator: " "), failures)
    }

    private func one(_ attempt: HybridAttempt, call: HTTPCall, auth: [String: String], ticket: Int64, cancelled: @Sendable () -> Bool, onTool: @Sendable (String) async -> Void, onText: @Sendable (String) async -> Void) async -> HybridReply {
        let started = Date()
        func elapsed() -> Int { Int(Date().timeIntervalSince(started) * 1000) }
        let kind = attempt.provider.kind, name = attempt.provider.name
        var reader = StreamReader(kind: kind, name: name)
        var raw = "", first: Int?, end: HybridReply.End?, failure: ProviderFailure?
        var status = 0, wait: String?, sources: [WebSource] = []
        // Hay servicios que escriben miles de palabras por segundo: la pantalla no necesita más de unas 25 por segundo.
        var shown = Date.distantPast

        func take(_ event: StreamEvent) async {
            switch event {
            case .text(let more):
                if first == nil { first = elapsed() }
                raw += more
                if Date().timeIntervalSince(shown) > 0.04 {
                    shown = Date()
                    await onText(ReplySanitizer.parse(raw, streaming: true).visible)
                }
            case .finished(let why): if end == nil { end = HybridReply.End(rawValue: why) ?? .stop }
            case .failed(let why): failure = why
            case .tool(let what): await onTool(what)
            case .source(let title, let url): if sources.count < 40, !sources.contains(where: { $0.url == url }) { sources.append(WebSource(title: title, url: url)) }
            case .thinking, .usage: break
            }
        }

        do {
            listening: for try await part in client.stream(call, auth: auth, patience: patience) {
                if cancelled() { break }
                switch part {
                case .head(let code, let after): status = code; wait = after
                case .body(let data): failure = .from(status: status, retryAfter: wait, body: data, name: name, kind: kind)
                case .line(let line):
                    for event in reader.read(line) { await take(event) }
                    if failure != nil { break listening }
                }
            }
            if cancelled() || Task.isCancelled { end = .cancelled } else if failure == nil { await take(reader.closed()) }
        } catch {
            if cancelled() || Task.isCancelled { end = .cancelled }
            // Si ya había terminado de contestar, un corte al final no cambia nada.
            else if !reader.ended { failure = .network((error as? URLError)?.code ?? .networkConnectionLost, name: name) }
        }

        let visible = ReplySanitizer.parse(raw, streaming: false).visible
        if failure == nil, end != .cancelled, visible.isEmpty {
            failure = ProviderFailure(reason: .empty, charge: .unknown, message: end == .refusal ? "\(name) no quiso contestar eso." : end == .length ? "\(name) usó todo el largo pensando y no llegó a escribir." : "\(name) no devolvió texto.", code: "vacia")
        }
        if failure != nil { end = .cut }
        let total = elapsed()
        let (cost, state) = Self.bill(attempt, use: reader.use, heard: reader.heardUse, failure: failure, silent: raw.isEmpty && !reader.heardUse)
        ledger.settle(ticket, state: state, cost: cost, use: reader.use, firstMs: first, totalMs: total)
        return HybridReply(text: visible, end: end ?? .stop, provider: attempt.provider.id, providerName: name, model: attempt.model.id, modelName: attempt.model.name, use: reader.use, cost: cost, state: state,
                           sent: attempt.sent, firstMs: first, totalMs: total, failure: failure, sources: sources)
    }

    /// Lo que se cobra por usar herramientas, aparte de los tokens.
    private static func aside(_ attempt: HybridAttempt, _ use: TokenUse) -> Money {
        attempt.tools.reduce(.zero) { $0 + Money(nano: $1.each.nano * Int64(use.used[$1.tool] ?? 0)) }
    }

    /// Cuánto se anota. La regla: lo que informó el proveedor; si no, lo que dan sus números; si tampoco, el máximo apartado.
    static func bill(_ attempt: HybridAttempt, use: TokenUse, heard: Bool, failure: ProviderFailure?, silent: Bool) -> (Money, SpendEntry.State) {
        if let reported = use.reported { return (reported, .reported) }
        if silent, failure?.charge == ProviderFailure.Charge.none { return (.zero, .void) }
        if !attempt.provider.billing.chargesMoney { return (.zero, .counted) }
        guard heard, let price = attempt.provider.prices[attempt.model.id] ?? attempt.model.price else { return (attempt.quote.ceiling, .ceiling) }
        if use.complete {
            var counted = use
            // Gemini 4 cobra por guardar en su caché y no dice cuánto guardó.
            if attempt.provider.kind == .gemini, price.cacheWrite != nil { counted.cacheWrite += counted.input; counted.input = 0 }
            return (price.cost(counted) + aside(attempt, use), .counted)
        }
        // Se cortó: la entrada se sabe, la salida no. Se cuenta la respuesta entera.
        var most = use
        most.output = max(use.output, attempt.quote.maxOutput)
        let worst = price.worst(input: 0, output: most.output) + price.cost(TokenUse(input: most.input, cached: most.cached, cacheWrite: most.cacheWrite))
        return (min(worst, attempt.quote.ceiling), .ceiling)
    }
}
