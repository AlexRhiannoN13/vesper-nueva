import XCTest
@testable import VesperNuevaCore

final class QwenThinkTests: XCTestCase {
    func testOnlyThisQwenFile() {
        XCTAssertTrue(QwenThink.matches(name: nil, fileName: "Qwen3.5-9B-IQ4_XS.gguf"))
        XCTAssertTrue(QwenThink.matches(name: "Qwen3.5 9B", fileName: "otro.gguf"))
        XCTAssertTrue(QwenThink.matches(name: nil, fileName: "Qwen3.8-9B-Q4_K_M.gguf"))
        XCTAssertFalse(QwenThink.matches(name: "Qwen3 4B", fileName: "Qwen3-4B-Q4.gguf"))
        XCTAssertFalse(QwenThink.matches(name: "Qwen3 8B", fileName: "Qwen3-8B-Q4_K_M.gguf"))
        XCTAssertFalse(QwenThink.matches(name: "Gemma 4 12B", fileName: "gemma-4-12b.gguf"))
    }

    func testOffClosesAnOpenThinkAndDoesNotReopenAClosedOne() {
        let open = "<|im_start|>assistant\n<think>\n"
        let closed = QwenThink.suppress(open)
        XCTAssertTrue(closed.hasSuffix("<think>\n\n</think>\n\n"))
        XCTAssertFalse(QwenThink.opensThought(closed))
        XCTAssertEqual(QwenThink.suppress(closed), closed)
        let plain = "<|im_start|>assistant\n"
        XCTAssertTrue(QwenThink.suppress(plain).hasSuffix("assistant\n<think>\n\n</think>\n\n"))
    }
}
