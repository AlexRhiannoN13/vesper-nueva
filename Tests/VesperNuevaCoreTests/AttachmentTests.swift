import XCTest
@testable import VesperNuevaCore

final class AttachmentTests: XCTestCase {
    func testPromptAndFileStayTogether() {
        let text = AttachmentCompose.modelText(prompt: "Resumí esto", fileName: "nota.txt", fileBody: "hola", hasImage: false)
        XCTAssertTrue(text.hasPrefix("Resumí esto"))
        XCTAssertTrue(text.contains("Archivo 1: nota.txt"))
        XCTAssertTrue(text.contains("hola"))
        XCTAssertFalse(text.contains(AttachmentCompose.imageFallback))
    }

    func testEmptyPromptAsksForASummary() {
        let text = AttachmentCompose.modelText(prompt: "  ", fileName: "nota.txt", fileBody: "contenido", hasImage: false)
        XCTAssertTrue(text.contains("Resumime este archivo."))
        XCTAssertTrue(text.contains("contenido"))
    }

    func testSeveralFilesKeepTheTypedPrompt() {
        let text = AttachmentCompose.modelText(prompt: "Comparalos", files: [
            OutgoingFile(name: "a.txt", pages: nil, body: "uno"),
            OutgoingFile(name: "b.pdf", pages: 2, body: "dos")
        ], photoCount: 0, formatLine: nil)
        XCTAssertTrue(text.hasPrefix("Comparalos"))
        XCTAssertTrue(text.contains("Archivo 1: a.txt"))
        XCTAssertTrue(text.contains("Archivo 2: b.pdf (2 páginas)"))
        XCTAssertTrue(text.contains("dos"))
    }

    func testImageKeepsTheTypedPrompt() {
        let text = AttachmentCompose.modelText(prompt: "¿De qué color es?", fileName: nil, fileBody: nil, hasImage: true)
        XCTAssertEqual(text, "¿De qué color es?")
        let alone = AttachmentCompose.modelText(prompt: "", fileName: nil, fileBody: nil, hasImage: true)
        XCTAssertEqual(alone, AttachmentCompose.imageFallback)
    }

    func testMarkerSurvivesGemmaCleanup() {
        let rendered = Gemma4Template.render([
            PromptMessage(role: .system, content: "sistema"),
            PromptMessage(role: .user, content: VisionMark.withImages("¿qué ves?", count: 2))
        ], edge: true)
        XCTAssertEqual(rendered.components(separatedBy: VisionMark.placeholder).count - 1, 2)
        let marked = VisionMark.insert(rendered, marker: "<__media__>")
        XCTAssertEqual(marked.components(separatedBy: "<__media__>").count - 1, 2)
        XCTAssertTrue(marked.contains("Foto 1"))
        XCTAssertTrue(marked.contains("Foto 2"))
        XCTAssertTrue(marked.contains("¿qué ves?"))
        XCTAssertFalse(marked.contains(VisionMark.placeholder))
    }

    func testCountingTextUsesTheProjectorMarker() {
        let text = VisionMark.countingText(count: 2, marker: "<__media__>")
        XCTAssertEqual(text.components(separatedBy: "<__media__>").count - 1, 2)
        XCTAssertTrue(text.contains("Foto 1"))
        XCTAssertTrue(text.contains("Foto 2"))
        XCTAssertFalse(text.contains(VisionMark.placeholder))
    }

    func testCutReportNamesTheOmittedPart() {
        let report = AttachmentCompose.cutReport([
            AttachmentCompose.FileCut(name: "notas.pdf", pages: 4, totalChars: 9000, keptChars: 1500, omittedStart: "El resto del capítulo")
        ])
        XCTAssertEqual(report, "notas.pdf, 4 páginas, 1500 de 9000 caracteres. Quedó afuera desde el carácter 1501: «El resto del capítulo».")
    }

    func testVisionReportUsesMeasuredTokens() {
        let report = AttachmentCompose.visionReport(perImage: [300, 300], budget: 400)
        XCTAssertTrue(report.contains("Foto 1: 300 tokens"))
        XCTAssertTrue(report.contains("Foto 2: 300 tokens"))
        XCTAssertTrue(report.contains("deja 400 tokens"))
        XCTAssertTrue(report.contains("Entran 1"))
    }

    func testCopyKeepsTextAndMarksOnly() {
        let line = AttachmentCompose.copyLine(text: "mirá", photoCount: 2, fileNames: ["notas.pdf"])
        XCTAssertTrue(line.contains("mirá"))
        XCTAssertTrue(line.contains("[Foto 1]"))
        XCTAssertTrue(line.contains("[Foto 2]"))
        XCTAssertTrue(line.contains("[Archivo: notas.pdf]"))
        XCTAssertFalse(line.contains("contenido secreto"))
    }

    func testFormatCheckDoesNotAskTheModel() {
        let ok = SummaryCheck.verdict("- uno\n- dos", shape: .bullets, maxWords: 10)
        XCTAssertTrue(ok.contains("cumplió"))
        let over = SummaryCheck.verdict("uno dos tres cuatro", shape: .lines, maxWords: 2)
        XCTAssertTrue(over.contains("no cumplió"))
        XCTAssertTrue(over.contains("máximo era 2"))
        XCTAssertFalse(over.contains("¿cumpliste"))
    }

    func testMessageRoomAt4kAnd8k() {
        let four = GenerationBudget.plan(contextSize: 4096, maxAnswer: 1024, thinking: false).promptBudget
        let eight = GenerationBudget.plan(contextSize: 8192, maxAnswer: 1024, thinking: false).promptBudget
        XCTAssertEqual(four, 3040)
        XCTAssertEqual(eight, 7136)
    }

    /// Charla larga ficticia y 2 fotos a 4K. O entra sin «contexto lleno», o el aviso sale antes de guardar.
    func testLongChatPlusTwoPhotosAt4k() {
        let context = 4096
        let maxAnswer = 1024
        let budget = GenerationBudget.plan(contextSize: context, maxAnswer: maxAnswer, thinking: false).promptBudget
        XCTAssertEqual(budget, 3040)
        let perImage = [600, 600]
        let photos = perImage.reduce(0, +)
        let system = String(repeating: "s", count: 200)
        func count(_ messages: [PromptMessage]) -> Int {
            messages.reduce(0) { $0 + $1.content.count }
        }
        var history: [PromptMessage] = []
        for i in 0..<40 {
            history.append(PromptMessage(role: .user, content: String(repeating: "u", count: 300) + "\(i)"))
            history.append(PromptMessage(role: .assistant, content: String(repeating: "a", count: 300) + "\(i)"))
        }
        let current = "Compará la foto 1 y la foto 2."
        history.append(PromptMessage(role: .user, content: current))
        let whole = count([PromptMessage(role: .system, content: system)] + history)
        XCTAssertGreaterThan(whole + photos, budget)

        var saved: [String] = []
        let gate = VisionGate.assess(system: system, history: history, perImage: perImage, budget: budget, count: count)
        if let notice = gate.notice {
            XCTAssertTrue(notice.contains("no se mandó"))
            XCTAssertTrue(saved.isEmpty)
        } else {
            XCTAssertGreaterThan(gate.dropped, 0)
            XCTAssertLessThanOrEqual(gate.textTokens + photos, budget)
            XCTAssertLessThan(gate.textTokens + photos + maxAnswer, context - 1)
            let stats = ReplyStats(promptTokens: gate.textTokens + photos, generatedTokens: 1, tokensPerSecond: 1, finish: "stop")
            XCTAssertFalse(stats.line.contains("contexto lleno"))
            let (crowded, _) = PromptBuilder.fit(system: system, history: history, budget: budget, count: count)
            XCTAssertGreaterThan(count(crowded) + photos + maxAnswer, context - 1)
            saved.append(current)
        }
        XCTAssertEqual(saved, [current])

        let essay = String(repeating: "x", count: 2500)
        let hugeHistory = [PromptMessage(role: .user, content: essay)]
        XCTAssertLessThan(photos, budget)
        let blocked = VisionGate.assess(system: system, history: hugeHistory, perImage: perImage, budget: budget, count: count)
        XCTAssertGreaterThan(blocked.textTokens + photos, budget)
        var kept = false
        if let notice = blocked.notice {
            XCTAssertTrue(notice.contains("Foto 1: 600 tokens"))
            XCTAssertTrue(notice.contains("Foto 2: 600 tokens"))
            XCTAssertTrue(notice.contains("no se mandó"))
            XCTAssertTrue(notice.contains("la charla"))
        } else {
            kept = true
        }
        XCTAssertFalse(kept)
    }
}
