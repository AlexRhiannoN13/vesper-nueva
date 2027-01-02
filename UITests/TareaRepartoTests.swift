import XCTest

/// Una tarea en la que Claude le pasa lo sencillo a un modelo de otro proveedor: pide el permiso que falta, se elige el modelo y el reparto se ve.
/// Todo contra APIs de mentira. No sale nada a internet.
final class TareaRepartoTests: CharlaReal {
    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    private func reach(_ element: XCUIElement, _ what: String, tap: Bool = true) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "no está a mano: \(what)")
        if tap, element.exists, element.isHittable { element.tap() }
        sleep(2)
    }
    private func flip(_ element: XCUIElement, _ what: String) {
        reach(element, what, tap: false)
        clear(element)
        guard element.exists else { return }
        for _ in 0..<4 where element.value as? String == "0" {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            sleep(2)
        }
        XCTAssertEqual(element.value as? String, "1", "no se prendió: \(what)")
    }
    private var files: XCUIElement { app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Archivos'")).firstMatch }
    private func newTask() {
        go(to: "Tareas")
        reach(app.buttons["crear-tarea"], "crear")
        let ask = app.descendants(matching: .any).matching(identifier: "pedido-tarea").firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "falta el campo del pedido")
        write("Resumí mis notas", in: ask)
        reach(app.buttons["tarea-otro-modelo"], "elegir el modelo barato")
        let group = app.buttons["grupo-propio-libre"]
        XCTAssertTrue(group.waitForExistence(timeout: 10), "falta el proveedor en la lista")
        XCTAssertFalse(app.buttons["grupo-anthropic"].exists, "el que dirige no va en esta lista")
        let model = app.buttons["Usar bien"].firstMatch
        press(group, until: { model.exists }, "desplegar")
        press(model, until: { text(containing: "bien de Servidor propio").exists || button("bien de Servidor propio").exists }, "elegirlo")
    }

    func testReparto() {
        app.launch()
        XCTAssertTrue(app.buttons["Menú"].waitForExistence(timeout: 30))
        go(to: "Proveedores")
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

        newTask()
        XCTAssertTrue(text(containing: "no tiene permiso para recibir archivos").waitForExistence(timeout: 10), "tiene que decir qué falta")
        XCTAssertFalse(app.buttons["Empezar"].firstMatch.isEnabled, "sin permiso no empieza")
        note("falta el permiso")
        app.buttons["Cancelar"].firstMatch.tap()
        sleep(2)

        go(to: "Proveedores")
        reach(button("Servidor propio, "), "la ficha del otro")
        flip(files, "el permiso de archivos")
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)

        newTask()
        XCTAssertTrue(text(containing: "cuenta en el límite de la tarea").waitForExistence(timeout: 10))
        note("con otro modelo")
        app.buttons["Empezar"].firstMatch.tap()
        XCTAssertTrue(text(containing: "Resultado").waitForExistence(timeout: 120), "no terminó")
        let asked = text(containing: "Pedirle a bien de Servidor propio")
        for _ in 0..<8 where !asked.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(asked.exists, "no se ve el reparto")
        note("terminada")
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)

        go(to: "Gastos")
        for _ in 0..<8 where !app.buttons["Agente"].exists { app.swipeUp(velocity: .slow) }
        clear(app.buttons["Agente"])
        press(app.buttons["Agente"], until: { text(containing: "Pedidos a otro modelo").exists }, "ver por agente")
        note("Gastos por agente")
    }
}
