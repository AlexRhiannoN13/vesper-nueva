import AVFoundation
import Foundation

/// Hablar y escuchar a la vez con la cancelación de eco del sistema. La voz sale por el mismo motor de audio que abre
/// el micrófono: así iOS sabe qué está sonando y lo resta de lo que escucha.
final class DuplexAudio {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let synth = AVSpeechSynthesizer()
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var ticket = 0
    private var done: ((Bool) -> Void)?
    private var warmed = false
    private var observer: NSObjectProtocol?

    /// Volumen de lo que suena, de 0 a 1. Llega fuera del hilo principal.
    var onVoiceLevel: ((Float) -> Void)?
    /// El sistema cambió la salida o el micrófono y el motor se detuvo.
    var onLost: (() -> Void)?

    private(set) var isSpeaking = false
    var isRunning: Bool { engine.isRunning }

    /// Abre todo. Si este iPhone o esta salida de audio no lo permite, tira error y se usa el camino de siempre.
    func start(onMicrophone: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let input = engine.inputNode
        // Antes de armar nada: cambia el formato de la entrada y de la salida.
        try input.setVoiceProcessingEnabled(true)
        input.isVoiceProcessingAGCEnabled = true
        let heard = input.outputFormat(forBus: 0)
        let out = engine.outputNode.inputFormat(forBus: 0)
        let rate = out.sampleRate > 0 ? out.sampleRate : session.sampleRate
        guard heard.sampleRate > 0, heard.channelCount > 0, rate > 0,
              let voice = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw VesperError("eco_no_disponible", "La cancelación de eco no está disponible.")
        }
        format = voice
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: voice)
        input.installTap(onBus: 0, bufferSize: 1024, format: heard) { buffer, _ in
            // El micrófono procesado puede venir con varios canales: el primero es el limpio.
            if let mono = Self.firstChannel(buffer) { onMicrophone(mono) }
        }
        player.installTap(onBus: 0, bufferSize: 1024, format: voice) { [weak self] buffer, _ in self?.onVoiceLevel?(Self.power(buffer)) }
        engine.prepare()
        try engine.start()
        // La cancelación manda el sonido al auricular si nadie dice lo contrario. Con auriculares puestos no hay que tocar nada.
        if session.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver }) { try? session.overrideOutputAudioPort(.speaker) }
        player.play()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, !self.engine.isRunning else { return }
            self.onLost?()
        }
    }

    /// Dice un texto. `finished(true)` cuando terminó de sonar; `false` si se cortó.
    func say(_ utterance: AVSpeechUtterance, finished: @escaping (Bool) -> Void) {
        guard let (mine, format) = open(finished) else { return }
        synth.write(utterance) { [weak self] raw in
            guard let buffer = raw as? AVAudioPCMBuffer else { return }
            DispatchQueue.main.async {
                guard let self, self.ticket == mine else { return }
                if buffer.frameLength == 0 { self.closePiece(mine, format: format); return }
                if let ready = self.convert(buffer, to: format) { self.player.scheduleBuffer(ready, completionHandler: nil) }
            }
        }
    }

    /// Lo mismo con un sonido ya hecho: WAV de 16 bits y un canal.
    func say(_ sound: Data, finished: @escaping (Bool) -> Void) {
        guard let (mine, format) = open(finished) else { return }
        let samples = sound.dropFirst(44), count = samples.count / 2
        guard count > 0, let from = AVAudioFormat(standardFormatWithSampleRate: Double(VoiceWire.rate), channels: 1),
              let raw = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(count)), let out = raw.floatChannelData?[0] else { end(mine, natural: false); return }
        raw.frameLength = AVAudioFrameCount(count)
        samples.withUnsafeBytes { bytes in for i in 0..<count { out[i] = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32_768 } }
        guard let ready = convert(raw, to: format) else { end(mine, natural: false); return }
        player.scheduleBuffer(ready, completionHandler: nil)
        closePiece(mine, format: format)
    }

    private func open(_ finished: @escaping (Bool) -> Void) -> (Int, AVAudioFormat)? {
        guard let format else { finished(false); return nil }
        ticket += 1
        let mine = ticket
        isSpeaking = true
        done = finished
        if !player.isPlaying { player.play() }
        if !warmed {
            // El filtro tarda unos 200 ms en acomodarse: arranca con silencio para no comerse la primera palabra.
            warmed = true
            if let quiet = Self.silence(format, seconds: 0.25) { player.scheduleBuffer(quiet, completionHandler: nil) }
        }
        return (mine, format)
    }

    /// El final se marca con un silencio corto: cuando ese sonó, terminó la frase.
    private func closePiece(_ mine: Int, format: AVAudioFormat) {
        guard let tail = Self.silence(format, seconds: 0.06) else { end(mine, natural: true); return }
        player.scheduleBuffer(tail, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.end(mine, natural: true) }
        }
    }

    private func end(_ mine: Int, natural: Bool) {
        guard ticket == mine, isSpeaking else { return }
        isSpeaking = false
        let finished = done
        done = nil
        finished?(natural)
    }

    /// Calla ya. No avisa: quien corta, sabe.
    func hush() {
        ticket += 1
        isSpeaking = false
        done = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        player.stop()
        if engine.isRunning { player.play() }
    }

    func stop() {
        hush()
        onLost = nil
        onVoiceLevel = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        player.stop()
        player.removeTap(onBus: 0)
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? engine.inputNode.setVoiceProcessingEnabled(false)
    }

    // MARK: Buffers

    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if converter == nil || converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter else { return nil }
        let frames = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        var given = false
        var problem: NSError?
        converter.convert(to: out, error: &problem) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        return problem == nil && out.frameLength > 0 ? out : nil
    }

    private static func silence(_ format: AVAudioFormat, seconds: Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(format.sampleRate * seconds)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        if let data = buffer.floatChannelData?[0] { for i in 0..<Int(frames) { data[i] = 0 } }
        return buffer
    }

    private static func firstChannel(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 1 else { return buffer }
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let from = buffer.floatChannelData?[0], let to = out.floatChannelData?[0] else { return nil }
        let step = buffer.stride
        out.frameLength = buffer.frameLength
        for i in 0..<Int(buffer.frameLength) { to[i] = from[i * step] }
        return out
    }

    static func power(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<count { sum += samples[index] * samples[index] }
        return min(1, sqrt(sum / Float(count)) * 8)
    }
}
