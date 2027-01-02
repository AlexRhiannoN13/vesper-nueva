import XCTest

/// Automático e Híbrido, contra el servidor de mentira sin costo: lo simple se queda, lo difícil sale, y en Híbrido el iPhone resume antes.
final class ModosTests: CharlaReal {
    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    private func last(_ part: String) -> XCUIElement? { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).allElementsBoundByIndex.last(where: \.isHittable) }
    private func proveedores() {
        app.buttons["Menú"].tap()
        XCTAssertTrue(app.buttons["Proveedores"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        app.buttons.matching(identifier: "Proveedores").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(3)
    }
    private func pick(_ title: String) {
        app.buttons["Charlas"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "falta la charla \(title)")
        row.tap()
        sleep(3)
    }
    private func mode(_ from: String, _ to: String) {
        app.buttons["Quién contesta: \(from)"].tap()
        sleep(1)
        let choice = app.buttons.matching(NSPredicate(format: "label == %@", to)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 20), "no se abrió el menú")
        choice.tap()
        sleep(2)
        XCTAssertTrue(app.buttons["Quién contesta: \(to)"].exists, "no cambió a \(to)")
    }

    func testModos() {
        app.launch()
        openChat()
        back()
        proveedores()
        let master = app.switches["Usar modelos de afuera"]
        XCTAssertTrue(master.waitForExistence(timeout: 10))
        if master.value as? String == "0" { master.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        sleep(1)
        XCTAssertTrue(button("Modo Automático").exists)
        button("Modo Automático").tap()
        sleep(1)
        XCTAssertTrue(text(containing: "Puede elegir entre: Servidor propio").exists, "falta decir a quién autorizaste")
        note("Proveedores, en Automático")
        back()

        openChat()
        say("Hola, ¿cómo andás?", wait: 900, step: "simple, en Automático")
        XCTAssertNotNil(last("En el iPhone · automático"), "lo simple se queda")
        say("Analizá a fondo las ventajas y desventajas de dos arquitecturas de software", wait: 120, step: "difícil, en Automático")
        XCTAssertTrue(text(containing: "Recibí tu pregunta").exists, "lo difícil tenía que salir")
        let stamp = last("Servidor propio · automático")
        XCTAssertNotNil(stamp)
        stamp?.tap()
        sleep(1)
        note("por qué salió")
        XCTAssertTrue(text(containing: "difícil").exists, "falta el porqué")

        // Una charla que el iPhone nunca resumió: la lee, la resume y viaja eso. En la Mac de prueba son varios minutos.
        mode("Automático", "Híbrido")
        pick("Charla mediana")
        say("Analizá a fondo las ventajas y desventajas de lo que venimos hablando", wait: 1700, step: "difícil, en Híbrido")
        XCTAssertTrue(text(containing: "Recibí tu pregunta").exists, "tenía que salir")
        let brief = last("Servidor propio · híbrido")
        XCTAssertNotNil(brief)
        brief?.tap()
        sleep(1)
        note("qué viajó en Híbrido")
        XCTAssertTrue(text(containing: "el resumen que hizo el iPhone").exists, "no mandó el resumen del iPhone")
        pick("Charla de antes")
        mode("Híbrido", "Local")
    }
}
