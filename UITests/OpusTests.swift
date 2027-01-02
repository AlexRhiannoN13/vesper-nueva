import XCTest

/// Dejar Opus 5.6 contestando, de punta a punta y contra un Anthropic de mentira: clave, crédito mensual, prueba sin gasto,
/// una herramienta prendida, el perfil que pide permiso para subir el tope, la respuesta con fuentes y el gasto repartido. No sale nada a internet.
final class OpusTests: CharlaReal {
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

    func testOpus() {
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Proveedores")
        flip(app.switches["Usar modelos de afuera"], "la llave general")
        note("Proveedores, con los perfiles")

        // Subir el tope por consulta no pasa solo: pregunta.
        reach(button("Perfil Máxima potencia"), "el perfil")
        let raise = button("Subir el tope por consulta a US$ 0,80")
        XCTAssertTrue(raise.waitForExistence(timeout: 10), "tenía que preguntar antes de subir el tope")
        note("pregunta antes de subir el tope")
        raise.tap()
        sleep(1)
        XCTAssertTrue(button("Perfil Máxima potencia, elegido").exists)

        reach(button("Anthropic, "), "la ficha de Anthropic")
        let secret = app.secureTextFields["Clave"]
        reach(secret, "la clave")
        focus(secret).typeText("clave-de-prueba")
        app.buttons["Guardar y leer modelos"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Clave aceptada").waitForExistence(timeout: 30), "no leyó los modelos")

        reach(button("Anotar un crédito que se renueva"), "el crédito mensual")
        let amount = app.textFields["Por mes"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10), "falta el monto")
        amount.tap()
        focus(amount).typeText("100")
        flip(app.switches["Ya comprobé que está acreditado"], "acreditado")
        app.buttons["Guardar"].firstMatch.tap()
        sleep(2)
        reach(button("Probar sin gastar"), "la prueba")
        note("ficha de Anthropic")
        for _ in 0..<8 where !text(containing: "No gasté nada").exists { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(text(containing: "No gasté nada").waitForExistence(timeout: 20), "la prueba no contestó")

        reach(app.buttons["ver-modelos"], "los modelos")
        reach(app.buttons["Configurar Claude Opus 5.6"], "Opus 5.6")
        flip(app.switches["herramienta-search"], "la búsqueda")
        note("Opus 5.6 por dentro")
        app.buttons.matching(identifier: "Listo").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(2)
        app.buttons["Cerrar"].firstMatch.tap()
        sleep(2)
        for _ in 0..<8 where !(app.buttons["usar-opus"].exists && app.buttons["usar-opus"].isHittable) { app.swipeDown(velocity: .slow) }
        app.buttons["usar-opus"].tap()
        sleep(1)
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)
        back()

        openChat()
        XCTAssertTrue(app.buttons["Quién contesta: Manual"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["aviso-manual"].exists, "no tenía que faltar nada")
        say("¿Qué hay de nuevo?", wait: 90, step: "contesta Opus")
        XCTAssertTrue(text(containing: "Recibí tu pregunta").exists, "no contestó")
        XCTAssertTrue(button("Anthropic · remoto").exists, "falta decir quién contestó")
        XCTAssertTrue(button("Busqué en internet").exists, "faltan las fuentes")
        say("¿Y algo más?", wait: 90, step: "segunda vuelta")
        back()

        fromMenu("Gastos")
        for _ in 0..<8 where !text(containing: "En qué se fue este mes").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(text(containing: "de US$ 100,00").exists, "falta el crédito con lo que queda")
        XCTAssertTrue(text(containing: "A este ritmo").exists, "falta la proyección")
        note("Gastos, repartidos")
    }
}
