import XCTest

/// Una tarea por etapas en pantalla, contra un Anthropic de mentira: crearla con su límite, verla repartir trabajo, aprobar lo que pide, leer el resultado
/// y el archivo, y encontrarla al volver a abrir. No sale nada a internet.
final class TareasTests: CharlaReal {
    private func fromMenu(_ name: String) {
        app.buttons["Menú"].tap()
        XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 10), "falta \(name) en el menú")
        sleep(1)
        app.buttons.matching(identifier: name).allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(3)
    }
    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    private func reach(_ element: XCUIElement, _ what: String, tap: Bool = true) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "no está a mano: \(what)")
        if tap, element.exists, element.isHittable { element.tap() }
        sleep(2)
    }
    private func flip(_ element: XCUIElement, _ what: String) {
        reach(element, what, tap: false)
        guard element.exists else { return }
        // Un toque mientras la lista todavía se desliza solo la frena.
        for _ in 0..<4 where element.value as? String == "0" {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            sleep(2)
        }
        XCTAssertEqual(element.value as? String, "1", "no se prendió: \(what)")
    }

    func testTarea() {
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Tareas")
        XCTAssertTrue(text(containing: "Usar modelos de afuera").waitForExistence(timeout: 10), "sin permiso tiene que decir qué falta")
        XCTAssertFalse(app.buttons["crear-tarea"].exists)
        note("Tareas, sin nada prendido")
        back()

        fromMenu("Proveedores")
        flip(app.switches["Usar modelos de afuera"], "la llave general")
        reach(button("Anthropic, "), "la ficha de Anthropic")
        let secret = app.secureTextFields["Clave"]
        reach(secret, "la clave")
        focus(secret).typeText("clave-de-prueba")
        app.buttons["Guardar y leer modelos"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Clave aceptada").waitForExistence(timeout: 30))
        let amount = app.textFields["Saldo que ves hoy"]
        reach(amount, "el saldo")
        focus(amount).typeText("20")
        reach(app.buttons["Anotar el saldo"], "anotar")
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)
        back()

        fromMenu("Tareas")
        reach(app.buttons["crear-tarea"], "crear")
        let ask = app.descendants(matching: .any).matching(identifier: "pedido-tarea").firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "falta el campo del pedido")
        ask.tap()
        focus(ask).typeText("Resumí mis notas")
        flip(app.switches["Proponer recordatorios y eventos"], "la agenda")
        note("Nueva tarea")
        app.buttons["Empezar"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Necesito tu sí").waitForExistence(timeout: 90), "no llegó a pedir el sí")
        note("espera el sí")
        XCTAssertTrue(text(containing: "Revisar el resumen").exists, "tiene que decir qué va a crear")
        XCTAssertTrue(text(containing: "Ayudantes").exists || app.staticTexts["Ayudantes"].exists)
        app.buttons["No"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Resultado").waitForExistence(timeout: 60), "no terminó")
        note("terminada")
        XCTAssertTrue(text(containing: "dijo que no").exists, "el no tiene que llegar")
        reach(button("resumen.md"), "el archivo")
        note("archivo")
        app.buttons.matching(identifier: "Listo").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(2)
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)
        XCTAssertTrue(button("Tarea Resumí mis notas, Terminada").exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Tareas")
        XCTAssertTrue(button("Tarea Resumí mis notas, Terminada").waitForExistence(timeout: 20), "se perdió la tarea")
        back()
        fromMenu("Gastos")
        for _ in 0..<8 where !app.buttons["Agente"].exists { app.swipeUp(velocity: .slow) }
        app.buttons["Agente"].tap()
        sleep(1)
        note("Gastos por agente")
        XCTAssertTrue(text(containing: "director").exists && text(containing: "verificacion").exists, "falta el gasto de cada agente")
    }
}
