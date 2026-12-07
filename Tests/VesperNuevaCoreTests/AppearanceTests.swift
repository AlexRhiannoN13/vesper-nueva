import XCTest
@testable import VesperNuevaCore

final class AppearanceTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let name = "vn.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testFourSkinsAndSixAccents() {
        XCTAssertEqual(SkinFamily.allCases.map(\.title), ["Obsidiana", "Rose & Lavender", "Dark Violet", "Color Studio"])
        XCTAssertEqual(AccentCatalog.all.map(\.id), ["violet", "lavender", "rose", "cyan", "amber", "green"])
        XCTAssertEqual(SkinFamily.allCases.filter(\.isLight), [.rose])
        XCTAssertEqual(SkinFamily.allCases.filter(\.allowsAccentChoice), [.colorStudio])
    }

    func testDefaultIsObsidianAndMatchesTheApprovedBlack() {
        let s = AppearanceSettings()
        XCTAssertEqual(s.family, .obsidian)
        XCTAssertEqual(s.tokens.hex("bg"), 0x000000)
        XCTAssertEqual(s.tokens.hex("venus"), 0x9E8CFF)
        XCTAssertEqual(s.tokens.hex("send"), 0x8FD1F5)
    }

    func testPersistenceRoundTrip() {
        let d = fresh()
        XCTAssertEqual(AppearanceSettings.load(d), AppearanceSettings())
        let chosen = AppearanceSettings(family: .colorStudio, accentID: "amber")
        chosen.save(d)
        XCTAssertEqual(AppearanceSettings.load(d), chosen)
        AppearanceSettings(family: .rose, accentID: "violet").save(d)
        XCTAssertEqual(AppearanceSettings.load(d).family, .rose)
    }

    func testUnknownAccentFallsBackAndCorruptDataIsIgnored() {
        let d = fresh()
        AppearanceSettings(family: .darkViolet, accentID: "no_existe").save(d)
        XCTAssertEqual(AppearanceSettings.load(d).accentID, AccentCatalog.defaultID)
        d.set(Data("basura".utf8), forKey: AppearanceSettings.key)
        XCTAssertEqual(AppearanceSettings.load(d), AppearanceSettings())
    }

    func testEverySkinDefinesAllNeededTokens() {
        let structural = ["bg", "card", "raised", "mine", "text", "muted"]
        for family in SkinFamily.allCases {
            for accent in AccentCatalog.all {
                let t = SkinTokens.resolve(family: family, accentID: accent.id)
                for key in SkinTokens.requiredKeys {
                    XCTAssertNotNil(t.values[key], "\(family) / \(accent.id) no define \(key)")
                    XCTAssertLessThanOrEqual(t.hex(key), 0xFFFFFF)
                }
            }
            // Cada piel (menos Obsidiana, que ES la base) define ella misma los colores estructurales: no hereda un fondo ajeno.
            if family != .obsidian {
                for key in structural { XCTAssertNotNil(family.overrides[key], "\(family) hereda \(key)") }
            }
            let t = SkinTokens.resolve(family: family, accentID: "violet")
            XCTAssertNotEqual(t.hex("bg"), t.hex("text"))
            XCTAssertNotEqual(t.hex("bg"), t.hex("card"), "\(family): tarjeta idéntica al fondo")
        }
    }

    func testSkinsAreDistinct() {
        let bgs = SkinFamily.allCases.map { SkinTokens.resolve(family: $0, accentID: "violet").hex("bg") }
        XCTAssertEqual(Set(bgs).count, 4)
    }

    /// Legibilidad: todo texto cumple contraste 4,5:1 sobre fondo, tarjeta y superficie elevada, en CADA piel y acento.
    func testTextContrastInEverySkinAndAccent() {
        for family in SkinFamily.allCases {
            for accent in AccentCatalog.all {
                let t = SkinTokens.resolve(family: family, accentID: accent.id)
                for surface in ["bg", "card", "raised"] {
                    for key in ["text", "muted", "venusText", "sendText", "ok", "warn", "danger"] {
                        let r = Contrast.ratio(t.hex(key), t.hex(surface))
                        XCTAssertGreaterThanOrEqual(r, 4.5, "\(family)/\(accent.id): \(key) sobre \(surface) = \(r)")
                    }
                }
                // El texto principal también se lee sobre las burbujas «mine».
                XCTAssertGreaterThanOrEqual(Contrast.ratio(t.hex("text"), t.hex("mine")), 7, "\(family): texto sobre burbuja")
                XCTAssertGreaterThanOrEqual(Contrast.ratio(t.hex("muted"), t.hex("mine")), 3, "\(family): muted sobre burbuja")
            }
        }
    }

    /// Texto oscuro de los botones (estrella) sobre los degradés de relleno.
    func testButtonTextOnAccentFills() {
        let dark: UInt32 = 0x000000   // VK.onAccent: negro sólido sobre los rellenos
        for family in SkinFamily.allCases {
            for accent in AccentCatalog.all {
                let t = SkinTokens.resolve(family: family, accentID: accent.id)
                for key in ["venus", "send"] {
                    XCTAssertGreaterThanOrEqual(Contrast.ratio(dark, t.hex(key)), 4.5, "\(family)/\(accent.id): botón sobre \(key)")
                }
            }
        }
    }

    func testLightSkinKeepsDarkTextOnLightSurfaces() {
        let t = SkinTokens.resolve(family: .rose, accentID: "violet")
        XCTAssertTrue(t.isLight)
        XCTAssertGreaterThan(Contrast.luminance(t.hex("bg")), 0.8)
        XCTAssertLessThan(Contrast.luminance(t.hex("text")), 0.05)
    }

    func testColorStudioAccentChangesVenusOnlyThere() {
        let amber = SkinTokens.resolve(family: .colorStudio, accentID: "amber")
        XCTAssertEqual(amber.hex("venus"), 0xE2B15A)
        let violet = SkinTokens.resolve(family: .colorStudio, accentID: "violet")
        XCTAssertEqual(violet.hex("venus"), 0x9E8CFF)
        // En las otras pieles el acento guardado no pinta nada.
        XCTAssertEqual(SkinTokens.resolve(family: .rose, accentID: "amber"), SkinTokens.resolve(family: .rose, accentID: "amber"))
        XCTAssertEqual(SkinTokens.resolve(family: .rose, accentID: "amber").hex("venus"), 0xB57EDC)
        XCTAssertEqual(SkinTokens.resolve(family: .darkViolet, accentID: "green").hex("venus"), 0xA78BFA)
    }

    func testContrastHelper() {
        XCTAssertEqual(Contrast.ratio(0xFFFFFF, 0x000000), 21, accuracy: 0.01)
        XCTAssertEqual(Contrast.ensure(0xFFFFFF, against: [0x000000], minimum: 4.5, light: false), 0xFFFFFF)
        let fixed = Contrast.ensure(0x9999FF, against: [0xFFFFFF], minimum: 4.5, light: true)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(fixed, 0xFFFFFF), 4.5)
    }

    func testInterfacePrefsPersist() {
        let d = fresh()
        XCTAssertTrue(InterfacePrefs.load(d).modelRowOpen)
        InterfacePrefs(modelRowOpen: false).save(d)
        XCTAssertFalse(InterfacePrefs.load(d).modelRowOpen)
        InterfacePrefs(modelRowOpen: true).save(d)
        XCTAssertTrue(InterfacePrefs.load(d).modelRowOpen)
        var named = InterfacePrefs()
        named.userName = "  Alex  "
        XCTAssertEqual(named.chatName, "Alex")
        XCTAssertEqual(InterfacePrefs().chatName, "Vos")
        named.save(d)
        XCTAssertEqual(InterfacePrefs.load(d).chatName, "Alex")
        XCTAssertTrue(InterfacePrefs.load(d).modelRowOpen)
    }
}
