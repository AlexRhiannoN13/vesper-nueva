import XCTest
@testable import VesperNuevaCore

final class ImageGenTests: XCTestCase {
    func testFactoryStaysSquareStandardIllustration() {
        let none = ImageGenSettings.factory(fluxKey: false, apple: true)
        XCTAssertEqual(none.generator, .apple)
        XCTAssertEqual(none.aspect, .square)
        XCTAssertEqual(none.resolution, .standard)
        XCTAssertEqual(none.style, "Ilustración")
        XCTAssertEqual(ImageGenSettings.factory(fluxKey: true, apple: true).generator, .flux)
        XCTAssertEqual(ImageGenSettings.factory(fluxKey: false, apple: false).generator, .flux)
    }

    func testSettingsDoNotResetOnceSaved() {
        let name = "vn.img.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        var s = ImageGenSettings.factory(fluxKey: false, apple: true)
        s.generator = .flux
        s.aspect = .tall
        s.resolution = .max
        s.style = "Boceto"
        s.save(d)
        let back = ImageGenSettings.load(d, fluxKey: false, apple: true)
        XCTAssertEqual(back, s)
    }

    func testSizeAndEndpoint() {
        XCTAssertEqual(ImageGen.size(.square, .standard).width, 1024)
        XCTAssertEqual(ImageGen.size(.square, .standard).height, 1024)
        XCTAssertNotNil(ImageGen.endpoint(account: "0123456789abcdef0123456789abcdef"))
        XCTAssertNil(ImageGen.endpoint(account: "no"))
        XCTAssertGreaterThan(ImageGen.freeImagesPerDay(width: 1024, height: 1024), 0)
    }

    func testParseHidesSecretsAndReadsImage() {
        let png = Data([1, 2, 3, 4])
        let ok = #"{"success":true,"result":{"image":"\#(png.base64EncodedString())"}}"#.data(using: .utf8)!
        XCTAssertEqual(ImageGen.parse(ok, status: 200), .image(png))
        let bad = #"{"errors":[{"message":"bearer abcdefghijklmnop"}]}"#.data(using: .utf8)!
        if case .failure(let m) = ImageGen.parse(bad, status: 500) {
            XCTAssertFalse(m.contains("sk-"))
        } else { XCTFail("tenía que fallar") }
        if case .failure = ImageGen.parse(Data("{}".utf8), status: 401) {} else { XCTFail("401") }
    }

    func testPromptHistoryDedupes() {
        var g = ImageGallery()
        g.remember("Un faro")
        g.remember("un faro")
        XCTAssertEqual(g.prompts, ["un faro"])
        XCTAssertTrue(SecretGuard.isSecret("bearer abcdefghijklmnop"))
        XCTAssertFalse(SecretGuard.isSecret("un faro al atardecer"))
    }
}
