import XCTest
@testable import VesperNuevaCore

final class PastTalkTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }
    /// Miércoles 30 de diciembre de 2026, 15:00.
    private var now: Date { day(2026, 12, 30, 15) }
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func read(_ text: String) -> PastTalk? { PastTalk.read(text, now: now, timeZone: zone) }

    func testReadsDates() throws {
        let cases: [(String, Date, Date)] = [
            ("¿de qué hablamos ayer?", day(2026, 12, 29), day(2026, 12, 30)),
            ("¿qué te conté anteayer?", day(2026, 12, 28), day(2026, 12, 29)),
            ("¿qué dijimos antes de ayer?", day(2026, 12, 28), day(2026, 12, 29)),
            ("¿te acordás qué te dije anoche?", day(2026, 12, 29, 18), day(2026, 12, 30, 5)),
            ("¿de qué charlamos el martes?", day(2026, 12, 29), day(2026, 12, 30)),
            ("¿de qué charlamos el miércoles?", day(2026, 12, 23), day(2026, 12, 24)),
            ("¿qué me recomendaste el sábado pasado?", day(2026, 12, 26), day(2026, 12, 27)),
            ("¿qué te conté el finde?", day(2026, 12, 26), day(2026, 12, 28)),
            ("¿qué te conté el fin de semana?", day(2026, 12, 26), day(2026, 12, 28)),
            ("¿de qué hablamos la semana pasada?", day(2026, 12, 21), day(2026, 12, 28)),
            ("¿qué me dijiste el martes de la semana pasada?", day(2026, 12, 22), day(2026, 12, 23)),
            ("¿de qué hablamos esta semana?", day(2026, 12, 28), now),
            ("¿qué te pedí el mes pasado?", day(2026, 11, 1), day(2026, 12, 1)),
            ("¿qué dijiste en octubre?", day(2026, 10, 1), day(2026, 11, 1)),
            ("¿qué te conté el 14 de marzo?", day(2026, 3, 14), day(2026, 3, 15)),
            ("¿qué te conté el 31 de diciembre?", day(2025, 12, 31), day(2026, 1, 1)),
            ("¿de qué hablamos hace dos días?", day(2026, 12, 28), day(2026, 12, 29)),
            ("ayer, ¿de qué hablamos?", day(2026, 12, 29), day(2026, 12, 30)),
            ("contame lo que hablamos ayer", day(2026, 12, 29), day(2026, 12, 30)),
            ("¿hablamos ayer?", day(2026, 12, 29), day(2026, 12, 30)),
            ("¿en qué quedamos ayer?", day(2026, 12, 29), day(2026, 12, 30)),
            ("¿te acordás de lo que te conté el sábado?", day(2026, 12, 26), day(2026, 12, 27)),
            ("¿de qué hablamos hace una semana?", day(2026, 12, 20), day(2026, 12, 27))
        ]
        for (text, start, end) in cases {
            let range = try XCTUnwrap(read(text)?.range, text)
            XCTAssertEqual(range.start, start, text)
            XCTAssertEqual(range.end, end, text)
            XCTAssertEqual(read(text)?.topic, [], text)
        }
        XCTAssertNil(try XCTUnwrap(read("¿de qué hablamos la última vez?")).range)
    }

    func testTopicSurvives() throws {
        XCTAssertEqual(try XCTUnwrap(read("¿qué te conté ayer del auto?")).topic, ["auto"])
        XCTAssertEqual(try XCTUnwrap(read("¿qué me recomendaste la semana pasada para la espalda?")).topic, MemoryRecall.contentWords("espalda"))
    }

    func testOrdinaryTalkDoesNotSearch() {
        for text in ["ayer fui al cine", "¿qué hago mañana?", "¿cómo salió Boca ayer?", "el martes tengo turno con el médico", "te dije que no me gusta el tomate", "¿cuándo es la próxima luna llena?",
                     "ayer me dijiste cualquier cosa", "poneme una alarma el martes", "¿qué dijo el presidente ayer?", "explicame la semana de Mayo", "la última vez que fui a Bariloche nevaba",
                     "Ayer le dije a mi novia que no la quería ver, ¿cómo le pido perdón?", "Le dije a mi jefe que hoy no iba, ¿estuve mal?", "Quedamos con Raúl en vernos el viernes, ¿qué me pongo?",
                     "Ayer pedí una pizza y llegó fría, ¿puedo reclamar?", "Pedí un préstamo en marzo, ¿cuánto me falta pagar?", "Pedí turno para el lunes, ¿qué estudios llevo?", "¿a qué hora quedamos el viernes?"] {
            XCTAssertNil(read(text), text)
        }
    }

    private func database() throws -> ChatDatabase {
        let db = try ChatDatabase(path: ":memory:")
        var archive = ChatArchive()
        func say(_ asked: String, _ said: String, _ at: Date) {
            archive.append(ChatMessage(role: .user, text: asked, at: at))
            archive.append(ChatMessage(role: .assistant, text: said, at: at.addingTimeInterval(20)))
        }
        say("el Corsa hace ruido al frenar", "Pueden ser las pastillas.", day(2026, 12, 22, 10))
        say("quiero plantar un limonero", "En maceta grande y con sol.", day(2026, 12, 29, 11))
        say("me duele la espalda", "Probá moverte cada una hora.", day(2026, 12, 29, 20))
        _ = try db.merge(archive: archive, library: MemoryLibrary())
        return db
    }

    func testFindsTheDayAndTheTopic() throws {
        let db = try database()
        let yesterday = try XCTUnwrap(read("¿de qué hablamos ayer?"))
        var found = try db.talked(in: yesterday.range, excluding: [], query: nil, model: nil)
        XCTAssertEqual(found.count, 2)
        var picked = PastTalk.pick(yesterday, from: found, profile: nil)
        XCTAssertEqual(picked.hits.count, 2)
        XCTAssertTrue(picked.hits[0].chunk.text.contains("limonero"), "En orden de reloj")
        let note = PastTalk.note(yesterday, hits: picked.hits, onTopic: picked.onTopic, total: found.count, timeZone: zone)
        XCTAssertTrue(note.contains("martes 29 de diciembre, 11:00"), note)
        XCTAssertFalse(note.contains("Corsa"))

        let topic = try XCTUnwrap(read("¿qué te conté ayer de la espalda?"))
        picked = PastTalk.pick(topic, from: found, profile: nil)
        XCTAssertEqual(picked.hits.map { $0.chunk.text.contains("espalda") }, [true])

        let missing = try XCTUnwrap(read("¿qué te conté ayer del auto?"))
        picked = PastTalk.pick(missing, from: found, profile: nil)
        XCTAssertFalse(picked.onTopic)
        XCTAssertTrue(PastTalk.note(missing, hits: picked.hits, onTopic: false, total: 2, timeZone: zone).contains("si no está, decilo"))

        let empty = try XCTUnwrap(read("¿de qué hablamos el sábado?"))
        found = try db.talked(in: empty.range, excluding: [], query: nil, model: nil)
        XCTAssertTrue(found.isEmpty)
        XCTAssertTrue(PastTalk.note(empty, hits: [], onTopic: true, total: 0, timeZone: zone).contains("sin inventar"))

        let last = try db.talked(in: nil, excluding: [], query: nil, model: nil)
        XCTAssertEqual(last.count, 2, "Lo del último día")
    }

    func testVisibleMessagesAreNotRepeated() throws {
        let db = try database()
        let all = try db.talked(in: nil, excluding: [], query: nil, model: nil)
        let left = try db.talked(in: nil, excluding: [all[0].chunk.ref], query: nil, model: nil)
        XCTAssertEqual(left.map(\.chunk.ref), [all[1].chunk.ref])
    }

    func testALongMonthFitsInTheNote() throws {
        let chunks = (0..<300).map { i in
            (chunk: MemoryChunk(id: Int64(i), kind: .chat, ref: "\(i)", threadID: nil, title: "", text: String(repeating: "palabra ", count: 100), at: day(2026, 11, 1).addingTimeInterval(Double(i) * 8000)), cosine: Float?.none)
        }
        let talk = try XCTUnwrap(read("¿de qué hablamos en noviembre?"))
        let (hits, _) = PastTalk.pick(talk, from: chunks, profile: nil)
        XCTAssertEqual(hits.count, PastTalk.maxLines)
        XCTAssertEqual(hits.first?.chunk.id, 0)
        XCTAssertEqual(hits.last?.chunk.id, 299)
        XCTAssertLessThanOrEqual(PastTalk.note(talk, hits: hits, onTopic: true, total: 300, timeZone: zone, maxCharacters: 2000).count, 2100)
    }
}
