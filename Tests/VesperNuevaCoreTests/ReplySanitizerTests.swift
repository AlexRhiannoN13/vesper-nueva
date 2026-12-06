import XCTest
@testable import VesperNuevaCore

/// Muestras con la forma real de Gemma 4 (12B y E4B) y de `<think>`. Textos ficticios.
final class ReplySanitizerTests: XCTestCase {
    private let markersOnScreen = ["<|", "|>", "<channel", "channel>", "<think", "think>", "<turn", "turn>"]

    private func assertClean(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        for m in markersOnScreen { XCTAssertFalse(text.contains(m), "Se vio «\(m)» en «\(text)»", file: file, line: line) }
    }

    func testGemma12BEmptyThoughtThenAnswer() {
        // Lo que vio ASTRA: la respuesta llegaba detrás de un bloque de pensamiento vacío y la limpieza la borraba.
        let raw = "<|channel>thought\n<channel|>¡Hola! ¿Cómo andás? Acá estoy, en modo avión con todo local."
        let r = ReplySanitizer.parse(raw, streaming: false)
        XCTAssertEqual(r.visible, "¡Hola! ¿Cómo andás? Acá estoy, en modo avión con todo local.")
        XCTAssertEqual(r.thought, "")
        XCTAssertFalse(r.thoughtOpen)
    }

    func testGemmaThoughtIsHiddenAnswerKept() {
        let raw = "<|channel>thought\nLa persona saluda. Respondo corto y cálido.<channel|>¡Buenas! ¿En qué te doy una mano?"
        let r = ReplySanitizer.parse(raw, streaming: false)
        XCTAssertEqual(r.visible, "¡Buenas! ¿En qué te doy una mano?")
        XCTAssertEqual(r.thought, "La persona saluda. Respondo corto y cálido.")
    }

    func testAnswerWithoutThought() {
        let raw = "Dale, te cuento: el agua hierve a 100 °C a nivel del mar."
        let r = ReplySanitizer.parse(raw, streaming: false)
        XCTAssertEqual(r.visible, raw)
        XCTAssertEqual(r.thought, "")
    }

    func testThoughtWithNoAnswer() {
        let raw = "<|channel>thought\nTengo que pensar bien cómo explicar esto, primero"
        let r = ReplySanitizer.parse(raw, streaming: false)
        XCTAssertEqual(r.visible, "")
        XCTAssertTrue(r.thoughtOpen)
        XCTAssertEqual(r.thought, "Tengo que pensar bien cómo explicar esto, primero")
    }

    func testClosedThoughtWithEmptyAnswer() {
        let r = ReplySanitizer.parse("<|channel>thought\nNada que decir.<channel|>", streaming: false)
        XCTAssertEqual(r.visible, "")
        XCTAssertFalse(r.thoughtOpen)
    }

    func testThinkTags() {
        let r = ReplySanitizer.parse("<think>\nrazono acá\n</think>\n\nRespuesta final.", streaming: false)
        XCTAssertEqual(r.visible, "Respuesta final.")
        XCTAssertEqual(r.thought, "razono acá")
    }

    func testOrphanCloserKeepsText() {
        // Regla 3: un cierre sin apertura no se lleva la respuesta.
        let r = ReplySanitizer.parse("Hola, ¿todo bien?<channel|> Sigo acá.", streaming: false)
        XCTAssertEqual(r.visible, "Hola, ¿todo bien? Sigo acá.")
    }

    func testOrphanCloserWhenPromptStartedInThought() {
        let r = ReplySanitizer.parse("pienso…</think>Listo.", streaming: false, startsInThought: true)
        XCTAssertEqual(r.visible, "Listo.")
        XCTAssertEqual(r.thought, "pienso…")
    }

    func testEndOfTurnMarkerCutsAndEnds() {
        let r = ReplySanitizer.parse("Chau, nos vemos.<turn|>\n<|turn>user\nOtra cosa", streaming: false)
        XCTAssertEqual(r.visible, "Chau, nos vemos.")
        XCTAssertTrue(r.ended)
    }

    func testUnknownControlTokenRemoved() {
        let r = ReplySanitizer.parse("Hola<|think|> mundo<|tool_call>", streaming: false)
        XCTAssertEqual(r.visible, "Hola mundo")
    }

    func testNonThoughtChannelIsShown() {
        let r = ReplySanitizer.parse("<|channel>final\nEsto es respuesta.", streaming: false)
        XCTAssertEqual(r.visible, "Esto es respuesta.")
    }

    func testLegitLessThanIsKept() {
        XCTAssertEqual(ReplySanitizer.parse("Si a < b entonces sí.", streaming: false).visible, "Si a < b entonces sí.")
        XCTAssertEqual(ReplySanitizer.parse("3 < 5", streaming: false).visible, "3 < 5")
    }

    // MARK: Streaming (igual que la app: en cada pedazo se analiza el crudo acumulado)

    private struct Stream {
        var raw = ""
        var shown = ""
        mutating func append(_ piece: String) -> ReplySanitizer.Result {
            raw += piece
            let r = ReplySanitizer.parse(raw, streaming: true)
            if !r.visible.isEmpty { shown = r.visible }
            return r
        }
        func finish() -> String { ReplySanitizer.finalVisible(raw: raw, lastStreamed: shown) }
    }

    /// Cada pedazo corta un marcador por la mitad. En ningún momento se ve un marcador ni el pensamiento.
    func testStreamingPartialMarkersAtChunkBoundaries() {
        let chunks = ["<", "|chan", "nel>tho", "ught\nLa persona", " pregunta algo", "<chan", "nel", "|>", "¡Ho", "la! ", "Todo bien", " por acá.<tu", "rn|>"]
        var s = Stream()
        var snapshots: [String] = []
        for c in chunks {
            let r = s.append(c)
            snapshots.append(r.visible)
            assertClean(r.visible)
            XCTAssertFalse(r.visible.contains("persona"), "El pensamiento se vio: \(r.visible)")
        }
        XCTAssertEqual(snapshots.last, "¡Hola! Todo bien por acá.")
        XCTAssertEqual(s.finish(), "¡Hola! Todo bien por acá.")
    }

    func testStreamingAnswerOnlyGrowsMonotonically() {
        var s = Stream()
        var last = ""
        for c in ["Che", ", ", "¿cómo ", "va?"] {
            let v = s.append(c).visible
            XCTAssertTrue(v.hasPrefix(last.trimmingCharacters(in: .whitespaces)))
            last = v
        }
        XCTAssertEqual(s.finish(), "Che, ¿cómo va?")
    }

    func testStreamingThinkPartial() {
        var s = Stream()
        for c in ["<th", "ink>", "secreto", "</th", "ink>", "Hola"] { assertClean(s.append(c).visible) }
        XCTAssertEqual(s.finish(), "Hola")
    }

    /// Causa raíz del bug del 12B en ASTRA: la interfaz mostraba los pedazos en vivo pero al final los reemplazaba
    /// por el texto de OTRO limpiador (que no conocía <|channel>) y quedaba vacío. Acá hay UN solo limpiador:
    /// el texto final mostrado tiene que ser exactamente el análisis final de la concatenación de los pedazos.
    func testFinalEqualsSanitizedConcatenationOfStreamedPieces() {
        let fixtures: [[String]] = [
            // Gemma 4 chico con pensamiento visible en la salida
            ["<|channel>", "thought\nPienso un", " poco", "<channel|>", "Hola, ", "soy VESPER", ".<turn|>"],
            // Gemma 4 12B: el pensamiento vacío va en el prompt, la salida empieza en la respuesta
            ["Claro", ": te ", "explico ", "en dos pasos.", "<tu", "rn|>"],
            // canal de respuesta con nombre propio
            ["<|channel>final\n", "Respuesta ", "directa", "<channel|>"],
            // marcadores partidos byte a byte
            Array("<|channel>thought\nx<channel|>Listo, che.<turn|>").map(String.init),
            // sin marcadores
            ["Sin ", "marcas"],
        ]
        for pieces in fixtures {
            var s = Stream()
            for p in pieces { assertClean(s.append(p).visible) }
            let joined = pieces.joined()
            let expected = ReplySanitizer.parse(joined, streaming: false).visible
            XCTAssertFalse(expected.isEmpty, "Fixture sin respuesta: \(joined)")
            XCTAssertEqual(s.finish(), expected, "Final distinto de lo limpio de los pedazos: \(joined)")
            XCTAssertEqual(s.raw, joined)
            // Lo último que se vio en vivo coincide con el final (no hay salto ni reemplazo).
            XCTAssertEqual(s.shown.trimmingCharacters(in: .whitespacesAndNewlines), expected)
        }
    }

    /// Nunca se reemplaza una respuesta ya mostrada por un final vacío, aunque el crudo final venga roto.
    func testNonEmptyStreamIsNeverReplacedByEmptyFinal() {
        let brokenFinals = ["", "<|channel>thought\n", "<turn|>", "<channel|>", "   \n"]
        for raw in brokenFinals {
            XCTAssertEqual(ReplySanitizer.finalVisible(raw: raw, lastStreamed: "Ya se vio esto"), "Ya se vio esto")
        }
        var s = Stream()
        for p in ["Hola", " mundo"] { _ = s.append(p) }
        XCTAssertFalse(s.finish().isEmpty)
    }

    func testFinalNeverDropsShownAnswer() {
        // Aunque el texto crudo final viniera roto, lo que ya se mostró se conserva.
        XCTAssertEqual(ReplySanitizer.finalVisible(raw: "<|channel>thought\n", lastStreamed: "Respuesta ya vista"), "Respuesta ya vista")
        XCTAssertEqual(ReplySanitizer.finalVisible(raw: "Hola", lastStreamed: ""), "Hola")
    }

    func testPartialMarkerTrim() {
        XCTAssertEqual(ReplySanitizer.trimPartialMarker("Hola <|chan", streaming: true), "Hola ")
        XCTAssertEqual(ReplySanitizer.trimPartialMarker("Hola <", streaming: true), "Hola ")
        XCTAssertEqual(ReplySanitizer.trimPartialMarker("Hola <", streaming: false), "Hola <")
        XCTAssertEqual(ReplySanitizer.trimPartialMarker("a <b", streaming: true), "a <b")
    }
}
