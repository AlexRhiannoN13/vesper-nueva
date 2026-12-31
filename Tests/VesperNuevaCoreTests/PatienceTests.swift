import XCTest
@testable import VesperNuevaCore

final class PatienceTests: XCTestCase {
    func testGivesTheResult() async {
        let value = await Patience.wait(5) { 7 }
        XCTAssertEqual(value, 7)
    }

    func testDoesNotWaitForever() async {
        let start = Date()
        let value = await Patience.wait(0.2) { () -> Int in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return 1
        }
        XCTAssertNil(value)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}
