import XCTest
@testable import VesperNuevaCore

final class SpecialistTests: XCTestCase {
    func testActiveOnlyAfterARealListo() {
        var board = SpecialistBoard()
        XCTAssertEqual(board.agendaBadge, "Sin probar")
        XCTAssertTrue(board.agendaEnabled)
        board.noteAgenda("No quedó. el iPhone no dejó usar el Calendario.")
        XCTAssertEqual(board.agendaBadge, "Sin probar")
        board.noteAgenda("Todavía no. Falta la hora.")
        XCTAssertFalse(board.agendaProven)
        board.noteAgenda("Listo, alarma para el lunes 7 de diciembre, 08:00. Suena aunque esté en silencio.")
        XCTAssertEqual(board.agendaBadge, "Activo")
        board.agendaEnabled = false
        XCTAssertEqual(board.agendaBadge, "Apagado")
        XCTAssertTrue(board.agendaProven, "Apagar no borra la prueba")
        XCTAssertFalse(SpecialistBoard.agendaOff.hasPrefix("Listo"))
    }

    func testAgentsIsARealMenuEntry() {
        XCTAssertEqual(Feature.menuFeatures, [.agents, .models, .settings])
        XCTAssertFalse(Feature.agents.onHome == false)
        XCTAssertTrue(Feature.agents.onHome)
        XCTAssertTrue(Feature.settings.onHome)
        XCTAssertEqual(HomeLayout.factoryOrder, ["chat", "images", "agents", "settings"])
    }

    func testImageAskTakesThePromptAndLeavesAgendaAlone() {
        XCTAssertEqual(ImageAsk.extract("Creame una imagen de una ciudad futurista de noche"), "una ciudad futurista de noche")
        XCTAssertEqual(ImageAsk.extract("Dibujame un faro al atardecer"), "un faro al atardecer")
        XCTAssertNil(ImageAsk.extract("creame un recordatorio de comprar leche"))
        XCTAssertNil(ImageAsk.extract("poneme una alarma a las 8"))
    }

    func testOldBoardKeepsAgendaWhenImagesArrive() {
        let old = #"{"agendaEnabled":false,"agendaProven":true,"agendaLast":"Listo"}"#.data(using: .utf8)!
        let board = try? JSONDecoder().decode(SpecialistBoard.self, from: old)
        XCTAssertEqual(board?.agendaEnabled, false)
        XCTAssertEqual(board?.agendaProven, true)
        XCTAssertEqual(board?.imagesBadge, "Sin probar")
    }
}
