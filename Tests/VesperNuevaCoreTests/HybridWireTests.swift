import XCTest
@testable import VesperNuevaCore

final class HybridWireTests: XCTestCase {
    private func body(_ call: HTTPCall) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(call.body)) as? [String: Any]) }
    private let prompt = RemotePrompt(system: "Sos VESPER.", turns: [PromptMessage(role: .user, content: "Hola"), PromptMessage(role: .assistant, content: "¡Hola!"), PromptMessage(role: .user, content: "¿Qué tal?")])
    private func call(_ kind: ProviderKind, _ model: String = "m", effort: Effort? = .low, address: String? = nil) throws -> HTTPCall {
        try ProviderWire.chatCall(ProviderConfig(kind: kind, address: address), model: ModelInfo(id: model, name: model), prompt: prompt, maxOutput: 900, effort: effort)
    }

    func testEachProviderGetsItsOwnShape() throws {
        let anthropic = try call(.anthropic), a = try body(anthropic)
        XCTAssertEqual(anthropic.url.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(anthropic.headers["anthropic-version"], "2023-06-01")
        XCTAssertEqual(a["system"] as? String, "Sos VESPER.")
        XCTAssertEqual(a["max_tokens"] as? Int, 900)
        XCTAssertEqual((a["messages"] as? [[String: Any]])?.count, 3)
        XCTAssertEqual((a["output_config"] as? [String: String])?["effort"], "low")

        let o = try body(call(.openai))
        XCTAssertEqual(try call(.openai).url.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(o["store"] as? Bool, false)
        XCTAssertEqual(o["max_output_tokens"] as? Int, 900)
        XCTAssertEqual((o["input"] as? [[String: Any]])?.first?["role"] as? String, "developer")
        XCTAssertEqual(try (body(call(.xai))["input"] as? [[String: Any]])?.first?["role"] as? String, "system")

        let gemini = try call(.gemini, "gemini-3.8-flash"), g = try body(gemini)
        XCTAssertEqual(gemini.url.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:streamGenerateContent?alt=sse")
        XCTAssertEqual((g["contents"] as? [[String: Any]])?.map { $0["role"] as? String }, ["user", "model", "user"])
        XCTAssertEqual((g["generationConfig"] as? [String: Any])?["maxOutputTokens"] as? Int, 900)

        let groq = try body(call(.groq))
        XCTAssertEqual(try call(.groq).url.absoluteString, "https://api.groq.com/openai/v1/chat/completions")
        XCTAssertEqual(groq["max_completion_tokens"] as? Int, 900)
        XCTAssertEqual(groq["reasoning_effort"] as? String, "low")
        XCTAssertEqual((groq["stream_options"] as? [String: Bool])?["include_usage"], true)
        XCTAssertEqual(try (body(call(.openrouter))["provider"] as? [String: String])?["data_collection"], "deny")
        let own = try call(.custom, address: "http://192.168.0.10:11434")
        XCTAssertEqual(own.url.absoluteString, "http://192.168.0.10:11434/v1/chat/completions")
        XCTAssertEqual(try body(own)["max_tokens"] as? Int, 900)
        // Ninguno de los modelos actuales acepta temperatura sin peros: no se manda nunca.
        for kind in ProviderKind.allCases { XCTAssertNil(try body(call(kind, address: kind == .custom ? "https://x.com/v1" : nil))["temperature"]) }
    }

    func testTheKeyNeverTravelsInTheAddressNorToAnotherPlace() throws {
        for kind in ProviderKind.allCases where kind != .custom {
            let headers = ProviderWire.auth(kind, key: "secreta")
            XCTAssertEqual(headers.count, 1)
            XCTAssertFalse(try call(kind).url.absoluteString.contains("secreta"))
            XCTAssertTrue(try call(kind).url.scheme == "https")
        }
        var p = ProviderConfig(kind: .openai)
        let before = p.keyPlace
        p.address = "https://otro-lugar.com/v1"
        XCTAssertNotEqual(before, p.keyPlace, "al cambiar la dirección, la clave guardada no sirve")
        p.address = "http://otro-lugar.com/v1"
        XCTAssertThrowsError(try p.base(), "sin cifrar, afuera no")
        for bad in ["https://usuario:clave" + "@api.com/v1", "ftp://api.com", "https://api.com/v1?x=1"] { p.address = bad; XCTAssertThrowsError(try p.base(), bad) }
        for good in ["https://api.com/v1", "https://api.com/v1/", "api.com/v1", "https://api.com/openai/v1"] { p.address = good; XCTAssertNoThrow(try p.base(), good) }
    }

    func testModelNamesCannotEscapeThePath() throws {
        XCTAssertEqual(try call(.gemini, "../../otro?x=1").url.host, "generativelanguage.googleapis.com")
        XCTAssertFalse(try call(.gemini, "a/../../b").url.absoluteString.contains("/../"))
    }

    func testTurnsAlternate() {
        func m(_ r: PromptMessage.Role, _ t: String) -> PromptMessage { PromptMessage(role: r, content: t) }
        let out = RemotePrompt.tidy([m(.assistant, "suelta"), m(.user, "a"), m(.user, "b"), m(.assistant, " "), m(.assistant, "c"), m(.user, "d")])
        XCTAssertEqual(out.map(\.role), [.user, .assistant, .user])
        XCTAssertEqual(out[0].content, "a\n\nb")
        let p = RemotePrompt(system: "ñandú", turns: [m(.user, "😀😀")])
        XCTAssertGreaterThanOrEqual(p.ceilingTokens, "ñandú😀😀".utf8.count)
    }

    func testListsAreReadForWhatTheySay() throws {
        func list(_ kind: ProviderKind, _ text: String) throws -> [ModelInfo] { try ModelList.parse(kind, Data(text.utf8)).models }
        let claude = try XCTUnwrap(list(.anthropic, #"{"data":[{"id":"claude-opus-5-6","display_name":"Claude Opus 5.6","max_input_tokens":1000000,"max_tokens":128000,"capabilities":{"effort":{"supported":true,"low":{"supported":true},"high":{"supported":true}}}}],"has_more":false}"#).first)
        XCTAssertEqual(claude.efforts, [.low, .high])
        XCTAssertEqual(claude.price?.input, .usd(4))
        XCTAssertEqual(claude.price?.source, .table)
        // xAI: centavos por cien millones de tokens.
        let grok = try XCTUnwrap(list(.xai, #"{"models":[{"id":"grok-4.7","output_modalities":["text"],"prompt_text_token_price":20000,"completion_text_token_price":60000,"cached_prompt_text_token_price":5000}]}"#).first)
        XCTAssertEqual(grok.price?.input, .usd(2))
        XCTAssertEqual(grok.price?.output, .usd(6))
        XCTAssertEqual(grok.price?.longFrom, 200_000, "el recargo por largo sale de la tabla si la lista no lo trae")
        XCTAssertFalse(grok.capsThinking)
        let router = try XCTUnwrap(list(.openrouter, #"{"data":[{"id":"a/b","name":"B","pricing":{"prompt":"0.000002","completion":"0.00001","overrides":[{"min_prompt_tokens":200000,"prompt":"0.000004","completion":"0.00002"}]},"reasoning":{"supported_efforts":["none","low"],"mandatory":true}}]}"#).first)
        XCTAssertEqual(router.price?.output, .usd(10))
        XCTAssertEqual(router.price?.longOutput, .usd(20))
        XCTAssertEqual(router.efforts, [.low])
        XCTAssertEqual(try list(.openai, #"{"data":[{"id":"gpt-6-luna"},{"id":"whisper-1"},{"id":"gpt-nuevo"}]}"#).map(\.id), ["gpt-6-luna", "gpt-nuevo"])
        XCTAssertNil(try list(.openai, #"{"data":[{"id":"gpt-nuevo"}]}"#).first?.price, "un modelo nuevo no hereda un precio parecido")
        XCTAssertEqual(try list(.anthropic, #"{"data":[{"id":"claude-opus-4-5-20251101"}]}"#).first?.price?.input, .usd(5))
        XCTAssertNil(try list(.anthropic, #"{"data":[{"id":"claude-opus-5-9"}]}"#).first?.price)
        XCTAssertEqual(try ModelList.parse(.gemini, Data(#"{"models":[],"nextPageToken":"z"}"#.utf8)).next, "z")
        XCTAssertThrowsError(try list(.openai, "<html>"))
    }

    func testErrorsAreExplainedWithoutLeakingTheKey() {
        func fail(_ status: Int, _ body: String, _ kind: ProviderKind = .openai) -> ProviderFailure { .from(status: status, retryAfter: "7", body: Data(body.utf8), name: "X", kind: kind) }
        let key = fail(401, #"{"error":{"message":"Incorrect API key provided: sk-"# + #"proj-abcdefghijklmnop1234"}}"#)
        XCTAssertEqual(key.reason, .badKey)
        XCTAssertFalse(key.message.contains("sk-"))
        XCTAssertFalse(fail(400, #"{"error":{"message":"bad header sk-abcd****wxyz"}}"#).message.contains("sk-"))
        XCTAssertEqual(fail(429, #"{"error":{"type":"rate_limit_error"}}"#).retryAfter, 7)
        XCTAssertEqual(fail(429, #"{"error":{"code":"credit_balance_exhausted","type":"insufficient_quota"}}"#).reason, .noCredit)
        XCTAssertEqual(fail(400, #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API"}}"#, .anthropic).reason, .noCredit)
        XCTAssertEqual(fail(400, #"{"error":{"message":"blocked","code":"blocked_api_access"}}"#, .groq).reason, .spendLimit)
        XCTAssertEqual(fail(400, #"{"error":{"code":400,"message":"API key not valid","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#, .gemini).reason, .badKey)
        XCTAssertEqual(fail(503, "").charge, .none)
        XCTAssertEqual(fail(502, "<html>").charge, .unknown, "una puerta de enlace caída pudo dejar el pedido andando")
        XCTAssertFalse(fail(400, "<html>mal</html>").message.contains("<"))
    }

    func testSettingsSurviveGarbageAndNewFields() throws {
        let fresh = HybridSettings()
        XCTAssertFalse(fresh.online)
        XCTAssertEqual(fresh.mode, .local)
        XCTAssertEqual(fresh.providers.count, 7)
        XCTAssertTrue(fresh.providers.allSatisfy { !$0.enabled && !$0.automatic && !$0.share.memory && !$0.share.notes && !$0.share.files })
        let odd = #"{"online":true,"mode":"telepatia","futuro":1,"providers":[{"id":"openai","kind":"openai","enabled":true,"priority":99},{"id":"x","kind":"marciano"},{"id":"openai","kind":"openai"}]}"#
        let read = try JSONDecoder().decode(HybridSettings.self, from: Data(odd.utf8))
        XCTAssertEqual(read.mode, .local)
        XCTAssertEqual(read.providers.count, 7)
        XCTAssertEqual(read.provider("openai")?.priority, 5)
        XCTAssertEqual(try JSONDecoder().decode(HybridSettings.self, from: JSONEncoder().encode(read)), read)
        var s = read
        s.providers.append(ProviderConfig(kind: .custom, name: "Mi PC", address: "http://192.168.0.5:1234"))
        let own = try XCTUnwrap(s.providers.last)
        s.picked = ModelRef(provider: own.id, model: "m")
        s.mode = .manual
        s.remove(own.id)
        XCTAssertNil(s.picked)
        XCTAssertEqual(s.mode, .local)
        s.remove("openai")
        XCTAssertEqual(s.provider("openai")?.enabled, false)
        XCTAssertEqual(s.providers.count, 7)
    }

    func testProviderKeysAreRecognizedInAMessage() {
        let tail = String(repeating: "a1B2", count: 8)
        for start in ["gsk" + "_", "csk" + "-", "xai" + "-", "AQ" + ".", "sk" + "-or-v1-", "sk" + "-ant-"] { XCTAssertTrue(SecretGuard.isSecret("mirá " + start + tail), start) }
        XCTAssertFalse(SecretGuard.isSecret("¿conviene xai-grok o csk-algo?"))
    }
}
