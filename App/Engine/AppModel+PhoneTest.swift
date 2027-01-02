import Foundation
import UIKit

/// Mide este iPhone con el modelo elegido. No lee ni escribe charlas: usa textos propios.
@MainActor extension AppModel {
    struct PhoneTestState: Equatable {
        var done = 0
        var total = PhoneTest.pairs.count + 1
        var running = false
        var report: String?
    }

    func runPhoneTest() {
        guard !busy else { return }
        guard let entry = activeModel else { notice = "Primero importá un modelo en Modelos."; return }
        stopIdle()
        let flag = CancelFlag(), s = settings, key = draftKey(entry), modelPath = path(of: entry), glasses = projectorPath(of: entry), helper = drafterPath(of: entry)
        let read = readScope
        cancel = flag
        busy = true
        phoneTest = PhoneTestState(running: true)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        Task {
            let engine = LlamaEngine.shared
            var rows: [PhoneTest.Row] = [], loads: [Double] = [], current: Bool?, info: LoadedModel?, kind = DraftKind.off
            var pace = DraftLog.load(.standard).paces[key]
            var problem: String?
            // La prueba descarga el modelo: lo ya leído de la charla abierta se guarda antes, para no leerla de nuevo después.
            await keepRead(read)
            do {
                engineState = .loading
                var steps = [PhoneTest.warmUp], next = 0
                while next < steps.count {
                    let step = steps[next], counts = next > 0
                    next += 1
                    if current != step.accelerated {
                        if current == true { pace = await engine.measuredPace }
                        await engine.unload()
                        let started = Date()
                        let loaded = try await engine.load(path: modelPath, name: entry.name, contextSize: s.contextSize, gpu: s.gpu, projector: glasses,
                                                           tuning: EngineTuning(precision: s.precision, drafting: step.accelerated, drafter: step.accelerated ? helper : nil, heads: step.accelerated))
                        loads.append(Date().timeIntervalSince(started))
                        if step.accelerated { kind = loaded.draft; if let pace { await engine.resume(pace) } }
                        info = loaded
                        engineState = .ready
                        current = step.accelerated
                    }
                    // Cada texto se lee entero, como el primer mensaje de una charla.
                    await engine.clear()
                    let probe = GenerationProbe(memory: false, search: false)
                    let prompt = ChatPrompt(system: Persona.system, summary: nil, history: [PromptMessage(role: .user, content: step.kind.prompt)])
                    let outcome = try await engine.generate(prompt, params: GenerationParams(maxTokens: PhoneTest.maxTokens, temperature: 0.3, seed: 7),
                                                            thinking: false, cancel: flag, probe: probe) { _ in }
                    guard !flag.isCancelled else { problem = "Detuviste la prueba."; break }
                    guard outcome.finish != "background" else { problem = "La prueba se cortó porque la app salió de pantalla. Hay que dejarla abierta."; break }
                    if !counts {
                        // Recién cargado se sabe si hay con qué comparar.
                        steps += PhoneTest.steps(compares: kind == .assistant || kind == .builtin)
                        phoneTest.total = steps.count
                    } else if let row = probe.result {
                        rows.append(PhoneTest.Row(step: step, metrics: row))
                        measurements.append(row)
                    }
                    phoneTest.done += 1
                }
                if current == true { pace = await engine.measuredPace }
            } catch {
                problem = (error as? VesperError)?.message ?? error.localizedDescription
            }
            if let pace, kind != .off {
                var log = DraftLog.load(.standard)
                log.keep(pace, for: key)
                log.save(.standard)
            }
            if problem == nil, let info {
                phoneTest.report = PhoneTest.report(rows, facts: PhoneTest.Facts(
                    version: Self.version, phone: "\(DeviceInfo.model) · iOS \(UIDevice.current.systemVersion)", model: entry.name, bytes: entry.bytes,
                    context: info.contextSize, precision: info.precision == .full ? "caché completa" : "caché compacta", draft: kind,
                    firstLoad: loads.first ?? 0, nextLoad: PhoneTest.middle(Array(loads.dropFirst())), charging: charging, gpu: EngineLog.shared.notes, rounds: pace?.table ?? ""))
            }
            // El próximo mensaje carga el modelo como siempre.
            await engine.unload()
            engineState = .off
            loadedInfo = nil
            phoneTest.running = false
            cancel = nil
            busy = false
            if let problem { notice = problem }
        }
    }
}
