import XCTest
@testable import VesperNuevaCore

final class NativeToolTests: XCTestCase {
    private func body(_ call: HTTPCall) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(call.body)) as? [String: Any]) }
    private func m(_ role: PromptMessage.Role, _ text: String) -> PromptMessage { PromptMessage(role: role, content: text) }

    func testToolsTravelInTheShapeOfEachProvider() throws {
        func tools(_ kind: ProviderKind, _ model: String, uses: Int = 3) throws -> [String: Any] {
            try body(ProviderWire.chatCall(ProviderConfig(kind: kind), model: ModelInfo(id: model, name: model), prompt: RemotePrompt(system: "s", turns: [m(.user, "Hola")]), maxOutput: 900, effort: nil,
                                           tools: NativeTool.offers(kind, model), uses: uses, ceiling: .usd(0.1)))
        }
        func types(_ body: [String: Any]) -> [String] { (body["tools"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String } }
        let a = try tools(.anthropic, "claude-opus-5-6")
        XCTAssertEqual(types(a), ["web_search_20250305", "web_fetch_20250910"])
        XCTAssertEqual((a["tools"] as? [[String: Any]])?.compactMap { $0["max_uses"] as? Int }, [2, 1], "entre todas, los usos que se apartaron")
        XCTAssertEqual((try tools(.anthropic, "claude-opus-5-6", uses: 1)["tools"] as? [[String: Any]])?.count, 1)
        let o = try tools(.openai, "gpt-6.2-sol")
        XCTAssertEqual(types(o), ["web_search", "code_interpreter"])
        XCTAssertEqual(o["max_tool_calls"] as? Int, 3)
        XCTAssertEqual(types(try tools(.xai, "grok-4.7")), ["web_search", "x_search", "code_interpreter"])
        XCTAssertEqual((try tools(.gemini, "gemini-4-neon")["tools"] as? [[String: Any]])?.flatMap(\.keys), ["url_context", "code_execution"])
        let r = try tools(.openrouter, "cualquiera/modelo")
        XCTAssertEqual(types(r), ["openrouter:web_search", "openrouter:web_fetch"])
        XCTAssertNotNil(r["stop_server_tools_when"])
        // Sin usos permitidos no se ofrece nada.
        for kind in [ProviderKind.anthropic, .openai, .gemini] { XCTAssertNil(try tools(kind, kind == .anthropic ? "claude-opus-5-6" : kind == .openai ? "gpt-6.2-sol" : "gemini-4-neon", uses: 0)["tools"]) }
    }

    func testToolsComeOffAndTheOnesWithoutALimitNeedPermission() {
        var x = ProviderConfig(kind: .xai)
        XCTAssertTrue(NativeTool.active(x, "grok-4.7").isEmpty)
        x.tools["grok-4.7"] = [.search]
        XCTAssertTrue(NativeTool.active(x, "grok-4.7").isEmpty, "xAI no deja limitarlas: hace falta el permiso de la ficha")
        x.loose = true
        XCTAssertEqual(NativeTool.active(x, "grok-4.7").map(\.tool), [.search])
        XCTAssertTrue(NativeTool.active(x, "grok-4.6").isEmpty, "se prende en cada modelo")
        XCTAssertTrue(NativeTool.offers(.groq, "groq/compound").isEmpty)
    }

    func testTheCapDecidesHowManyUses() throws {
        var s = HybridSettings()
        let p = ProviderConfig(kind: .anthropic), prompt = RemotePrompt(system: "s", turns: [m(.user, "Hola")])
        let model = ModelInfo(id: "claude-opus-5-6", name: "Opus", price: Price(input: .usd(4), output: .usd(20), cached: .usd(0.2), cacheWrite: .usd(5)), efforts: [.low, .medium, .high], thinks: true)
        let tools = NativeTool.offers(.anthropic, model.id)
        func quote(_ cap: Double?) throws -> SpendQuote { s.budget.perRequest = cap.map { .usd($0) }; return try SpendQuote.make(p, model, prompt: prompt, answer: 1000, effort: .low, settings: s, tools: tools).get() }
        XCTAssertEqual(try quote(nil).uses, 4)
        // 4 búsquedas releen 0+12+24+36+48 mil tokens: 120 mil a US$ 5 el millón, más 4 centavos.
        XCTAssertGreaterThan(try quote(nil).ceiling, .usd(0.64))
        let tight = try quote(0.15)
        XCTAssertEqual(tight.uses, 1)
        XCTAssertLessThanOrEqual(tight.ceiling, .usd(0.15))
        let none = try quote(0.05)
        XCTAssertEqual(none.uses, 0)
        XCTAssertTrue(none.toolless)
    }

    func testPhotosAndPDFsGoBeforeTheTextOfTheLastQuestion() throws {
        let photo = RemoteMedia(kind: .jpeg, base64: "QUJD", ceiling: 1600), paper = RemoteMedia(kind: .pdf, base64: "REVG", name: "plano.pdf", ceiling: 5000)
        let prompt = RemotePrompt(system: "s", turns: [m(.user, "Antes"), m(.assistant, "Sí"), m(.user, "¿Qué es?")], media: [photo, paper])
        func last(_ kind: ProviderKind, _ key: String = "messages") throws -> [String: Any] {
            try XCTUnwrap((body(ProviderWire.chatCall(ProviderConfig(kind: kind), model: ModelInfo(id: "m", name: "m"), prompt: prompt, maxOutput: 9, effort: nil))[key] as? [[String: Any]])?.last)
        }
        let a = try XCTUnwrap(last(.anthropic)["content"] as? [[String: Any]])
        XCTAssertEqual(a.map { $0["type"] as? String }, ["image", "document", "text"])
        XCTAssertEqual((a[1]["source"] as? [String: String])?["media_type"], "application/pdf")
        let o = try XCTUnwrap(last(.openai, "input")["content"] as? [[String: Any]])
        XCTAssertEqual(o.map { $0["type"] as? String }, ["input_image", "input_file", "input_text"])
        XCTAssertEqual(o[0]["image_url"] as? String, "data:image/jpeg;base64,QUJD")
        XCTAssertEqual(o[1]["filename"] as? String, "plano.pdf")
        XCTAssertEqual((try last(.gemini, "contents")["parts"] as? [[String: Any]])?.count, 3)
        XCTAssertGreaterThan(prompt.ceilingTokens, 6600)
    }

    func testTheCacheMarksOnlyWhatRepeats() throws {
        var prompt = RemotePrompt(system: "Sos VESPER.", turns: [m(.user, "Uno"), m(.assistant, "Dos"), m(.user, "Tres")])
        func call() throws -> [String: Any] { try body(ProviderWire.chatCall(ProviderConfig(kind: .anthropic), model: ModelInfo(id: "claude-opus-5-6", name: "m"), prompt: prompt, maxOutput: 9, effort: nil)) }
        XCTAssertFalse(String(data: try JSONSerialization.data(withJSONObject: call()), encoding: .utf8)!.contains("cache_control"))
        prompt.cache = true
        let b = try call(), turns = try XCTUnwrap(b["messages"] as? [[String: Any]])
        XCTAssertNotNil((b["system"] as? [[String: Any]])?.first?["cache_control"])
        XCTAssertNotNil((turns[1]["content"] as? [[String: Any]])?.first?["cache_control"])
        XCTAssertEqual(turns[2]["content"] as? String, "Tres", "la pregunta de ahora no se guarda")
        XCTAssertNil(b["cache_control"])
    }

    /// Mientras la charla crece, el comienzo queda igual varias vueltas: sin eso la caché no sirve de nada.
    func testTheWindowMovesInSteps() {
        let most = 12
        var starts: [Int] = []
        for count in stride(from: 2, through: 60, by: 2) {
            let start = RemoteContext.steadyStart(Array(repeating: 10, count: count), most: most, room: 10_000)
            XCTAssertLessThanOrEqual(count - start, most)
            if count > most { XCTAssertGreaterThanOrEqual(count - start, most / 2) }
            starts.append(start)
        }
        XCTAssertEqual(starts, starts.sorted())
        XCTAssertLessThanOrEqual(Set(starts).count, 9)
        XCTAssertEqual(RemoteContext.steadyStart([50, 50, 50, 50], most: 12, room: 100), 4)
        XCTAssertEqual(RemoteContext.steadyStart([5, 5], most: 0, room: 100), 2)
    }

    func testMediaNeedsItsOwnPermission() throws {
        var source = RemoteContext.Source(history: [m(.user, "¿Qué es?")], today: "Hoy es sábado.")
        source.media = [RemoteMedia(kind: .jpeg, base64: "QQ==", ceiling: 1600)]
        var share = SharePolicy()
        XCTAssertThrowsError(try RemoteContext.build(source, share: share, maxTokens: 6000))
        share.photos = true
        let (prompt, sent) = try RemoteContext.build(source, share: share, maxTokens: 6000)
        XCTAssertEqual(prompt.media.count, 1)
        XCTAssertTrue(sent.line.contains("1 foto"))
        source.media = [RemoteMedia(kind: .pdf, base64: "QQ==", ceiling: 5000)]
        source.files = 1
        share.files = true
        XCTAssertThrowsError(try RemoteContext.build(source, share: share, maxTokens: 6000), "el texto sí, el PDF entero no")
        share.originals = true
        XCTAssertTrue(try RemoteContext.build(source, share: share, maxTokens: 6000).sent.line.contains("1 archivo entero"))
        // Lo guardado por una versión anterior se sigue leyendo, con todo apagado.
        let old = try JSONDecoder().decode(SharePolicy.self, from: Data(#"{"history":4,"files":true}"#.utf8))
        XCTAssertFalse(old.photos || old.originals)
    }

    func testAWholePDFReplacesItsTextOnlyInTheLastQuestion() {
        func file(_ name: String) -> ChatFile { ChatFile(name: "plano.pdf", pages: 2, text: "TEXTO-\(name)", keptChars: 7, totalChars: 7, original: name) }
        var thread = ChatThread()
        thread.messages = [ChatMessage(role: .user, text: "Antes", files: [file("a")]), ChatMessage(role: .assistant, text: "Sí"), ChatMessage(role: .user, text: "Ahora", files: [file("b")])]
        let read = RemoteContext.history(thread, through: thread.messages[2].id, files: true, whole: ["a", "b"]).map(\.content)
        XCTAssertTrue(read[0].contains("TEXTO-a"))
        XCTAssertFalse(read[2].contains("TEXTO-b"))
        XCTAssertTrue(read[2].contains("plano.pdf"))
    }

    func testForecast() throws {
        let day: TimeInterval = 86_400, now = Date(timeIntervalSince1970: 1_800_000_000)
        func slot(left: Double, lived: Double, rest: Double?) -> FundSlot {
            FundSlot(fund: Fund(provider: "anthropic", kind: .monthly, amount: .usd(100)), from: now.addingTimeInterval(-lived * day), until: rest.map { now.addingTimeInterval($0 * day) }, left: .usd(left))
        }
        let calm = try XCTUnwrap(Forecast.make(slot(left: 80, lived: 10, rest: 20), now: now))
        XCTAssertEqual(calm.perDay, .usd(2))
        XCTAssertEqual(calm.byRenewal, .usd(60))
        XCTAssertNil(calm.runsOut)
        XCTAssertEqual(calm.even, .usd(4))
        let fast = try XCTUnwrap(Forecast.make(slot(left: 20, lived: 10, rest: 20), now: now))
        XCTAssertEqual(try XCTUnwrap(fast.runsOut).timeIntervalSince(now) / day, 2.5, accuracy: 0.01)
        // Una consulta en la primera hora no es un ritmo.
        XCTAssertEqual(Forecast.make(slot(left: 99, lived: 0.04, rest: 30), now: now)?.perDay, .usd(1))
        XCTAssertNil(Forecast.make(slot(left: 50, lived: 30, rest: nil), now: now)?.byRenewal)
        XCTAssertTrue(Forecast.make(slot(left: 100, lived: 2, rest: 28), now: now)!.line(of: .usd(100)) { _ in "" }.hasPrefix("Sin gastos"))
    }

    func testProfilesNeverRaiseACapOnTheirOwn() {
        var s = HybridSettings()
        s.budget = Budget(perRequest: .usd(0.15), daily: .usd(1), monthly: .usd(10))
        XCTAssertEqual(PowerProfile.full.raisesCap(s), .usd(0.80))
        PowerProfile.full.apply(&s, raisingCap: false)
        XCTAssertEqual(s.budget, Budget(perRequest: .usd(0.15), daily: .usd(1), monthly: .usd(10)))
        XCTAssertEqual(PowerProfile.current(s), .full)
        PowerProfile.full.apply(&s, raisingCap: true)
        XCTAssertEqual(s.budget.perRequest, .usd(0.80))
        XCTAssertEqual(s.budget.monthly, .usd(10))
        // Volver al económico no toca un tope más alto: lo puso la persona.
        PowerProfile.saving.apply(&s, raisingCap: true)
        XCTAssertEqual(s.budget.perRequest, .usd(0.80))
        s.maxAnswer = 512
        XCTAssertNil(PowerProfile.current(s))
    }
}
