import XCTest
@testable import VesperNuevaCore

/// Build 4: el scroll no persigue, el interruptor de Pensar y el copiado de burbujas. Sin modelo y sin red.
final class Build4Tests: XCTestCase {
    func testNearTailUsesSlack() {
        XCTAssertTrue(ScrollFollow.isNearTail(distanceFromTail: 0))
        XCTAssertTrue(ScrollFollow.isNearTail(distanceFromTail: -12), "El rebote por debajo del final sigue siendo «abajo»")
        XCTAssertTrue(ScrollFollow.isNearTail(distanceFromTail: ScrollFollow.slack))
        XCTAssertFalse(ScrollFollow.isNearTail(distanceFromTail: ScrollFollow.slack + 0.1))
        XCTAssertFalse(ScrollFollow.isNearTail(distanceFromTail: 400))
    }

    func testFollowsTailOnlyWhenAlreadyThereAndNotChoosing() {
        XCTAssertTrue(ScrollFollow.shouldFollowTail(wasNearTail: true, choosingMessages: false))
        XCTAssertFalse(ScrollFollow.shouldFollowTail(wasNearTail: false, choosingMessages: false), "Si subió a leer, no se lo baja")
        XCTAssertFalse(ScrollFollow.shouldFollowTail(wasNearTail: true, choosingMessages: true), "Elegir burbujas no se interrumpe")
        XCTAssertFalse(ScrollFollow.shouldFollowTail(wasNearTail: false, choosingMessages: true))
    }

    func testThinkingSwitchGreysOnlyWhenKnownUnsupportedOrBusy() {
        XCTAssertTrue(ThinkingSwitch.isEnabled(busy: false, supported: true))
        XCTAssertTrue(ThinkingSwitch.isEnabled(busy: false, supported: nil), "Sin comprobar todavía: no está gris")
        XCTAssertFalse(ThinkingSwitch.isEnabled(busy: false, supported: false))
        XCTAssertFalse(ThinkingSwitch.isEnabled(busy: true, supported: true))
        XCTAssertFalse(ThinkingSwitch.isEnabled(busy: true, supported: nil))
    }

    func testSelectionOrderIsChatOrderNotTapOrder() {
        var pick = BubbleSelection()
        pick.toggle("b")
        pick.toggle("a")
        pick.insert("b")
        let lines = [
            ChatCopyLine(id: "a", author: .user, text: "Primero"),
            ChatCopyLine(id: "b", author: .assistant, text: "Segundo"),
            ChatCopyLine(id: "c", author: .notice, text: "Un aviso")
        ]
        XCTAssertEqual(pick.ordered(lines).map(\.id), ["a", "b"])
        XCTAssertEqual(ChatCopy.text(pick.ordered(lines)), "Vos:\nPrimero\n\nVESPER:\nSegundo")
    }

    func testToggleAllThenNone() {
        var pick = BubbleSelection()
        pick.toggleAll(["a", "b"])
        XCTAssertTrue(pick.coversAll(["a", "b"]))
        XCTAssertEqual(pick.count, 2)
        pick.toggleAll(["a", "b"])
        XCTAssertTrue(pick.isEmpty)
        pick.toggleAll([])
        XCTAssertTrue(pick.isEmpty, "No hay burbujas: no inventa una selección")
    }

    func testDragInsertDoesNotRemove() {
        var pick = BubbleSelection()
        pick.insert("a")
        pick.insert("a")
        pick.insert("b")
        XCTAssertEqual(pick.count, 2)
        pick.toggle("a")
        XCTAssertFalse(pick.contains("a"))
        XCTAssertTrue(pick.contains("b"))
    }

    func testCopySkipsBlankAndLabelsNoticesAsAppNotVesper() {
        let lines = [
            ChatCopyLine(id: "1", author: .user, text: "  Hola  "),
            ChatCopyLine(id: "2", author: .assistant, text: "   "),
            ChatCopyLine(id: "3", author: .notice, text: "VESPER ya no ve el mensaje más viejo."),
            ChatCopyLine(id: "4", author: .assistant, text: "Montevideo.")
        ]
        let copied = ChatCopy.text(lines)
        XCTAssertEqual(copied, "Vos:\nHola\n\nAviso:\nVESPER ya no ve el mensaje más viejo.\n\nVESPER:\nMontevideo.")
        XCTAssertFalse(copied.contains("tok/s"))
        XCTAssertFalse(copied.contains("<|channel>"))
    }

    func testCopyOfUnselectedIsNotIncluded() {
        var pick = BubbleSelection()
        pick.toggle("solo")
        let lines = [
            ChatCopyLine(id: "otro", author: .user, text: "No va"),
            ChatCopyLine(id: "solo", author: .assistant, text: "Sí va")
        ]
        XCTAssertEqual(ChatCopy.text(pick.ordered(lines)), "VESPER:\nSí va")
        XCTAssertEqual(ChatCopy.text(pick.ordered([])), "")
        XCTAssertTrue(ChatCopy.text([]).isEmpty)
    }
}
