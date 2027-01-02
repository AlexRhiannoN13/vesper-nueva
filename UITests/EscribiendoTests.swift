import XCTest

/// Mientras se escribe, la app carga el modelo y lee sus indicaciones: al enviar, eso ya no se espera.
final class EscribiendoTests: CharlaReal {
    func testPreparaAlEscribir() {
        app.launch()
        openChat()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Escribile'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no está el campo de texto")
        XCTAssertTrue(app.staticTexts["Sin cargar"].exists, "el modelo no tenía que estar cargado")
        let start = Date()
        focus(field).typeText("Hola, decime")
        // Cargó sin que nadie enviara nada.
        XCTAssertTrue(app.staticTexts["Listo"].waitForExistence(timeout: 600), "no se preparó al escribir")
        print("TIEMPO cargar mientras se escribe: \(String(format: "%.1f", Date().timeIntervalSince(start))) s (simulador, CPU)")
        sleep(90) // leer las indicaciones, en un procesador de escritorio
        let whole = "Hola, decime una sola frase corta."
        let half = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Hola, decime'")).firstMatch
        XCTAssertTrue(half.exists, "se perdió lo escrito")
        half.typeText(" una sola frase corta.")
        send(whole, step: "respuesta con todo adelantado")
        back()
        openSettings()
        for line in visible() where line.hasPrefix("modelLoaded") || line.hasPrefix("reply") { print("PANTALLA diagnóstico: \(line)") }
        XCTAssertTrue(text(containing: "adelantado_al_escribir").waitForExistence(timeout: 20), "no leyó nada de antemano")
    }
}
