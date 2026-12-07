import XCTest
@testable import VesperNuevaCore

final class MemoryTests: XCTestCase {
    func testMemorizePicksTheGroupAndDoesNotFireMidChat() {
        let order = MemoryAsk.extract("Memorizar algo de Mora: le gusta el helado de crema Oreo")
        XCTAssertEqual(order?.group, "Mora")
        XCTAssertEqual(order?.body, "le gusta el helado de crema Oreo")
        XCTAssertEqual(MemoryAsk.extract("Memorizá algo de Mora, juega Zelda")?.group, "Mora")
        XCTAssertEqual(MemoryTitle.groupName(hint: nil, body: "Mora es mi sobrina y ahijada"), "Mora")
        XCTAssertEqual(MemoryTitle.display("Mora 2"), "Mora")
        XCTAssertNil(MemoryAsk.extract("hoy no quiero memorizar nada de eso"))
        XCTAssertNil(MemoryAsk.extract("Memorizar"))
    }

    func testSamePersonStaysOneGroupAndNothingIsOverwritten() {
        var library = MemoryLibrary()
        let first = library.admit(group: "Mora", title: "Es la sobrina", body: "Es la sobrina y ahijada. Tiene seis años.")
        XCTAssertTrue(first.hasPrefix("Listo"))
        let second = library.admit(group: "Mora 2", title: "Helado", body: "Le gusta el helado de crema Oreo.")
        XCTAssertTrue(second.contains("No pisé"))
        XCTAssertEqual(library.groups.count, 1)
        XCTAssertEqual(library.groups[0].cards.count, 2)
        XCTAssertEqual(library.groups[0].name, "Mora")
        let again = library.admit(group: "Mora", title: "Otra", body: "Le gusta el helado de crema Oreo.")
        XCTAssertTrue(again.contains("ya está"))
        XCTAssertEqual(library.groups[0].cards.count, 2)
    }

    func testQuestionPullsOnlyTheMatchingPiece() {
        var library = MemoryLibrary()
        _ = library.admit(group: "Mora", title: "Datos", body: "Es la sobrina y ahijada. Tiene seis años.")
        _ = library.admit(group: "Mora", title: "Helado", body: "Le gusta el helado de crema Oreo, el chocolate y el dulce de leche.")
        _ = library.admit(group: "Mora", title: "Juegos", body: "Juega Minecraft y Zelda.")
        let ice = MemoryLookup.note(question: "qué helado le gusta a Mora", library: library)
        XCTAssertTrue(ice?.contains("Oreo") == true)
        XCTAssertFalse(ice?.contains("Minecraft") == true)
        XCTAssertFalse(ice?.contains("seis años") == true)
        let games = MemoryLookup.note(question: "a qué juega Mora", library: library)
        XCTAssertTrue(games?.contains("Minecraft") == true)
        XCTAssertFalse(games?.contains("Oreo") == true)
        XCTAssertNil(MemoryLookup.note(question: "hola, cómo estás", library: library))
        library.enabled = false
        XCTAssertNil(MemoryLookup.note(question: "qué helado le gusta a Mora", library: library))
    }
}
