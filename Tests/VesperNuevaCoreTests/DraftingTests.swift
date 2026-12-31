import XCTest
@testable import VesperNuevaCore

final class DraftPaceTests: XCTestCase {
    /// Un iPhone inventado: escribir de a uno cuesta `one`; cada token propuesto suma `extra`; cada propuesta acierta con probabilidad `hit`.
    private struct Phone {
        var one = 100.0, extra = 12.0, hit = 0.6, overhead = 15.0
        var seed: UInt64 = 42
        mutating func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
        mutating func round(_ n: Int) -> (accepted: Int, ms: Double) {
            var ok = 0
            while ok < n, random() < hit { ok += 1 }
            return (ok, n == 0 ? one : one + overhead + extra * Double(n))
        }
    }

    private func write(_ pace: inout DraftPace, _ phone: inout Phone, tokens: Int) -> Double {
        var done = 0, ms = 0.0
        while done < tokens {
            let n = pace.next()
            let r = phone.round(n)
            pace.record(asked: n, proposed: n, accepted: r.accepted, milliseconds: r.ms)
            done += r.accepted + 1
            ms += r.ms
        }
        return Double(done) * 1000 / ms
    }

    func testStartsWritingOneByOne() {
        XCTAssertEqual(DraftPace().next(), 0, "Lo primero es saber cuánto tarda sin arriesgar")
    }

    func testGoodDraftEndsFasterThanPlain() {
        var pace = DraftPace(), phone = Phone(hit: 0.75)
        let speed = write(&pace, &phone, tokens: 1500)
        XCTAssertGreaterThan(speed, 13, "De a uno serían 10 por segundo")
        XCTAssertGreaterThanOrEqual(pace.bestChoice, 2)
        XCTAssertEqual(pace.acceptance, 0.6, accuracy: 0.25)
    }

    func testBadDraftIsAbandoned() {
        var pace = DraftPace(), phone = Phone(extra: 40, hit: 0.1, overhead: 40)
        let speed = write(&pace, &phone, tokens: 1500)
        XCTAssertEqual(pace.bestChoice, 0)
        XCTAssertGreaterThan(speed, 9.3, "Probar no puede costar más de unos puntos sobre 10 por segundo")
    }

    func testFollowsAChangeOfTopicAndHeat() {
        var pace = DraftPace(), phone = Phone(hit: 0.8)
        _ = write(&pace, &phone, tokens: 800)
        XCTAssertGreaterThan(pace.bestChoice, 0)
        phone.hit = 0.05; phone.one = 180; phone.extra = 60; phone.overhead = 60
        _ = write(&pace, &phone, tokens: 1500)
        XCTAssertEqual(pace.bestChoice, 0)
        phone = Phone(hit: 0.85)
        _ = write(&pace, &phone, tokens: 2500)
        XCTAssertGreaterThan(pace.bestChoice, 0, "Si vuelve a convenir, lo tiene que descubrir")
    }

    func testSavedPaceIsAStartingPoint() throws {
        var pace = DraftPace(), phone = Phone(hit: 0.8)
        _ = write(&pace, &phone, tokens: 1000)
        let back = try JSONDecoder().decode(DraftPace.self, from: JSONEncoder().encode(pace))
        XCTAssertEqual(back.bestChoice, pace.bestChoice)
        XCTAssertEqual(back.next(), pace.bestChoice, "No repite toda la prueba en cada carga")
        let broken = try JSONDecoder().decode(DraftPace.self, from: Data(#"{"arms":[]}"#.utf8))
        XCTAssertEqual(broken, DraftPace())
    }

    func testIgnoresNonsense() {
        var pace = DraftPace()
        pace.record(asked: 4, proposed: 4, accepted: 4, milliseconds: 10)
        pace.record(asked: 1, proposed: 1, accepted: 1, milliseconds: 0)
        pace.record(asked: 1, proposed: 1, accepted: 1, milliseconds: .nan)
        XCTAssertEqual(pace, DraftPace())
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
        let card = KVSnapshot(engine: LlamaBuild.id, model: "m", scope: KVSnapshot.mark("a", "b"), context: 4096, precision: .full, tokens: 900, bytes: 10)
        XCTAssertNil(KVSnapshot.load(in: folder))
        XCTAssertTrue(card.save(in: folder))
        XCTAssertEqual(KVSnapshot.load(in: folder), card)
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
