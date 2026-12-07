import XCTest
@testable import VesperNuevaCore

final class VoiceTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let name = "vn.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testDefaultsAreOffAndNormalSpeed() {
        let v = VoiceSettings()
        XCTAssertFalse(v.autoRead)
        XCTAssertNil(v.readVoiceID)
        XCTAssertEqual(v.rate, 0.5)
        XCTAssertNil(v.conversationVoiceID)
    }

    func testPersistenceAndClamping() {
        let d = fresh()
        XCTAssertEqual(VoiceSettings.load(d), VoiceSettings())
        var v = VoiceSettings(readVoiceID: "com.apple.voice.fake.es-AR", rate: 0.42, autoRead: true)
        v.save(d)
        XCTAssertEqual(VoiceSettings.load(d), v)
        v.rate = 9; XCTAssertEqual(v.clamped().rate, 0.6)
        v.rate = -1; XCTAssertEqual(v.clamped().rate, 0.3)
        v.rate = .nan; XCTAssertEqual(v.clamped().rate, 0.5)
        v.readVoiceID = ""; XCTAssertNil(v.clamped().readVoiceID)
    }

    func testConversationVoiceFieldSurvivesButIsNotUsed() {
        let d = fresh()
        VoiceSettings(conversationVoiceID: "reservada").save(d)
        XCTAssertEqual(VoiceSettings.load(d).conversationVoiceID, "reservada")
        // Los ajustes guardados por la versión anterior (sin el campo) siguen leyéndose.
        d.set(Data(#"{"rate":0.4,"autoRead":true}"#.utf8), forKey: VoiceSettings.key)
        let old = VoiceSettings.load(d)
        XCTAssertEqual(old.rate, 0.4)
        XCTAssertTrue(old.autoRead)
    }

    private let voices: [VoiceInfo] = [
        VoiceInfo(id: "en1", name: "Samantha", language: "en-US", quality: .premium),
        VoiceInfo(id: "es-es-basic", name: "Monica", language: "es-ES", quality: .basic),
        VoiceInfo(id: "es-mx", name: "Paulina", language: "es-MX", quality: .enhanced),
        VoiceInfo(id: "es-ar-basic", name: "Diego", language: "es-AR", quality: .basic),
        VoiceInfo(id: "es-ar-prem", name: "Carlos", language: "es_AR", quality: .premium),
        VoiceInfo(id: "es-419", name: "Juan", language: "es-419", quality: .enhanced),
        VoiceInfo(id: "pt", name: "Luciana", language: "pt-BR", quality: .enhanced),
    ]

    func testOnlySpanishAndRegionOrder() {
        let ids = VoiceCatalog.spanish(voices).map(\.id)
        XCTAssertEqual(ids, ["es-ar-prem", "es-ar-basic", "es-419", "es-es-basic", "es-mx"])
        XCTAssertFalse(ids.contains("en1"))
        XCTAssertFalse(ids.contains("pt"))
    }

    func testResolveKeepsChoiceOrFallsBackToBest() {
        XCTAssertEqual(VoiceCatalog.resolve(selected: "es-419", in: voices)?.id, "es-419")
        XCTAssertEqual(VoiceCatalog.resolve(selected: nil, in: voices)?.id, "es-ar-prem")
        XCTAssertEqual(VoiceCatalog.resolve(selected: "desinstalada", in: voices)?.id, "es-ar-prem")
        XCTAssertNil(VoiceCatalog.resolve(selected: nil, in: [voices[0]]))
        // Una voz que no es española no se puede elegir aunque su id esté guardado.
        XCTAssertEqual(VoiceCatalog.resolve(selected: "en1", in: voices)?.id, "es-ar-prem")
    }

    func testQualityTitles() {
        XCTAssertEqual([VoiceQuality.basic, .enhanced, .premium].map(\.title), ["básica", "mejorada", "premium"])
        XCTAssertTrue(VoiceQuality.premium > VoiceQuality.enhanced)
    }

    func testRateTitle() {
        XCTAssertEqual(VoiceSettings.rateTitle(0.5), "Normal · 0,50")
        XCTAssertTrue(VoiceSettings.rateTitle(0.3).hasPrefix("Lenta"))
        XCTAssertTrue(VoiceSettings.rateTitle(0.6).hasPrefix("Rápida"))
    }

    func testAudioPermitOnlyOpensSettingsWhenBlocked() {
        XCTAssertFalse(AudioPermitState.notAsked.needsSettings)
        XCTAssertFalse(AudioPermitState.allowed.needsSettings)
        XCTAssertTrue(AudioPermitState.blocked.needsSettings)
        XCTAssertTrue(AudioPermitState.canAsk([.allowed, .notAsked]))
        XCTAssertFalse(AudioPermitState.canAsk([.allowed, .blocked]))
        XCTAssertTrue(AudioPermitState.anyBlocked([.allowed, .blocked]))
        XCTAssertEqual(AudioPermit.microphone.title, "Micrófono")
        XCTAssertEqual(AudioPermit.speech.title, "Reconocimiento de voz")
    }

    // MARK: Texto que se lee

    func testSpeechNeverReceivesThoughtOrMarkers() {
        let raw = "<|channel>thought\nEl usuario saluda, pienso la respuesta<channel|>¡Hola! Todo bien.<turn|>"
        let spoken = SpeechText.prepare(raw)
        XCTAssertEqual(spoken, "¡Hola! Todo bien.")
        for bad in ["<|", "|>", "thought", "pienso", "turn", "channel"] {
            XCTAssertFalse(spoken?.contains(bad) ?? false, bad)
        }
        XCTAssertNil(SpeechText.prepare("<|channel>thought\nsolo pensamiento"))
        XCTAssertNil(SpeechText.prepare("   "))
    }

    func testSpeechStripsMarkdownSymbols() {
        let spoken = SpeechText.prepare("## Título\n\n**Importante**: mirá [esto](https://ejemplo.invalid/x) y `código`.\n* uno\n- dos\n")
        XCTAssertEqual(spoken, "Título\n\nImportante: mirá esto y código.\nuno\ndos")
    }

    func testSpeechKeepsPlainTextAndAccents() {
        XCTAssertEqual(SpeechText.prepare("¿Cómo andás? 3 < 5"), "¿Cómo andás? 3 < 5")
    }

    func testDictationLocalesStartWithArgentina() {
        XCTAssertEqual(DictationLocales.candidates.first, "es-AR")
        XCTAssertTrue(DictationLocales.candidates.allSatisfy { VoiceCatalog.isSpanish($0) })
    }
}
