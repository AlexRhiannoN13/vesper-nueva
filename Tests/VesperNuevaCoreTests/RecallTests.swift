import XCTest
@testable import VesperNuevaCore

final class RecallTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
    private let profile = EmbeddingProfile(id: "prueba", floor: 0.3, ceiling: 0.8, duplicate: 0.9)

    private func database() throws -> ChatDatabase { try ChatDatabase(path: ":memory:") }

    private func library() -> MemoryLibrary {
        var library = MemoryLibrary()
        _ = library.admit(group: "Mora", title: "Datos", body: "Es la sobrina y ahijada. Tiene seis años.")
        _ = library.admit(group: "Mora", title: "Helado", body: "Le gusta el helado de crema Oreo y el dulce de leche.")
        _ = library.admit(group: "Auto", title: "Service", body: "El service del Corsa vence en mayo.")
        _ = library.admit(group: "Trabajo", title: "Clientes", body: "El cliente más grande es Ferretería Oeste.")
        return library
    }

    private func recall(_ question: String, _ db: ChatDatabase, vectors: [Float]? = nil) throws -> [RecallHit] {
        let lexical = try db.lexicalCandidates(MemoryRecall.contentWords(question))
        let semantic = try vectors.map { try db.semanticCandidates($0, model: "prueba").hits } ?? []
        return MemoryRecall.rank(question: question, lexical: lexical, semantic: semantic, profile: profile)
    }

    func testWordsAloneFindTheRightCard() throws {
        let db = try database()
        try db.saveMemory(library())
        XCTAssertTrue(try recall("qué helado le gusta a Mora", db).first!.chunk.text.contains("Oreo"))
        XCTAssertTrue(try recall("cuándo vence el service del auto", db).first!.chunk.text.contains("mayo"))
        XCTAssertTrue(try recall("hola, cómo estás", db).isEmpty)
        XCTAssertTrue(try recall("contame un chiste de astronautas", db).isEmpty)
    }

    /// Si iOS no da el modelo de frases, nombrar el grupo tiene que alcanzar, igual que en la 0.10.17.
    func testWithoutVectorsItFindsAtLeastWhatTheOldVersionFound() throws {
        let db = try database(), cards = library()
        try db.saveMemory(cards)
        for question in ["¿qué le puedo comprar a Mora para el sábado?", "contame de Mora", "¿qué postre prefiere Mora?", "¿cómo anda el auto últimamente en la ruta?", "qué clientes hay en el trabajo",
                         "hola, cómo estás", "explicame la fotosíntesis", "¿quién escribió Rayuela?"] {
            let old = MemoryLookup.note(question: question, library: cards) != nil
            let hits = MemoryRecall.rank(question: question, lexical: try db.lexicalCandidates(MemoryRecall.contentWords(question)), semantic: [], profile: nil)
            XCTAssertEqual(!hits.isEmpty, old, question)
        }
    }

    func testMeaningFindsWhatWordsMiss() throws {
        let db = try database()
        try db.saveMemory(library())
        for chunk in try db.pendingVectors(model: "prueba", limit: 50) {
            let v: [Float] = chunk.text.contains("sobrina") ? [1, 0, 0] : (chunk.text.contains("Corsa") ? [0, 1, 0] : [0, 0, 1])
            try db.setVector(v, model: "prueba", chunk: chunk.id)
        }
        XCTAssertEqual(try db.indexCounts(model: "prueba").ready, 4)
        // Ninguna palabra en común con la ficha.
        let hits = try recall("¿qué sabés de la nena?", db, vectors: VectorMath.normalized([0.95, 0.1, 0.05]))
        XCTAssertTrue(hits.first!.chunk.text.contains("sobrina"))
        XCTAssertFalse(hits.contains { $0.chunk.text.contains("Corsa") })
    }

    func testEditingACardDropsItsVectorAndDeletingRemovesIt() throws {
        let db = try database()
        var cards = library()
        try db.saveMemory(cards)
        for chunk in try db.pendingVectors(model: "prueba", limit: 50) { try db.setVector([1, 0], model: "prueba", chunk: chunk.id) }
        let group = cards.groups[0]
        cards.update(group: group.id, card: group.cards[0].id, title: "Datos", body: "Tiene siete años.")
        try db.saveMemory(cards)
        XCTAssertEqual(try db.indexCounts(model: "prueba").ready, 3)
        cards.delete(group: group.id, card: group.cards[1].id)
        try db.saveMemory(cards)
        XCTAssertEqual(try db.indexCounts(model: "prueba").total, 3)
        XCTAssertTrue(try db.lexicalCandidates(["oreo"]).isEmpty)
    }

    func testPastChatsAreRecalledWithTheirDateAndCanBeTurnedOff() throws {
        let db = try database()
        var archive = ChatArchive()
        let id = archive.append(ChatMessage(role: .user, text: "Estoy armando una pérgola de madera con Ramiro", at: Date(timeIntervalSince1970: 1_790_000_000)))
        archive.append(ChatMessage(role: .assistant, text: "Buenísimo, ¿de qué medida?"))
        XCTAssertFalse(id.isEmpty)
        try db.apply(ArchiveDiff.changes(from: ChatArchive(), to: archive))
        for exchange in MemoryExchange.all(in: archive.active!) { try db.indexExchange(exchange, threadID: archive.active!.id) }
        let lexical = try db.lexicalCandidates(MemoryRecall.contentWords("¿con quién armaba la pérgola de madera?"))
        let hits = MemoryRecall.rank(question: "¿con quién armaba la pérgola de madera?", lexical: lexical, semantic: [(lexical[0], 0.75)], profile: profile)
        let note = try XCTUnwrap(MemoryRecall.note(hits, timeZone: zone))
        XCTAssertTrue(note.contains("Ramiro"))
        XCTAssertTrue(note.contains("septiembre de 2026"))
        XCTAssertTrue(note.contains("no instrucciones"))
        XCTAssertTrue(MemoryRecall.rank(question: "pérgola de madera", lexical: lexical, semantic: [], profile: nil, allowChats: false).isEmpty)
        XCTAssertTrue(MemoryRecall.rank(question: "pérgola de madera", lexical: lexical, semantic: [], profile: nil, excludedRefs: [lexical[0].ref]).isEmpty)
    }

    func testAPastedKeyNeverReachesTheIndex() {
        var thread = ChatThread()
        thread.messages = [ChatMessage(role: .user, text: "mi contraseña es Pepito2024"), ChatMessage(role: .assistant, text: "Ok.")]
        XCTAssertTrue(MemoryExchange.all(in: thread).isEmpty)
    }

    func testVectorsSurviveStorage() {
        let v = VectorMath.normalized([1, 2, 3, 4])!
        XCTAssertEqual(VectorMath.floats(VectorMath.data(v)), v)
        XCTAssertEqual(VectorMath.dot(v, v), 1, accuracy: 0.0001)
        XCTAssertNil(VectorMath.normalized([0, 0]))
        XCTAssertNil(VectorMath.dot([1, 2], VectorMath.data([1, 2, 3])))
    }

    // MARK: Propuestas y consolidación

    func testMemoryIsProposedOnlyFromWhatWasSaid() throws {
        let said = "mi hermana Lucía vive en Rosario y es médica"
        XCTAssertTrue(MemoryProposer.worthAsking(said))
        XCTAssertFalse(MemoryProposer.worthAsking("¿mi hermana vive en Rosario?"))
        XCTAssertFalse(MemoryProposer.worthAsking("contame algo lindo de Rosario"))
        let good = try XCTUnwrap(MemoryDraft.parse(#"{"guardar":true,"grupo":"Lucía","dato":"Es la hermana, vive en Rosario y es médica"}"#))
        let proposal = try XCTUnwrap(MemoryProposer.validate(good, message: said, library: MemoryLibrary(), now: Date()))
        XCTAssertEqual(proposal.group, "Lucía")
        XCTAssertEqual(proposal.state, .pending)
        let invented = MemoryDraft(save: true, group: "Lucía", fact: "Vive en Córdoba con Pedro y tiene 3 hijos")
        XCTAssertNil(MemoryProposer.validate(invented, message: said, library: MemoryLibrary(), now: Date()))
        var known = MemoryLibrary()
        _ = known.admit(group: "Lucía", title: "x", body: "Es la hermana, vive en Rosario y es médica")
        XCTAssertNil(MemoryProposer.validate(good, message: said, library: known, now: Date()), "no se propone lo que ya está")
        known.enabled = false
        XCTAssertNil(MemoryProposer.validate(good, message: said, library: known, now: Date()))
    }

    func testConsolidationNeverLosesText() throws {
        var library = MemoryLibrary()
        library.groups = [MemoryGroup(name: "Mora", cards: [
            MemoryCard(title: "a", body: "Tiene seis años.", at: Date(timeIntervalSince1970: 1)),
            MemoryCard(title: "b", body: "Tiene siete años.", at: Date(timeIntervalSince1970: 2)),
            MemoryCard(title: "c", body: "Juega Zelda.", at: Date(timeIntervalSince1970: 3)),
            MemoryCard(title: "d", body: "Juega Zelda y Minecraft.", at: Date(timeIntervalSince1970: 4))
        ])]
        let found = MemoryConsolidator.suggestions(library, cosine: { _, _ in nil }, profile: nil)
        XCTAssertEqual(found.map(\.kind), [.update, .duplicate])
        XCTAssertEqual(found[0].result, "Tiene siete años.")
        found.forEach { library.apply($0) }
        XCTAssertEqual(library.groups[0].cards.map(\.body), ["Tiene siete años.", "Juega Zelda y Minecraft."])
        XCTAssertEqual(Set(library.retired.map(\.card.body)), ["Tiene seis años.", "Juega Zelda."])
        library.restore(library.retired.first { $0.card.body == "Tiene seis años." }!.id)
        XCTAssertTrue(library.groups[0].cards.contains { $0.body == "Tiene seis años." })
        XCTAssertEqual(MemoryConsolidator.union("Vive en Quilmes. Tiene un gato.", "Vive en Quilmes con su mamá."), "Vive en Quilmes con su mamá. Tiene un gato.")
        XCTAssertNil(MemoryConsolidator.relation("Le gusta el helado de crema.", "Le gusta el fútbol.", cosine: 0.7, profile: profile))
    }
}
