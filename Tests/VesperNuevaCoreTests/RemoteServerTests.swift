import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import VesperNuevaCore

/// Contra un servidor de verdad (llama.cpp). Corre solo si VESPER_SERVIDOR tiene la dirección: Tools/Laboratorio/hibrido.sh lo prende.
final class RemoteServerTests: XCTestCase {
    private func run(key: String?) async throws -> (status: Int, text: String, done: Bool, pieces: Int, ms: Int) {
        guard let address = ProcessInfo.processInfo.environment["VESPER_SERVIDOR"] else { throw XCTSkip("sin servidor") }
        let settings = RemoteSettings(enabled: true, address: address, model: "prueba", history: 0)
        let draft = try RemoteAsk.draft(question: "Decime en una oración qué es un faro.", before: [ChatMessage(role: .user, text: "me llamo Alex")], settings: settings)
        var request = URLRequest(url: try RemoteAsk.endpoint(settings.address), timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try RemoteAsk.body(draft, model: settings.model, maxTokens: 400)
        let start = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        var text = "", done = false, pieces = 0
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            switch RemoteAsk.piece(String(line)) {
            case .text(let more): text += more; pieces += 1
            case .done: done = true
            case .failed, .nothing: continue
            }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, ReplySanitizer.parse(text, streaming: false).visible, done, pieces, Int(Date().timeIntervalSince(start) * 1000))
    }

    func testARealServerAnswers() async throws {
        let r = try await run(key: "clave-de-prueba")
        XCTAssertEqual(r.status, 200)
        XCTAssertTrue(r.done)
        XCTAssertGreaterThan(r.pieces, 3)
        XCTAssertFalse(r.text.isEmpty)
        print("RESULTADO servidor real: \(r.pieces) pedazos en \(r.ms) ms: \(r.text.prefix(200))")
    }

    func testAWrongKeyIsExplained() async throws {
        let r = try await run(key: "otra-clave")
        XCTAssertEqual(r.status, 401)
        XCTAssertTrue(RemoteAsk.explain(status: r.status, host: "x").contains("clave"))
    }
}
