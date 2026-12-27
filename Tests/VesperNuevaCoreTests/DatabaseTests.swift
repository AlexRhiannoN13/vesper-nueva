import XCTest
@testable import VesperNuevaCore

final class DatabaseTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vn-db-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func open(_ url: URL) throws -> ChatDatabase { try ChatDatabase(path: url.appendingPathComponent(ChatDatabase.fileName).path) }

    /// Una charla con todo lo que la 0.10.17 sabe guardar.
    private func sample() -> ChatArchive {
        var archive = ChatArchive()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        archive.append(ChatMessage(id: "u1", role: .user, text: "Hola, soy de prueba 🌟", at: start, photos: ["a.jpg"],
                                   files: [ChatFile(name: "x.pdf", pages: 3, text: String(repeating: "texto largo ", count: 900), keptChars: 10, totalChars: 20)]))
        archive.append(ChatMessage(id: "a1", role: .assistant, text: "¡Hola!", at: start.addingTimeInterval(5),
                                   stats: ReplyStats(promptTokens: 10, generatedTokens: 2, tokensPerSecond: 9.5, finish: "stop"), modelName: "Gemma",
                                   sources: [SearchSource(id: "s", title: "T", url: "https://a.example.com", warning: "vieja")]))
        archive.append(ChatMessage(id: "u2", role: .user, text: "viejo formato", at: start.addingTimeInterval(9),
                                   attachment: ChatAttachment(kind: "file", name: "viejo.txt"), attachmentBody: "cuerpo viejo"))
        archive.append(ChatMessage(id: "a2", role: .assistant, text: "", at: start.addingTimeInterval(10), interruption: Interruption(reason: "app_cerrada", duringThought: true)))
        archive.newThread(now: start.addingTimeInterval(100))
        archive.append(ChatMessage(id: "u3", role: .user, text: "Otra charla", at: start.addingTimeInterval(101)))
        archive.append(ChatMessage(id: "n1", role: .notice, text: "Aviso", at: start.addingTimeInterval(102)))
        return archive
    }

    func testRoundTripKeepsEveryField() throws {
        let db = try open(folder())
        let archive = sample()
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: archive))
        XCTAssertTrue(ChatDatabase.same(archive, try db.loadEverything()))
        let light = try db.loadArchive()
        XCTAssertEqual(light.activeID, archive.activeID)
        XCTAssertEqual(light.threads.map(\.id), archive.threads.map(\.id), "la más nueva primero")
        XCTAssertTrue(light.active!.isLoaded)
        XCTAssertFalse(light.threads[1].isLoaded)
        XCTAssertEqual(light.threads[1].messageCount, 4)
    }

    func testDiffWritesOnlyWhatChanged() throws {
        var archive = sample()
        let before = archive
        archive.update("a1") { $0.text = "¡Hola, qué tal!" }
        let change = ArchiveDiff.changes(from: before, to: archive)
        XCTAssertEqual(change.messages.map(\.message.id), ["a1"])
        XCTAssertTrue(change.threads.isEmpty)
        XCTAssertTrue(ArchiveDiff.changes(from: archive, to: archive).isEmpty)

        archive.remove("u2")
        XCTAssertEqual(ArchiveDiff.changes(from: before, to: archive).deletedMessages, ["u2"])
        let id = archive.threads[1].id
        archive.delete(id)
        XCTAssertEqual(ArchiveDiff.changes(from: before, to: archive).deletedThreads, [id])
    }

    func testAnUnreadThreadIsNeverTakenAsEmptied() throws {
        let db = try open(folder())
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: sample()))
        let light = try db.loadArchive()
        var touched = light
        touched.threads[1].title = "Con otro título"
        let change = ArchiveDiff.changes(from: light, to: touched)
        XCTAssertTrue(change.deletedMessages.isEmpty)
        try db.apply(change)
        XCTAssertEqual(try db.loadMessages(thread: light.threads[1].id).count, 4)
    }

    func testDeletingAThreadRemovesItsMessagesFilesAndMemory() throws {
        let db = try open(folder())
        let archive = sample()
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: archive))
        let old = archive.threads[1]
        try db.indexExchange(MemoryExchange(ref: "a1", text: "Vos: hola\nVESPER: qué tal", at: Date()), threadID: old.id)
        XCTAssertEqual(try db.lexicalCandidates(["hola"]).count, 1)
        var after = archive
        after.delete(old.id)
        try db.apply(ArchiveDiff.changes(from: archive, to: after))
        XCTAssertEqual(try db.db.scalar("SELECT COUNT(*) FROM messages WHERE thread_id=?", [.text(old.id)])?.int, 0)
        XCTAssertEqual(try db.db.scalar("SELECT COUNT(*) FROM file_texts")?.int, 0)
        XCTAssertTrue(try db.lexicalCandidates(["hola"]).isEmpty)
    }

    func testAFailedWriteLeavesNothing() throws {
        let db = try open(folder())
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: sample()))
        var bad = ArchiveChange()
        bad.deletedThreads = try db.loadArchive().threads.map(\.id)
        bad.messages = [.init(threadID: "no-existe", position: 0, message: ChatMessage(role: .user, text: "x"))]
        XCTAssertThrowsError(try db.apply(bad))
        XCTAssertEqual(try db.loadArchive().threads.count, 2, "la transacción se deshizo entera")
    }

    // MARK: Migración desde la 0.10.17

    func testMigrationFromTheRealJSONFiles() throws {
        let root = try folder()
        // Se escriben con el mismo código que usaba la 0.10.17 y se leen de los archivos, como en el iPhone.
        try sample().save(to: root.appendingPathComponent("chats.json"))
        var library = MemoryLibrary()
        _ = library.admit(group: "Mora", title: "Helado", body: "Le gusta el helado de crema Oreo.")
        library.enabled = false
        library.save(to: root.appendingPathComponent("memory.json"))
        let archive = ChatArchive.load(from: root.appendingPathComponent("chats.json"))
        let cards = MemoryLibrary.load(from: root.appendingPathComponent("memory.json"))
        XCTAssertEqual(archive.threads.count, 2)

        let db = try open(root)
        let report = try db.migrate(archive: archive, library: cards)
        XCTAssertEqual(report, .init(threads: 2, messages: 6, cards: 1))
        XCTAssertTrue(ChatDatabase.same(archive, try db.loadEverything()))
        XCTAssertEqual(try db.loadMemory(), cards)
        XCTAssertNotNil(db.meta(ChatDatabase.migratedKey))
        // Lo conversado antes queda buscable desde el primer día.
        XCTAssertFalse(try db.lexicalCandidates(["prueba"]).isEmpty)
        // Se vuelve a abrir, como al reiniciar la app.
        XCTAssertEqual(try open(root).loadArchive().threads.count, 2)
    }

    func testOldJSONWithoutNewFieldsStillReads() throws {
        let old = #"{"threads":[{"id":"t","title":"Vieja","createdAt":"2026-11-01T10:00:00Z","updatedAt":"2026-11-01T10:05:00Z","messages":[{"id":"m","role":"user","text":"hola","at":"2026-11-01T10:00:00Z"}]}],"activeID":"t"}"#
        let url = try folder().appendingPathComponent("chats.json")
        try Data(old.utf8).write(to: url)
        let archive = ChatArchive.load(from: url)
        XCTAssertEqual(archive.active?.messages.first?.text, "hola")
        XCTAssertTrue(archive.active!.isLoaded)
        let db = try open(url.deletingLastPathComponent())
        XCTAssertEqual(try db.migrate(archive: archive, library: MemoryLibrary()).messages, 1)
    }

    func testRepeatedIdsAreKeptNotOverwritten() throws {
        var archive = ChatArchive()
        archive.append(ChatMessage(id: "igual", role: .user, text: "uno"))
        archive.append(ChatMessage(id: "igual", role: .assistant, text: "dos"))
        let db = try open(folder())
        XCTAssertEqual(try db.migrate(archive: archive, library: MemoryLibrary()).messages, 2)
        XCTAssertEqual(try db.loadEverything().threads[0].messages.map(\.text), ["uno", "dos"])
    }

    func testBackupMergeDoesNotOverwrite() throws {
        let db = try open(folder())
        let original = sample()
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: original))
        var library = MemoryLibrary()
        _ = library.admit(group: "Mora", title: "A", body: "Juega Zelda.")
        try db.saveMemory(library)
        var other = MemoryLibrary()
        _ = other.admit(group: "mora", title: "A", body: "juega zelda.")
        _ = other.admit(group: "Mora", title: "B", body: "Vive en Quilmes.")
        var incoming = original
        incoming.append(ChatMessage(role: .user, text: "no debería pisar"))
        var extra = ChatArchive()
        extra.append(ChatMessage(id: "u1", role: .user, text: "otra charla con un id repetido"))
        incoming.threads += extra.threads
        let report = try db.merge(archive: incoming, library: other)
        XCTAssertEqual(try db.loadMessages(thread: original.threads[0].id).last?.text, "no debería pisar", "se suma al final")
        XCTAssertEqual(try db.loadMessages(thread: original.threads[0].id).count, 3)
        XCTAssertEqual(report.threads, 1)
        XCTAssertEqual(report.cards, 1)
        XCTAssertEqual(try db.loadEverything().threads.count, 3)
        XCTAssertEqual(try db.loadMemory().groups.first?.cards.count, 2)
    }

    /// Antes y después del guardado, en la misma máquina: JSON entero contra solo lo que cambió.
    func testSavingWhileWritingIsNotProportionalToHistory() throws {
        var archive = ChatArchive()
        for t in 0..<60 {
            archive.newThread(now: Date(timeIntervalSinceReferenceDate: Double(800_000_000 + t * 1000)))
            for m in 0..<40 {
                archive.append(ChatMessage(role: m % 2 == 0 ? .user : .assistant, text: String(repeating: "palabra \(m) ", count: 60),
                                           at: Date(timeIntervalSinceReferenceDate: Double(800_000_000 + t * 1000 + m))))
            }
        }
        let root = try folder()
        let json = root.appendingPathComponent("chats.json")
        let db = try open(root)
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: archive))
        var last = archive
        let id = archive.active!.messages.last!.id
        var jsonSeconds = 0.0, baseSeconds = 0.0
        for step in 0..<15 {
            archive.update(id) { $0.text += " y sigue \(step)" }
            var start = Date()
            try archive.save(to: json)
            jsonSeconds += Date().timeIntervalSince(start)
            start = Date()
            try db.apply(ArchiveDiff.changes(from: last, to: archive))
            baseSeconds += Date().timeIntervalSince(start)
            last = archive
        }
        print("MEDICION guardado parcial, 60 charlas y 2400 mensajes: JSON \(Int(jsonSeconds / 15 * 1_000_000)) µs, SQLite \(Int(baseSeconds / 15 * 1_000_000)) µs por guardado")
        XCTAssertLessThan(baseSeconds, jsonSeconds)
        XCTAssertTrue(ChatDatabase.same(archive, try db.loadEverything()))
    }
}
