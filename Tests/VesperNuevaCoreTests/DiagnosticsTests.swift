import XCTest
@testable import VesperNuevaCore

/// Privacidad: el texto de una charla nunca llega al registro de diagnóstico.
final class DiagnosticsTests: XCTestCase {
    private let secret = "Mi contraseña del banco es abc123 y vivo en la calle Falsa 123"

    func testEventHasOnlyMetadata() throws {
        let e = DiagEvent(kind: .reply, code: "stop", model: "Gemma 4 E4B It", promptTokens: 704, generatedTokens: 26, tokensPerSecond: 17.2, milliseconds: 1500)
        XCTAssertEqual(e.line, "reply · stop · Gemma 4 E4B It · 704+26 tok · 17.2 tok/s · 1500 ms")
        // Las claves que se guardan son solo de metadatos.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(e)) as? [String: Any]
        XCTAssertEqual(Set(json?.keys ?? [:].keys), ["at", "kind", "code", "model", "promptTokens", "generatedTokens", "tokensPerSecond", "milliseconds"])
    }

    func testFreeTextInCodeOrModelIsRedacted() throws {
        var log = DiagLog()
        log.record(DiagEvent(kind: .replyFailed, code: secret, model: secret))
        log.record(DiagEvent(kind: .importFailed, code: "sin_espacio", model: "gemma-4-12b-it-IQ3_XXS"))
        let text = log.exportText()
        XCTAssertFalse(text.contains("contraseña"))
        XCTAssertFalse(text.contains("Falsa"))
        XCTAssertTrue(text.contains("texto_redactado"))
        XCTAssertTrue(text.contains("modelo_redactado"))
        XCTAssertTrue(text.contains("sin_espacio"))
        let saved = String(decoding: try JSONEncoder().encode(log), as: UTF8.self)
        XCTAssertFalse(saved.contains("contraseña"))
    }

    func testDescribeNeverIncludesContent() {
        XCTAssertEqual(Redactor.describe(secret), "[\(secret.count) caracteres redactados]")
        XCTAssertFalse(Redactor.describe(secret).contains("banco"))
    }

    func testCodeRules() {
        XCTAssertEqual(Redactor.code("contexto_lleno"), "contexto_lleno")
        XCTAssertEqual(Redactor.code("Contexto lleno"), "texto_redactado")
        XCTAssertEqual(Redactor.code(""), "texto_redactado")
        XCTAssertEqual(Redactor.code(String(repeating: "a", count: 41)), "texto_redactado")
    }

    func testLogIsCapped() {
        var log = DiagLog()
        for _ in 0..<(DiagLog.maxEvents + 25) { log.record(DiagEvent(kind: .reply)) }
        XCTAssertEqual(log.events.count, DiagLog.maxEvents)
    }

    // MARK: Voz (paso 2): nunca texto leído ni dictado

    func testVoiceEventsCarryOnlyMetadata() throws {
        let spoken = "Texto leído en voz alta que no debe quedar"
        let dictated = "Esto lo dictó la persona y es privado"
        var log = DiagLog()
        // Aunque alguien pasara el texto como «código», se redacta.
        log.record(DiagEvent(kind: .speechFailed, code: spoken))
        log.record(DiagEvent(kind: .dictationFailed, code: dictated))
        log.record(DiagEvent(kind: .speechStarted, code: "lectura_manual"))
        log.record(DiagEvent(kind: .dictationStarted, code: "en_el_iphone", milliseconds: 1200))
        let text = log.exportText()
        let saved = String(decoding: try JSONEncoder().encode(log), as: UTF8.self)
        for hay in [text, saved] {
            XCTAssertFalse(hay.contains("leído"), hay)
            XCTAssertFalse(hay.contains("dictó"), hay)
            XCTAssertFalse(hay.contains("privado"), hay)
        }
        XCTAssertTrue(text.contains("texto_redactado"))
        XCTAssertTrue(text.contains("lectura_manual"))
        XCTAssertTrue(text.contains("dictationStarted · en_el_iphone · 1200 ms"))
    }

    func testNoEventKindHasATextOrTranscriptField() throws {
        let keys: Set<String> = ["at", "kind", "code", "model", "promptTokens", "generatedTokens", "tokensPerSecond", "milliseconds"]
        for kind in [DiagEvent.Kind.speechStarted, .speechFailed, .dictationStarted, .dictationFailed] {
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DiagEvent(kind: kind, code: "x", model: "m"))) as? [String: Any]
            XCTAssertTrue(Set(json?.keys ?? [:].keys).isSubset(of: keys))
            XCTAssertFalse(json?.keys.contains { $0.lowercased().contains("text") || $0.lowercased().contains("transcri") } ?? true)
        }
    }

    func testRedactorForSpokenAndDictatedText() {
        XCTAssertEqual(Redactor.code("No pude leer: hola, me llamo…"), "texto_redactado")
        XCTAssertEqual(Redactor.code("sin_voz_es"), "sin_voz_es")
        XCTAssertEqual(Redactor.describe("dictado privado"), "[15 caracteres redactados]")
    }
}
