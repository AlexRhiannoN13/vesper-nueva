import XCTest
@testable import VesperNuevaCore

final class HomeLayoutTests: XCTestCase {
    func testOnlyRealFeaturesAppear() {
        XCTAssertEqual(HomeLayout.factoryOrder, ["chat", "images", "agents", "memory", "settings"])
        XCTAssertEqual(Feature.menuFeatures, [.agents, .models, .providers, .costs, .studio, .tasks, .settings])
        XCTAssertFalse(Feature.allCases.contains { $0.rawValue == "voice" })
    }

    func testChatOnTopHidesItFromGrid() {
        var l = HomeLayout.factory
        XCTAssertTrue(l.heroVisible)
        XCTAssertEqual(l.visible.map(\.id), ["images", "agents", "memory", "settings"])
        l.chatOnTop = false
        XCTAssertFalse(l.heroVisible)
        XCTAssertEqual(l.visible.map(\.id), ["chat", "images", "agents", "memory", "settings"])
        XCTAssertEqual(HomeLayout.rows(HomeLayout.factory.visible).map { $0.map(\.id) }, [["images", "agents"], ["memory"], ["settings"]])
    }

    func testHideShowAndHiddenList() {
        var l = HomeLayout.factory
        l.chatOnTop = false
        l.hide("chat")
        l.hide("images")
        l.hide("agents")
        l.hide("settings")
        l.hide("memory")
        XCTAssertTrue(l.visible.isEmpty)
        XCTAssertEqual(l.hiddenTiles.map(\.id), ["chat", "images", "agents", "memory", "settings"])
        l.show("chat")
        XCTAssertEqual(l.visible.map(\.id), ["chat"])
    }

    /// El editor tiene que andar con cualquier cantidad de mosaicos (los pasos futuros suman más).
    func testReorderWithFutureTiles() {
        var l = HomeLayout(tiles: ["chat", "voz", "memoria"].map { HomeTile(id: $0) }, chatOnTop: false)
        l.shift("memoria", by: -1)
        XCTAssertEqual(l.tiles.map(\.id), ["chat", "memoria", "voz"])
        l.shift("chat", by: 1)
        XCTAssertEqual(l.tiles.map(\.id), ["memoria", "chat", "voz"])
        l.shift("voz", by: 1)
        XCTAssertEqual(l.tiles.map(\.id), ["memoria", "chat", "voz"], "El último no se pasa del final")
        l.move("voz", before: "memoria")
        XCTAssertEqual(l.tiles.map(\.id), ["voz", "memoria", "chat"])
        l.move("voz", before: nil)
        XCTAssertEqual(l.tiles.map(\.id), ["memoria", "chat", "voz"])
    }

    func testRowsPairing() {
        let tiles = [HomeTile(id: "a"), HomeTile(id: "b", wide: true), HomeTile(id: "c"), HomeTile(id: "d"), HomeTile(id: "e")]
        XCTAssertEqual(HomeLayout.rows(tiles).map { $0.map(\.id) }, [["a"], ["b"], ["c", "d"], ["e"]])
    }

    func testNormalizedAddsNewFeatureAndDropsUnknown() {
        let saved = HomeLayout(tiles: [HomeTile(id: "viejo"), HomeTile(id: "chat", hidden: true), HomeTile(id: "chat")], glow: 9)
        let n = saved.normalized(known: ["chat", "voz"])
        XCTAssertEqual(n.tiles.map(\.id), ["chat", "voz"])
        XCTAssertTrue(n.tiles[0].hidden, "Se respeta lo que la persona ocultó")
        XCTAssertEqual(n.glow, 2)
    }

    func testCustomTextsAndReset() {
        XCTAssertNil(HomeLayout.custom("  ", factory: "X", max: 10))
        XCTAssertNil(HomeLayout.custom("VESPER Chat", factory: HomeLayout.defaultHeroTitle, max: 40))
        XCTAssertEqual(HomeLayout.custom("Mi charla con un nombre larguísimo", factory: "X", max: 8), "Mi charl")
        var l = HomeLayout.factory
        l.update("chat") { $0.title = "Charla"; $0.wide = true }
        l.heroTitle = "Hola"
        XCTAssertEqual(l.title(l.tiles[0]), "Charla")
        XCTAssertEqual(l.effectiveHeroTitle, "Hola")
        l.resetToFactory()
        XCTAssertEqual(l, .factory)
        XCTAssertEqual(l.title(l.tiles[0]), "VESPER Chat")
    }

    func testPersistence() {
        let defaults = UserDefaults(suiteName: "vn-home-\(UUID().uuidString)")!
        XCTAssertEqual(HomeLayout.load(defaults), .factory)
        var l = HomeLayout.factory
        l.chatOnTop = false
        l.update("chat") { $0.wide = true; $0.subtitle = "Sub ficticio" }
        l.glow = 1.5
        l.save(defaults)
        XCTAssertEqual(HomeLayout.load(defaults), l)
    }
}
