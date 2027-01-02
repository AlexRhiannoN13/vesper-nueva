import XCTest
@testable import VesperNuevaCore

final class MarkdownTests: XCTestCase {
    func testBlocks() {
        let text = """
        # Título

        Un párrafo
        con dos renglones.

        - Uno
          sigue acá
          - Adentro
        - [x] Hecho
        1. Primero
        2) Segundo

        > Cita
        > larga

        ---
        Fin
        """
        XCTAssertEqual(Markdown.blocks(text), [
            .heading(1, "Título"), .text("Un párrafo\ncon dos renglones."),
            .item(mark: "•", depth: 0, text: "Uno\nsigue acá", done: nil), .item(mark: "•", depth: 1, text: "Adentro", done: nil), .item(mark: "•", depth: 0, text: "Hecho", done: true),
            .item(mark: "1.", depth: 0, text: "Primero", done: nil), .item(mark: "2.", depth: 0, text: "Segundo", done: nil),
            .quote("Cita\nlarga"), .rule, .text("Fin")])
    }

    func testCodeKeepsEverythingAndMayBeOpen() {
        XCTAssertEqual(Markdown.blocks("Mirá:\n```swift\nlet a = [1]  // - no es lista\n\n# tampoco título\n```\nListo"),
                       [.text("Mirá:"), .code(language: "swift", "let a = [1]  // - no es lista\n\n# tampoco título"), .text("Listo")])
        XCTAssertEqual(Markdown.blocks("```\nsin cerrar"), [.code(language: "", "sin cerrar")])
        XCTAssertEqual(Markdown.blocks("Usá ```hola``` así"), [.text("Usá ```hola``` así")])
        XCTAssertEqual(Markdown.blocks("````md\n```\nadentro\n```\n````"), [.code(language: "md", "```\nadentro\n```")])
    }

    func testTables() {
        XCTAssertEqual(Markdown.blocks("| A | B |\n|---|:-:|\n| 1 | `a|b` |\n| 2 |\n\nFin"), [.table(header: ["A", "B"], rows: [["1", "`a|b`"], ["2", ""]]), .text("Fin")])
        XCTAssertEqual(Markdown.blocks("a | b\n--- | ---\n1 \\| x | 2"), [.table(header: ["a", "b"], rows: [["1 | x", "2"]])])
        // Una barra suelta no es una tabla.
        XCTAssertEqual(Markdown.blocks("esto | aquello\ny nada más"), [.text("esto | aquello\ny nada más")])
    }

    func testPlainTextStaysAsItWas() {
        for plain in ["Hola, ¿cómo va?", "El 3.5 es menor. Son 2 - 1.", "Dos\nrenglones", "-5 grados", "#etiqueta"] { XCTAssertFalse(Markdown.worth(plain) && plain != "#etiqueta", plain); XCTAssertEqual(Markdown.blocks(plain), [.text(plain)], plain) }
        XCTAssertTrue(Markdown.worth("Es **importante**"))
        XCTAssertTrue(Markdown.worth("1. Uno\n2. Dos"))
        XCTAssertEqual(Markdown.blocks(""), [])
        // Nada se pierde con un texto largo y raro.
        let odd = (0..<400).map { "| \($0) > # - ``` *" }.joined(separator: "\n")
        XCTAssertFalse(Markdown.blocks(odd).isEmpty)
    }
}
