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
    /// Frases que faltan decir. Se llena mientras el modelo escribe.
    private var queue = SpeechQueue()
    /// Voz y micrófono por el mismo motor, con cancelación de eco. Solo en «Interrumpir».
    private var duplex: DuplexAudio?
    private var wantsEcho = false
    /// No funcionó en esta conversación: se sigue por el camino de siempre.
    private var echoBroken = false
    private var preparing = false
    private var voice: AVSpeechSynthesisVoice?
    /// Una voz de afuera, si se eligió. La pone la pantalla; con cualquier problema sigue la del iPhone.
    var cloud: CloudVoiceBox?
    private var outside: CloudVoice?
    private let player = SoundPlayer()
    /// Se está trayendo el sonido de la frase.
    private var fetching = false
    private let requestLock = NSLock()
    private var ignoreSynthEnd = false
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { requestLock.lock(); defer { requestLock.unlock() }; return _request }
        set { requestLock.lock(); _request = newValue; requestLock.unlock() }
    }
    private var _request: SFSpeechAudioBufferRecognitionRequest?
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

    private var talking: Bool { synth.isSpeaking || player.isPlaying || duplex?.isSpeaking == true }
    private var earOpen: Bool { engine?.isRunning == true || (duplex?.isRunning == true && request != nil) }

    func begin(voiceID: String?, rate: Double, echoCancel: Bool = true) {
        guard !alive else { return }
        alive = true
        self.voiceID = voiceID
        self.rate = rate
        wantsEcho = echoCancel
        echoBroken = false
        preparing = false
        voice = nil
        outside = cloud?.usable(voiceID)
        player.onLevel = { [weak self] value in if self?.snapshot.phase == .speaking { self?.level = value } }
        queue = SpeechQueue()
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
        guard alive || engine != nil || duplex != nil || synth.isSpeaking else { return }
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
        queue.cancel()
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
        if snapshot.phase == .speaking {
            // Ya venía leyendo: falta el final.
            queue.close(clean)
            pump()
            return
        }
        reduce(.replyReady(clean.isEmpty ? text : clean))
    }

    /// La respuesta todavía se está escribiendo. Apenas hay una frase completa, se dice.
    func noteStreaming(_ visible: String) {
        guard alive, snapshot.phase == .thinking || snapshot.phase == .speaking else { return }
        let clean = Farewell.visible(visible)
        if snapshot.phase == .thinking {
            var fresh = SpeechQueue()
            fresh.feed(clean)
            guard let first = fresh.waiting.first else { return }
            queue = fresh
            reduce(.replyStarted(first))
        } else { queue.feed(clean) }
        pump()
    }
    func noteReplyEmpty() {
        guard alive else { return }
        closeAfterSpeech = false
        pendingBye = nil
        if snapshot.phase == .speaking {
            // Falló a mitad de camino: termina la frase que ya estaba diciendo y vuelve a escuchar.
            queue.close("")
            pump()
            return
        }
        reduce(.replyEmpty)
    }

    private func reduce(_ input: ConversationInput) {
        let (next, effects) = ConversationMachine.step(snapshot, input)
        snapshot = next
        for effect in effects {
            switch effect {
            case .listen:
                if closeAfterSpeech { break }
                if snapshot.phase == .speaking, earOpen {
                    stopRecognizer(deactivate: false)
                }
                startRecognizer(alongsideSpeech: talking || snapshot.phase == .speaking)
            case .stopListening:
                stopRecognizer(deactivate: !talking && snapshot.phase != .speaking)
            case .send(let text):
                onSend?(text)
            case .haltReply:
                ignoreSynthEnd = true
                queue.cancel()
                stopSynth()
                onHalt?()
            case .read(let text):
                queue = SpeechQueue()
                queue.close(text)
                DispatchQueue.main.async { [weak self] in self?.pump() }
            }
        }
    }

    // MARK: Micrófono

    private func startRecognizer(alongsideSpeech: Bool, then: (() -> Void)? = nil) {
        guard alive else { then?(); return }
        if earOpen {
            if alongsideSpeech, duplex == nil { forceSpeaker() }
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
        guard alive, generation == mine, !earOpen else { return }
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
        if snapshot.mode == .interrupt, wantsEcho, !echoBroken, openDuplex() {
            listen(with: recognizer, generation: mine)
            return
        }
        let engine = AVAudioEngine()
        var tapped = false
        do {
            try configureSession(alongsideSpeech: alongsideSpeech)
            let request = Self.localRequest()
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
                let power = DuplexAudio.power(buffer)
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
            transcribe(request, with: recognizer, generation: mine)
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

    private static func localRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        return request
    }

    private func transcribe(_ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer, generation mine: Int) {
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal ?? false
            let failed = error != nil
            DispatchQueue.main.async {
                guard let self, self.alive, self.generation == mine else { return }
                self.take(text: text, final: final, failed: failed)
            }
        }
    }

    // MARK: Con cancelación de eco

    /// El motor compartido queda abierto toda la conversación en «Interrumpir»; el reconocimiento se renueva aparte.
    private func openDuplex() -> Bool {
        if duplex?.isRunning == true { return true }
        duplex?.stop()
        let fresh = DuplexAudio()
        do {
            try fresh.start { [weak self] buffer in
                guard let self else { return }
                self.request?.append(buffer)
                let power = DuplexAudio.power(buffer)
                DispatchQueue.main.async {
                    guard self.alive, self.duplex === fresh, self.snapshot.phase == .listening else { return }
                    self.level = power
                    if self.holding, power > 0.18, Date().timeIntervalSince(self.holdStarted) >= 0.4 { self.cancelHold() }
                }
            }
        } catch {
            fresh.stop()
            echoBroken = true
            return false
        }
        fresh.onVoiceLevel = { [weak self] power in
            DispatchQueue.main.async {
                guard let self, self.snapshot.phase == .speaking else { return }
                self.level = min(1, power * 1.4)
            }
        }
        fresh.onLost = { [weak self] in self?.duplexLost(fresh) }
        duplex = fresh
        return true
    }

    private func listen(with recognizer: SFSpeechRecognizer, generation mine: Int) {
        let request = Self.localRequest()
        self.request = request
        gotText = false
        earStarting = false
        let waiters = earWaiters
        earWaiters.removeAll()
        waiters.forEach { $0() }
        transcribe(request, with: recognizer, generation: mine)
    }

    /// Se conectó un auricular o cambió la salida: se cierra y se sigue por el camino de siempre.
    private func duplexLost(_ lost: DuplexAudio) {
        guard alive, duplex === lost else { return }
        let wasTalking = lost.isSpeaking
        echoBroken = true
        closeDuplex()
        stopRecognizer(deactivate: false)
        if wasTalking { pieceEnded() } else { startRecognizer(alongsideSpeech: snapshot.phase == .speaking) }
    }

    private func closeDuplex() {
        duplex?.stop()
        duplex = nil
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
        startRecognizer(alongsideSpeech: talking)
    }

    private func stopRecognizer(deactivate: Bool) {
        silence?.cancel()
        silence = nil
        barge?.cancel()
        barge = nil
        generation += 1
        if earStarting {
            // Se corta un arranque a medias: quien esperaba el micrófono para hablar sigue igual, sin él.
            earStarting = false
            let waiters = earWaiters
            earWaiters.removeAll()
            DispatchQueue.main.async { waiters.forEach { $0() } }
        }
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        if let duplex, deactivate || (snapshot.mode == .turns && !duplex.isSpeaking) { closeDuplex() }
        if snapshot.phase != .listening { level = 0 }
        if deactivate { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Voz

    /// Dice la próxima frase, si no hay otra sonando.
    private func pump() {
        guard alive, snapshot.phase == .speaking, utterance == nil, !preparing, !fetching else { return }
        guard let piece = queue.next() else {
            if queue.isDone { finishedReading() }
            return
        }
        guard let clean = SpeechText.prepare(piece) else {
            queue.finishedSpeaking()
            pump()
            return
        }
        reduce(.replyGrew(queue.spoken))
        if voice == nil, let info = VoiceCatalog.resolve(selected: voiceID, in: SpeechReader.installedVoices()) {
            voice = AVSpeechSynthesisVoice(identifier: info.id)
        }
        guard let voice else {
            message = "No hay voces en español instaladas en este iPhone."
            queue.cancel()
            finishedReading()
            return
        }
        ignoreSynthEnd = false
        let next = AVSpeechUtterance(string: clean)
        next.voice = voice
        next.volume = 1
        next.rate = Float(min(VoiceSettings.rateRange.upperBound, max(VoiceSettings.rateRange.lowerBound, rate)))
        guard let outside, let cloud else { ready(next, nil); return }
        if let after = queue.waiting.first.flatMap(SpeechText.prepare) { cloud.want(after, outside) }
        fetching = true
        cloud.sound(clean, outside) { [weak self] sound in
            guard let self, self.fetching, self.queue.speaking == piece else { return }
            self.fetching = false
            if sound == nil { self.outside = nil }
            guard self.alive, self.snapshot.phase == .speaking else { return }
            self.ready(next, sound)
        }
    }

    /// La frase está lista para decirse: abre el micrófono antes si se la puede interrumpir.
    private func ready(_ next: AVSpeechUtterance, _ sound: Data?) {
        let interrupt = snapshot.mode == .interrupt && !closeAfterSpeech
        guard interrupt, !earOpen else { say(next, sound, interrupt: interrupt); return }
        preparing = true
        startRecognizer(alongsideSpeech: true) { [weak self] in
            guard let self else { return }
            self.preparing = false
            guard self.alive, self.snapshot.phase == .speaking else { return }
            self.say(next, sound, interrupt: true)
        }
    }

    private func say(_ next: AVSpeechUtterance, _ sound: Data?, interrupt: Bool) {
        utterance = next
        let over: (Bool) -> Void = { [weak self] _ in
            guard let self, self.utterance === next else { return }
            self.pieceEnded()
        }
        if let duplex, duplex.isRunning, snapshot.mode == .interrupt {
            if let sound { duplex.say(sound, finished: over) } else { duplex.say(next, finished: over) }
            return
        }
        if duplex != nil { closeDuplex() }
        if engine?.isRunning != true {
            do { try configureSession(alongsideSpeech: interrupt) } catch {
                message = "No se pudo leer la respuesta."
                utterance = nil
                queue.cancel()
                finishedReading()
                return
            }
        }
        forceSpeaker()
        if let sound, player.play(sound, speed: rate, finished: over) {} else { synth.speak(next) }
        forceSpeaker()
    }

    private func pieceEnded() {
        utterance = nil
        level = 0
        queue.finishedSpeaking()
        pump()
    }

    /// Dijo todo. Si se estaban despidiendo, espera un momento y corta.
    private func finishedReading() {
        let closing = closeAfterSpeech
        closeAfterSpeech = false
        level = 0
        reduce(.readFinished)
        if closing { armHold() }
    }

    private func stopSynth() {
        utterance = nil
        fetching = false
        player.stop()
        cloud?.forget()
        duplex?.hush()
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
    }

    private func configureSession(alongsideSpeech: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if alongsideSpeech {
            // No usar voiceChat: manda la voz al auricular y la cancelación de eco se la come.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetoothHFP])
        } else if snapshot.phase == .speaking {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        } else {
            try session.setCategory(.record, mode: .measurement, options: [])
        }
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ text: String) {
        message = text
        preparing = false
        stopRecognizer(deactivate: true)
        releaseEar(speak: true)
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
            guard natural else {
                self.utterance = nil
                self.closeAfterSpeech = false
                self.queue.cancel()
                self.finishedReading()
                return
            }
            self.pieceEnded()
        }
    }
}
