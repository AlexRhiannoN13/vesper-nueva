import XCTest

/// La pantalla del chat con 240 mensajes de largos distintos, sin modelo de por medio: cuánto procesador pide quieta y al recorrerla,
/// y que siga respondiendo después de cerrar y reabrir. Corre en CI (Scripts/simulador.sh).
final class CharlaLargaTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        // Si la pantalla se traba, cada consulta espera medio minuto: se corta y se informa.
        executionTimeAllowance = 600
        app = XCUIApplication()
        // En el simulador el modelo corre en el procesador. Sin esto, llama.cpp igual compila todo lo de la placa gráfica al abrir: varios minutos en estas Mac.
        app.launchEnvironment["GGML_METAL_DEVICES"] = "0"
    }

    private func open() {
        app.launch()
        let chat = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Abrir '")).firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 60), "no apareció el inicio")
        chat.tap()
        XCTAssertTrue(app.buttons["Charlas"].waitForExistence(timeout: 30), "no abrió la charla")
    }

    private func pick(_ title: String) {
        let start = Date()
        app.buttons["Charlas"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "falta la charla \(title)")
        row.tap()
        sleep(3)
        print("TIEMPO elegir \(title): \(String(format: "%.1f", Date().timeIntervalSince(start))) s (simulador)")
    }

    /// Lo que tarda en contestar una pregunta sobre la pantalla: si el hilo principal está ocupado, se dispara.
    private func answer(_ step: String) {
        let start = Date()
        XCTAssertTrue(app.buttons["Charlas"].exists)
        XCTAssertGreaterThan(app.staticTexts.count, 3)
        let took = Date().timeIntervalSince(start)
        print("TIEMPO pantalla \(step): \(String(format: "%.1f", took)) s (simulador)")
        XCTAssertLessThan(took, 15, "la pantalla no responde: \(step)")
    }

    func testRecorrer() {
        open()
        pick("Charla larga")
        defer { pick("Charla de antes") }
        answer("al abrir")
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTCPUMetric(application: app)], options: options) {
            let start = Date()
            for _ in 0..<3 { app.swipeDown(velocity: .fast) }
            for _ in 0..<3 { app.swipeUp(velocity: .fast) }
            print("TIEMPO seis pasadas: \(String(format: "%.1f", Date().timeIntervalSince(start))) s (simulador)")
        }
        answer("después de recorrer")
        for n in 1...3 {
            for _ in 0..<n { app.swipeDown(velocity: .slow) }
            app.terminate()
            open()
            sleep(4)
            answer("reabierta \(n)")
        }
    }

    func testQuieta() {
        open()
        pick("Charla larga")
        defer { pick("Charla de antes") }
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTCPUMetric(application: app)], options: options) { sleep(6) }
    }
}
