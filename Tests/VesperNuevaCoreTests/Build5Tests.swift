import XCTest
@testable import VesperNuevaCore

/// El corte de la 0.5.1 se queda. La verificación exhaustiva de Pensar+ no.
final class PensarCheckTests: XCTestCase {
    func testNormalPersonaHasNoVerificationBrief() {
        XCTAssertFalse(Persona.system.contains("COMPROBACION"))
        XCTAssertFalse(Persona.system.contains("Pensar+: comprobación"))
    }

    func testThoughtDoesNotRunOnAfterTheCap() {
        XCTAssertFalse(ThoughtBudget.shouldStop(alreadyCapped: false, backInThought: true, answerTokens: 500, visibleEmpty: true))
        XCTAssertTrue(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: true, answerTokens: 0, visibleEmpty: true))
        XCTAssertFalse(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: false, answerTokens: 10, visibleEmpty: true))
        XCTAssertTrue(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: false, answerTokens: 64, visibleEmpty: true))
        XCTAssertFalse(ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: false, answerTokens: 200, visibleEmpty: false))
    }
}
