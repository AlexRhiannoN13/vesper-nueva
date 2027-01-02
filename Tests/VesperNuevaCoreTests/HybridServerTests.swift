import XCTest
@testable import VesperNuevaCore

/// De punta a punta contra las APIs simuladas (Scripts/apis-simuladas.py): red, lectura en vivo, gasto, topes y suplentes.
/// No sale a internet ni gasta créditos. Corre si VESPER_APIS tiene la dirección: la pone Scripts/probar-logica.sh.
final class HybridServerTests: XCTestCase {
    private static let text = "Hola, soy VESPER. Recibí tu pregunta con ñandú."
    private var root = ""
    private var book: SpendLedger!
    private var settings = HybridSettings()

    override func setUpWithError() throws {
        guard let address = ProcessInfo.processInfo.environment["VESPER_APIS"] else { throw XCTSkip("sin APIs simuladas") }
        root = address
        book = try SpendLedger(path: ":memory:")
        settings = HybridSettings()
        settings.online = true
        settings.mode = .manual
        settings.budget = Budget()
    }

    private static let paths: [ProviderKind: String] = [.anthropic: "v1", .openai: "v1", .cerebras: "v1", .xai: "v1", .gemini: "v1beta", .groq: "openai/v1", .openrouter: "api/v1", .custom: "v1"]
    private func provider(_ kind: ProviderKind, funded: Bool = true) -> ProviderConfig {
        var p = ProviderConfig(kind: kind, id: kind.rawValue, address: "\(root)/\(kind == .custom ? "propio" : kind.rawValue)/\(Self.paths[kind]!)")
        p.enabled = true
        p.billing = kind == .custom ? .own : kind == .groq ? .postpaid : .prepaid
        if kind == .groq { p.budget.monthly = .usd(50) }
        if funded, p.billing == .prepaid { try? book.save(Fund(provider: p.id, amount: .usd(20), starts: Date(timeIntervalSinceNow: -60))) }
        return p
    }
    private let price = Price(input: .usd(4), output: .usd(20), cached: .usd(0.2), cacheWrite: .usd(5))
    private func attempt(_ p: ProviderConfig, _ model: String) -> HybridAttempt {
        let info = ModelInfo(id: model, name: model, price: price), prompt = RemotePrompt(system: "Sos VESPER.", turns: [PromptMessage(role: .user, content: "Hola")])
        guard case .success(let quote) = SpendQuote.make(p, info, prompt: prompt, answer: 1000, effort: nil, settings: settings) else { fatalError("sin precio") }
        return HybridAttempt(provider: p, model: info, prompt: prompt, sent: SentReceipt(), effort: nil, quote: quote)
    }
    private final class Box: @unchecked Sendable { var texts: [String] = []; var started: [String] = []; var stop = false }
    private func run(_ attempts: [HybridAttempt], box: Box = Box(), key: String = "clave-de-prueba", patience: TimeInterval = 5) async -> HybridRunner.Outcome {
        await HybridRunner(ledger: book, patience: patience).run(attempts, settings: settings, thread: "t", message: "m", key: { _ in key }, cancelled: { box.stop },
                                                                onStart: { box.started.append($0.provider.id) }, onText: { box.texts.append($0) })
    }
    private func reply(_ outcome: HybridRunner.Outcome, file: StaticString = #filePath, line: UInt = #line) throws -> HybridReply {
        if case .reply(let r) = outcome { return r }
        if case .nobody(let why, _) = outcome { XCTFail(why, file: file, line: line) }
        throw XCTSkip("sin respuesta")
    }

    /// Lo que se cobra aparte de los tokens se suma, las fuentes llegan, y una dirección rara no pasa.
    func testProviderToolsAreCountedAndCited() async throws {
        for kind in [ProviderKind.anthropic, .openai] {
            let p = provider(kind), box = Box()
            var a = attempt(p, "busca")
            a.tools = NativeTool.offers(kind, kind == .anthropic ? "claude-opus-5-6" : "gpt-6.2-sol").filter { $0.tool == .search }
            XCTAssertEqual(a.tools.count, 1)
            a.quote = try SpendQuote.make(p, a.model, prompt: a.prompt, answer: 1000, effort: nil, settings: settings, tools: a.tools).get()
            XCTAssertEqual(a.quote.uses, SpendQuote.mostUses)
            let plain = attempt(p, "bien")
            let bare = try reply(await run([plain])), r = try reply(await HybridRunner(ledger: book, patience: 5).run([a], settings: settings, thread: "t", message: "m", key: { _ in "clave-de-prueba" }, cancelled: { false }, onStart: { _ in }, onTool: { box.started.append($0) }, onText: { _ in }))
            XCTAssertEqual(r.text, Self.text)
            XCTAssertEqual(r.sources, [WebSource(title: "Una página", url: "https://ejemplo.com/a")], "\(kind)")
            XCTAssertEqual(r.cost, bare.cost + .usd(0.02), "\(kind)")
            XCTAssertLessThanOrEqual(r.cost, a.quote.ceiling)
            XCTAssertEqual(box.started.count, 2)
        }
    }

    func testTheFreeCheckCounts() async throws {
        let p = provider(.anthropic), call = try ProviderWire.countCall(p, model: ModelInfo(id: "claude-opus-5-6", name: "Opus"), prompt: RemotePrompt(system: "s", turns: [PromptMessage(role: .user, content: "Hola")]))
        XCTAssertTrue(call.url.absoluteString.hasSuffix("/messages/count_tokens"))
        let data = try await ProviderClient().fetch(call, auth: ProviderWire.auth(.anthropic, key: "clave-de-prueba"), name: p.name, kind: p.kind)
        XCTAssertGreaterThan(try XCTUnwrap(ProviderWire.counted(data)), 0)
        XCTAssertEqual(book.recent().count, 0)
    }

    func testEveryProviderAnswersAndIsCounted() async throws {
        for kind in ProviderKind.allCases {
            let box = Box(), p = provider(kind), a = attempt(p, "bien")
            let r = try reply(await run([a], box: box))
            XCTAssertEqual(r.text, Self.text, "\(kind)")
            XCTAssertEqual(r.end, .stop, "\(kind)")
            XCTAssertNil(r.failure, "\(kind)")
            XCTAssertFalse(box.texts.joined().contains("SECRETO"), "el pensamiento no se muestra: \(kind)")
            XCTAssertEqual(r.use.output, 300, "\(kind)")
            XCTAssertEqual(r.use.cached, 200, "\(kind)")
            XCTAssertEqual(r.use.input + r.use.cacheWrite, kind == .anthropic || kind == .openai ? 1050 : 1000, "\(kind)")
            switch kind {
            case .xai: XCTAssertEqual(r.cost.nano, 2_889_600); XCTAssertEqual(r.state, .reported)
            case .openrouter: XCTAssertEqual(r.cost, .usd(0.0123)); XCTAssertEqual(r.state, .reported)
            case .custom: XCTAssertEqual(r.cost, .zero)
            case .anthropic, .openai: XCTAssertEqual(r.cost.nano, 10_290_000, "\(kind)"); XCTAssertEqual(r.state, .counted)
            case .gemini: XCTAssertEqual(r.cost.nano, 11_040_000)
            case .cerebras, .groq: XCTAssertEqual(r.cost.nano, 10_040_000, "\(kind)")
            }
            XCTAssertLessThanOrEqual(r.cost, max(a.quote.ceiling, .usd(0.0123)))
            XCTAssertEqual(book.recent().first?.cost, r.cost)
            XCTAssertNotEqual(book.recent().first?.state, .open)
        }
        print("RESULTADO APIs simuladas: \(ProviderKind.allCases.count) proveedores contestaron y se contaron")
    }

    func testAMissingCountChargesTheMost() async throws {
        for kind in ProviderKind.allCases where kind != .custom {
            let a = attempt(provider(kind), "sin-uso")
            let r = try reply(await run([a]))
            XCTAssertEqual(r.text, Self.text, "\(kind)")
            XCTAssertEqual(r.state, .ceiling, "\(kind)")
            XCTAssertEqual(r.cost, a.quote.ceiling, "\(kind)")
        }
    }

    func testACutKeepsTheTextAndNeverCountsZero() async throws {
        for kind in ProviderKind.allCases where kind != .custom {
            for model in ["corta", "error-medio"] {
                let a = attempt(provider(kind), model)
                let r = try reply(await run([a, attempt(provider(.custom), "bien")]))
                XCTAssertEqual(r.text, "Hola, soy VESPER. Recibí", "\(kind) \(model)")
                XCTAssertEqual(r.end, .cut, "\(kind) \(model)")
                XCTAssertEqual(r.provider, kind.rawValue, "con algo escrito no se empieza de nuevo en otro")
                XCTAssertEqual(r.state, .ceiling, "\(kind) \(model)")
                XCTAssertGreaterThan(r.cost, .zero)
                XCTAssertLessThanOrEqual(r.cost, a.quote.ceiling)
            }
        }
    }

    func testRejectionsAreFreeAndTheNextOneAnswers() async throws {
        for (model, reason) in [("limite", ProviderFailure.Reason.rateLimit), ("sin-saldo", .noCredit), ("clave-mala", .badKey), ("caido", .overloaded)] {
            for kind in [ProviderKind.anthropic, .openai, .gemini, .openrouter] {
                let before = book.today().cost, box = Box()
                let r = try reply(await run([attempt(provider(kind), model), attempt(provider(.custom), "bien")], box: box))
                XCTAssertEqual(r.provider, "custom", "\(kind) \(model)")
                XCTAssertEqual(box.started, [kind.rawValue, "custom"])
                XCTAssertEqual(r.missed.count, 1)
                XCTAssertEqual(book.today().cost, before, "un rechazo no se cobra: \(kind) \(model)")
                guard case .nobody(let why, let failures) = await run([attempt(provider(kind), model)]) else { return XCTFail("tenía que fallar") }
                XCTAssertEqual(failures.first?.reason, reason, "\(kind) \(model)")
                XCTAssertFalse(why.contains("sk-"), why)
            }
        }
    }

    func testAnUncertainFailureCountsBothAttempts() async throws {
        let first = attempt(provider(.openai), "puerta"), second = attempt(provider(.cerebras), "bien")
        let r = try reply(await run([first, second]))
        XCTAssertEqual(r.provider, "cerebras")
        XCTAssertEqual(book.today().cost, first.quote.ceiling + r.cost, "el primero pudo haber cobrado")
        // El suplente también respeta el tope: con lo apartado del primero ya no entra.
        settings.budget.daily = book.today().cost + first.quote.ceiling + .usd(0.001)
        guard case .nobody(let why, _) = await run([first, second]) else { return XCTFail("no tenía que pasar el tope") }
        XCTAssertTrue(why.contains("tope de hoy"), why)
        XCTAssertLessThanOrEqual(book.today().cost, settings.budget.daily!)
    }

    func testAnEarlyCutTriesTheNext() async throws {
        let a = attempt(provider(.cerebras), "corta-temprano")
        let r = try reply(await run([a, attempt(provider(.custom), "bien")]))
        XCTAssertEqual(r.provider, "custom")
        XCTAssertEqual(book.today().cost, a.quote.ceiling)
    }

    func testRedirectsAreNotFollowed() async throws {
        guard case .nobody(let why, _) = await run([attempt(provider(.openai), "redirige")]) else { return XCTFail("no tenía que seguir") }
        XCTAssertTrue(why.contains("otra dirección"), why)
    }

    func testSeveralTriesShareTheCapPerQuestion() async throws {
        // «puerta» pudo haber cobrado: el segundo solo sigue si los dos juntos entran en el tope.
        let first = attempt(provider(.anthropic), "puerta"), second = attempt(provider(.openai), "bien"), box = Box()
        var tight = settings
        tight.budget.perRequest = second.quote.ceiling
        let outcome = await HybridRunner(ledger: book, patience: 5).run([first, second], settings: tight, thread: "t", message: "m", key: { _ in "clave-de-prueba" }, cancelled: { false },
                                                                       onStart: { box.started.append($0.provider.id) }, onText: { _ in })
        guard case .nobody(let why, _) = outcome else { return XCTFail("se pasó del tope por consulta") }
        XCTAssertTrue(why.contains("tope por consulta"), why)
        XCTAssertEqual(box.started, ["anthropic"])
        // Contestó vacío: seguro cobró. No se le pregunta a otro.
        let empty = Box()
        guard case .nobody = await run([attempt(provider(.gemini), "vacio"), second], box: empty) else { return XCTFail("no tenía que seguir") }
        XCTAssertEqual(empty.started, ["gemini"])
    }

    func testStoppingWorksAndIsCounted() async throws {
        let box = Box(), a = attempt(provider(.anthropic), "lento"), started = Date()
        _ = Task { try await Task.sleep(nanoseconds: 1_800_000_000); box.stop = true }
        let r = try reply(await run([a], box: box))
        XCTAssertEqual(r.end, .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3.5)
        XCTAssertNotEqual(r.text, Self.text)
        XCTAssertEqual(r.state, .ceiling)
        // Cancelar la tarea corta aunque no llegue nada.
        let waiting = attempt(provider(.openai), "lento"), again = Date()
        let task = Task { await self.run([waiting]) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        _ = await task.value
        XCTAssertLessThan(Date().timeIntervalSince(again), 1.5)
        XCTAssertFalse(book.recent().contains { $0.state == .open })
    }

    func testTheLimitAndAnEmptyAnswerAreTold() async throws {
        for kind in ProviderKind.allCases {
            let long = try reply(await run([attempt(provider(kind), "largo")]))
            XCTAssertEqual(long.end, .length, "\(kind)")
            guard case .nobody(let why, _) = await run([attempt(provider(kind), "vacio")]) else { return XCTFail("\(kind): vacía no es una respuesta") }
            XCTAssertTrue(why.contains("no devolvió"), why)
        }
    }

    func testWithoutAConnectionNothingIsCharged() async throws {
        var p = provider(.openai)
        p.address = "http://127.0.0.1:9/v1"
        guard case .nobody(_, let failures) = await run([attempt(p, "bien")]) else { return XCTFail("") }
        XCTAssertEqual(failures.first?.charge, ProviderFailure.Charge.none)
        XCTAssertEqual(book.today().cost, .zero)
        XCTAssertEqual(book.recent().first?.state, .void)
    }

    func testNoKeyNoBalanceNoCall() async throws {
        let box = Box()
        guard case .nobody(let why, _) = await run([attempt(provider(.openai, funded: false), "bien")], box: box) else { return XCTFail("") }
        XCTAssertTrue(why.contains("Falta anotar el saldo"), why)
        let p = provider(.anthropic)
        guard case .nobody(let missing, _) = await HybridRunner(ledger: book).run([attempt(p, "bien")], settings: settings, thread: nil, message: nil, key: { _ in nil }, cancelled: { false }, onStart: { box.started.append($0.provider.id) }, onText: { _ in }) else { return XCTFail("") }
        XCTAssertTrue(missing.contains("Falta la clave"), missing)
        XCTAssertTrue(box.started.isEmpty)
        XCTAssertTrue(book.recent().isEmpty)
    }

    /// El criterio de Alex: una misma charla pasando de un modelo a otro, con la misma identidad y el mismo contexto.
    func testOneConversationAcrossAllOfThem() async throws {
        var thread = ChatThread()
        thread.messages = [ChatMessage(id: "u0", role: .user, text: "Me voy a Salta el jueves"), ChatMessage(id: "a0", role: .assistant, text: "¡Qué lindo! (contestó el iPhone)")]
        var systems = Set<String>()
        for (n, kind) in ProviderKind.allCases.enumerated() {
            let user = ChatMessage(id: "u\(n + 1)", role: .user, text: "sigamos \(n)")
            thread.messages.append(user)
            let p = provider(kind)
            let (prompt, _) = try RemoteContext.build(.init(history: RemoteContext.history(thread, through: user.id, files: false), today: "Hoy es viernes."), share: { var s = p.share; s.history = 24; return s }(), maxTokens: 6000)
            systems.insert(prompt.system)
            XCTAssertTrue(prompt.turns.first?.content.contains("Salta") ?? false, "\(kind) tiene que ver lo que se habló con los otros")
            XCTAssertEqual(prompt.turns.count, 3 + 2 * n)
            var a = attempt(p, "bien")
            a.prompt = prompt
            let r = try reply(await run([a]))
            thread.messages.append(ChatMessage(id: "a\(n + 1)", role: .assistant, text: r.text, modelName: r.modelName))
        }
        XCTAssertEqual(systems.count, 1, "la misma VESPER para todos")
        // Y el del iPhone ve todo lo que contestaron los de afuera.
        XCTAssertEqual(thread.promptHistory.count, 2 + 2 * ProviderKind.allCases.count)
    }

    func testListsComeThrough() async throws {
        let client = ProviderClient()
        for kind in ProviderKind.allCases {
            let p = provider(kind)
            let data = try await client.fetch(ProviderWire.listCall(p), auth: ProviderWire.auth(kind, key: "clave-de-prueba"), name: p.name, kind: kind)
            let models = try ModelList.parse(kind, data).models
            XCTAssertFalse(models.isEmpty, "\(kind)")
            guard kind != .custom else { continue }
            do {
                _ = try await client.fetch(ProviderWire.listCall(p), auth: ProviderWire.auth(kind, key: "otra"), name: p.name, kind: kind)
                XCTFail("\(kind): una clave mala tiene que fallar")
            } catch let f as ProviderFailure { XCTAssertEqual(f.reason, .badKey, "\(kind)") }
        }
    }
}
