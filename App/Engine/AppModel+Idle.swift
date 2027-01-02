import Foundation
import SwiftUI
import UIKit

/// Lo que se hace con la app quieta, después de cada respuesta. Todo se corta apenas se escribe algo.
extension AppModel {
    func stopIdle() {
        idle?.cancel()
        idle = nil
    }

    func startIdle(learnFrom: String? = nil, replyID: String? = nil) {
        stopIdle()
        let flag = CancelFlag()
        idle = flag
        Task {
            // Un respiro: que la pantalla termine de dibujar la respuesta.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !flag.isCancelled, !busy else { return }
            if let thread = archive.active, thread.isLoaded { await recall.index(thread) }
            let plan = Self.idlePlan()
            if plan.propose, let learnFrom, let replyID { await suggestMemory(from: learnFrom, replyID: replyID, flag: flag) }
            if plan.compact, await compact(flag: flag, force: false) > 0 { saveChats() }
            // Con uno de afuera elegido a mano, adelantar la charla en el modelo del iPhone sería calentar por las dudas.
            if plan.settle, !(hybrid.online && hybrid.mode == .manual) { await settleChat(flag: flag) }
            // Se mira de nuevo: lo anterior pudo haber calentado el iPhone.
            if !flag.isCancelled, appActive, Self.idlePlan().vectors { await recall.fillVectors(cancel: flag) }
        }
    }

    static func idlePlan() -> IdlePlan {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled { device.isBatteryMonitoringEnabled = true }
        let heat: IdlePlan.Heat
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: heat = .normal
        case .fair: heat = .warm
        case .serious: heat = .hot
        default: heat = .critical
        }
        return IdlePlan.choose(heat: heat, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                               battery: device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil, charging: device.batteryState == .charging || device.batteryState == .full)
    }

    // MARK: «¿Lo anoto en Mora?»

    /// Propone una ficha a partir de lo que la persona contó. Queda como un botón debajo de la respuesta.
    private func suggestMemory(from text: String, replyID: String, flag: CancelFlag) async {
        guard smart.proposeMemory, memory.enabled, MemoryProposer.worthAsking(text), let thread = archive.active, !flag.isCancelled else { return }
        let base = ChatPrompt(system: systemPrompt, summary: thread.summary?.block, history: thread.promptHistory)
        guard let (draft, _) = await AuxiliaryModel.draftMemory(text, allowApple: smart.appleModel, base: base, thinking: settings.thinking, cancel: flag),
              !flag.isCancelled, !busy, let proposal = MemoryProposer.validate(draft, message: text, library: memory, now: Date()) else { return }
        archive.update(replyID) { if $0.proposal == nil { $0.proposal = proposal } }
        saveChats()
    }

    // MARK: Adelantar trabajo

    /// Deja la charla procesada para que el próximo mensaje empiece a contestarse antes.
    /// - Parameter fresh: también una charla sin mensajes, donde lo único para leer son las indicaciones.
    /// - Returns: cuántos tokens quedaron leídos de antemano.
    @discardableResult
    private func settleChat(flag: CancelFlag, fresh: Bool = false) async -> Int {
        guard !flag.isCancelled, !busy, appActive, engineState == .ready, let thread = archive.active, thread.isLoaded, fresh || !thread.messages.isEmpty else { return 0 }
        let prompt = ChatPrompt(system: systemPrompt, summary: thread.summary?.block, history: thread.promptHistory)
        return await LlamaEngine.shared.settle(prompt, maxOutput: settings.maxOutputTokens, thinking: settings.thinking, cancel: flag)
    }

    /// Al entrar al chat, si la persona lo eligió: carga el modelo y procesa la charla.
    func warmUpIfWanted() {
        guard smart.warmUp, !busy, !(hybrid.online && hybrid.mode == .manual), engineState != .ready, engineState != .loading, let entry = activeModel, chatReady else { return }
        stopIdle()
        let flag = CancelFlag()
        idle = flag
        Task {
            do { _ = try await loadEngine(entry) } catch {
                engineState = .off
                loadedInfo = nil
                return
            }
            await settleChat(flag: flag)
        }
    }

    /// Al empezar a escribir: lo que se pueda adelantar se hace mientras tanto, y la respuesta no lo espera.
    func prepareWhileTyping() {
        guard smart.whileTyping, !busy, chatReady, !(hybrid.online && hybrid.mode != .local), engineState != .loading,
              let entry = activeModel, let thread = archive.active, thread.isLoaded else { return }
        // Con el modelo cargado y la charla empezada, ya quedó lista después de la última respuesta.
        guard engineState != .ready || (thread.messages.isEmpty && prepared != thread.id) else { return }
        guard Self.idlePlan().settle else { return }
        stopIdle()
        let flag = CancelFlag()
        idle = flag
        prepared = thread.id
        Task {
            if engineState != .ready {
                // Si falla, lo cuenta el envío, que lo intenta de nuevo.
                do { _ = try await loadEngine(entry) } catch {
                    if !busy { engineState = .off; loadedInfo = nil }
                    return
                }
            }
            let ahead = await settleChat(flag: flag, fresh: true)
            if ahead > 0 { diag.record(DiagEvent(kind: .modelLoaded, code: "adelantado_al_escribir", model: entry.name, promptTokens: ahead, generatedTokens: 0)) }
        }
    }

    // MARK: Resumir lo viejo

    /// Antes de responder: si la charla ya no entra, se resume ahora en vez de dejar de verla.
    func compactIfFull(before replyID: String, flag: CancelFlag) async {
        guard smart.compact else { return }
        for _ in 0..<8 {
            guard !flag.isCancelled, let thread = archive.active else { return }
            let prompt = ChatPrompt(system: systemPrompt, summary: thread.summary?.block, history: thread.promptHistory(before: replyID))
            guard let size = await LlamaEngine.shared.measure(prompt, maxOutput: settings.maxOutputTokens, thinking: settings.thinking),
                  size.fixed + size.each.reduce(0, +) > size.budget else { return }
            liveNote = "Resumiendo lo anterior de la charla…"
            defer { liveNote = nil }
            guard await compact(flag: flag, force: true) > 0 else { return }
        }
    }

    /// Pasa al resumen la parte más vieja que haga falta. Los mensajes originales no se tocan.
    /// - Returns: cuántos mensajes pasaron.
    @discardableResult
    func compact(flag: CancelFlag, force: Bool) async -> Int {
        guard smart.compact, force || !busy, appActive, engineState == .ready, !flag.isCancelled,
              let thread = archive.active, thread.isLoaded else { return 0 }
        let live = thread.messages.dropFirst(thread.summarizedCount).compactMap { m in ChatThread.prompt(m).map { (id: m.id, turn: $0) } }
        guard live.count > CompactionPlan.minimumTurns else { return 0 }
        let whole = ChatPrompt(system: systemPrompt, summary: thread.summary?.block, history: live.map(\.turn))
        guard let size = await LlamaEngine.shared.measure(whole, maxOutput: settings.maxOutputTokens, thinking: settings.thinking), size.each.count == live.count else { return 0 }
        var end = CompactionPlan.cut(tokens: size.each, roles: live.map(\.turn.role), fixed: size.fixed, budget: size.budget)
        guard end > 0 else { return 0 }
        // Lo que se resume tiene que entrar entero en una lectura. Si es mucho, se hace por partes.
        while end > 2, size.fixed + size.each[..<end].reduce(0, +) > size.budget * 8 / 10 {
            end -= 1
            while end > 2, live[end].turn.role != .user { end -= 1 }
        }
        let evicted = live[..<end].map(\.turn)
        let base = ChatPrompt(system: systemPrompt, summary: thread.summary?.block, history: evicted)
        guard let raw = try? await LlamaEngine.shared.auxiliary(base: base, instructions: CompactionPrompt.request(maxWords: 170), input: "Escribí el resumen.",
                                                                grammar: nil, maxTokens: 380, thinking: settings.thinking, cancel: flag),
              let summary = SummaryBuilder.build(raw: raw, previous: thread.summary, evicted: evicted, throughID: live[end - 1].id),
              let index = archive.threads.firstIndex(where: { $0.id == thread.id }) else { return 0 }
        archive.threads[index].summary = summary
        diag.record(DiagEvent(kind: .reply, code: "resumen", model: loadedInfo?.name, promptTokens: evicted.count))
        return end
    }
}
