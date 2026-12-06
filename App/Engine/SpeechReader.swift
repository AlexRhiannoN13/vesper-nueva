import AVFoundation
import Foundation

/// Lectura en voz alta con las voces del iPhone (AVSpeechSynthesizer): sin red y sin servicios pagos.
/// Recibe SOLO texto ya limpio (`SpeechText.prepare`). Nunca escribe lo que lee en ningún registro.
final class SpeechReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    /// Qué se está leyendo: el id del mensaje, o `preview:<voz>` para una muestra.
    @Published private(set) var playingID: String?
    @Published private(set) var lastError: String?

    private let synth = AVSpeechSynthesizer()
    private var currentUtterance: AVSpeechUtterance?

    override init() {
        super.init()
        synth.delegate = self
    }

    // MARK: Voces instaladas

    static func installedVoices() -> [VoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().map { v in
            let q: VoiceQuality
            switch v.quality {
            case .premium: q = .premium
            case .enhanced: q = .enhanced
            default: q = .basic
            }
            return VoiceInfo(id: v.identifier, name: v.name, language: v.language, quality: q)
        }
    }

    // MARK: Leer

    var isSpeaking: Bool { playingID != nil }

    /// Toca para leer; tocar de nuevo (el mismo id) detiene. Devuelve false si no hay nada que leer o voz en español.
    @discardableResult
    func toggle(id: String, visibleText: String, voiceID: String?, rate: Double) -> Bool {
        if playingID == id { stop(); return true }
        return speak(id: id, visibleText: visibleText, voiceID: voiceID, rate: rate)
    }

    @discardableResult
    func speak(id: String, visibleText: String, voiceID: String?, rate: Double) -> Bool {
        guard let text = SpeechText.prepare(visibleText) else { return false }
        return start(id: id, text: text, voiceID: voiceID, rate: rate)
    }

    /// Muestra de una voz SIN cambiar la voz activa (la elegida en Configuración no se toca).
    func preview(voiceID: String, rate: Double) {
        let id = "preview:" + voiceID
        if playingID == id { stop(); return }
        _ = start(id: id, text: VoiceSettings.sampleText, voiceID: voiceID, rate: rate)
    }

    private func start(id: String, text: String, voiceID: String?, rate: Double) -> Bool {
        stop()
        let installed = Self.installedVoices()
        guard let info = VoiceCatalog.resolve(selected: voiceID, in: installed),
              let voice = AVSpeechSynthesisVoice(identifier: info.id) else {
            lastError = "No hay voces en español instaladas en este iPhone."
            return false
        }
        lastError = nil
        configureSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = Float(min(VoiceSettings.rateRange.upperBound, max(VoiceSettings.rateRange.lowerBound, rate)))
        utterance.preUtteranceDelay = 0.05
        currentUtterance = utterance
        playingID = id
        synth.speak(utterance)
        return true
    }

    /// Corta ya. Se llama al salir del chat, al mandar otro mensaje, al pasar a segundo plano y antes de dictar.
    func stop() {
        let wasSpeaking = playingID != nil || synth.isSpeaking
        currentUtterance = nil
        playingID = nil
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        if wasSpeaking { releaseSession() }
    }

    // MARK: Sesión de audio

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        // Reproducción de voz hablada; baja el volumen de otra música mientras lee y lo devuelve al terminar.
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
    }

    private func releaseSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: AVSpeechSynthesizerDelegate (pueden llegar fuera del hilo principal)

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { ended(utterance) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { ended(utterance) }

    private func ended(_ utterance: AVSpeechUtterance) {
        let finished = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, let current = self.currentUtterance, ObjectIdentifier(current) == finished else { return }
            self.currentUtterance = nil
            self.playingID = nil
            self.releaseSession()
        }
    }
}
