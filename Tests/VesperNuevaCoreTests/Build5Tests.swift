import XCTest
@testable import VesperNuevaCore

/// Build 5: Pensar+ comprueba antes de responder. El modo normal no lleva estas reglas.
final class PensarCheckTests: XCTestCase {
    func testNormalPersonaDoesNotGainTheBrief() {
        XCTAssertFalse(Persona.system.contains(PensarBrief.marker))
        XCTAssertFalse(Persona.system.contains("COMPROBACION"))
        let once = PensarBrief.append(Persona.system)
        XCTAssertEqual(PensarBrief.append(once), once)
        XCTAssertTrue(once.contains("C1: cumple"))
        XCTAssertTrue(once.contains("no sirve"))
        XCTAssertTrue(once.contains("incompleta"))
        XCTAssertTrue(once.contains("Decir «verifiqué» no cuenta"))
    }

    func testPlainChatDoesNotGetANotice() {
        XCTAssertNil(PensarAudit.notice(thought: "nada", visible: "Hola, ¿qué tal?", thinkingCapped: false))
    }

    func testSayingVerifiedIsNotTheCheck() {
        let visible = "D + E es la única solución. Verifiqué todas las combinaciones."
        let thought = "Lo pensé y verifiqué. Está bien."
        XCTAssertEqual(PensarAudit.notice(thought: thought, visible: visible, thinkingCapped: false), PensarAudit.notice)
    }

    func testUniqueAnswerNeedsEveryConditionAndADiscard() {
        let visible = "D + E es la única solución."
        XCTAssertEqual(PensarAudit.notice(thought: fullUnique, visible: visible, thinkingCapped: false), nil)
        XCTAssertEqual(PensarAudit.notice(thought: fullUnique.replacingOccurrences(of: "ALT:", with: "otra:"), visible: visible, thinkingCapped: false), PensarAudit.notice)
        let skipped = fullUnique.replacingOccurrences(of: "C2: cumple", with: "C2: pendiente")
        XCTAssertEqual(PensarAudit.notice(thought: skipped, visible: visible, thinkingCapped: false), PensarAudit.notice)
    }

    func testNoSolutionMustShowAFailure() {
        let visible = "No hay solución."
        XCTAssertEqual(PensarAudit.notice(thought: noSolution, visible: visible, thinkingCapped: false), nil)
        let invented = noSolution.replacingOccurrences(of: "ninguna", with: "unica")
        XCTAssertEqual(PensarAudit.notice(thought: invented, visible: visible, thinkingCapped: false), PensarAudit.notice)
    }

    func testCutThoughtIsNotAFinishedCheck() {
        let visible = "Es la única solución."
        XCTAssertEqual(PensarAudit.notice(thought: "C1: cumple", visible: visible, thinkingCapped: true), PensarAudit.notice)
        XCTAssertNil(PensarAudit.notice(thought: fullUnique, visible: visible, thinkingCapped: true))
    }

    func testThoughtDoesNotRunOnAfterTheCap() {
        XCTAssertFalse(ThoughtBudget.shouldStop(alreadyCapped: false, backInThought: true, answerTokens: 500, visibleEmpty: true))
        XCTAssertTrue(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: true, answerTokens: 0, visibleEmpty: true))
        XCTAssertFalse(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: false, answerTokens: 10, visibleEmpty: true))
        XCTAssertTrue(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: false, answerTokens: 64, visibleEmpty: true))
        XCTAssertFalse(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: false, answerTokens: 200, visibleEmpty: false))
    }

    func testAdmittedGapDoesNotGetASecondNotice() {
        let visible = "La verificación está incompleta. No es exhaustiva."
        XCTAssertNil(PensarAudit.notice(thought: "", visible: visible, thinkingCapped: false))
    }

    private let fullUnique = """
    C1: cumple porque D está encendido.
    C2: cumple porque E está encendido.
    ALT: A + D no sirve porque falla C1.
    COMPROBACION
    condiciones: 2
    revisadas: 2
    cierre: unica
    """

    private let noSolution = """
    C1: no cumple porque se contradice.
    COMPROBACION
    condiciones: 1
    revisadas: 1
    cierre: ninguna
    """
}
