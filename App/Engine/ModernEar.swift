import AVFoundation
import Speech

/// El reconocedor de iOS 26 (SpeechAnalyzer), para dictar sin límite de un minuto. Corre siempre en el iPhone.
/// La primera vez iOS baja el idioma de Apple, sin hacer esperar: mientras tanto, y si algo falta, quien lo usa sigue con el dictado de siempre.
@available(iOS 26.0, *)
final class ModernEar: @unchecked Sendable {
    enum Trouble: Error { case unsupported, downloading, noFormat }

    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let sound: AsyncStream<AnalyzerInput>.Continuation
    // Solo lo usa el hilo de audio.
    private var converter: AVAudioConverter?

    /// - Parameter heard: transcripción acumulada, y si ya terminó. Llega desde cualquier hilo.
    static func open(_ candidates: [String], heard: @escaping @Sendable (String, Bool) -> Void) async throws -> ModernEar {
        guard SpeechTranscriber.isAvailable else { throw Trouble.unsupported }
        var chosen: Locale?
        for code in candidates {
            // Solo si es español: «equivalente» puede devolver cualquier región.
            if let found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: code)), found.language.languageCode == .spanish { chosen = found; break }
        }
        guard let chosen else { throw Trouble.unsupported }
        let transcriber = SpeechTranscriber(locale: chosen, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            Task { try? await request.downloadAndInstall() }
            throw Trouble.downloading
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Trouble.noFormat }
        let (stream, sound) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let ear = ModernEar(transcriber: transcriber, format: format, sound: sound)
        try await ear.analyzer.prepareToAnalyze(in: format)
        try await ear.analyzer.start(inputSequence: stream)
        Task {
            // Lo confirmado queda; lo tentativo se reemplaza por la versión siguiente.
            var settled = "", tail = ""
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal { settled += text; tail = "" } else { tail = text }
                    heard((settled + tail).trimmingCharacters(in: .whitespacesAndNewlines), false)
                }
            } catch {}
            heard((settled + tail).trimmingCharacters(in: .whitespacesAndNewlines), true)
        }
        return ear
    }

    private init(transcriber: SpeechTranscriber, format: AVAudioFormat, sound: AsyncStream<AnalyzerInput>.Continuation) {
        self.transcriber = transcriber
        self.analyzer = SpeechAnalyzer(modules: [transcriber])
        self.format = format
        self.sound = sound
    }

    /// El micrófono entrega un formato y el reconocedor pide otro.
    func tap() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
            guard let converter else { return }
            let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
            var given = false
            let status = converter.convert(to: out, error: nil) { _, state in
                if given { state.pointee = .noDataNow; return nil }
                given = true
                state.pointee = .haveData
                return buffer
            }
            if status != .error, out.frameLength > 0 { sound.yield(AnalyzerInput(buffer: out)) }
        }
    }

    /// Cierra el audio y espera la última palabra.
    func finish() {
        sound.finish()
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func cancel() {
        sound.finish()
        Task { await analyzer.cancelAndFinishNow() }
    }
}
