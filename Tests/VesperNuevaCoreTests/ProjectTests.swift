import XCTest
@testable import VesperNuevaCore

final class ProjectTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("studio-" + UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func testFilesSurviveAndAreNeverLostByAName() throws {
        var p = StudioProject(name: "Mi juego")
        let a = try ProjectStore.add("Motor.swift", "uno", made: false, to: &p, in: root)
        _ = try ProjectStore.add("motor.swift", "dos", made: true, to: &p, in: root)
        XCTAssertEqual(p.files.map(\.name), ["Motor.swift", "motor 2.swift"])
        XCTAssertEqual(ProjectStore.text(a, of: p.id, in: root), "uno", "lo de la persona no se pisa")
        _ = try ProjectStore.add("Motor.swift", "uno, nuevo", made: false, replace: true, to: &p, in: root)
        XCTAssertEqual(p.files.count, 2, "sumar de nuevo la misma carpeta actualiza")
        XCTAssertTrue(ProjectStore.save(p, in: root))
        let back = try XCTUnwrap(ProjectStore.all(in: root).first)
        XCTAssertEqual(back.files, p.files)
        XCTAssertEqual(ProjectStore.text(back.files[0], of: p.id, in: root), "uno, nuevo")
        ProjectStore.remove(back.files[0], from: &p, in: root)
        XCTAssertNil(ProjectStore.text(back.files[0], of: p.id, in: root))
        ProjectStore.delete(p.id, in: root)
        XCTAssertTrue(ProjectStore.all(in: root).isEmpty)
    }

    func testAProjectTravelsInTheBackup() throws {
        var p = StudioProject(name: "Mi juego")
        _ = try ProjectStore.add("a.md", "hola", made: false, to: &p, in: root)
        _ = p.note("Sale en marzo")
        var content = BackupContent(app: "x", createdAt: Date(), archive: ChatArchive(), memory: MemoryLibrary())
        content.projects = [ProjectCopy(p, in: root)]
        ProjectStore.delete(p.id, in: root)
        var copy = try XCTUnwrap(BackupContent.decode(content.encoded()).projects?.first)
        let back = try XCTUnwrap(copy.restore(in: root))
        XCTAssertEqual(ProjectStore.text(back.files[0], of: back.id, in: root), "hola")
        XCTAssertEqual(back.notes.map(\.text), ["Sale en marzo"])
        copy.project.files[0].id = "../../afuera"
        copy.texts["../../afuera"] = "no"
        XCTAssertEqual(copy.restore(in: root)?.files.count, 0, "un identificador raro no escribe afuera")
    }

    func testAFolderBringsOnlyText() throws {
        let src = root.appendingPathComponent("codigo")
        for (path, text) in [("Core/Motor.swift", "let a = 1"), ("LEEME.md", "hola"), ("node_modules/x.js", "no"), (".git/config", "no"), ("foto.png", "no"), ("Core/.oculto.txt", "no")] {
            let url = src.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let found = ProjectStore.walk(src)
        XCTAssertEqual(Set(found.files.map { ProjectStore.inner($0, from: src) }), ["Core/Motor.swift", "LEEME.md"])
        XCTAssertEqual(ProjectStore.walk(src, limit: 1).left, 1)
    }

    func testAsksToNoteSomething() {
        XCTAssertEqual(ProjectAsk.note("Anotá en el proyecto: la versión 2 sale en marzo"), "la versión 2 sale en marzo")
        XCTAssertEqual(ProjectAsk.note("agregá al proyecto que usamos Godot 4"), "que usamos Godot 4")
        XCTAssertEqual(ProjectAsk.note("Decisión: sin anuncios"), "sin anuncios")
        for no in ["¿Qué anoté en el proyecto?", "La decisión es difícil", "Anotá que mañana llueve"] { XCTAssertNil(ProjectAsk.note(no), no) }
    }

    func testOnlyWhatMattersIsSent() {
        var p = StudioProject(name: "Juego")
        p.brief = "El código va en inglés."
        XCTAssertTrue(p.note("El daño crítico multiplica por dos"))
        XCTAssertTrue(p.note("El daño crítico multiplica por dos"))
        XCTAssertEqual(p.notes.count, 1, "lo mismo no se anota dos veces")
        p.files = [TaskFile(name: "Combat.swift", characters: 1), TaskFile(name: "Menu.swift", characters: 1)]
        let combat = (1...200).map { $0 == 150 ? "func criticalDamage(base: Int) -> Int { base * 2 } // daño crítico" : "let linea\($0) = \($0)" }.joined(separator: "\n")
        let files = [(name: "Combat.swift", text: combat), (name: "Menu.swift", text: "struct Menu { var title = \"Inicio\" }\nlet apiKey = \"sk-abcdefghijklmnopqrstuvwxyz\"")]
        let made = ProjectContext.note(p, question: "¿Cómo se calcula el daño crítico?", files: files, room: 4000)
        XCTAssertEqual(made.used, ["Combat.swift"])
        XCTAssertTrue(made.text.contains("criticalDamage"))
        XCTAssertTrue(made.text.contains("El código va en inglés."))
        XCTAssertLessThanOrEqual(made.text.count, 4000)
        XCTAssertFalse(made.text.contains("linea1 "), "el resto del archivo no viaja")
        let menu = ProjectContext.note(p, question: "¿Qué título tiene el menú?", files: files, room: 4000, leaves: true)
        XCTAssertFalse(menu.text.contains("sk-abc"), "una clave adentro de un archivo no sale")
        XCTAssertTrue(ProjectContext.note(p, question: "hola", files: files, room: 4000).used.isEmpty)
    }

    func testChunksKeepWholeLinesAndTheirNumber() {
        let text = (1...100).map { "renglón \($0)" }.joined(separator: "\n"), chunks = ProjectContext.chunks(text, size: 200)
        XCTAssertEqual(chunks.map(\.text).joined(separator: "\n"), text)
        XCTAssertTrue(chunks[1].text.hasPrefix("renglón \(chunks[1].line)\n"))
    }
}
