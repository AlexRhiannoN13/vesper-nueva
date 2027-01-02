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
}
