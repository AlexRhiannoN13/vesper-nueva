import AVFoundation
import Foundation
import Speech

/// Dictado al campo de texto, SOLO en el iPhone: `requiresOnDeviceRecognition = true`.
/// Si el iPhone no tiene el reconocimiento local del español, avisa y no dicta (nunca usa la red en silencio).
/// El resultado va al campo de texto para que la persona lo revise y lo mande a mano. No se registra lo dictado.
final class Dictation: NSObject, ObservableObject {
    enum State: Equatable { case idle, starting, listening }

    @Published private(set) var state: State = .idle
    /// Aviso claro para mostrar (permiso denegado, sin dictado local, etc.). Nunca incluye lo dictado.
    @Published var message: String?

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var onText: ((String) -> Void)?
    /// Cada dictado tiene su número: un resultado tardío de uno anterior se ignora.
    private var generation = 0
    /// Entre «tocar para terminar» y el resultado final se sigue aceptando texto un instante.
    private var finishing = false
    private var gotText = false
    private var startedAt = Date()
    /// Para el diagnóstico (solo metadatos): se llama con (código, milisegundos).
    var onEvent: ((DiagEvent.Kind, String, Int?) -> Void)?

    var isActive: Bool { state != .idle }

    /// Toca el micrófono: empieza; si ya está escuchando, termina. `partial` recibe la transcripción acumulada.
    func toggle(partial: @escaping (String) -> Void) {
        if isActive { stop(); return }
        start(partial: partial)
    }

    private func start(partial: @escaping (String) -> Void) {
        message = nil
        state = .starting
        finishing = false
        gotText = false
        generation += 1
        let mine = generation
        onText = partial
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                guard status == .authorized else {
                    self.fail("permiso_voz", "Para dictar, permití «Reconocimiento de voz» para VESPER en Ajustes › VESPER.")
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard self.generation == mine else { return }
                        guard granted else {
                            self.fail("permiso_microfono", "Para dictar, permití el micrófono para VESPER en Ajustes › VESPER.")
                            return
                        }
                        self.begin(generation: mine)
                    }
                }
            }
        }
    }

    private func begin(generation mine: Int) {
        // Un reconocedor en español que pueda trabajar sin internet.
        var chosen: SFSpeechRecognizer?
        var sawSpanish = false
        for code in DictationLocales.candidates {
            guard let r = SFSpeechRecognizer(locale: Locale(identifier: code)) else { continue }
            sawSpanish = true
            if r.supportsOnDeviceRecognition && r.isAvailable { chosen = r; break }
        }
        guard let recognizer = chosen else {
            fail(sawSpanish ? "sin_dictado_local" : "sin_dictado_es",
                 "Este iPhone no tiene el dictado en español para usar sin internet, y VESPER no manda tu voz a ningún servidor. Activá el dictado en Ajustes › General › Teclado (se descarga el idioma) y probá de nuevo.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = true
            request.addsPunctuation = true
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail("sin_microfono", "No se pudo abrir el micrófono.")
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tapBlock(request))
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
            startedAt = Date()
            state = .listening
            onEvent?(.dictationStarted, "en_el_iphone", nil)
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                // Se extrae solo lo necesario y se vuelve al hilo principal.
                let text = result?.bestTranscription.formattedString
                let final = result?.isFinal ?? false
                let failed = error != nil
                DispatchQueue.main.async {
                    guard let self, self.generation == mine, self.state != .idle || self.finishing else { return }
                    if let text, !text.isEmpty { self.gotText = true; self.onText?(text) }
                    if final { self.finish(code: nil) }
                    else if failed { self.finish(code: self.gotText ? nil : "sin_voz_detectada") }
                }
            }
        } catch {
            fail("audio_no_disponible", "No se pudo empezar a escuchar. Probá de nuevo.")
        }
    }

    /// El bloque del micrófono se arma fuera del actor principal: corre en el hilo de audio.
    private static func tapBlock(_ request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    /// Termina de escuchar; lo ya transcripto queda en el campo.
    func stop() {
        guard isActive else { return }
        request?.endAudio()
        // Se espera el resultado final (corto) y si no llega, se cierra igual.
        let mine = generation
        finishing = true
        teardownAudio()
        state = .idle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.generation == mine else { return }
            self.finishing = false
            self.task?.cancel(); self.task = nil; self.request = nil
        }
    }

    /// Corta todo ya (segundo plano, salir del chat, mandar el mensaje).
    func cancel() {
        guard isActive || task != nil else { return }
        generation += 1
        finishing = false
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        teardownAudio()
        state = .idle
    }

    private func finish(code: String?) {
        let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
        finishing = false
        task = nil; request = nil
        teardownAudio()
        state = .idle
        if let code {
            message = "No escuché nada. Probá de nuevo acercándote al micrófono."
            onEvent?(.dictationFailed, code, ms)
        }
    }

    private func fail(_ code: String, _ text: String) {
        teardownAudio()
        task?.cancel(); task = nil; request = nil
        state = .idle
        message = text
        onEvent?(.dictationFailed, code, nil)
    }

    private func teardownAudio() {
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
