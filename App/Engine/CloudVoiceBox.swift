import AVFoundation
import Foundation

/// Las voces de afuera, para quien lee el chat y para la conversación. Se usa solo desde el hilo principal.
/// Pide frase por frase y adelanta la que sigue, para que no haya un silencio entre una y otra.
final class CloudVoiceBox: @unchecked Sendable {
    private var runner: CloudVoiceRunner?
    private var settings = HybridSettings()
    private var ahead: [String: Task<Result<Data, VesperError>, Never>] = [:]
    /// Falló en esta respuesta: sigue la del iPhone. Se dice una vez.
    private(set) var problem: String?
    var onProblem: ((VoiceService, String) -> Void)?

    func prepare(ledger: SpendLedger?, settings: HybridSettings) {
        runner = ledger.map { CloudVoiceRunner(ledger: $0, key: { ProviderKeys.value(for: $0) }) }
        self.settings = settings
    }

    /// La voz de afuera elegida, si se puede usar ahora. Si no, lee la del iPhone.
    func usable(_ id: String?) -> CloudVoice? {
        guard let id, let voice = CloudVoice(id: id), let runner else { return nil }
        if let why = runner.trouble(voice.service, settings: settings) { say(voice.service, why); return nil }
        return voice
    }

    private func key(_ text: String, _ voice: CloudVoice) -> String { voice.id + "\n" + text }

    func want(_ text: String, _ voice: CloudVoice) {
        let key = key(text, voice)
        guard ahead[key] == nil, let runner else { return }
        let settings = settings
        ahead[key] = Task.detached {
            do { return .success(try await runner.say(text, with: voice, settings: settings)) }
            catch { return .failure(error as? VesperError ?? VesperError("voz_afuera", "No pude traer la voz.")) }
        }
    }

    /// El sonido de una frase. Llega en el hilo principal.
    func sound(_ text: String, _ voice: CloudVoice, then done: @escaping (Data?) -> Void) {
        want(text, voice)
        let key = key(text, voice)
        guard let work = ahead[key] else { done(nil); return }
        Task { @MainActor in
            let result = await work.value
            self.ahead[key] = nil
            switch result {
            case .success(let data): self.problem = nil; done(data)
            case .failure(let error): self.say(voice.service, error.message); done(nil)
            }
        }
    }

    private func say(_ service: VoiceService, _ why: String) {
        guard problem != why else { return }
        problem = why
        onProblem?(service, why)
    }

    /// Se dejó de leer: lo que se pidió por adelantado no hace falta.
    func forget() {
        ahead.values.forEach { $0.cancel() }
        ahead = [:]
    }
}

/// Reproduce un sonido ya entero y avisa cuando termina.
final class SoundPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var done: ((Bool) -> Void)?
    private var meter: Timer?
    /// Volumen de lo que suena, de 0 a 1.
    var onLevel: ((Float) -> Void)?
    var isPlaying: Bool { player?.isPlaying == true }

    /// `speed` es la del ajuste de velocidad: 0,5 es la normal.
    func play(_ sound: Data, speed: Double, finished: @escaping (Bool) -> Void) -> Bool {
        stop()
        guard let fresh = try? AVAudioPlayer(data: sound) else { return false }
        fresh.delegate = self
        fresh.enableRate = true
        fresh.rate = Float(min(1.3, max(0.7, speed / VoiceSettings.defaultRate)))
        fresh.isMeteringEnabled = onLevel != nil
        done = finished
        player = fresh
        guard fresh.play() else { stop(); return false }
        if onLevel != nil {
            meter = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self, let player = self.player else { return }
                player.updateMeters()
                self.onLevel?(min(1, pow(10, player.averagePower(forChannel: 0) / 20) * 6))
            }
        }
        return true
    }

    /// Calla ya. No avisa: quien corta, sabe.
    func stop() {
        meter?.invalidate()
        meter = nil
        done = nil
        player?.delegate = nil
        player?.stop()
        player = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { ended(player, flag) }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) { ended(player, false) }
    private func ended(_ finished: AVAudioPlayer, _ natural: Bool) {
        let which = ObjectIdentifier(finished)
        DispatchQueue.main.async { [weak self] in
            guard let self, let player = self.player, ObjectIdentifier(player) == which else { return }
            let done = self.done
            self.stop()
            done?(natural)
        }
    }
}
