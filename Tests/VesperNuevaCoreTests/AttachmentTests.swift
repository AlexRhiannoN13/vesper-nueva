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
            PromptMessage(role: .user, content: VisionMark.withImage("¿qué ves?"))
        ], edge: true)
        XCTAssertTrue(rendered.contains(VisionMark.placeholder))
        let marked = VisionMark.insert(rendered, marker: "<__media__>")
        XCTAssertTrue(marked.contains("<__media__>"))
        XCTAssertTrue(marked.contains("¿qué ves?"))
        XCTAssertFalse(marked.contains(VisionMark.placeholder))
    }
}
