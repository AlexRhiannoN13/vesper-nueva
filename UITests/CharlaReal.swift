import XCTest

/// Lo que comparten las pruebas que charlan de verdad: abrir, escribir, esperar la respuesta y contar lo que se ve.
class CharlaReal: XCTestCase {
    var app: XCUIApplication!

    /// Un campo listo para escribir. Un toque mientras la lista se desliza solo la frena, y el teclado no sale.
    func focus(_ field: XCUIElement) -> XCUIElement {
        for _ in 0..<4 where (field.value(forKey: "hasKeyboardFocus") as? Bool) != true {
            field.tap()
            sleep(1)
        }
        return field
    }

    /// Escribe y espera a que terminen de llegar las letras: en una Mac lenta siguen entrando después.
    func write(_ words: String, in field: XCUIElement) {
        focus(field).typeText(words)
        for _ in 0..<45 where (field.exists ? field.value as? String : nil) != words { sleep(1) }
    }
    /// Toca y espera a que pase lo que tiene que pasar. En una Mac lenta un toque a veces solo frena la lista: se repite, y queda escrito que hizo falta.
    @discardableResult
    func press(_ element: XCUIElement, until done: () -> Bool, _ what: String) -> Bool {
        for attempt in 1...3 {
            if attempt > 1 { print("PANTALLA repito \(what), intento \(attempt)") }
            if element.waitForExistence(timeout: 10), element.isHittable { element.tap() }
            for _ in 0..<8 { sleep(1); if done() { return true } }
        }
        XCTFail("no pasó nada al tocar: \(what)")
        return false
    }
    /// Del inicio a una sección, por el menú de arriba. Llegó cuando el inicio ya no está a la vista.
    func go(to name: String) {
        let menu = app.buttons["Menú"]
        // Desde una pantalla abierta adentro de otra hace falta volver más de una vez.
        for _ in 0..<3 where !menu.waitForExistence(timeout: 5) { back(); sleep(2) }
        for attempt in 1...3 {
            if attempt > 1 { note("sigo en el inicio, voy de nuevo a \(name)") }
            if menu.waitForExistence(timeout: 10), menu.isHittable { menu.tap() }
            _ = app.buttons[name].firstMatch.waitForExistence(timeout: 10)
            sleep(1)
            app.buttons.matching(identifier: name).allElementsBoundByIndex.last(where: \.isHittable)?.tap()
            sleep(3)
            if !menu.exists { return }
        }
        XCTFail("no se pudo abrir \(name) desde el menú")
    }
    /// Que no quede debajo de la barra de arriba ni del borde de abajo: ahí el toque le llega a otro botón.
    func clear(_ element: XCUIElement) {
        let height = app.frame.height
        for _ in 0..<4 {
            guard element.exists else { return }
            let y = element.frame.midY, move: CGFloat = y < 170 ? 0.22 : y > height - 110 ? -0.22 : 0
            guard move != 0 else { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5 + move)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
    }
    /// Cuando algo falla, qué había en la pantalla.
    private var telling = false
    override func record(_ issue: XCTIssue) {
        super.record(issue)
        guard !telling, app != nil, app.state == .runningForeground else { return }
        telling = true; note("al fallar"); telling = false
    }

    override func setUp() {
        // Una corrida cuenta todo lo que falla. Solo se corta si el modelo no contesta: sin eso no hay qué mirar.
        continueAfterFailure = true
        executionTimeAllowance = 3000
        app = XCUIApplication()
        // En el simulador el modelo corre en el procesador. Sin esto, llama.cpp igual compila todo lo de la placa gráfica al abrir: varios minutos en estas Mac.
        app.launchEnvironment["GGML_METAL_DEVICES"] = "0"
        // Permisos del sistema: se aceptan para que no tapen la pantalla.
        addUIInterruptionMonitor(withDescription: "permisos") { alert in
            for name in ["Permitir", "Allow", "OK", "Aceptar"] where alert.buttons[name].exists { alert.buttons[name].tap(); return true }
            return false
        }
    }

    /// Una sola foto de la pantalla: recorrer los textos de a uno falla si algo cambia en el medio.
    func visible() -> [String] {
        guard let shot = try? app.snapshot() else { return [] }
        var out: [String] = [], pending: [XCUIElementSnapshot] = [shot]
        while let next = pending.popLast() {
            if next.elementType == .staticText, !next.label.isEmpty { out.append(next.label) }
            pending.append(contentsOf: next.children.reversed())
        }
        return out
    }
    func note(_ step: String) { print("PANTALLA \(step): " + visible().joined(separator: " ¦ ").prefix(1800)) }
    func text(containing part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    func back() {
        for button in [app.buttons["Volver"].firstMatch, app.navigationBars.buttons.firstMatch] where button.exists && button.isHittable { button.tap(); return }
        XCTFail("no hay cómo volver")
    }
    var replies: Int { app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'tok/s'")).count }

    func openChat() {
        let chat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Abrir '")).firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 30), "no apareció el inicio")
        chat.tap()
    }

    func say(_ message: String, wait seconds: TimeInterval = 400, step: String) {
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Escribile'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no está el campo de texto")
        focus(field).typeText(message)
        send(message, wait: seconds, step: step)
    }

    /// Lo escrito se envía cuando terminaron de llegar las letras.
    func send(_ message: String, wait seconds: TimeInterval = 400, step: String) {
        // En una computadora lenta las letras siguen llegando después: si se envía antes, sale el mensaje cortado.
        // Con texto adentro el campo ya no muestra su ayuda, así que se lo busca por lo que tiene escrito.
        let written = app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", message)).firstMatch
        XCTAssertTrue(written.waitForExistence(timeout: 90), "no terminó de escribirse")
        let send = app.buttons["Enviar"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        let start = Date()
        send.tap()
        // Mientras trabaja el botón dice «Detener»; al terminar vuelve a «Conversar».
        // Se mira de a ratos: con el modelo usando el procesador, preguntar sin parar traba al simulador.
        var done = false
        while !done, Date().timeIntervalSince(start) < seconds { sleep(6); done = app.buttons["Conversar"].exists }
        if !done {
            note("al cortar \(step)")
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            print("PANTALLA del sistema: estado \(app.state.rawValue), avisos: " + system.alerts.allElementsBoundByIndex.map(\.label).joined(separator: " ¦ "))
            continueAfterFailure = false
        }
        XCTAssertTrue(done, "no terminó: \(message)")
        print("TIEMPO \(step): \(String(format: "%.1f", Date().timeIntervalSince(start))) s (simulador, CPU)")
        note(step)
    }

    /// Desde el inicio, por el menú.
    func openSettings() {
        app.buttons["Menú"].tap()
        XCTAssertTrue(app.buttons["Configuración"].firstMatch.waitForExistence(timeout: 10), "falta Configuración en el menú")
        sleep(1)
        app.buttons.matching(identifier: "Configuración").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        sleep(3)
    }
}
