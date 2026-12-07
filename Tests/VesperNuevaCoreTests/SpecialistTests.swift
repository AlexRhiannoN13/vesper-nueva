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
        XCTAssertFalse(Feature.agents.onHome)
        XCTAssertEqual(HomeLayout.factoryOrder, ["chat", "images"])
    }
}
