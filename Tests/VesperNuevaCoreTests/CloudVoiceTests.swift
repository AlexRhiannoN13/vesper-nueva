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
        XCTAssertEqual(VoiceWire.voices(.openrouter, Data(#"{"data":[{"id":"casa/voz","name":"Casa","supported_voices":["ana","leo"]},{"id":"otro"}]}"#.utf8)).voices.map(\.voice), ["ana", "leo"])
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
