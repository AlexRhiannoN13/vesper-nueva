import XCTest
@testable import VesperNuevaCore

final class IdlePlanTests: XCTestCase {
    func testDoesEverythingWhenCoolAndCharged() {
        XCTAssertEqual(IdlePlan.choose(heat: .normal, lowPower: false, battery: 0.8, charging: false), IdlePlan(settle: true, compact: true, propose: true, vectors: true))
        XCTAssertEqual(IdlePlan.choose(heat: .normal, lowPower: false, battery: nil, charging: false).vectors, true)
    }

    func testRestsWhenHot() {
        for heat in [IdlePlan.Heat.hot, .critical] {
            XCTAssertEqual(IdlePlan.choose(heat: heat, lowPower: false, battery: 1, charging: true), IdlePlan())
        }
        XCTAssertFalse(IdlePlan.choose(heat: .warm, lowPower: false, battery: 1, charging: true).vectors)
    }

    func testSavesBattery() {
        XCTAssertEqual(IdlePlan.choose(heat: .normal, lowPower: true, battery: 0.9, charging: false), IdlePlan(settle: true))
        XCTAssertEqual(IdlePlan.choose(heat: .normal, lowPower: false, battery: 0.1, charging: false), IdlePlan(settle: true))
        XCTAssertTrue(IdlePlan.choose(heat: .normal, lowPower: false, battery: 0.1, charging: true).vectors)
    }
}
