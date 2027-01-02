import XCTest
@testable import VesperNuevaCore

/// Lo que encontró la revisión antes de entregar: gasto sin freno y datos que podían salir sin permiso.
final class HybridGuardTests: XCTestCase {
    func testFactoryAddresses() {
        let known: [ProviderKind: String] = [.anthropic: "api.anthropic.com", .openai: "api.openai.com", .cerebras: "api.cerebras.ai", .xai: "api.grok.com", .gemini: "generativelanguage.googleapis.com",
                                             .groq: "api.groq.com", .openrouter: "openrouter.ai"]
        for kind in ProviderKind.allCases where kind != .custom {
            let p = ProviderConfig(kind: kind)
            XCTAssertEqual(p.host, known[kind], kind.title)
            XCTAssertTrue(p.address.hasPrefix("https://"))
            XCTAssertFalse(p.enabled)
        }
    }

    func testNothingStartsAsFree() throws {
        for kind in ProviderKind.allCases { XCTAssertTrue(ProviderConfig(kind: kind).billing.chargesMoney, kind.title) }
        let odd = try JSONDecoder().decode(ProviderConfig.self, from: Data(#"{"id":"x","kind":"custom","billing":"raro"}"#.utf8))
        XCTAssertTrue(odd.billing.chargesMoney, "si no se entiende cómo cobra, se cuenta")
    }

    func testAnErrorNeverRepeatsTheKey() {
        let key = "casa-1234-gato", body = Data(#"{"error":{"message":"invalid token casa-1234-gato"}}"#.utf8)
        let raw = ProviderFailure.from(status: 400, retryAfter: nil, body: body, name: "Mío", kind: .custom)
        XCTAssertTrue(raw.message.contains("casa-1234"))
        XCTAssertFalse(raw.hiding(key).message.contains("1234"))
        let part = ProviderFailure.from(status: 400, retryAfter: nil, body: Data(#"{"error":{"message":"bad key …1234-gato"}}"#.utf8), name: "Mío", kind: .custom)
        XCTAssertFalse(part.hiding(key).message.contains("gato"))
        let other = ProviderFailure.from(status: 400, retryAfter: nil, body: Data(#"{"error":{"message":"context too long"}}"#.utf8), name: "Mío", kind: .custom)
        XCTAssertTrue(other.hiding(key).message.contains("context too long"))
        XCTAssertEqual(other.hiding(nil), other)
        XCTAssertTrue(other.hiding("abc").message.contains("context too long"))
    }

    func testCorrectingAPriceKeepsTheSurcharges() {
        let base = Price(input: .usd(4), output: .usd(20), cached: .usd(0.4), cacheWrite: .usd(5), longFrom: 200_000, longInput: .usd(8), longOutput: .usd(30), request: .usd(0.001))
        let same = base.corrected(input: .usd(4), output: .usd(20))
        XCTAssertEqual(same.cacheWrite, .usd(5))
        XCTAssertEqual(same.worst(input: 300_000, output: 100), base.worst(input: 300_000, output: 100))
        let twice = base.corrected(input: .usd(8), output: .usd(20))
        XCTAssertEqual(twice.cacheWrite, .usd(10))
        XCTAssertEqual(twice.longInput, .usd(16))
        XCTAssertEqual(twice.longOutput, .usd(30))
        XCTAssertEqual(twice.request, .usd(0.001))
        XCTAssertEqual(twice.source, .person)
    }

    func testOpenRouterCannotPassTheQuotedPrice() throws {
        let model = ModelInfo(id: "casa/modelo", name: "m", price: Price(input: .usd(2), output: .usd(10)))
        let call = try ProviderWire.chatCall(ProviderConfig(kind: .openrouter), model: model, prompt: RemotePrompt(system: "s", turns: [PromptMessage(role: .user, content: "Hola")]), maxOutput: 500, effort: nil)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(call.body)) as? [String: Any]), rules = try XCTUnwrap(body["provider"] as? [String: Any])
        XCTAssertEqual(rules["data_collection"] as? String, "deny")
        XCTAssertEqual((rules["max_price"] as? [String: Double])?["completion"], 10)
    }

    private func thread(file: Bool = false, agenda: Bool = false) -> ChatThread {
        var first = ChatMessage(role: .user, text: "Mirá")
        if file { first.files = [ChatFile(name: "a.pdf", pages: 1, text: "TEXTO DEL ARCHIVO", keptChars: 17, totalChars: 17)] }
        var second = ChatMessage(role: .assistant, text: "MÉDICO EL MARTES")
        if agenda { second.stays = true }
        var thread = ChatThread()
        thread.messages = [first, second, ChatMessage(role: .user, text: "¿Y ahora?")]
        return thread
    }

    func testTheAgendaNeverTravels() throws {
        let t = thread(agenda: true)
        for files in [true, false] {
            let sent = RemoteContext.history(t, through: t.messages[2].id, files: files).map(\.content).joined()
            XCTAssertFalse(sent.contains("MÉDICO"))
            XCTAssertTrue(sent.contains("quedó en el iPhone"))
        }
        // El modelo del iPhone la sigue leyendo, y la marca se guarda.
        XCTAssertTrue(t.promptHistory.contains { $0.content.contains("MÉDICO") })
        let back = try JSONDecoder().decode(ChatMessage.self, from: try JSONEncoder().encode(t.messages[1]))
        XCTAssertEqual(back.stays, true)
    }

    func testASummaryWithAFileOrTheAgendaStays() throws {
        func summarized(_ t: ChatThread) -> ChatThread { var t = t; t.summary = ThreadSummary(text: "- Algo.", throughID: t.messages[1].id, messages: 2); return t }
        XCTAssertTrue(RemoteContext.summaryMayTravel(summarized(thread()), files: false))
        XCTAssertFalse(RemoteContext.summaryMayTravel(summarized(thread(file: true)), files: false))
        XCTAssertTrue(RemoteContext.summaryMayTravel(summarized(thread(file: true)), files: true))
        XCTAssertFalse(RemoteContext.summaryMayTravel(summarized(thread(agenda: true)), files: true))
        var source = RemoteContext.Source(history: [PromptMessage(role: .user, content: "¿Y ahora?")], today: "Hoy.")
        source.summaryBlocked = true
        let sent = try RemoteContext.build(source, share: SharePolicy(), maxTokens: 4000).sent
        XCTAssertFalse(sent.summary)
        XCTAssertTrue(sent.line.contains("se quedó") || sent.line.contains("Se quedó"))
    }

    // MARK: «Otro modelo» y los que piensan sin freno

    private func remote(_ address: String) -> RemoteSettings { var r = RemoteSettings(); r.enabled = true; r.address = address; r.model = "m"; return r }
    private func draft(_ r: RemoteSettings) throws -> RemoteDraft { try RemoteAsk.draft(question: "¿Cómo sigo?", before: [], settings: r) }

    func testTheOtherModelObeysTheSameCaps() throws {
        let book = try SpendLedger(path: ":memory:")
        XCTAssertFalse(remote("http://192.168.0.10:8080").charges, "en tu red no cobra nadie")
        var r = remote("https://otra.ejemplo.com/api")
        XCTAssertTrue(r.charges)
        guard case .failure(let unknown) = r.attempt(try draft(r), settings: HybridSettings(), ledger: book) else { return XCTFail("sin precio no sale") }
        XCTAssertEqual(unknown.reason, .noPrice)
        r.priceIn = .usd(2)
        r.priceOut = .usd(10)
        guard case .success(let ok) = r.attempt(try draft(r), settings: HybridSettings(), ledger: book) else { return XCTFail("entra en el tope") }
        XCTAssertEqual(ok.quote.maxOutput, 1500)
        XCTAssertGreaterThan(ok.quote.ceiling, .usd(0.015))
        XCTAssertEqual(try ok.provider.base().absoluteString + "/chat/completions", try RemoteAsk.endpoint(r.address).absoluteString, "va al mismo lugar que siempre")
        let call = try ProviderWire.chatCall(ok.provider, model: ok.model, prompt: ok.prompt, maxOutput: ok.quote.maxOutput, effort: nil)
        XCTAssertEqual(call.url, try RemoteAsk.endpoint(r.address))
        var none = HybridSettings()
        none.budget.daily = .zero
        guard case .failure(let day) = r.attempt(try draft(r), settings: none, ledger: book) else { return XCTFail("el tope del día lo frena") }
        XCTAssertEqual(day.reason, .daily)
        none = HybridSettings()
        none.budget.monthly = nil
        guard case .failure = r.attempt(try draft(r), settings: none, ledger: book) else { return XCTFail("sin tope mensual no se usa algo que cobra después") }
        r.free = true
        XCTAssertFalse(r.charges)
        // Lo guardado por versiones anteriores se abre igual.
        let old = try JSONDecoder().decode(RemoteSettings.self, from: Data(#"{"enabled":true,"address":"https://otra.ejemplo.com","model":"m","history":2}"#.utf8))
        XCTAssertTrue(old.charges)
    }

    func testThinkingWithoutACeilingNeedsPermission() {
        func grok(_ id: String) -> ModelInfo { ModelTable.complete(ModelInfo(id: id, name: id), kind: .xai) }
        let calm = grok("grok-4.3"), open = grok("grok-4.7")
        XCTAssertFalse(calm.capsThinking)
        XCTAssertEqual(ThinkingRule.choose(calm, wanted: .low, loose: false), .send(Effort.none, lowered: true))
        XCTAssertEqual(ThinkingRule.choose(calm, wanted: Effort.none, loose: false), .send(Effort.none, lowered: false))
        XCTAssertEqual(ThinkingRule.choose(open, wanted: .low, loose: false), .refuse)
        XCTAssertEqual(ThinkingRule.choose(open, wanted: .low, loose: true), .send(.low, lowered: false))
        let capped = ModelInfo(id: "x", name: "x", thinks: true)
        XCTAssertEqual(ThinkingRule.choose(capped, wanted: .high, loose: false), .send(.high, lowered: false))
        XCTAssertFalse(ProviderConfig(kind: .xai).loose)
    }

    func testWhatOpenRouterTellsAboutTheKey() throws {
        let limit = try XCTUnwrap(KeyLimit.parse(Data(#"{"data":{"limit":20,"limit_remaining":12.5,"usage":7.5,"usage_monthly":3.25}}"#.utf8)))
        XCTAssertEqual(limit.remaining, .usd(12.5))
        XCTAssertTrue(limit.line.contains("12,50"))
        XCTAssertTrue(try XCTUnwrap(KeyLimit.parse(Data(#"{"data":{"limit":null,"limit_remaining":null,"usage_monthly":1}}"#.utf8))).line.contains("no tiene un límite"))
        XCTAssertNil(KeyLimit.parse(Data("{}".utf8)))
        XCTAssertNil(ProviderWire.keyCall(ProviderConfig(kind: .openai)))
        XCTAssertEqual(ProviderWire.keyCall(ProviderConfig(kind: .openrouter))?.url.absoluteString, "https://openrouter.ai/api/v1/key")
    }

    // MARK: Modelos sin precio, nombres escritos a mano y uso sin saldo anotado

    func testANameWrittenByHandFindsTheRealModel() {
        XCTAssertEqual(ModelTable.known("GPT-Sol 6.2", kind: .openai), "gpt-6.2-sol", "es lo que escribió Alex")
        XCTAssertEqual(ModelTable.known("gpt 6.3 Astra", kind: .openai), "gpt-6.3-astra")
        XCTAssertEqual(ModelTable.known("Claude Opus 5.6", kind: .anthropic), "claude-opus-5-6")
        XCTAssertEqual(ModelTable.known("Qwen 3.8 27B", kind: .cerebras), "qwen-3.8-27b")
        XCTAssertNil(ModelTable.known("gpt-2.6-sol", kind: .openai), "los números van en orden")
        XCTAssertNil(ModelTable.known("gpt 6.2", kind: .openai), "a medias no alcanza")
        XCTAssertNil(ModelTable.known("", kind: .openai))
        XCTAssertNil(ModelNames.match("a-b", in: ["b-a", "a.b"]), "con dos parecidos no adivina")
        XCTAssertEqual(ModelNames.match("b-a", in: ["b-a", "a.b"]), "b-a", "el exacto manda")
        let model = ModelInfo(id: "gpt-6.2-sol", name: "gpt-6.2-sol")
        XCTAssertTrue(ModelNames.contains("sol 6.2", model))
        XCTAssertTrue(ModelNames.contains("", model))
        XCTAssertFalse(ModelNames.contains("astra", model))
    }

    func testAnUnknownPriceIsCountedHighAndStillCapped() {
        let openai = ProviderConfig(kind: .openai), odd = ModelTable.complete(ModelInfo(id: "gpt-99-nueva", name: "gpt-99-nueva"), kind: .openai)
        XCTAssertNil(odd.price)
        let priced = odd.priced(for: openai)
        XCTAssertEqual(priced.price?.source, .assumed)
        XCTAssertEqual(ModelInfo(id: "gpt-99-pro", name: "x").priced(for: openai).price?.output, .usd(180))
        let prompt = RemotePrompt(system: "", turns: [PromptMessage(role: .user, content: "Hola")])
        guard case .success(let quote) = SpendQuote.make(openai, priced, prompt: prompt, answer: 4096, effort: nil, settings: HybridSettings()) else { return XCTFail("tiene que poder usarse") }
        XCTAssertLessThanOrEqual(quote.ceiling, .usd(0.15), "el tope por consulta sigue valiendo")
        XCTAssertTrue(quote.trimmed)
        // Lo que escribió la persona manda, un servidor propio no se adivina y lo que no cobra no se supone caro.
        var mine = openai
        mine.prices["gpt-99-nueva"] = Price(input: .usd(1), output: .usd(2), source: .person)
        XCTAssertNil(odd.priced(for: mine).price)
        XCTAssertNil(odd.priced(for: ProviderConfig(kind: .custom)).price)
        var free = ProviderConfig(kind: .groq)
        free.billing = .free
        XCTAssertNil(odd.priced(for: free).price)
        for kind in ProviderKind.allCases where kind != .custom { XCTAssertGreaterThan(Price.assumed(for: "x").output, .usd(40), kind.title) }
    }

    func testOldSavedListsTakeTheNewTable() {
        let old = ModelInfo(id: "gpt-5.4", name: "gpt-5.4", price: Price(input: .usd(1), output: .usd(1), source: .table))
        let fresh = ModelTable.complete(old, kind: .openai)
        XCTAssertEqual(fresh.price?.output, .usd(15))
        XCTAssertEqual(fresh.price?.longOutput, .usd(22.5))
        XCTAssertEqual(fresh.least, Effort.none)
        let theirs = ModelInfo(id: "gpt-5.4", name: "gpt-5.4", price: Price(input: .usd(1), output: .usd(1)))
        XCTAssertEqual(ModelTable.complete(theirs, kind: .openai).price?.output, .usd(1), "lo que informa el proveedor manda")
    }

    func testWithoutABalanceOnlyIfThePersonSaysSoAndWithCaps() throws {
        let book = try SpendLedger(path: ":memory:"), s = HybridSettings()
        var p = ProviderConfig(kind: .openai)
        XCTAssertFalse(p.unfunded, "de fábrica hace falta anotar el saldo")
        XCTAssertEqual(book.check(p, ceiling: .usd(0.05), settings: s)?.reason, .noFunds)
        p.unfunded = true
        XCTAssertNil(book.check(p, ceiling: .usd(0.05), settings: s))
        XCTAssertEqual(book.check(p, ceiling: .usd(0.5), settings: s)?.reason, .perRequest)
        var open = s
        open.budget.monthly = nil
        XCTAssertEqual(book.check(p, ceiling: .usd(0.05), settings: open)?.reason, .needsCap)
        p.budget.monthly = .usd(2)
        XCTAssertNil(book.check(p, ceiling: .usd(0.05), settings: open))
        // Si hay un saldo anotado, se respeta aunque la opción esté prendida.
        try book.save(Fund(provider: p.id, amount: .usd(0.01), starts: Date().addingTimeInterval(-60)))
        XCTAssertEqual(book.check(p, ceiling: .usd(0.05), settings: s)?.reason, .notEnough)
        let back = try JSONDecoder().decode(ProviderConfig.self, from: JSONEncoder().encode(p))
        XCTAssertTrue(back.unfunded)
    }
}
