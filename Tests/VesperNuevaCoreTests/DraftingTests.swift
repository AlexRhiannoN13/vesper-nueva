import XCTest
@testable import VesperNuevaCore

final class DraftPaceTests: XCTestCase {
    /// Un iPhone inventado. `alone`: ms de una vuelta sola; `each`: lo que suma cada propuesto; `step`: lo que tarda el borrador por token.
    /// `easy`: qué parte del texto es fácil de adivinar.
    private struct Phone {
        var alone = 100.0, each = 15.0, step = 6.0, easy = 0.45
        /// Ms de una vuelta según cuántos se proponen, cuando no es una recta.
        var rounds: [Double]? = nil
        var seed: UInt64 = 42
        mutating func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
        mutating func guess(_ depth: Int) -> (confidence: Float, right: Bool) {
            let c = random() < easy ? 0.95 + 0.05 * random() : 0.5 + 0.45 * random()
            return (Float(c), random() < pow(c, depth == 0 ? 1.5 : 2.5) * 0.97)
        }
    }

    /// - Returns: tokens por segundo.
    private func write(_ pace: inout DraftPace, _ phone: inout Phone, tokens: Int) -> Double {
        var done = 0, ms = 0.0
        while done < tokens {
            var sent = 0, asked = 0, right: [Bool] = []
            if pace.begin(room: 100, draftCosts: true) > 0 {
                ask: while true {
                    let g = phone.guess(sent)
                    asked += 1
                    right.append(g.right)
                    switch pace.weigh(token: 1, confidence: g.confidence) {
                    case .stop: break ask
                    case .last: sent += 1; break ask
                    case .more: sent += 1
                    }
                }
            }
            let good = right.prefix(sent).prefix { $0 }.count
            // Lo que elige el modelo: 1 si coincide con lo propuesto.
            let last: Int32 = good < right.count && right[good] ? 1 : 2
            let verify = phone.rounds?[sent] ?? phone.alone + phone.each * Double(sent), draft = phone.step * Double(asked)
            pace.record(chosen: Array(repeating: 1, count: good) + [last], verify: verify, draft: draft, asked: asked)
            done += good + 1
            ms += verify + draft
        }
        return Double(done) * 1000 / ms
    }

    func testStartsWritingOneByOne() {
        var pace = DraftPace()
        XCTAssertEqual(pace.begin(room: 100, draftCosts: true), 0, "Lo primero es saber cuánto tarda sin arriesgar")
        XCTAssertFalse(pace.settled)
    }

    func testGoodDraftWritesFaster() {
        var pace = DraftPace(), phone = Phone()
        XCTAssertGreaterThan(write(&pace, &phone, tokens: 600), 14.5, "De a uno serían 10 por segundo")
        XCTAssertTrue(pace.settled && pace.helps)
        XCTAssertEqual(pace.plainSpeed, 10, accuracy: 0.6, "Lo que se muestra como «sin él» tiene que ser verdad")
        XCTAssertGreaterThan(pace.acceptance, 0.6)
    }

    func testWorthlessDraftCostsAlmostNothing() {
        var pace = DraftPace(), phone = Phone(each: 90, step: 20)
        XCTAssertGreaterThan(write(&pace, &phone, tokens: 1500), 9.6, "Probar no puede costar más de unos puntos sobre 10 por segundo")
        XCTAssertFalse(pace.helps)
    }

    /// Así dio Gemma 4 E4B en una máquina de GitHub: cuatro tokens juntos cuestan menos que tres.
    func testFindsTheCheapSize() {
        var pace = DraftPace(), phone = Phone(step: 10, easy: 0.35, rounds: [137, 215, 285, 215, 300, 330])
        XCTAssertGreaterThan(write(&pace, &phone, tokens: 1500), 8.4, "De a uno serían 7,3 por segundo")
        XCTAssertTrue(pace.helps)
    }

    func testFollowsTheTopicWithoutWaiting() {
        var pace = DraftPace(), phone = Phone(easy: 0.1)
        _ = write(&pace, &phone, tokens: 500)
        phone.easy = 0.95
        XCTAssertGreaterThan(write(&pace, &phone, tokens: 200), 18, "Al copiar o listar tiene que soltarse enseguida")
    }

    func testFollowsTheHeat() {
        var pace = DraftPace(), phone = Phone()
        _ = write(&pace, &phone, tokens: 500)
        phone.alone = 180; phone.each = 27; phone.step = 11
        _ = write(&pace, &phone, tokens: 500)
        XCTAssertEqual(pace.plainSpeed, 1000 / 180, accuracy: 0.6)
    }

    func testHiccupsAreIgnored() {
        var pace = DraftPace(), phone = Phone()
        _ = write(&pace, &phone, tokens: 300)
        let before = pace.plainSpeed
        _ = pace.begin(room: 100, draftCosts: true)
        pace.record(chosen: [1], verify: 9_000, draft: 0, asked: 0)
        XCTAssertEqual(pace.plainSpeed, before, accuracy: 0.01)
    }

    func testRoomIsRespected() {
        var pace = DraftPace(), phone = Phone(easy: 1)
        _ = write(&pace, &phone, tokens: 200)
        XCTAssertLessThanOrEqual(pace.begin(room: 1, draftCosts: true), 1)
        XCTAssertEqual(pace.begin(room: -3, draftCosts: true), 0)
        XCTAssertEqual(pace.weigh(token: 1, confidence: 1), .stop)
    }

    func testRepetitionsAreFree() {
        var pace = DraftPace()
        for _ in 0..<3 { _ = pace.begin(room: 100, draftCosts: false); pace.record(chosen: [7], verify: 100, draft: 0, asked: 0) }
        XCTAssertEqual(pace.begin(room: 100, draftCosts: false), DraftPace.limit)
        XCTAssertNotEqual(pace.weigh(token: 7, confidence: nil), .stop)
    }

    func testSavedPaceIsAStartingPoint() throws {
        var pace = DraftPace(), phone = Phone()
        _ = write(&pace, &phone, tokens: 1000)
        var back = try JSONDecoder().decode(DraftPace.self, from: JSONEncoder().encode(pace))
        XCTAssertEqual(back.plainSpeed, pace.plainSpeed, accuracy: 0.1)
        XCTAssertGreaterThan(back.begin(room: 100, draftCosts: true), 0, "No empieza de cero en cada carga")
        for broken in [#"{"hits":[],"cases":[],"fit":[]}"#, #"{"hits":[1],"cases":[0],"fit":[0,0,0,0,0]}"#] {
            XCTAssertEqual(try JSONDecoder().decode(DraftPace.self, from: Data(broken.utf8)), DraftPace())
        }
    }

    func testUselessDrafterRests() {
        var log = DraftLog(), bad = DraftPace(), good = DraftPace(), slow = Phone(each: 90, step: 20), fast = Phone()
        XCTAssertTrue(log.shouldLoad("nuevo"))
        _ = write(&bad, &slow, tokens: 1500)
        _ = write(&good, &fast, tokens: 1500)
        log.keep(bad, for: "malo")
        log.keep(good, for: "bueno")
        XCTAssertTrue(log.shouldLoad("bueno"))
        guard bad.rounds >= 400 else { return XCTFail("faltan vueltas: \(bad.rounds)") }
        XCTAssertEqual((1...20).filter { _ in log.shouldLoad("malo") }.count, 2, "una de cada diez aperturas")
    }

    func testLogKeepsOnlyAFewModels() {
        let defaults = UserDefaults(suiteName: "vn-test-\(UUID().uuidString)")!
        var log = DraftLog()
        for i in 0..<20 { log.keep(DraftPace(), for: "modelo\(i)") }
        XCTAssertEqual(log.paces.count, DraftLog.maxModels)
        XCTAssertNotNil(log.paces["modelo19"])
        log.save(defaults)
        XCTAssertEqual(DraftLog.load(defaults).paces.count, DraftLog.maxModels)
    }
}

final class EchoDraftTests: XCTestCase {
    func testRepeatsWhatFollowedLastTime() {
        var echo = EchoDraft()
        let text: [Int32] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 1, 2, 3]
        echo.track(text)
        XCTAssertEqual(echo.propose(after: text, last: 4, limit: 3), [5, 6, 7])
        XCTAssertEqual(echo.propose(after: text, last: 5, limit: 3), [])
        XCTAssertEqual(echo.propose(after: text, last: 4, limit: 0), [])
    }

    func testPrefersTheMostRecent() {
        var echo = EchoDraft()
        let text: [Int32] = [1, 2, 3, 4, 50, 1, 2, 3, 4, 60, 70, 1, 2, 3]
        echo.track(text)
        XCTAssertEqual(echo.propose(after: text, last: 4, limit: 5), [60, 70, 1, 2, 3])
    }

    func testGrowsAndShrinksWithTheCache() {
        var echo = EchoDraft()
        var text: [Int32] = [1, 2, 3, 4, 5]
        echo.track(text)
        text += [9, 9, 1, 2, 3]
        echo.track(text)
        XCTAssertEqual(echo.propose(after: text, last: 4, limit: 1), [5])
        text = [7, 7, 7, 1, 2, 3]
        echo.track(text)
        XCTAssertEqual(echo.propose(after: text, last: 4, limit: 1), [])
    }

    func testNeverProposesPictures() {
        var echo = EchoDraft()
        let text: [Int32] = [1, 2, 3, 4, -1, -1, 1, 2, 3]
        echo.track(text)
        XCTAssertEqual(echo.propose(after: text, last: 4, limit: 4), [])
    }

    func testShortTexts() {
        var echo = EchoDraft()
        echo.track([])
        echo.track([1, 2])
        XCTAssertEqual(echo.propose(after: [1, 2], last: 3, limit: 4), [])
    }
}

final class KVSnapshotTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("vn-kv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testSaveLoadRemove() throws {
        let card = KVSnapshot(engine: LlamaBuild.id, model: "m", scope: KVSnapshot.mark("a", "b"), context: 4096, precision: .full, tokens: 900, content: KVSnapshot.content([1, 2]), bytes: 10)
        XCTAssertNil(KVSnapshot.load(in: folder))
        XCTAssertTrue(card.save(in: folder))
        XCTAssertEqual(KVSnapshot.load(in: folder), card)
        var again = card
        again.bytes = 0
        XCTAssertTrue(card.holds(again))
        again.content = KVSnapshot.content([1, 3])
        XCTAssertFalse(card.holds(again))
        try Data([1]).write(to: KVSnapshot.files(in: folder).state)
        KVSnapshot.remove(in: folder)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testMarkSeparatesParts() {
        XCTAssertNotEqual(KVSnapshot.mark("ab", "c"), KVSnapshot.mark("a", "bc"))
        XCTAssertEqual(KVSnapshot.mark("ab", "c"), KVSnapshot.mark("ab", "c"))
        XCTAssertFalse(KVSnapshot.mark("indicaciones de Alex").contains("Alex"))
    }

    func testFingerprintNoticesAnotherFile() throws {
        let file = folder.appendingPathComponent("m.gguf")
        try Data([1, 2]).write(to: file)
        let first = KVSnapshot.fingerprint(file.path)
        try Data([1, 2, 3]).write(to: file)
        XCTAssertNotEqual(first, KVSnapshot.fingerprint(file.path))
    }
}

final class DrafterFileTests: XCTestCase {
    private func header(_ architecture: String, _ numbers: [String: UInt32]) throws -> GGUFInfo {
        var d = Data("GGUF".utf8)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func text(_ s: String) { u64(UInt64(s.utf8.count)); d.append(contentsOf: Data(s.utf8)) }
        u32(3); u64(0); u64(UInt64(1 + numbers.count))
        text("general.architecture"); u32(8); text(architecture)
        for (key, value) in numbers.sorted(by: { $0.key < $1.key }) { text(key); u32(4); u32(value) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vn-\(UUID().uuidString).gguf")
        try d.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try GGUFReader.read(url)
    }

    func testAcceleratorGoesWithItsSize() throws {
        let big = try header("gemma4", ["gemma4.embedding_length": 3840])
        let small = try header("gemma4", ["gemma4.embedding_length": 1536])
        let qwen = try header("qwen35", ["qwen35.embedding_length": 3840])
        let drafter = try header("gemma4-assistant", ["gemma4-assistant.embedding_length": 1024, "gemma4-assistant.embedding_length_out": 3840])
        XCTAssertEqual(drafter.kind, "assistant")
        XCTAssertTrue(drafter.speedsUp(big))
        XCTAssertFalse(drafter.speedsUp(small))
        XCTAssertFalse(drafter.speedsUp(qwen))
        XCTAssertFalse(big.speedsUp(big))
        XCTAssertThrowsError(try ModelRegistry.validateForChat(drafter))
        XCTAssertNoThrow(try ModelRegistry.validateForChat(big))
    }

    func testOldRegistryStillOpens() throws {
        let old = #"{"id":"a","name":"Gemma","fileName":"a.gguf","sizeBytes":1,"importedAt":0}"#
        if let entry = try? JSONDecoder().decode(ModelEntry.self, from: Data(old.utf8)) { XCTAssertNil(entry.drafterFileName) }
        let entry = ModelEntry(id: "a", name: "Gemma", fileName: "a.gguf", architecture: "gemma4", sizeLabel: nil)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        json["drafterFileName"] = nil
        XCTAssertEqual(try JSONDecoder().decode(ModelEntry.self, from: JSONSerialization.data(withJSONObject: json)), entry)
    }

    func testSettingsFromBeforeKeepDraftingOn() throws {
        let old = Data(#"{"contextSize":8192,"maxOutputTokens":512,"temperature":0.5,"gpu":true,"customNote":"x"}"#.utf8)
        let s = try JSONDecoder().decode(EngineSettings.self, from: old)
        XCTAssertTrue(s.drafting)
        XCTAssertEqual(s.contextSize, 8192)
        var off = s; off.drafting = false
        XCTAssertNotEqual(off.loadKey, s.loadKey, "Cambiarlo tiene que recargar el modelo")
    }
}

final class AcceleratorRoomTests: XCTestCase {
    func testOnlyWithAirLeft() {
        XCTAssertTrue(LoadPlan.acceleratorFits(bytes: 323_000_000, available: 900_000_000))
        XCTAssertFalse(LoadPlan.acceleratorFits(bytes: 323_000_000, available: 700_000_000))
        XCTAssertTrue(LoadPlan.acceleratorFits(bytes: 60_000_000, available: 500_000_000))
        XCTAssertFalse(LoadPlan.acceleratorFits(bytes: 60_000_000, available: 0))
        XCTAssertFalse(LoadPlan.acceleratorFits(bytes: 0, available: 9_000_000_000))
    }
}

final class ModelCatalogTests: XCTestCase {
    func testEveryItemIsPinnedAndHttps() throws {
        XCTAssertEqual(Set(ModelCatalog.items.map(\.id)).count, ModelCatalog.items.count)
        for item in ModelCatalog.items {
            XCTAssertEqual(item.sha256.count, 64, item.name)
            XCTAssertTrue(item.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase }, item.name)
            let url = try XCTUnwrap(item.url)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "huggingface.co")
            XCTAssertTrue(item.fileName.hasSuffix(".gguf"))
            XCTAssertFalse(item.license.isEmpty)
        }
        XCTAssertNil(ModelCatalog.item("otro"))
    }
}
