import XCTest
@testable import VesperNuevaCore

/// De nuevo con esta versión: abre lo que tocó la anterior (volver.sh).
final class VolverTests: XCTestCase {
    private var place: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOLVER"] ?? "/tmp/volver") }

    func testRegresar() throws {
        let settings = try JSONDecoder().decode(HybridSettings.self, from: Data(contentsOf: place.appendingPathComponent("hibrido.json")))
        XCTAssertTrue(settings.online)
        XCTAssertEqual(settings.picked?.model, "claude-opus-5-6")
        XCTAssertEqual(settings.eleven.id, "elevenlabs")
        let book = try SpendLedger(path: place.appendingPathComponent("hibrido.sqlite").path)
        XCTAssertEqual(book.month("anthropic").cost, .usd(0.05))
        XCTAssertEqual(book.task("t1").cost, .usd(0.03), "lo de la tarea sigue anotado")
        let archive = try ChatDatabase(path: place.appendingPathComponent(ChatDatabase.fileName).path).loadEverything()
        XCTAssertEqual(archive.active?.messages.map(\.text), ["Mirá este PDF", "Dice **esto**.", "Escrito en la anterior"])
        print("REGRESO permisos de fotos: \(settings.provider("anthropic")?.share.photos ?? false), herramientas: \(settings.provider("anthropic")?.tools.count ?? 0)")
    }
}
