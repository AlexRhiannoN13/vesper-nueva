import XCTest

/// Recorrido completo en el simulador, con un modelo GGUF real y datos sembrados como los dejaba la 0.10.17.
/// Corre en CI (Scripts/simulador.sh). Cada paso deja en el registro lo que se ve en pantalla.
final class RecorridoTests: XCTestCase {
    private var app: XCUIApplication!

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
    private func visible() -> [String] {
        guard let shot = try? app.snapshot() else { return [] }
        var out: [String] = [], pending: [XCUIElementSnapshot] = [shot]
        while let next = pending.popLast() {
            if next.elementType == .staticText, !next.label.isEmpty { out.append(next.label) }
            pending.append(contentsOf: next.children.reversed())
        }
        return out
    }
    private func note(_ step: String) { print("PANTALLA \(step): " + visible().joined(separator: " ¦ ").prefix(1800)) }
    private func text(containing part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }
    private func back() {
        for button in [app.buttons["Volver"].firstMatch, app.navigationBars.buttons.firstMatch] where button.exists && button.isHittable { button.tap(); return }
        XCTFail("no hay cómo volver")
    }
    private var replies: Int { app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'tok/s'")).count }

    private func openChat() {
        let chat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Abrir '")).firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 30), "no apareció el inicio")
        chat.tap()
    }

    private func say(_ message: String, wait seconds: TimeInterval = 400, step: String) {
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Escribile'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no está el campo de texto")
        field.tap()
        field.typeText(message)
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

    func testRecorrido() {
        app.launch()
        openChat()
        XCTAssertTrue(text(containing: "mensaje sembrado por la 0.10.17").waitForExistence(timeout: 20), "no migró la charla vieja")
        note("charla migrada")

        // La primera vez, la Mac de prueba tarda minutos en despertar al simulador.
        say("Hola, decime una sola frase corta.", wait: 900, step: "primera respuesta")
        XCTAssertGreaterThan(replies, 0, "la respuesta tiene que traer sus cifras")
        say("Ahora decime otra frase corta.", step: "segunda respuesta")
        say("Memorizar de Mora: le da miedo la oscuridad", wait: 30, step: "memorizar")
        XCTAssertTrue(text(containing: "Listo").exists)
        say("¿A qué le tiene miedo Mora?", step: "recuerdo")
        XCTAssertTrue(app.buttons["Ver los recuerdos que consulté"].exists, "tenía que consultar la ficha")
        say("no me dejes olvidar de pagar la luz mañana a las 10", step: "pedido indirecto")
        let yes = app.buttons["Sí"]
        XCTAssertTrue(yes.exists, "tenía que preguntar antes de guardar")
        if yes.exists { yes.tap() }
        sleep(5)
        note("recordatorio confirmado")
        XCTAssertFalse(app.buttons["Sí"].exists)
        say("ayer saqué una foto hermosa de mi perro", step: "charla común")
        // 0.12: contesta la app con lo que hay en Recordatorios, sin el modelo.
        say("¿qué recordatorios tengo?", wait: 40, step: "agenda")
        XCTAssertTrue(text(containing: "recordatorio pendiente").exists, "tenía que leer el recordatorio recién creado")
        say("¿de qué hablamos el 20 de noviembre?", step: "recuerdo por fecha")
        // La lista solo tiene lo que se ve: alcanza con que esta respuesta diga que consultó varios.
        let looked = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Consulté ' AND label ENDSWITH 'recuerdos'"))
        XCTAssertGreaterThan(looked.count, 0, "tenía que mirar las charlas de ese día")
        say("¿cuánto es 48392 por 7731?", step: "cuenta")
        // Otro modelo: muestra qué manda, espera el toque y trae la respuesta a la charla.
        let other = app.buttons.matching(identifier: "Preguntarle a otro modelo").allElementsBoundByIndex.last(where: \.isHittable)
        XCTAssertNotNil(other, "falta el botón de otro modelo")
        other?.tap()
        XCTAssertTrue(text(containing: "Se manda solo la pregunta").waitForExistence(timeout: 10), "tenía que mostrar qué se manda")
        note("antes de mandar a otro modelo")
        let give = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Enviar a'")).firstMatch
        if give.exists { give.tap() }
        XCTAssertTrue(text(containing: "recibí tu pregunta").waitForExistence(timeout: 180), "no llegó la respuesta del otro modelo")
        note("respuesta de otro modelo")

        back()
        for name in ["Memoria", "Agentes"] {
            let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            if tile.waitForExistence(timeout: 10) {
                tile.tap()
                sleep(2)
                note(name)
                back()
            }
        }
        for name in ["Modelos", "Configuración"] {
            app.buttons["Menú"].tap()
            XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 10), "falta \(name) en el menú")
            sleep(1)
            app.buttons.matching(identifier: name).allElementsBoundByIndex.last(where: \.isHittable)?.tap()
            sleep(3)
            note(name)
            XCTAssertTrue(app.navigationBars[name].exists || app.staticTexts[name].exists, "no abrió \(name)")
            if name == "Configuración" {
                for _ in 0..<7 { app.swipeUp(velocity: .fast) }
                note("Configuración, abajo")
                // La prueba de velocidad arranca, avanza y se puede cortar.
                let probe = app.buttons["Probar este iPhone"]
                for _ in 0..<4 where !(probe.exists && probe.isHittable) { app.swipeDown(velocity: .slow) }
                XCTAssertTrue(probe.exists && probe.isHittable, "no está la prueba de velocidad")
                if probe.exists, probe.isHittable {
                    probe.tap()
                    let halt = app.buttons["Detener"].firstMatch
                    XCTAssertTrue(halt.waitForExistence(timeout: 60), "no arrancó la prueba")
                    XCTAssertTrue(text(containing: "1 de 12").waitForExistence(timeout: 400), "la prueba no avanzó")
                    note("prueba de velocidad")
                    if halt.exists { halt.tap() }
                    XCTAssertTrue(probe.waitForExistence(timeout: 120), "no se detuvo")
                }
            } else { back() }
        }

        // Salir, que iOS la cierre y volver: tiene que estar todo, y el primer mensaje aprovecha lo ya leído.
        XCUIDevice.shared.press(.home)
        sleep(8)
        app.terminate()
        app.launch()
        openChat()
        // Lo último de la charla es lo del otro modelo: es lo que se ve al volver. Lo de más arriba no está en pantalla hasta subir.
        XCTAssertTrue(text(containing: "recibí tu pregunta").waitForExistence(timeout: 20), "no quedó guardado lo último")
        note("después de reabrir")
        say("Decime una última frase corta.", step: "primer mensaje al volver")
        XCUIDevice.shared.press(.home)
        sleep(8)
    }
}
