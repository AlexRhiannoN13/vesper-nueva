import Foundation

/// Las voces de afuera: su clave, su lista y cuál se usa. La clave queda en el Llavero, como las demás.
extension AppModel {
    /// La voz elegida, con los permisos y los topes de este momento ya puestos.
    var voiceToRead: String? {
        speech.cloud.prepare(ledger: ledger, settings: hybrid)
        if speech.cloud.onProblem == nil { speech.cloud.onProblem = { [weak self] service, why in
            Task { @MainActor in
                self?.notice = why + " Sigo con la voz del iPhone."
                self?.voiceNotes[service] = why
            }
        } }
        return voice.readVoiceID
    }
    var chosenCloudVoice: CloudVoice? { voice.readVoiceID.flatMap(CloudVoice.init(id:)) }

    func hasVoiceKey(_ service: VoiceService) -> Bool { hybrid.payer(service).map(ProviderKeys.has) ?? false }
    /// Por qué hoy no leería con la voz elegida. `nil`: está lista o es del iPhone.
    var cloudVoiceTrouble: String? {
        guard let chosen = chosenCloudVoice, let ledger else { return nil }
        return CloudVoiceRunner(ledger: ledger, key: { ProviderKeys.has($0) ? "si" : nil }).trouble(chosen.service, settings: hybrid)
    }

    func saveElevenKey(_ value: String) -> Bool {
        guard ProviderKeys.save(value, for: hybrid.eleven) else { return false }
        hybrid.eleven.enabled = true
        voiceNotes[.elevenlabs] = "Clave guardada en el Llavero."
        if hybrid.online { readVoices(.elevenlabs) }
        return true
    }
    func clearElevenKey() {
        ProviderKeys.clear(hybrid.eleven)
        hybrid.eleven.enabled = false
        cloudVoices[.elevenlabs] = nil
        elevenAccount = nil
        ledger?.forget("voces|elevenlabs")
        if chosenCloudVoice?.service == .elevenlabs { voice.readVoiceID = nil }
        voiceNotes[.elevenlabs] = "Clave borrada."
    }

    /// Lee las voces de la cuenta. No gasta.
    func readVoices(_ service: VoiceService) {
        guard let ledger, !readingVoices.contains(service) else { return }
        let runner = CloudVoiceRunner(ledger: ledger, key: { ProviderKeys.value(for: $0) }), settings = hybrid
        readingVoices.insert(service)
        voiceNotes[service] = nil
        Task {
            defer { readingVoices.remove(service) }
            do {
                let found = try await runner.voices(service, settings: settings)
                cloudVoices[service] = found.voices
                if service == .elevenlabs { elevenAccount = found.account }
                ledger.remember("voces|\(service.rawValue)", found.voices)
                voiceNotes[service] = found.voices.isEmpty ? "La cuenta no tiene voces." : found.voices.count == 1 ? "1 voz." : "\(found.voices.count) voces."
            } catch { voiceNotes[service] = (error as? VesperError)?.message ?? "No pude leer las voces." }
        }
    }
    func loadVoices() {
        for service in VoiceService.allCases { if let saved = ledger?.recall("voces|\(service.rawValue)", as: [CloudVoice].self) { cloudVoices[service] = saved.value } }
    }
}
