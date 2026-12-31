import XCTest
@testable import VesperNuevaCore

/// La búsqueda de recuerdos con los parecidos que dio Granite Embedding 278M Q8_0, guardados: mide aciertos y recuerdos de más sin correr el modelo.
/// Los datos salen de Tools/Laboratorio/parecidos.sh. Si alguien toca los umbrales y empeora, esto avisa.
final class RecallQualityTests: XCTestCase {
    private struct Battery: Decodable {
        struct Card: Decodable { var group: String, text: String }
        struct Ask: Decodable { var question: String, answer: Int, cosines: [Int] }
        var cards: [Card]
        var asks: [Ask]
    }
    private let granite = EmbeddingProfile(id: "granite", floor: 0.48, ceiling: 0.72, duplicate: 0.88, cardFloor: 0.44, cardCeiling: 0.76)

    func testFindsWithoutBringingTooMuch() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Datos/parecidos-granite.json")
        let batteries = try JSONDecoder().decode([Battery].self, from: Data(contentsOf: file))
        var asked = 0, first = 0, found = 0, others = 0, extra = 0
        for (number, battery) in batteries.enumerated() {
            let chunks = battery.cards.enumerated().map { MemoryChunk(id: Int64($0.offset), kind: .card, ref: "f\($0.offset)", threadID: nil, title: $0.element.group, text: $0.element.text, at: Date(timeIntervalSince1970: 0)) }
            var row = (first: 0, found: 0, extra: 0), missed: [String] = [], brought: [String] = []
            for ask in battery.asks {
                let hits = MemoryRecall.rank(question: ask.question, lexical: [], semantic: zip(chunks, ask.cosines.map { Float($0) / 1000 }).map { ($0, $1) }, profile: granite)
                if ask.answer >= 0 {
                    asked += 1
                    if hits.first?.chunk.id == Int64(ask.answer) { row.first += 1 }
                    if hits.contains(where: { $0.chunk.id == Int64(ask.answer) }) { row.found += 1 } else { missed.append(ask.question) }
                } else {
                    others += 1
                    if let hit = hits.first { row.extra += 1; brought.append(ask.question + " → " + hit.chunk.text) }
                }
            }
            print("RESULTADO memoria batería \(number + 1): primera \(row.first), encontró \(row.found) de \(battery.asks.filter { $0.answer >= 0 }.count); de más \(row.extra) de \(battery.asks.filter { $0.answer < 0 }.count). No encontró: \(missed). De más: \(brought)")
            first += row.first; found += row.found; extra += row.extra
        }
        print("RESULTADO memoria total: primera \(first), encontró \(found) de \(asked); de más \(extra) de \(others)")
        XCTAssertGreaterThanOrEqual(Double(found) / Double(asked), 0.90)
        XCTAssertGreaterThanOrEqual(Double(first) / Double(asked), 0.84)
        XCTAssertLessThanOrEqual(Double(extra) / Double(others), 0.30)
    }

    /// Lo mismo con charlas anteriores: 280 intercambios guardados, una pregunta que vuelve sobre 30 de ellos y 30 que no tienen nada que ver.
    func testOldChats() throws {
        struct Battery: Decodable {
            struct Ask: Decodable { var buscada: Int, texto: String, parecidos: [Int] }
            var charlas: [String], preguntas: [Ask]
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Datos/charlas-granite.json")
        let battery = try JSONDecoder().decode(Battery.self, from: Data(contentsOf: file))
        let chunks = battery.charlas.enumerated().map { MemoryChunk(id: Int64($0.offset), kind: .chat, ref: "c\($0.offset)", threadID: "t\($0.offset)", title: "Charla", text: $0.element, at: Date(timeIntervalSince1970: 0)) }
        var first = 0, noise = 0, extra = 0
        for ask in battery.preguntas {
            let hits = MemoryRecall.rank(question: ask.texto, lexical: [], semantic: zip(chunks, ask.parecidos.map { Float($0) / 1000 }).map { ($0, $1) }, profile: granite)
            if ask.buscada >= 0 {
                if hits.first?.chunk.id == Int64(ask.buscada) { first += 1 }
                noise += hits.filter { $0.chunk.id != Int64(ask.buscada) }.count
            } else if !hits.isEmpty { extra += 1 }
        }
        print("RESULTADO charlas: primera \(first) de 30, otras charlas arrastradas \(noise), de más \(extra) de 30")
        XCTAssertGreaterThanOrEqual(first, 28)
        XCTAssertLessThanOrEqual(noise, 9)
        XCTAssertLessThanOrEqual(extra, 3)
    }

    func testKindOfQuestion() {
        for text in ["hola che, todo bien?", "jajaja buenísimo", "ok, perfecto", "gracias, me re sirvió"] { XCTAssertTrue(AskKind.isSmallTalk(text), text) }
        for text in ["¿qué es pilates?", "explicame qué es un sprite", "¿cómo se hace el pan?", "traducí al inglés: la casa es grande", "corregí esta frase: me fui a el cine"] { XCTAssertTrue(AskKind.isGeneral(text), text) }
        for text in ["¿por qué voy a pilates?", "¿cuántos años tiene la nena?", "¿cómo se llama la maestra?", "¿dónde dejé los presupuestos?", "¿a dónde pensábamos ir?", "¿cuál es la clave de la alarma?"] {
            XCTAssertFalse(AskKind.isGeneral(text), text)
            XCTAssertFalse(AskKind.isSmallTalk(text), text)
        }
    }
}
