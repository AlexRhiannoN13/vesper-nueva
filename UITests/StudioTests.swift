import XCTest

/// Studio en pantalla: crear un proyecto, darle indicaciones, anotar una decisión desde la ficha y desde la charla, preguntar por ella
/// y comprobar que el proyecto no sale del iPhone sin permiso. También conectar una «PC» de mentira. No sale nada a internet.
final class StudioTests: CharlaReal {
    private func fromMenu(_ name: String) {
        app.buttons["Menú"].tap()
        XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 10), "falta \(name) en el menú")
        sleep(1)
        app.buttons.matching(identifier: name).allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(3)
    }
    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func reach(_ element: XCUIElement, _ what: String, tap: Bool = true) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "no está a mano: \(what)")
        if tap, element.exists, element.isHittable { element.tap() }
        sleep(2)
    }

    func testStudio() {
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Studio")
        app.buttons["nuevo-proyecto"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        focus(name).typeText("Recetario")
        app.alerts.buttons["Crear"].tap()
        XCTAssertTrue(app.buttons["charla-del-proyecto"].waitForExistence(timeout: 15), "no se abrió el proyecto")
        reach(any("indicaciones-proyecto"), "las indicaciones")
        focus(any("indicaciones-proyecto")).typeText("Es una app de recetas")
        reach(any("nota-proyecto"), "una nota")
        focus(any("nota-proyecto")).typeText("Las fotos van en JPEG")
        app.buttons["Guardar la nota"].tap()
        XCTAssertTrue(text(containing: "Las fotos van en JPEG").waitForExistence(timeout: 10))
        note("Proyecto")
        for _ in 0..<8 where !app.buttons["charla-del-proyecto"].isHittable { app.swipeDown(velocity: .slow) }
        app.buttons["charla-del-proyecto"].tap()
        sleep(4)
        XCTAssertTrue(text(containing: "Recetario · ").waitForExistence(timeout: 15), "el encabezado tiene que decir el proyecto")
        say("Decisión: el botón principal es verde", wait: 60, step: "anotar en la charla")
        XCTAssertTrue(text(containing: "quedó anotado en «Recetario»").exists)
        say("¿De qué color es el botón principal?", step: "preguntar por lo decidido")
        XCTAssertTrue(button("recuerdos que consulté").exists || text(containing: "Consulté el proyecto").exists, "falta decir que consultó el proyecto")
        note("charla del proyecto")
        back()

        fromMenu("Proveedores")
        reach(button("Conectar tu PC"), "la PC")
        any("direccion-pc").tap()
        focus(any("direccion-pc")).typeText("127.0.0.1:8098/propio")
        app.buttons["Conectar"].firstMatch.tap()
        sleep(3)
        XCTAssertTrue(text(containing: "Mi PC, con Ollama").waitForExistence(timeout: 10), "no quedó como proveedor")
        note("PC conectada")
        app.buttons["Listo"].firstMatch.tap()
        sleep(1)
        back()

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Studio")
        let saved = app.buttons["Proyecto Recetario"]
        XCTAssertTrue(saved.waitForExistence(timeout: 20), "se perdió el proyecto")
        saved.tap()
        sleep(2)
        for _ in 0..<6 where !text(containing: "el botón principal es verde").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(text(containing: "el botón principal es verde").exists, "se perdió la decisión")
    }
}
