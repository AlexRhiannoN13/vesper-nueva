import XCTest
@testable import VesperNuevaCore

final class HybridBriefTests: XCTestCase {
    private func chat(_ count: Int, long: Bool = true) -> [(id: String, turn: PromptMessage)] {
        (0..<count).map { (id: "m\($0)", turn: PromptMessage(role: $0 % 2 == 0 ? .user : .assistant, content: "Mensaje \($0). " + (long ? String(repeating: "algo para decir ", count: 30) : ""))) }
    }

    func testWhenToSummarize() {
        XCTAssertEqual(BriefPlan.next([], saved: nil), .none)
        XCTAssertEqual(BriefPlan.next(chat(8, long: false), saved: nil), .none, "es poco: se manda tal cual")
        XCTAssertEqual(BriefPlan.next(chat(8), saved: nil), .make(count: 6))
        // Lo textual empieza siempre con la persona.
        XCTAssertEqual(BriefPlan.next(chat(9), saved: nil), .make(count: 6))
        let saved = PhoneBrief(text: "- Algo de lo que ya se habló.", throughID: "m5")
        XCTAssertEqual(BriefPlan.next(chat(8), saved: saved), .use(saved))
        XCTAssertEqual(BriefPlan.next(chat(20), saved: saved), .make(count: 18), "ya pasó mucho desde ese resumen")
        XCTAssertEqual(BriefPlan.next(chat(8), saved: PhoneBrief(text: "x", throughID: "borrado")), .make(count: 6))
    }

    func testOnlyTheLatestIsReadWhenItIsTooMuch() {
        let roles: [PromptMessage.Role] = [.user, .assistant, .user, .assistant, .user, .assistant]
        XCTAssertEqual(BriefPlan.window(tokens: [100, 100, 100, 100, 100, 100], roles: roles, room: 9000), 0)
        XCTAssertEqual(BriefPlan.window(tokens: [900, 900, 900, 900, 900, 300], roles: roles, room: 9000), 4, "2400 como mucho, y empieza con la persona")
        XCTAssertEqual(BriefPlan.window(tokens: [100, 100, 100, 100, 100, 100], roles: roles, room: 250), 4)
        XCTAssertEqual(BriefPlan.window(tokens: [100, 100, 100, 100, 100, 5000], roles: roles, room: 9000), 6, "nada entra")
    }

    func testPersonalShapesAreCovered() throws {
        let raw = "<think>nada</think>- Quiere migrar una app.\n- Escribir a juan" + "@ejemplo.test o llamar al 11 5555-0000 de noche.\n- Documento 12.345" + ".678.\n- Son 48392 tokens y $ 12.000.000, versión 3.11.\n- mi clave es hunter2!\n- Quiere migrar una app."
        let brief = try XCTUnwrap(BriefCleaner.brief(raw, throughID: "m5"))
        for gone in ["ejemplo.test", "5555", "345", "hunter2", "nada"] { XCTAssertFalse(brief.text.contains(gone), gone) }
        for stays in ["48392", "12.000.000", "3.11", "migrar"] { XCTAssertTrue(brief.text.contains(stays), stays) }
        XCTAssertEqual(brief.text.components(separatedBy: "migrar").count, 2, "sin repetidos")
        XCTAssertNil(BriefCleaner.brief("ok", throughID: "m5"))
    }

    func testTheBriefTravelsInsteadOfTheOldMessages() throws {
        let turns = chat(8) + [(id: "q", turn: PromptMessage(role: .user, content: "¿Cómo sigo?"))]
        var source = RemoteContext.Source(history: turns.map(\.turn), today: "Hoy es sábado.")
        let plain = try RemoteContext.build(source, share: SharePolicy(), maxTokens: 6000)
        source.summary = PhoneBrief(text: "- Está migrando una app.", throughID: "m5").block
        source.summaryCovers = 6
        source.brief = true
        let (prompt, sent) = try RemoteContext.build(source, share: SharePolicy(), maxTokens: 6000)
        XCTAssertEqual(sent.history, 2)
        XCTAssertEqual(sent.brief, true)
        XCTAssertTrue(sent.line.contains("el resumen que hizo el iPhone"))
        XCTAssertFalse(prompt.turns.contains { $0.content.contains("Mensaje 4.") })
        XCTAssertTrue(prompt.turns.contains { $0.content.contains("Mensaje 7.") })
        XCTAssertTrue(prompt.system.contains("Está migrando una app"))
        XCTAssertLessThan(prompt.roughTokens, plain.prompt.roughTokens)
        // Una respuesta guardada por la 0.14.0 no tiene ese dato y se abre igual.
        let old = try JSONDecoder().decode(SentReceipt.self, from: Data(#"{"history":2,"summary":true,"memories":0,"notes":false,"files":0,"kept":[],"tokens":9}"#.utf8))
        XCTAssertNil(old.brief)
    }

    func testFilesStayOutOfWhatIsSummarized() {
        var user = ChatMessage(role: .user, text: "Mirá esto")
        user.files = [ChatFile(name: "a.txt", pages: nil, text: "SECRETO DEL ARCHIVO", keptChars: 19, totalChars: 19)]
        var thread = ChatThread()
        thread.messages = [user, ChatMessage(role: .assistant, text: "Listo."), ChatMessage(role: .user, text: "¿Y ahora?")]
        let turns = RemoteContext.turns(thread, through: thread.messages[2].id, files: false)
        XCTAssertEqual(turns.map(\.id), thread.messages.map(\.id))
        XCTAssertFalse(turns.contains { $0.turn.content.contains("SECRETO") })
    }
}
