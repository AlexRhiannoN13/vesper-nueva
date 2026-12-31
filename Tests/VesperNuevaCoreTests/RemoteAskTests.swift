import XCTest
@testable import VesperNuevaCore

final class RemoteAskTests: XCTestCase {
    private var settings: RemoteSettings { RemoteSettings(enabled: true, address: "192.168.0.10:8080", model: "m", history: 0) }

    func testIsOffFromTheFactory() {
        XCTAssertFalse(RemoteSettings().ready)
        XCTAssertFalse(RemoteSettings(enabled: false, address: "https://x.com").ready)
        XCTAssertTrue(settings.ready)
    }

    func testAddresses() throws {
        XCTAssertEqual(try RemoteAsk.endpoint("192.168.0.10:8080").absoluteString, "http://192.168.0.10:8080/v1/chat/completions")
        XCTAssertEqual(try RemoteAsk.endpoint("http://pc.local:11434/v1/").absoluteString, "http://pc.local:11434/v1/chat/completions")
        XCTAssertEqual(try RemoteAsk.endpoint("https://api.ejemplo.com/v1/chat/completions").absoluteString, "https://api.ejemplo.com/v1/chat/completions")
        XCTAssertEqual(try RemoteAsk.endpoint("api.ejemplo.com").absoluteString, "https://api.ejemplo.com/v1/chat/completions")
        for bad in ["", "http://api.ejemplo.com", "http://8.8.8.8", "ftp://192.168.0.1", "http://yo:clave@192.168.0.1", "https://x.com/?a=1", "http://192.168.0.1.ejemplo.com", "http://10.evil.com"] {
            XCTAssertThrowsError(try RemoteAsk.endpoint(bad), bad)
        }
    }

    func testOnlyTheQuestionLeavesUnlessAsked() throws {
        let before = [ChatMessage(role: .user, text: "me llamo Alex"), ChatMessage(role: .notice, text: "aviso"), ChatMessage(role: .assistant, text: "<think>secreto</think>Hola")]
        var draft = try RemoteAsk.draft(question: " ¿qué es un quásar? ", before: before, settings: settings)
        XCTAssertEqual(draft.messages, [PromptMessage(role: .user, content: "¿qué es un quásar?")])
        XCTAssertTrue(draft.local)
        let sent = String(decoding: try RemoteAsk.body(draft, model: "m"), as: UTF8.self)
        XCTAssertFalse(sent.contains("Alex"))
        var more = settings
        more.history = 2
        draft = try RemoteAsk.draft(question: "¿y después?", before: before, settings: more)
        XCTAssertEqual(draft.messages.map(\.content), ["me llamo Alex", "Hola", "¿y después?"])
        XCTAssertFalse(draft.preview.contains("secreto"))
    }

    func testNeverSendsAKey() {
        XCTAssertThrowsError(try RemoteAsk.draft(question: "mi contraseña es Pepe1234!", before: [], settings: settings))
    }

    func testReadsTheStream() {
        XCTAssertEqual(RemoteAsk.piece(#"data: {"choices":[{"delta":{"content":"Ho"}}]}"#), .text("Ho"))
        XCTAssertEqual(RemoteAsk.piece(#"data: {"choices":[{"delta":{"role":"assistant"}}]}"#), .nothing)
        XCTAssertEqual(RemoteAsk.piece("data: [DONE]"), .done)
        XCTAssertEqual(RemoteAsk.piece(": espera"), .nothing)
        XCTAssertEqual(RemoteAsk.piece(#"data: {"error":{"message":"sin cupo"}}"#), .failed("sin cupo"))
    }
}
