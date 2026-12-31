import XCTest

/// Recorrido completo en el simulador, con un modelo GGUF real y datos sembrados como los dejaba la 0.10.17.
/// Corre en CI (Scripts/simulador.sh). Cada paso deja en el registro lo que se ve en pantalla.
final class RecorridoTests: CharlaReal {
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
