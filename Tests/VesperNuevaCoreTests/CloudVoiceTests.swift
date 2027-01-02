import XCTest
@testable import VesperNuevaCore

final class CloudVoiceTests: XCTestCase {
    private func body(_ call: HTTPCall) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(call.body)) as? [String: Any]) }

    func testAVoiceIsSavedWhereTheOldOneWas() throws {
        let v = CloudVoice(service: .elevenlabs, model: "eleven_v4", voice: "abc", name: "Sofía | clara")
        let back = try XCTUnwrap(CloudVoice(id: v.id))
        XCTAssertEqual(back.voice, "abc")
        XCTAssertEqual(back.name, "Sofía   clara")
        XCTAssertNil(CloudVoice(id: "com.apple.voice.premium.es-AR.Isabela"))
        XCTAssertNil(CloudVoice(id: "nube|otro|x|y|z"))
        XCTAssertEqual(v.using("eleven_v4_turbo").voice, "abc")
    }

    func testRequests() throws {
        let eleven = try VoiceWire.speech(CloudVoice(service: .elevenlabs, model: "eleven_v4_turbo", voice: "a/b", name: "x"), text: "Hola", base: URL(string: "https://api.elevenlabs.io/v1")!)
        XCTAssertEqual(eleven.url.absoluteString, "https://api.elevenlabs.io/v1/text-to-speech/a%2Fb?output_format=pcm_24000")
        XCTAssertEqual(try body(eleven)["model_id"] as? String, "eleven_v4_turbo")
        XCTAssertEqual(VoiceWire.auth(.elevenlabs, key: "k"), ["xi-api-key": "k"])
        XCTAssertEqual(VoiceWire.voicesCall(.elevenlabs, base: URL(string: "https://api.elevenlabs.io/v1")!, next: "t")?.url.absoluteString, "https://api.elevenlabs.io/v2/voices?page_size=100&next_page_token=t")
        let google = try body(VoiceWire.speech(VoiceWire.google[0], text: "Hola", base: URL(string: "https://generativelanguage.googleapis.com/v1beta")!))
        XCTAssertEqual(google["store"] as? Bool, false)
        XCTAssertEqual((google["response_format"] as? [String: Any])?["mime_type"] as? String, "audio/l16")
        let xai = try VoiceWire.speech(CloudVoice(service: .xai, model: "tts", voice: "eve", name: "Eve"), text: "Hola", base: URL(string: "https://api.grok.com/v1")!)
        XCTAssertEqual(xai.url.absoluteString, "https://api.grok.com/v1/tts")
    }

    func testListsAndAccount() {
        let eleven = VoiceWire.voices(.elevenlabs, Data(#"{"voices":[{"voice_id":"1","name":"Sofía","category":"cloned","labels":{"accent":"argentino","language":"es"}},{"name":"rota"}],"has_more":true,"next_page_token":"n"}"#.utf8))
        XCTAssertEqual(eleven.voices.map(\.name), ["Sofía"])
        XCTAssertEqual(eleven.voices[0].detail, "tuya, es, argentino")
        XCTAssertEqual(eleven.next, "n")
        XCTAssertEqual(ElevenAccount.parse(Data(#"{"tier":"free","character_count":1200,"character_limit":10000,"next_character_count_reset_unix":1800000000}"#.utf8))?.left, 8800)
        XCTAssertNil(ElevenAccount.parse(Data("{}".utf8)))
        XCTAssertTrue(VoiceWire.voices(.xai, Data("basura".utf8)).voices.isEmpty)
    }

    func testAudio() {
        let pcm = Data([1, 2, 3, 4, 5])
        XCTAssertEqual(VoiceWire.audio(.xai, pcm), Data([1, 2, 3, 4]), "nunca media muestra")
        let json = #"{"steps":[{"type":"model_output","content":[{"type":"text","text":"x"},{"type":"audio","data":"AQIDBA=="}]}]}"#
        XCTAssertEqual(VoiceWire.audio(.gemini, Data(json.utf8)), Data([1, 2, 3, 4]))
        XCTAssertNil(VoiceWire.audio(.gemini, Data("{}".utf8)))
        let wav = VoiceWire.wav(Data([1, 2, 3, 4]))
        XCTAssertEqual(wav.count, 48)
        XCTAssertEqual(VoiceWire.wav(wav), wav)
    }

    func testPricesAreNeverShort() {
        XCTAssertEqual(VoiceService.elevenlabs.sample("eleven_v4_turbo"), .usd(0.04))
        XCTAssertEqual(VoiceService.elevenlabs.sample("eleven_v4"), .usd(0.08))
        XCTAssertEqual(VoiceService.xai.sample("tts"), .usd(0.015))
        // Mil letras en español son cerca de un minuto: 1500 tokens de audio. El máximo tiene que ser mayor.
        XCTAssertGreaterThan(VoiceService.gemini.sample("gemini-3.8-flash-lite-tts"), Money.usd(12).times(tokens: 1500))
    }

    func testElevenLabsHasItsOwnKeyAndBalanceButDoesNotAnswer() throws {
        var s = HybridSettings()
        XCTAssertFalse(s.providers.contains { $0.id == "elevenlabs" })
        XCTAssertEqual(s.provider("elevenlabs")?.name, "ElevenLabs")
        XCTAssertEqual(s.payer(.elevenlabs)?.billing, .prepaid)
        XCTAssertNotNil(s.eleven.keyPlace)
        s.eleven.enabled = true
        s.eleven.budget.monthly = .usd(3)
        let back = try JSONDecoder().decode(HybridSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.eleven, s.eleven)
        XCTAssertFalse(try JSONDecoder().decode(HybridSettings.self, from: Data("{}".utf8)).eleven.enabled)
        XCTAssertTrue(VoiceWire.failure(.elevenlabs, status: 401, body: Data(#"{"detail":{"status":"quota_exceeded"}}"#.utf8)).message.contains("caracteres"))
    }
}

/// Contra las APIs simuladas: voces, sonido y gasto de punta a punta.
final class CloudVoiceServerTests: XCTestCase {
    private var root = "", book: SpendLedger!, settings = HybridSettings()

    override func setUpWithError() throws {
        guard let address = ProcessInfo.processInfo.environment["VESPER_APIS"] else { throw XCTSkip("sin APIs simuladas") }
        root = address
        book = try SpendLedger(path: ":memory:")
        settings = HybridSettings()
        settings.online = true
        settings.mode = .manual
        settings.eleven.address = root + "/elevenlabs/v1"
        settings.eleven.enabled = true
        for (kind, path) in [(ProviderKind.xai, "v1"), (.gemini, "v1beta")] {
            let i = settings.providers.firstIndex { $0.kind == kind }!
            settings.providers[i].address = "\(root)/\(kind.rawValue)/\(path)"
            settings.providers[i].enabled = true
            try book.save(Fund(provider: settings.providers[i].id, amount: .usd(5), starts: Date(timeIntervalSinceNow: -60)))
        }
    }
    private func runner(_ key: String? = "clave-de-prueba") -> CloudVoiceRunner { CloudVoiceRunner(ledger: book, key: { _ in key }) }

    func testListsVoicesAndWhatIsLeft() async throws {
        let eleven = try await runner().voices(.elevenlabs, settings: settings)
        XCTAssertEqual(eleven.voices.map(\.name), ["Sofía", "De la biblioteca", "Mateo"], "las dos páginas")
        XCTAssertEqual(eleven.account?.left, 8800)
        let xai = try await runner().voices(.xai, settings: settings), google = try await runner().voices(.gemini, settings: settings)
        XCTAssertEqual(xai.voices.map(\.voice), ["eve"])
        XCTAssertFalse(google.voices.isEmpty)
        XCTAssertEqual(book.month().queries, 0, "mirar no gasta")
        do { _ = try await runner("otra").voices(.elevenlabs, settings: settings); XCTFail("clave mala") } catch { XCTAssertFalse((error as? VesperError)?.message.contains("otra") ?? true) }
    }

    func testEachServiceSoundsAndIsCharged() async throws {
        let text = "Hola, soy VESPER. Así suena esta voz cuando te leo una respuesta."
        for voice in [CloudVoice(service: .elevenlabs, model: "eleven_v4_turbo", voice: "voz-uno", name: "Sofía"), CloudVoice(service: .xai, model: "tts", voice: "eve", name: "Eve"), VoiceWire.google[0]] {
            let before = book.month()
            let sound = try await runner().say(text, with: voice, settings: settings)
            XCTAssertEqual(sound.prefix(4), Data("RIFF".utf8))
            XCTAssertEqual(sound.count, 44 + 48_000, "\(voice.service): un segundo entero")
            let after = book.month()
            XCTAssertEqual(after.queries, before.queries + 1)
            XCTAssertGreaterThan(after.cost, before.cost)
            XCTAssertLessThanOrEqual(after.cost, before.cost + voice.service.ceiling(text, model: voice.model))
        }
        XCTAssertEqual(book.breakdown(.agent).map(\.name), ["Voz"])
    }

    func testRefusalsDoNotCostAndCapsStop() async throws {
        func why(_ text: String, _ voice: String, _ s: HybridSettings) async -> String {
            do { _ = try await runner().say(text, with: CloudVoice(service: .elevenlabs, model: "eleven_v4", voice: voice, name: "x"), settings: s); return "sonó" } catch { return (error as? VesperError)?.message ?? "\(error)" }
        }
        let paid = await why("Hola", "voz-paga", settings), empty = await why("sin cupo", "voz-uno", settings)
        XCTAssertTrue(paid.contains("plan pago"), paid)
        XCTAssertTrue(empty.contains("caracteres"), empty)
        XCTAssertEqual(book.month().cost, .zero)
        var tight = settings
        tight.eleven.budget.monthly = .usd(0.0001)
        let capped = await why("Una frase cualquiera", "voz-uno", tight)
        XCTAssertTrue(capped.contains("tope"), capped)
        var local = settings
        local.mode = .local
        let home = await why("Hola", "voz-uno", local)
        XCTAssertTrue(home.contains("Local"), home)
        local.voiceInLocal = true
        let allowed = await why("Hola", "voz-uno", local)
        XCTAssertEqual(allowed, "sonó")
        local.online = false
        let off = await why("Hola", "voz-uno", local)
        XCTAssertTrue(off.contains("apagado"), off)
    }
}
