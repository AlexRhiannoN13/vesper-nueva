import AVFoundation
import Foundation
import Speech

/// Pantalla de conversación: dictado local y voz del iPhone. No guarda lo que se dice.
final class ConversationSession: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var snapshot = ConversationSnapshot.opened
    @Published private(set) var level: Float = 0
    @Published var message: String?

    var onSend: ((String) -> Void)?
    var onHalt: (() -> Void)?
    var onEnded: (() -> Void)?

    private let synth = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private var ignoreSynthEnd = false
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var alive = false
    private var voiceID: String?
    private var rate = VoiceSettings.defaultRate
    private var gotText = false
    private var silence: DispatchWorkItem?
    private var barge: DispatchWorkItem?
    private var goodbye: DispatchWorkItem?
    private var latestHeard = ""
    private var latestYours = ""
    private var draftChangedAt = Date()
    /// Después de cortarla, el reconocimiento todavía trae lo que ella dijo.
    private var carry = ""
    /// Lo que dijo quien habla, si fue una despedida corta. Si no, no se cierra.
    private var pendingBye: String?
    /// Ella también se despidió: el micrófono se abre recién cuando termina de hablar.
    private var closeAfterSpeech = false
    private var holding = false
    private var holdStarted = Date.distantPast
    /// Ya se está abriendo el micrófono: el que espera, habla cuando esté listo.
    private var earStarting = false
    private var earWaiters: [() -> Void] = []

    override init() {
        super.init()
        synth.delegate = self
    }

    func begin(voiceID: String?, rate: Double) {
        guard !alive else { return }
        alive = true
        self.voiceID = voiceID
        self.rate = rate
        message = nil
        snapshot = .opened
        level = 0
        carry = ""
        pendingBye = nil
        closeAfterSpeech = false
        holding = false
        goodbye?.cancel()
        goodbye = nil
        startRecognizer(alongsideSpeech: false)
    }

    func setMode(_ mode: ConversationMode) {
        guard alive else { return }
        reduce(.setMode(mode))
    }

    func hangUp() {
        guard alive || engine != nil || synth.isSpeaking else { return }
        alive = false
        ignoreSynthEnd = true
        generation += 1
        earStarting = false
        earWaiters.removeAll()
        goodbye?.cancel()
        goodbye = nil
        carry = ""
        pendingBye = nil
        closeAfterSpeech = false
        holding = false
        onEnded = nil
        let halt = onHalt
        onSend = nil
        onHalt = nil
        halt?()
        stopSynth()
        stopRecognizer(deactivate: true)
        snapshot = .opened
        level = 0
    }

    func noteReply(_ text: String, marked: Bool = false) {
        guard alive else { return }
        let clean = Farewell.visible(text)
        closeAfterSpeech = Farewell.shouldClose(user: pendingBye ?? "", reply: text, marked: marked)
        if !closeAfterSpeech { pendingBye = nil }
        reduce(.replyReady(clean.isEmpty ? text : clean))
    }
    func noteReplyEmpty() {
        guard alive else { return }
        closeAfterSpeech = false
        pendingBye = nil
        reduce(.replyEmpty)
    }

    private func reduce(_ input: ConversationInput) {
        let (next, effects) = ConversationMachine.step(snapshot, input)
        snapshot = next
        for effect in effects {
            switch effect {
            case .listen:
                if closeAfterSpeech { break }
                if snapshot.phase == .speaking, engine?.isRunning == true {
                    stopRecognizer(deactivate: false)
                }
                startRecognizer(alongsideSpeech: synth.isSpeaking || snapshot.phase == .speaking)
            case .stopListening:
                stopRecognizer(deactivate: !synth.isSpeaking && snapshot.phase != .speaking)
            case .send(let text):
                onSend?(text)
            case .haltReply:
                ignoreSynthEnd = true
                stopSynth()
                onHalt?()
            case .read(let text):
                DispatchQueue.main.async { [weak self] in self?.speak(text) }
            }
        }
    }

    // MARK: Micrófono

    private func startRecognizer(alongsideSpeech: Bool, then: (() -> Void)? = nil) {
        guard alive else { then?(); return }
        if engine?.isRunning == true {
            if alongsideSpeech { forceSpeaker() }
            then?()
            return
        }
        if let then { earWaiters.append(then) }
        if earStarting { return }
        earStarting = true
        generation += 1
        let mine = generation
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.alive, self.generation == mine else { return }
                guard status == .authorized else {
                    self.fail("Para conversar, permití «Reconocimiento de voz» para VESPER en Ajustes › VESPER.")
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard self.alive, self.generation == mine else { return }
                        guard granted else {
                            self.fail("Para conversar, permití el micrófono para VESPER en Ajustes › VESPER.")
                            return
                        }
                        self.openEar(generation: mine, alongsideSpeech: alongsideSpeech, voiceProcessing: false)
                    }
                }
            }
        }
    }

    private func openEar(generation mine: Int, alongsideSpeech: Bool, voiceProcessing: Bool) {
        guard alive, generation == mine, engine?.isRunning != true else { return }
        var chosen: SFSpeechRecognizer?
        var sawSpanish = false
        for code in DictationLocales.candidates {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: code)) else { continue }
            sawSpanish = true
            if recognizer.supportsOnDeviceRecognition && recognizer.isAvailable { chosen = recognizer; break }
        }
        guard let recognizer = chosen else {
            fail(sawSpanish
                 ? "Este iPhone no tiene el dictado en español para usar sin internet, y VESPER no manda tu voz a ningún servidor. Activá el dictado en Ajustes › General › Teclado y probá de nuevo."
                 : "Este iPhone no tiene el dictado en español, y VESPER no manda tu voz a ningún servidor.")
            return
        }
        let engine = AVAudioEngine()
        var tapped = false
        do {
            try configureSession(alongsideSpeech: alongsideSpeech)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = true
            request.addsPunctuation = true
            let input = engine.inputNode
            engine.prepare()
            guard let format = Self.inputFormat(input, voiceProcessing: voiceProcessing) else {
                if voiceProcessing {
                    openEar(generation: mine, alongsideSpeech: alongsideSpeech, voiceProcessing: false)
                    return
                }
                fail("No se pudo abrir el micrófono.")
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                let power = Self.power(buffer)
                DispatchQueue.main.async {
                    guard let self, self.generation == mine, self.snapshot.phase == .listening else { return }
                    self.level = power
                    if self.holding, power > 0.18, Date().timeIntervalSince(self.holdStarted) >= 0.4 {
                        self.cancelHold()
                    }
                }
            }
            tapped = true
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
            gotText = false
            forceSpeaker()
            releaseEar(speak: true)
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString ?? ""
                let final = result?.isFinal ?? false
                let failed = error != nil
                DispatchQueue.main.async {
                    guard let self, self.alive, self.generation == mine else { return }
                    self.take(text: text, final: final, failed: failed)
                }
            }
        } catch {
            if tapped {
                if engine.isRunning { engine.stop() }
                engine.inputNode.removeTap(onBus: 0)
            }
            if voiceProcessing {
                openEar(generation: mine, alongsideSpeech: alongsideSpeech, voiceProcessing: false)
                return
            }
            fail("No se pudo empezar a escuchar. Probá de nuevo.")
        }
    }

    /// Suelta a quien esperaba el micrófono para poder leer en voz alta.
    private func releaseEar(speak: Bool) {
        earStarting = false
        let waiters = earWaiters
        earWaiters.removeAll()
        if speak { forceSpeaker() }
        waiters.forEach { $0() }
    }

    private func forceSpeaker() {
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
    }

    /// El formato del micrófono. La cancelación de eco a veces lo deja en cero: en ese caso se escucha igual, como el dictado.
    private static func inputFormat(_ input: AVAudioInputNode, voiceProcessing: Bool) -> AVAudioFormat? {
        func usable(_ format: AVAudioFormat) -> AVAudioFormat? {
            format.sampleRate > 0 && format.channelCount > 0 ? format : nil
        }
        let plain = usable(input.outputFormat(forBus: 0)) ?? usable(input.inputFormat(forBus: 0))
        guard voiceProcessing else { return plain }
        try? input.setVoiceProcessingEnabled(true)
        if let processed = usable(input.outputFormat(forBus: 0)) ?? usable(input.inputFormat(forBus: 0)) {
            return processed
        }
        try? input.setVoiceProcessingEnabled(false)
        return plain ?? usable(input.outputFormat(forBus: 0)) ?? usable(input.inputFormat(forBus: 0))
    }

    private func take(text: String, final: Bool, failed: Bool) {
        if holding {
            let heard = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let yours = EchoGuard.onlyYours(heard: heard, spoken: snapshot.spoken).trimmingCharacters(in: .whitespacesAndNewlines)
            if yours.isEmpty { return }
            cancelHold()
        }
        let phase = snapshot.phase
        if phase == .speaking || phase == .thinking {
            guard snapshot.mode == .interrupt else { return }
            if !text.isEmpty {
                latestHeard = text
                latestYours = EchoGuard.onlyYours(heard: text, spoken: snapshot.spoken)
            }
            let yours = latestYours.trimmingCharacters(in: .whitespacesAndNewlines)
            let cuts = !yours.isEmpty && EchoGuard.shouldInterrupt(heard: text, spoken: snapshot.spoken)
            if cuts {
                armBarge()
            } else {
                barge?.cancel(); barge = nil
                if final || failed { restartEar() }
            }
            return
        }
        let shown = joined(text)
        if !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            gotText = true
            let changed = shown != snapshot.draft
            if changed { draftChangedAt = Date() }
            reduce(.partial(shown))
            if changed || silence == nil { armSilence() }
        }
        if final || (failed && gotText) {
            commitTurn(shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? snapshot.draft : shown)
        } else if failed {
            commitTurn(snapshot.draft)
        }
    }

    /// Lo que ya se escuchó al cortarla, más lo que entra con el micrófono limpio.
    private func joined(_ text: String) -> String {
        let extra = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !carry.isEmpty else { return text }
        let yours = snapshot.spoken.isEmpty ? extra : EchoGuard.onlyYours(heard: extra, spoken: snapshot.spoken).trimmingCharacters(in: .whitespacesAndNewlines)
        if yours.isEmpty { return carry }
        if yours.contains(carry) || carry.contains(yours) { return yours.count >= carry.count ? yours : carry }
        return carry + " " + yours
    }

    private func commitTurn(_ raw: String) {
        let said = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        silence?.cancel()
        carry = ""
        pendingBye = Farewell.userSaidGoodbye(said) ? said : nil
        if said.isEmpty {
            reduce(.utteranceEnded(""))
            return
        }
        reduce(.utteranceEnded(said))
    }

    /// El micrófono ya está abierto. Si en 3 segundos no hay voz, se corta.
    private func armHold() {
        goodbye?.cancel()
        holding = true
        holdStarted = Date()
        message = "Corto en un momento."
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.alive, self.holding else { return }
            guard Farewell.closes(voiceHeard: false) else { return }
            self.holding = false
            self.onEnded?()
        }
        goodbye = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Farewell.pause, execute: work)
    }

    /// Hubo voz en la ventana: se sigue la misma charla.
    private func cancelHold() {
        guard holding else { return }
        goodbye?.cancel()
        goodbye = nil
        holding = false
        pendingBye = nil
        closeAfterSpeech = false
        if message == "Corto en un momento." { message = nil }
    }

    /// Si deja de hablar, el texto que ya se ve es el turno. No hace falta tocar nada.
    private func armSilence() {
        silence?.cancel()
        let changedAt = draftChangedAt
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.alive, self.draftChangedAt == changedAt else { return }
            guard self.snapshot.phase == .listening else { return }
            let said = self.snapshot.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !said.isEmpty else { return }
            self.silence = nil
            self.commitTurn(self.snapshot.draft)
        }
        silence = work
        DispatchQueue.main.asyncAfter(deadline: .now() + TurnEnd.silence, execute: work)
    }

    /// Un pedazo suelto de su propia voz no alcanza. Tiene que seguir siendo otra frase.
    private func armBarge() {
        guard barge == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.alive, self.snapshot.mode == .interrupt else { return }
            guard self.snapshot.phase == .speaking || self.snapshot.phase == .thinking else { return }
            guard EchoGuard.shouldInterrupt(heard: self.latestHeard, spoken: self.snapshot.spoken) else { return }
            let yours = self.latestYours.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !yours.isEmpty else { return }
            self.barge = nil
            self.carry = yours
            self.stopRecognizer(deactivate: false)
            self.reduce(.voiceDuringReply(yours))
        }
        barge = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func restartEar() {
        stopRecognizer(deactivate: false)
        startRecognizer(alongsideSpeech: synth.isSpeaking)
    }

    private func stopRecognizer(deactivate: Bool) {
        silence?.cancel()
        silence = nil
        barge?.cancel()
        barge = nil
        generation += 1
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        if snapshot.phase != .listening { level = 0 }
        if deactivate { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Voz

    private func speak(_ text: String) {
        guard let clean = SpeechText.prepare(text) else {
            let closing = closeAfterSpeech
            closeAfterSpeech = false
            reduce(.readFinished)
            if closing { armHold() }
            return
        }
        let installed = SpeechReader.installedVoices()
        guard let info = VoiceCatalog.resolve(selected: voiceID, in: installed),
              let voice = AVSpeechSynthesisVoice(identifier: info.id) else {
            message = "No hay voces en español instaladas en este iPhone."
            reduce(.readFinished)
            return
        }
        ignoreSynthEnd = true
        stopSynth()
        ignoreSynthEnd = false
        let interrupt = snapshot.mode == .interrupt && !closeAfterSpeech
        let say = { [weak self] in
            guard let self, self.alive else { return }
            if self.engine?.isRunning != true {
                do { try self.configureSession(alongsideSpeech: interrupt) } catch {
                    self.message = "No se pudo leer la respuesta."
                    self.reduce(.readFinished)
                    return
                }
            }
            self.forceSpeaker()
            let utterance = AVSpeechUtterance(string: clean)
            utterance.voice = voice
            utterance.volume = 1
            utterance.rate = Float(min(VoiceSettings.rateRange.upperBound, max(VoiceSettings.rateRange.lowerBound, self.rate)))
            self.utterance = utterance
            self.synth.speak(utterance)
            self.forceSpeaker()
        }
        if interrupt {
            startRecognizer(alongsideSpeech: true, then: say)
        } else {
            say()
        }
    }

    private func stopSynth() {
        utterance = nil
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
    }

    private func configureSession(alongsideSpeech: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if alongsideSpeech {
            // No usar voiceChat: manda la voz al auricular y la cancelación de eco se la come.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetooth])
        } else if snapshot.phase == .speaking {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        } else {
            try session.setCategory(.record, mode: .measurement, options: [])
        }
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ text: String) {
        message = text
        stopRecognizer(deactivate: true)
        releaseEar(speak: true)
    }

    private static func power(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<count {
            let sample = samples[index]
            sum += sample * sample
        }
        return min(1, sqrt(sum / Float(count)) * 8)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let words = max(1, characterRange.length)
        let pulse = min(1, Float(words) / 12)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.snapshot.phase == .speaking else { return }
            self.level = 0.25 + pulse * 0.75
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { ended(utterance, natural: true) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { ended(utterance, natural: false) }

    private func ended(_ utterance: AVSpeechUtterance, natural: Bool) {
        let finished = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.ignoreSynthEnd, let current = self.utterance, ObjectIdentifier(current) == finished else { return }
            self.utterance = nil
            self.level = 0
            if !natural {
                self.closeAfterSpeech = false
                self.reduce(.readFinished)
                return
            }
            if self.closeAfterSpeech {
                self.closeAfterSpeech = false
                self.reduce(.readFinished)
                self.armHold()
                return
            }
            self.reduce(.readFinished)
        }
    }
}
