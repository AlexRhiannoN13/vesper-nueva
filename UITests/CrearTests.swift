import XCTest

/// La voz de ElevenLabs y crear una imagen y un video con xAI, contra APIs de mentira: la clave, las voces de la cuenta, elegir y probar una,
/// el precio en el botón, la galería y el gasto anotado. No sale nada a internet.
final class CrearTests: CharlaReal {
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

    func testCrear() {
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        fromMenu("Proveedores")
        flip(app.switches["Usar modelos de afuera"], "la llave general")
        reach(button("xAI, "), "la ficha de xAI")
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

        reach(button("Voces: ElevenLabs"), "las voces")
        let voiceKey = app.secureTextFields["Clave de ElevenLabs"]
        reach(voiceKey, "la clave de ElevenLabs")
        focus(voiceKey).typeText("clave-de-prueba")
        app.buttons["Guardar y leer voces"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Elegir la voz Sofía"].waitForExistence(timeout: 30), "no leyó las voces de la cuenta")
        XCTAssertTrue(text(containing: "créditos de").exists, "falta lo que queda")
        reach(app.buttons["Elegir la voz Sofía"], "elegir a Sofía")
        note("voz elegida")
        reach(app.buttons["Probar la voz Sofía"], "probarla")
        sleep(6)
        XCTAssertFalse(text(containing: "Sigo con la voz").exists)
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)
        back()

        fromMenu("Configuración")
        reach(app.buttons["voces-de-afuera"], "la voz en Configuración", tap: false)
        XCTAssertTrue(text(containing: "Sofía").exists, "no quedó elegida")
        note("Voz en Configuración")
        back()

        fromMenu("Imágenes")
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Ej.: un faro'")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.tap()
        focus(ask).typeText("Un faro")
        reach(app.buttons["con-que-crear"], "con qué crear")
        button("Grok Imagine 2").tap()
        sleep(2)
        note("Imagen con precio")
        reach(app.buttons["crear-afuera"], "crear la imagen", tap: false)
        XCTAssertTrue(app.buttons["crear-afuera"].label.contains("US$ 0,04"), "el precio va en el botón: \(app.buttons["crear-afuera"].label)")
        app.buttons["crear-afuera"].tap()
        XCTAssertTrue(text(containing: "Lista · Grok Imagine 2").waitForExistence(timeout: 30), "no llegó la imagen")
        for _ in 0..<6 where !app.buttons["Video"].isHittable { app.swipeDown(velocity: .slow) }
        app.buttons["Video"].tap()
        sleep(2)
        reach(app.buttons["crear-afuera"], "crear el video", tap: false)
        XCTAssertTrue(app.buttons["crear-afuera"].label.contains("US$ 0,10"), app.buttons["crear-afuera"].label)
        app.buttons["crear-afuera"].tap()
        XCTAssertTrue(text(containing: "Listo · Grok Video").waitForExistence(timeout: 60), "no llegó el video")
        note("Imagen y video hechos")
        back()

        fromMenu("Gastos")
        for _ in 0..<8 where !text(containing: "En qué se fue este mes").exists { app.swipeUp(velocity: .slow) }
        note("Gastos con voz, imágenes y videos")
    }
}
