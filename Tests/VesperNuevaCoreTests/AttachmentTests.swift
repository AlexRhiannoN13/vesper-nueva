import XCTest
@testable import VesperNuevaCore

final class AttachmentTests: XCTestCase {
    func testPromptAndFileStayTogether() {
        let text = AttachmentCompose.modelText(prompt: "Resumí esto", fileName: "nota.txt", fileBody: "hola", hasImage: false)
        XCTAssertTrue(text.hasPrefix("Resumí esto"))
        XCTAssertTrue(text.contains("Archivo «nota.txt»"))
        XCTAssertTrue(text.contains("hola"))
        XCTAssertFalse(text.contains(AttachmentCompose.imageFallback))
    }

    func testFileDoesNotEraseAnEmptyPrompt() {
        let text = AttachmentCompose.modelText(prompt: "  ", fileName: "nota.txt", fileBody: "contenido", hasImage: false)
        XCTAssertTrue(text.contains("contenido"))
        XCTAssertFalse(text.contains("Resumí"))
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
        XCTAssertTrue(marked.contains("¿qué ves?"))
        XCTAssertFalse(marked.contains(VisionMark.placeholder))
    }

    func testCutsUseTheNumbersGiven() {
        XCTAssertEqual(AttachmentCompose.fileCut(chars: 40, contextTokens: 4096),
                       "Del archivo se cortaron 40 caracteres: no entraban en el contexto de 4096 tokens.")
        XCTAssertTrue(AttachmentCompose.visionOverflow(imageCount: 2, imageTokens: 500, totalTokens: 4200, contextTokens: 4096).contains("500"))
        XCTAssertTrue(AttachmentCompose.visionOverflow(imageCount: 2, imageTokens: 500, totalTokens: 4200, contextTokens: 4096).contains("4096"))
        XCTAssertFalse(Persona.system.contains("estás viendo"))
    }
}
