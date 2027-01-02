import XCTest
@testable import VesperNuevaCore

final class PCServerTests: XCTestCase {
    func testAddresses() throws {
        XCTAssertEqual(try PCServer.ollama.address("192.168.0.10"), "http://192.168.0.10:11434/v1")
        XCTAssertEqual(try PCServer.llamacpp.address(" mi-pc.local/ "), "http://mi-pc.local:8080/v1")
        XCTAssertEqual(try PCServer.lmstudio.address("100.101.1.2:9000"), "http://100.101.1.2:9000/v1", "una VPN como Tailscale cuenta como tu red")
        XCTAssertEqual(try PCServer.other.address("https://casa.ejemplo.com"), "https://casa.ejemplo.com/v1")
        for bad in ["", "casa.ejemplo.com", "http://8.8.8.8"] { XCTAssertThrowsError(try PCServer.ollama.address(bad), bad) }
    }
}
