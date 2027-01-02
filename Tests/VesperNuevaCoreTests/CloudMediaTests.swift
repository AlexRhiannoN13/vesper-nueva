import XCTest
@testable import VesperNuevaCore

final class CloudMediaTests: XCTestCase {
    private func body(_ o: MediaOrder) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(o.call("Un faro", base: URL(string: "https://a.com/v1")!).body)) as? [String: Any]) }

    func testPricesAreKnownBeforeCreating() {
        var o = MediaOrder(.grokImage)
        XCTAssertEqual(o.price, .usd(0.04))
        o.size = "2k"; o.fine = true
        XCTAssertEqual(o.price, .usd(0.08))
        o.model = .banana
        XCTAssertEqual(o.clean.size, "2K", "el mismo tamaño, escrito como lo pide el otro")
        XCTAssertEqual(o.price, .usd(0.0504))
        XCTAssertGreaterThan(o.ceiling, o.price)
        var v = MediaOrder(.grokVideoLite)
        v.seconds = 8; v.size = "720p"
        XCTAssertEqual(v.price, .usd(0.24))
        v.seconds = 99
        XCTAssertEqual(v.price, .usd(0.45), "nunca más de 15 segundos")
    }

    func testRequests() throws {
        XCTAssertEqual(try body(MediaOrder(.grokImage))["quality"] as? String, "low", "explícito: «auto» podría elegir el caro")
        XCTAssertEqual(try body(MediaOrder(.banana))["store"] as? Bool, false)
        XCTAssertEqual(try body(MediaOrder(.grokVideo))["duration"] as? Int, 5)
    }

    func testVideosOnlyComeFromTheirMaker() {
        let base = URL(string: "https://api.grok.com/v1")!
        XCTAssertTrue(MediaWire.allowed(URL(string: "https://vidgen.x.ai/a/video.mp4")!, base: base))
        for bad in ["http://vidgen.x.ai/a.mp4", "https://x.ai.otro.com/a", "https://fakex.ai/a", "file:///etc/hosts"] { XCTAssertFalse(MediaWire.allowed(URL(string: bad)!, base: base), bad) }
    }

    /// Una galería con cosas nuevas tiene que seguir abriéndose en la versión anterior, que no conoce `by` ni `video`.
    func testOldVersionsKeepTheGallery() throws {
        let item = GalleryItem(file: "a.mp4", prompt: "x", generator: .flux, width: 1, height: 1, at: Date(), style: nil, by: "Grok Video", video: true, cost: .usd(0.1))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        XCTAssertEqual(json["generator"] as? String, "flux")
        XCTAssertEqual(item.maker, "Grok Video")
        let old = try JSONDecoder().decode(ImageGenSettings.self, from: Data(#"{"generator":"apple","aspect":"1:1","resolution":1024,"style":"Boceto"}"#.utf8))
        XCTAssertNil(old.outside)
    }
}

final class CloudMediaServerTests: XCTestCase {
    private var book: SpendLedger!, settings = HybridSettings()
    override func setUpWithError() throws {
        guard let root = ProcessInfo.processInfo.environment["VESPER_APIS"] else { throw XCTSkip("sin APIs simuladas") }
        book = try SpendLedger(path: ":memory:")
        settings = HybridSettings()
        settings.online = true
        for (kind, path) in [(ProviderKind.xai, "v1"), (.gemini, "v1beta")] {
            let i = settings.providers.firstIndex { $0.kind == kind }!
            settings.providers[i].address = "\(root)/\(kind.rawValue)/\(path)"
            settings.providers[i].enabled = true
            try book.save(Fund(provider: settings.providers[i].id, amount: .usd(5), starts: Date(timeIntervalSinceNow: -60)))
        }
        settings.budget = Budget()
    }
    private func runner(_ key: String? = "clave-de-prueba") -> CloudMediaRunner { CloudMediaRunner(ledger: book, key: { _ in key }, pause: 0.05, patience: 5) }
    private func why(_ work: () async throws -> Void) async -> String { do { try await work(); return "salió" } catch { return (error as? VesperError)?.message ?? "\(error)" } }

    func testImages() async throws {
        for model in [MediaModel.grokImage, .banana] {
            let before = book.month().cost, order = MediaOrder(model)
            let image = try await runner().image("Un faro", order, settings: settings)
            XCTAssertEqual(image.prefix(2), Data([0x89, 0x50]))
            XCTAssertEqual(book.month().cost, before + order.price)
        }
        let refused = await why { _ = try await self.runner().image("algo prohibido", MediaOrder(.grokImage), settings: self.settings) }
        XCTAssertTrue(refused.contains("sin imagen"), refused)
        let badKey = await why { _ = try await self.runner("otra").image("Un faro", MediaOrder(.grokImage), settings: self.settings) }
        XCTAssertTrue(badKey.contains("clave"), badKey)
    }

    func testVideoWaitsDownloadsAndCanBeResumed() async throws {
        let order = MediaOrder(.grokVideoLite)
        let video = try await runner().video("Un faro", order, settings: settings)
        XCTAssertGreaterThan(video.count, 1000)
        XCTAssertNil(runner().waiting)
        XCTAssertEqual(book.month().cost, order.price)
        // Se cortó la espera: queda en camino y se retira sin pagar de nuevo.
        var hasty = runner()
        hasty.patience = 0
        let late = await why { _ = try await hasty.video("Otro faro", order, settings: self.settings) }
        XCTAssertTrue(late.contains("en camino"), late)
        XCTAssertEqual(runner().waiting?.prompt, "Otro faro")
        let second = await why { _ = try await self.runner().video("Uno más", order, settings: self.settings) }
        XCTAssertTrue(second.contains("Ya hay"), second)
        let found = try await runner().fetch(settings: settings)
        XCTAssertEqual(found.video.prompt, "Otro faro")
        XCTAssertEqual(book.month().cost, order.price + order.price)
        for (ask, part) in [("algo prohibido", "reglas"), ("algo ajeno", "dirección")] {
            let said = await why { _ = try await self.runner().video(ask, order, settings: self.settings) }
            XCTAssertTrue(said.contains(part), said)
            XCTAssertNil(runner().waiting)
        }
    }

    func testCapsStopBeforeAsking() async {
        settings.budget.perRequest = .usd(0.05)
        let said = runner().trouble(MediaOrder(.grokVideo), settings: settings) ?? ""
        XCTAssertTrue(said.contains("tope por consulta"), said)
        settings.online = false
        XCTAssertTrue(runner().trouble(MediaOrder(.grokImage), settings: settings)?.contains("afuera") ?? false)
        XCTAssertEqual(book.month().queries, 0)
    }
}
