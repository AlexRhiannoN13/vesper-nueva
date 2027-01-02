import XCTest

/// Modelos de afuera, contra un servidor de mentira en la misma máquina: prender, probar la clave, elegir modelo, anotar un saldo,
/// contestar, que se vea el costo, que una falla termine en el iPhone y que todo siga en Local. No sale nada a internet.
final class ProveedoresTests: CharlaReal {
    private func fromMenu(_ name: String) {
        app.buttons["Menú"].tap()
        XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 10), "falta \(name) en el menú")
        sleep(1)
        app.buttons.matching(identifier: name).allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(3)
    }
    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    /// Baja hasta que se pueda tocar.
    private func reach(_ element: XCUIElement, _ what: String, up: Bool = true) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { if up { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) } }
        XCTAssertTrue(element.exists && element.isHittable, "no está a mano: \(what)")
        if element.exists, element.isHittable { element.tap() }
        sleep(2)
    }
    private func choose(_ model: String) {
        fromMenu("Proveedores")
        reach(app.buttons["elegir-modelo"], "elegir el modelo")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "falta el buscador")
        search.tap()
        search.typeText(model)
        sleep(2)
        let exact = button("Usar «\(model)» tal cual"), known = app.buttons["Usar \(model)"].firstMatch
        if known.exists { known.tap() } else { XCTAssertTrue(exact.exists, "no aparece \(model)"); if exact.exists { exact.tap() } }
        sleep(2)
        back()
    }

    func testProveedores() {
        app.launch()
        openChat()
        XCTAssertTrue(app.buttons["Quién contesta: Local"].waitForExistence(timeout: 20), "de fábrica tiene que ser Local")
        back()

        fromMenu("Proveedores")
        note("Proveedores, apagado")
        let master = app.switches["Usar modelos de afuera"]
        XCTAssertTrue(master.waitForExistence(timeout: 10))
        XCTAssertEqual(master.value as? String, "0", "viene apagado")
        // El interruptor está a la derecha: tocar el medio de la fila no siempre lo mueve.
        master.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        sleep(1)
        XCTAssertEqual(master.value as? String, "1")
        reach(button("Modo Manual"), "modo Manual")
        reach(button("Servidor de prueba, "), "la ficha")
        let secret = app.secureTextFields["Clave"]
        XCTAssertTrue(secret.waitForExistence(timeout: 10), "falta el campo de la clave")
        secret.tap()
        secret.typeText("clave-de-prueba")
        app.buttons["Guardar y leer modelos"].firstMatch.tap()
        // Guardar la clave alcanza: la comprueba y lee los modelos sola.
        XCTAssertTrue(text(containing: "Clave aceptada").waitForExistence(timeout: 30), "no comprobó la clave sola")
        note("qué falta para usarlo")
        note("ficha del proveedor")
        XCTAssertFalse(visible().contains { $0.contains("clave-de-prueba") }, "la clave no se muestra")
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)
        back()
        // Los proveedores vienen plegados y se abren al tocarlos.
        fromMenu("Proveedores")
        reach(app.buttons["elegir-modelo"], "elegir el modelo")
        let group = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'grupo-' AND label CONTAINS 'Servidor de prueba'")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), "falta el proveedor en el selector")
        XCTAssertTrue(group.label.contains(", plegado"), "tiene que venir plegado: \(group.label)")
        XCTAssertFalse(app.buttons["Usar bien"].exists)
        group.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["Usar bien"].waitForExistence(timeout: 5), "no se desplegó")
        note("selector desplegado")
        group.tap()
        sleep(1)
        XCTAssertFalse(app.buttons["Usar bien"].exists, "no se volvió a plegar")
        app.buttons["Cerrar"].firstMatch.tap()
        sleep(2)
        back()
        choose("bien")

        // Sin saldo anotado no sale nada: contesta el iPhone y dice por qué.
        openChat()
        note("charla en Manual")
        let heads = app.buttons["aviso-manual"]
        XCTAssertTrue(heads.waitForExistence(timeout: 10), "tiene que avisar antes de mandar")
        XCTAssertTrue(heads.label.contains("Va a contestar el iPhone") && heads.label.contains("saldo"), heads.label)
        say("Hola, decime una sola frase corta.", wait: 900, step: "sin saldo anotado")
        XCTAssertTrue(text(containing: "En el iPhone").exists || button("En el iPhone").exists, "tenía que decir quién contestó")
        XCTAssertFalse(text(containing: "Recibí tu pregunta").exists, "sin saldo no puede salir")
        back()

        // El aviso lleva a la ficha, y ahí alcanza con un dato.
        openChat()
        app.buttons["aviso-manual"].tap()
        let amount = app.textFields["Saldo que ves hoy"]
        XCTAssertTrue(amount.waitForExistence(timeout: 15), "el aviso tenía que abrir la ficha con lo que falta")
        reach(amount, "el saldo")
        amount.typeText("5")
        reach(app.buttons["Anotar el saldo"], "anotar")
        XCTAssertTrue(text(containing: "Quedan US$ 5,00").exists || text(containing: "quedan US$ 5,00").exists, "no anotó el saldo")
        note("ficha, con saldo")
        app.buttons["Listo"].firstMatch.tap()
        sleep(2)
        back()
        sleep(2)
        back()

        openChat()
        XCTAssertFalse(app.buttons["aviso-manual"].exists, "ya no falta nada")
        say("¿Recibiste mi pregunta?", wait: 90, step: "contesta el de afuera")
        XCTAssertTrue(text(containing: "Recibí tu pregunta").exists, "no contestó el de afuera")
        let stamp = button("Servidor de prueba · remoto")
        XCTAssertTrue(stamp.exists, "falta decir quién contestó y cuánto costó")
        if stamp.exists { stamp.tap(); sleep(1); note("detalle de la respuesta") }
        back()

        // Se cae: la charla sigue en el iPhone.
        choose("caido")
        openChat()
        say("Decime otra frase corta.", wait: 900, step: "proveedor caído")
        XCTAssertTrue(button("En el iPhone").exists, "tenía que seguir el iPhone")
        // Y de vuelta a Local, desde el encabezado.
        app.buttons["Quién contesta: Manual"].tap()
        sleep(1)
        button("Local").tap()
        sleep(2)
        XCTAssertTrue(app.buttons["Quién contesta: Local"].exists)
        say("Una última frase corta.", step: "de vuelta en Local")

        // Cerrar y volver: la charla, la clave, el saldo y el modo quedan.
        XCUIDevice.shared.press(.home)
        sleep(8)
        app.terminate()
        app.launch()
        openChat()
        XCTAssertTrue(app.buttons["Quién contesta: Local"].waitForExistence(timeout: 20))
        back()
        fromMenu("Gastos")
        XCTAssertTrue(text(containing: "de US$ 5,00").waitForExistence(timeout: 10), "se perdió el saldo anotado")
        note("Gastos, después de reabrir")
    }
}
