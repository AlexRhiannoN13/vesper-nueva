import AVFoundation
import Foundation

/// Lectura en voz alta con las voces del iPhone (AVSpeechSynthesizer) o, si la persona la eligió, con una de afuera.
/// Recibe SOLO texto ya limpio (`SpeechText.prepare`). Nunca escribe lo que lee en ningún registro.
final class SpeechReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    /// Qué se está leyendo: el id del mensaje, o `preview:<voz>` para una muestra.
    @Published private(set) var playingID: String?
    @Published private(set) var lastError: String?

    private let synth = AVSpeechSynthesizer()
    private var currentUtterance: AVSpeechUtterance?
    /// Frases de una respuesta que todavía se está escribiendo.
    private var queue = SpeechQueue()
    private var streamID: String?
    /// La persona la calló: no vuelve a arrancar sola con la misma respuesta.
    private var hushedID: String?
    private var streamVoice: AVSpeechSynthesisVoice?
    private var streamRate = VoiceSettings.defaultRate
    /// Las voces de afuera. Con cualquier problema, sigue la del iPhone.
    let cloud = CloudVoiceBox()
    private let player = SoundPlayer()
    private var streamCloud: CloudVoice?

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

    // MARK: Leer mientras se escribe

    /// Va diciendo las frases completas de una respuesta que crece.
    func stream(id: String, visible: String, voiceID: String?, rate: Double) {
        guard hushedID != id, openStream(id, voiceID: voiceID, rate: rate) else { return }
        queue.feed(visible)
        pump()
        // Ya llegó la frase que sigue: se pide mientras suena la anterior.
        if let voice = streamCloud, let next = queue.waiting.first.flatMap(SpeechText.prepare) { cloud.want(next, voice) }
    }

    /// La respuesta terminó: dice lo que falte. Si no había arrancado, la lee entera.
    @discardableResult
    func closeStream(id: String, visible: String, voiceID: String?, rate: Double) -> Bool {
        guard hushedID != id, openStream(id, voiceID: voiceID, rate: rate) else { return false }
        queue.close(visible)
        pump()
        return true
    }

    /// Se cortó: dice hasta donde se escribió, solo si ya venía leyendo.
    func closeStream(id: String, visible: String) {
        guard streamID == id else { return }
        queue.close(visible)
        pump()
    }

    private func openStream(_ id: String, voiceID: String?, rate: Double) -> Bool {
        if streamID == id { return true }
        stop()
        guard let info = VoiceCatalog.resolve(selected: voiceID, in: Self.installedVoices()), let voice = AVSpeechSynthesisVoice(identifier: info.id) else {
            lastError = "No hay voces en español instaladas en este iPhone."
            return false
        }
        streamID = id
        streamVoice = voice
        streamCloud = cloud.usable(voiceID)
        streamRate = rate
        queue = SpeechQueue()
        return true
    }

    private func pump() {
        guard let id = streamID, currentUtterance == nil else { return }
        while let piece = queue.next() {
            guard let text = SpeechText.prepare(piece) else { queue.finishedSpeaking(); continue }
            if playingID != id { configureSession(); playingID = id }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = streamVoice
            utterance.rate = Float(min(VoiceSettings.rateRange.upperBound, max(VoiceSettings.rateRange.lowerBound, streamRate)))
            currentUtterance = utterance
            if let voice = streamCloud, let next = queue.waiting.first.flatMap(SpeechText.prepare) { cloud.want(next, voice) }
            sound(utterance, with: streamCloud, rate: streamRate)
            return
        }
        // Ya está la frase que sigue, aunque todavía suene la anterior.
        guard queue.isDone else { return }
        streamID = nil
        if playingID != nil { playingID = nil; releaseSession() }
    }

    /// Dice una frase con la voz de afuera o, si no se puede, con la del iPhone.
    private func sound(_ utterance: AVSpeechUtterance, with voice: CloudVoice?, rate: Double) {
        guard let voice else { synth.speak(utterance); return }
        cloud.sound(utterance.speechString, voice) { [weak self] data in
            guard let self, self.currentUtterance === utterance else { return }
            guard let data, self.player.play(data, speed: rate, finished: { [weak self] _ in self?.finish(utterance) }) else {
                // El resto de esta respuesta, con la del iPhone: no insistir en cada frase.
                self.streamCloud = nil
                self.synth.speak(utterance)
                return
            }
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
        let outside = cloud.usable(voiceID)
        if outside != nil {
            // Por frases: empieza antes y se paga solo lo que se escucha.
            streamID = id
            hushedID = nil
            streamVoice = voice
            streamCloud = outside
            streamRate = rate
            queue = SpeechQueue()
            queue.close(text)
            playingID = id
            pump()
            return true
        }
        currentUtterance = utterance
        playingID = id
        synth.speak(utterance)
        return true
    }

    /// Corta ya. Se llama al salir del chat, al mandar otro mensaje, al pasar a segundo plano y antes de dictar.
    func stop() {
        let wasSpeaking = playingID != nil || synth.isSpeaking
        if let streamID { hushedID = streamID }
        streamID = nil
        queue.cancel()
        currentUtterance = nil
        playingID = nil
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        player.stop()
        streamCloud = nil
        cloud.forget()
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
        DispatchQueue.main.async { [weak self] in self?.finish(utterance) }
    }

    private func finish(_ utterance: AVSpeechUtterance) {
        guard currentUtterance === utterance else { return }
        currentUtterance = nil
        if streamID != nil {
            queue.finishedSpeaking()
            pump()
            return
        }
        playingID = nil
        releaseSession()
    }
}
