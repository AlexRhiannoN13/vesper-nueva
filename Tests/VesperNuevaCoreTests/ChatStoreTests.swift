import XCTest
@testable import VesperNuevaCore

final class ChatStoreTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString)/chats.json")
    }

    func testAppendCreatesThreadAndTitle() {
        var a = ChatArchive()
        a.append(ChatMessage(role: .user, text: "¿Cuál es la capital de Uruguay?"))
        XCTAssertEqual(a.threads.count, 1)
        XCTAssertEqual(a.active?.title, "¿Cuál es la capital de Uruguay?")
        let id = a.append(ChatMessage(role: .assistant, text: ""))
        a.update(id) { $0.text = "Montevideo."; $0.stats = ReplyStats(promptTokens: 300, generatedTokens: 4, tokensPerSecond: 16.6, finish: "stop") }
        XCTAssertEqual(a.active?.messages.last?.text, "Montevideo.")
        XCTAssertEqual(a.active?.messages.last?.stats?.line, "300+4 tok · 16.6 tok/s")
    }

    func testLongTitleIsCut() {
        XCTAssertEqual(ChatArchive.title(from: String(repeating: "a", count: 100)).count, ChatArchive.maxTitle)
        XCTAssertEqual(ChatArchive.title(from: "  \n "), ChatThread.untitled)
        XCTAssertEqual(ChatArchive.title(from: "primera línea\nsegunda"), "primera línea")
    }

    func testNewThreadReusesEmptyOne() {
        var a = ChatArchive()
        let first = a.newThread()
        XCTAssertEqual(a.newThread(), first)
        a.append(ChatMessage(role: .user, text: "Hola"))
        let second = a.newThread()
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(a.threads.count, 2)
        XCTAssertEqual(a.activeID, second)
    }

    func testDeleteAndSelect() {
        var a = ChatArchive()
        a.append(ChatMessage(role: .user, text: "Uno"))
        let one = a.activeID!
        a.newThread()
        a.append(ChatMessage(role: .user, text: "Dos"))
        let two = a.activeID!
        a.select(one)
        XCTAssertEqual(a.activeID, one)
        a.delete(one)
        XCTAssertEqual(a.activeID, two)
        a.select("no-existe")
        XCTAssertEqual(a.activeID, two)
    }

    func testPromptHistoryExcludesNoticesAndEmptyReplies() {
        var t = ChatThread()
        t.messages = [ChatMessage(role: .user, text: "Hola"), ChatMessage(role: .notice, text: "Aviso de la app"),
                      ChatMessage(role: .assistant, text: ""), ChatMessage(role: .assistant, text: "¡Hola!")]
        XCTAssertEqual(t.promptHistory, [PromptMessage(role: .user, content: "Hola"), PromptMessage(role: .assistant, content: "¡Hola!")])
    }

    func testStatsLineFinishReasons() {
        XCTAssertEqual(ReplyStats(promptTokens: 704, generatedTokens: 26, tokensPerSecond: 17.24, finish: "stop").line, "704+26 tok · 17.2 tok/s")
        XCTAssertTrue(ReplyStats(promptTokens: 1, generatedTokens: 1024, tokensPerSecond: 6, finish: "length").line.contains("cortada por el máximo"))
        XCTAssertTrue(ReplyStats(promptTokens: 1, generatedTokens: 3, tokensPerSecond: 6, finish: "cancelled").line.contains("detenida"))
    }

    func testPersistenceRoundTrip() throws {
        let url = tempURL()
        var a = ChatArchive()
        a.append(ChatMessage(role: .user, text: "Texto de prueba ficticio"))
        try a.save(to: url)
        let b = ChatArchive.load(from: url)
        XCTAssertEqual(b.threads.count, 1)
        XCTAssertEqual(b.active?.messages.first?.text, "Texto de prueba ficticio")
        XCTAssertEqual(b.activeID, a.activeID)
    }

    func testCorruptFileIsSetAsideNotDeleted() throws {
        let url = tempURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{roto".utf8).write(to: url)
        let a = ChatArchive.load(from: url)
        XCTAssertTrue(a.threads.isEmpty)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertTrue(siblings.contains { $0.hasPrefix("chats.json.danado-") })
    }

    func testMissingFileStartsEmpty() {
        XCTAssertTrue(ChatArchive.load(from: tempURL()).threads.isEmpty)
    }
}
