import XCTest

/// Una tarea que crea una imagen, contra un Anthropic y un xAI de mentira: el precio antes de empezar, el sí con la descripción entera,
/// la imagen guardada en la tarea y vista por quien la dirige. No sale nada a internet.
final class TareaImagenTests: CharlaReal {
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

    private func connect(_ name: String) {
        reach(button("\(name), "), "la ficha de \(name)")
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
    }

    func testImagenEnUnaTarea() {
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Proveedores")
        flip(app.switches["Usar modelos de afuera"], "la llave general")
        connect("Anthropic")
        for _ in 0..<4 { app.swipeDown() }
        connect("xAI")
        back()

        fromMenu("Tareas")
        reach(app.buttons["crear-tarea"], "crear")
        let ask = app.descendants(matching: .any).matching(identifier: "pedido-tarea").firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "falta el campo del pedido")
        ask.tap()
        focus(ask).typeText("Hacé una tapa")
        flip(app.switches["tarea-imagenes"], "las imágenes")
        reach(text(containing: "US$ 0,04 cada una"), "el precio", tap: false)
        note("precio antes de empezar")
        app.buttons["Empezar"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Necesito tu sí").waitForExistence(timeout: 90), "no llegó a pedir el sí")
        XCTAssertTrue(text(containing: "US$ 0,04: «Una panadería al amanecer»").exists, "el pedido tiene que decir el precio y qué va a crear")
        note("espera el sí")
        app.buttons["Sí, hacelo"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Vi 1 imagen").waitForExistence(timeout: 90), "no la vio")
        note("terminada")
        reach(button("tapa final.jpg"), "la imagen")
        XCTAssertTrue(app.images["Imagen tapa final.jpg"].waitForExistence(timeout: 10), "no se abrió")
        note("la imagen")
    }
}
