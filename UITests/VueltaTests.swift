import XCTest

/// Cerrar la app y volver: el motor tiene que retomar lo que ya había leído de la charla, no leerla de nuevo.
/// Lo confirma el propio diagnóstico de la app, que anota «charla_recuperada» con la cantidad de tokens.
final class VueltaTests: CharlaReal {
    /// Cierra del todo, vuelve a abrir y manda un mensaje. Deja abierta Configuración.
    private func returnAndSay(_ message: String, step: String) {
        XCUIDevice.shared.press(.home)
        sleep(12)
        app.terminate()
        app.launch()
        openChat()
        say(message, step: step)
        back()
        openSettings()
        let recovered = text(containing: "charla_recuperada")
        XCTAssertTrue(recovered.waitForExistence(timeout: 20), "leyó la charla de nuevo: \(step)")
        for line in visible() where line.hasPrefix("modelLoaded") || line.hasPrefix("reply") { print("PANTALLA diagnóstico, \(step): \(line)") }
    }

    func testVuelta() {
        app.launch()
        openChat()
        say("Hola, decime una sola frase corta.", wait: 900, step: "primera respuesta")
        returnAndSay("Ahora decime otra frase corta.", step: "vuelta después de cerrar")

        // La prueba de velocidad descarga el modelo. La charla abierta no lo tiene que pagar.
        let probe = app.buttons["Probar este iPhone"]
        for _ in 0..<12 where !(probe.exists && probe.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(probe.exists && probe.isHittable, "no está la prueba de velocidad")
        probe.tap()
        let halt = app.buttons["Detener"].firstMatch
        XCTAssertTrue(halt.waitForExistence(timeout: 60), "no arrancó la prueba")
        XCTAssertTrue(text(containing: "1 de 12").waitForExistence(timeout: 400), "la prueba no avanzó")
        halt.tap()
        XCTAssertTrue(probe.waitForExistence(timeout: 120), "no se detuvo")
        returnAndSay("Decime una última frase corta.", step: "vuelta después de medir")
    }
}
