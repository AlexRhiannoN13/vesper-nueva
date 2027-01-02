import Foundation
import SwiftUI

/// Todo lo que define una respuesta. Se arma antes y no cambia mientras corre.
struct ReplyJob {
    var replyID: String
    /// El modelo del iPhone. Nil si no hay ninguno importado y contesta uno de afuera.
    var entry: ModelEntry?
    var clock = ClockLine.block(now: Date(), timeZone: .current)
    /// El mensaje de la persona, si trae archivos que haya que acomodar al contexto.
    var userID: String?
    var prefill: String?
    var images: [VisionBitmap] = []
    var reserveTokens = 0
    /// Indicaciones de la app solo para este turno.
    var notes: [String] = []
    /// Texto de páginas web: entra como dato.
    var evidence: String?
    var answerCap: Int?
    /// Texto a clasificar por si es un pedido de una herramienta. `nil` = no se pregunta.
    var classify: String?
    /// Lo que se busca en la memoria. `nil` = no se busca.
    var question: String?

    init(replyID: String, entry: ModelEntry?) {
        self.replyID = replyID
        self.entry = entry
    }
}

/// Generar una respuesta: cargar, resumir si hace falta, recordar, escribir y guardar.
extension AppModel {
    /// No cambia entre mensajes: es el comienzo de lo que el motor ya tiene procesado.
    /// Lleva el día (cambia una vez por día); la hora va con cada mensaje.
    var systemPrompt: String { Persona.systemPrompt(customNote: settings.customNote, shared: hybrid.online && hybrid.mode != .local) + "\n\n" + ClockLine.today(now: Date(), timeZone: .current) }

    /// «Retomar»: rearma el contexto con la respuesta cortada como comienzo del turno del modelo y sigue desde ahí.
    /// No es el estado guardado del motor: la continuación puede salir distinta de lo que habría escrito.
    func resume(_ messageID: String) {
        guard !busy, let thread = archive.active,
              let message = thread.messages.first(where: { $0.id == messageID }),
              ResumePlan.canResume(message, in: thread) else { return }
        guard let entry = activeModel else {
            notice = "Primero importá un modelo en Modelos."
            return
        }
        begin()
        let prefill: String?
        switch ResumePlan.plan(for: message) {
        case .continueAnswer(let prefix): prefill = prefix
        case .restart: prefill = nil
        }
        archive.update(messageID) {
            $0.interruption = Interruption(reason: "app_cerrada", duringThought: prefill == nil)
            $0.modelName = entry.name
        }
        saveChats()
        var job = ReplyJob(replyID: messageID, entry: entry)
        job.prefill = prefill
        run(job)
    }

    /// El último mensaje de la charla abierta se puede retomar.
    func canResume(_ message: ChatMessage) -> Bool {
        guard !busy, let t = archive.active else { return false }
        return ResumePlan.canResume(message, in: t)
    }

    func run(_ job: ReplyJob) {
        let flag = CancelFlag()
        cancel = flag
        busy = true
        streamingID = job.replyID
        confirmedPrefix = job.prefill ?? ""
        streamingText = confirmedPrefix
        streamedBytes = 0
        liveStarted = Date()
        liveGenerated = 0
        liveThinkingTokens = 0
        liveInThought = false
        lastPartialSave = Date()
        let s = settings
        let system = systemPrompt

        Task {
            if await answerOutside(job, flag: flag) { return }
            guard let entry = job.entry else {
                archive.update(job.replyID) { $0.role = .notice; $0.text = "Primero importá un modelo en Modelos."; $0.interruption = nil }
                endReply()
                return
            }
            archive.update(job.replyID) { $0.modelName = entry.name }
            liveNote = nil
            do {
                let info = try await loadEngine(entry)
                if let userID = job.userID { await fitFiles(userID, job: job, system: system) }
                await compactIfFull(before: job.replyID, flag: flag)
                if let text = job.classify, let proposal = await propose(for: text, before: job.replyID, flag: flag) {
                    propose(proposal, job: job)
                    return
                }
                var notes = job.notes
                if conversationOpen { notes.append(Farewell.instruction) }
                if let text = job.classify, ToolRouter.worthAsking(text) { notes.append(ActionClaim.instruction) }
                var remembered = MemoryEngine.Recall.none
                if let question = job.question, memory.enabled, let thread = archive.active {
                    let visible = Set(thread.messages.dropFirst(thread.summarizedCount).map(\.id))
                    let memories = recall, chats = smart.recallChats, room = min(2400, info.contextSize / 2)
                    // Lo normal son décimas. Si iOS está bajando o cargando el idioma, se contesta sin recuerdos antes que hacer esperar.
                    if let found = await Patience.wait(6, { await memories.recall(question, visible: visible, allowChats: chats, room: room) }) { remembered = found }
                    else { diag.record(DiagEvent(kind: .reply, code: "recuerdos_tarde", model: entry.name)) }
                    if let note = remembered.note { notes.append(note) }
                }
                var consulted = remembered.items
                if let project = activeProject, let question = job.question, let found = await projectNote(project, question: question, room: min(6000, info.contextSize)) {
                    notes.append(found.text)
                    consulted.insert(found.item, at: 0)
                }
                if !consulted.isEmpty { archive.update(job.replyID) { $0.recalled = consulted } }
                let thread = archive.active
                let prompt = ChatPrompt(system: system, summary: thread?.summary?.block, history: thread?.promptHistory(before: job.replyID) ?? [],
                                        turn: TurnContext(clock: job.clock, notes: notes, evidence: job.evidence), prefill: job.prefill)
                let params = GenerationParams(maxTokens: job.answerCap ?? s.maxOutputTokens, temperature: Float(s.temperature))
                let probe = measureGenerations ? GenerationProbe(memory: remembered.note != nil, search: job.evidence != nil) : nil
                defer { if let row = probe?.result { measurements.append(row) } }
                liveNote = nil
                let outcome = try await LlamaEngine.shared.generate(prompt, params: params, thinking: s.thinking, images: job.images,
                                                                    reserveTokens: job.reserveTokens, cancel: flag, probe: probe) { progress in
                    Task { @MainActor in self.receive(progress) }
                }
                if s.drafting {
                    var log = DraftLog.load(.standard)
                    log.keep(await LlamaEngine.shared.measuredPace, for: paceKey(entry))
                    log.save(.standard)
                }
                finishReply(job, outcome: outcome, contextSize: info.contextSize)
            } catch {
                fail(job, error: error as? VesperError ?? VesperError("error", error.localizedDescription))
            }
        }
    }

    /// La app pregunta antes de hacer algo. Ocupa el lugar de la respuesta.
    func propose(_ proposal: ActionProposal, job: ReplyJob) {
        archive.update(job.replyID) {
            $0.text = proposal.question
            $0.proposal = proposal
            $0.modelName = nil
            $0.interruption = nil
            $0.route = nil
        }
        diag.record(DiagEvent(kind: .reply, code: "propuesta_\(proposal.kind.rawValue)", model: job.entry?.name))
        endReply()
    }

    /// Recorta los archivos a lo que entra, y lo dice.
    private func fitFiles(_ userID: String, job: ReplyJob, system: String) async {
        guard let message = archive.active?.messages.first(where: { $0.id == userID }), let stored = message.files, !stored.isEmpty else { return }
        let outgoing = stored.map { OutgoingFile(name: $0.name, pages: $0.pages, body: $0.text) }
        let format = message.summaryShape.flatMap(SummaryShape.init(rawValue:))?.instruction(maxWords: message.summaryWords ?? 0)
        let fit = await LlamaEngine.shared.clipFiles(outgoing, prompt: message.text, formatLine: format, earlier: archive.active?.promptHistory(before: userID) ?? [],
                                                     system: system, thinking: settings.thinking, clock: job.clock, maxOutput: settings.maxOutputTokens,
                                                     reserveTokens: job.reserveTokens, summary: archive.active?.summary?.block)
        guard let report = fit.report else { return }
        archive.update(userID) { message in
            message.files = fit.files.enumerated().map { index, file in
                ChatFile(name: file.name, pages: file.pages, text: file.body, keptChars: file.body.count, totalChars: stored[index].totalChars, original: stored[index].original)
            }
        }
        saveChats()
        notice = report
    }

    /// Si el mensaje huele a pedido y las reglas no lo tomaron, el modelo propone y la app valida.
    private func propose(for text: String, before replyID: String, flag: CancelFlag) async -> ActionProposal? {
        guard smart.proposeTools, ToolRouter.worthAsking(text), let thread = archive.active else { return nil }
        if board.agendaEnabled, let clear = ToolRouter.direct(text, now: Date(), timeZone: .current) { return clear }
        // La charla anterior sirve de base para no perder la caché; el mensaje va aparte, en el pedido interno.
        var history = thread.promptHistory(before: replyID)
        if history.last?.role == .user { history.removeLast() }
        let base = ChatPrompt(system: systemPrompt, summary: thread.summary?.block, history: history)
        let started = Date()
        guard let (decision, source) = await AuxiliaryModel.decide(text, allowApple: smart.appleModel, base: base, thinking: settings.thinking, cancel: flag),
              !flag.isCancelled else { return nil }
        diag.record(DiagEvent(kind: .reply, code: "ruteo_\(source == .apple ? "apple" : "gguf")_\(decision.action.rawValue)",
                              milliseconds: Int(Date().timeIntervalSince(started) * 1000)))
        guard let proposal = ToolRouter.validate(decision, message: text, now: Date(), timeZone: .current) else { return nil }
        switch proposal.kind {
        case .search: return board.searchEnabled ? proposal : nil
        case .image: return board.imagesEnabled ? proposal : nil
        case .memory: return memory.enabled ? proposal : nil
        default: return board.agendaEnabled ? proposal : nil
        }
    }

    // MARK: Mientras escribe

    /// Llega el crudo acumulado; se muestra solo lo limpio (sin pensamiento ni marcadores, tampoco a medias).
    private func receive(_ p: GenerationProgress) {
        let bytes = p.raw.utf8.count
        guard let id = streamingID, bytes > streamedBytes else { return }
        streamedBytes = bytes
        liveGenerated = p.generated
        liveThinkingTokens = p.thinkingTokens
        liveInThought = p.inThought
        let visible = confirmedPrefix.isEmpty
            ? ReplySanitizer.parse(p.raw, streaming: true).visible
            : ResumeMerge.combine(confirmed: confirmedPrefix, continuationRaw: p.raw, streaming: true)
        if !visible.isEmpty {
            streamingText = visible
            // Leer sola: arranca con la primera frase completa, sin esperar el final.
            if readsAloud { speech.stream(id: id, visible: visible, voiceID: voiceToRead, rate: voice.rate) }
        }
        // Guardado parcial: si iOS cierra la app, lo ya mostrado queda confirmado para «Retomar».
        if Date().timeIntervalSince(lastPartialSave) > 1.5 {
            lastPartialSave = Date()
            let text = streamingText
            archive.update(id) {
                $0.text = text
                $0.interruption = Interruption(reason: "app_cerrada", duringThought: text.isEmpty)
            }
            saveChats()
        }
    }

    /// Solo el texto visible, solo con el chat en pantalla y la app activa.
    var readsAloud: Bool { voice.autoRead && chatVisible && appActive && !conversationOpen && pendingSearch == nil }

    func markInterrupted(_ id: String, text: String, reason: String) {
        archive.update(id) {
            $0.role = .assistant
            $0.text = text
            $0.interruption = Interruption(reason: reason, duringThought: text.isEmpty)
        }
    }

    // MARK: Final

    private func fail(_ job: ReplyJob, error e: VesperError) {
        let id = job.replyID
        let loadFailed = engineState == .loading
        let partial = streamingText
        speech.closeStream(id: id, visible: partial)
        let stoppedEarly = { self.archive.update(id) { $0.role = .notice; $0.text = "Detuviste la respuesta antes de que VESPER escribiera algo."; $0.interruption = nil } }
        if loadFailed {
            engineState = .failed(e.message)
            loadedInfo = nil
            if let entry = job.entry { registry.reportFailure(entry.id, code: e.code) }
            saveRegistry()
        }
        if let search = pendingSearch, search.replyID == id {
            let cleaned = Citations.validated(SearchSpeak.plain(partial), sources: search.sources)
            if e.code == "cancelado", cleaned.isEmpty { stoppedEarly() } else {
                let text = cleaned.isEmpty ? search.spoken : cleaned
                archive.update(id) { $0.role = .assistant; $0.text = text; $0.interruption = nil }
                if !text.isEmpty { board.noteSearch(text, found: true) }
            }
        } else if e.code == "segundo_plano" {
            // Se cortó por pasar a segundo plano: lo escrito queda confirmado y se puede retomar.
            markInterrupted(id, text: partial, reason: "segundo_plano")
        } else if e.code == "cancelado" {
            if partial.isEmpty { stoppedEarly() } else { archive.update(id) { $0.text = partial; $0.interruption = nil } }
        } else if partial.isEmpty {
            archive.update(id) { $0.role = .notice; $0.text = e.message; $0.interruption = nil }
        } else {
            // Lo ya escrito no se pierde; el error va aparte.
            archive.update(id) { $0.text = partial; $0.interruption = nil }
            archive.append(ChatMessage(role: .notice, text: e.message))
        }
        diag.record(DiagEvent(kind: loadFailed ? .modelLoadFailed : .replyFailed, code: e.code, model: job.entry?.name))
        endReply()
    }

    func finishReply(_ job: ReplyJob, outcome: GenerationOutcome, contextSize: Int) {
        let id = job.replyID
        // El texto final sale del crudo COMPLETO del motor; si quedara vacío, se conserva lo que ya se mostró.
        let parsed = ReplySanitizer.parse(outcome.raw, streaming: false)
        farewellMarked = Farewell.containsMark(outcome.raw)
        var visible = confirmedPrefix.isEmpty
            ? ReplySanitizer.finalVisible(raw: outcome.raw, lastStreamed: streamingText)
            : ResumeMerge.combine(confirmed: confirmedPrefix, continuationRaw: outcome.raw, streaming: false)
        let search = pendingSearch.flatMap { $0.replyID == id ? $0 : nil }
        if let search {
            // Sin enlaces inventados, y solo citas a fuentes que existen.
            let cleaned = Citations.validated(SearchSpeak.plain(visible), sources: search.sources)
            visible = cleaned.isEmpty && outcome.finish != "cancelled" ? search.spoken : cleaned
        }
        let stats = ReplyStats(promptTokens: outcome.promptTokens, generatedTokens: outcome.generatedTokens,
                               tokensPerSecond: outcome.tokensPerSecond, finish: outcome.finish,
                               thinking: outcome.thinking, thinkingTokens: outcome.thinkingTokens,
                               firstVisibleMs: outcome.firstVisibleMs, totalMs: outcome.elapsedMs,
                               thinkingCapped: outcome.thinkingCapped, drafted: outcome.drafted, draftHits: outcome.draftHits)
        if outcome.finish == "background" || (outcome.finish == "cut" && search == nil) {
            // Lo escrito queda y «Retomar» sigue con el modelo del iPhone.
            markInterrupted(id, text: visible, reason: outcome.finish == "cut" ? "conexion" : "segundo_plano")
            speech.closeStream(id: id, visible: visible)
            archive.update(id) { $0.stats = stats }
        } else if !visible.isEmpty {
            archive.update(id) { $0.role = .assistant; $0.text = visible; $0.stats = stats; $0.interruption = nil }
            if search != nil { board.noteSearch(visible, found: true) }
            if voice.autoRead, chatVisible, appActive, !conversationOpen {
                if outcome.finish == "cancelled" { speech.stop() }
                else if speech.closeStream(id: id, visible: visible, voiceID: voiceToRead, rate: voice.rate) {
                    diag.record(DiagEvent(kind: .speechStarted, code: "lectura_automatica"))
                }
            }
        } else {
            let why: String
            if outcome.finish == "cancelled" {
                why = "Detuviste la respuesta antes de que VESPER escribiera algo."
            } else if parsed.thoughtOpen || !parsed.thought.isEmpty {
                why = outcome.thinking
                    ? "El pensamiento usó su tope y no llegó a escribir la respuesta (\(outcome.generatedTokens) tokens). Subir «Máximo de respuesta» no lo alarga."
                    : "VESPER se quedó pensando y no llegó a escribir la respuesta (\(outcome.generatedTokens) tokens). Probá subir «Máximo de respuesta» en Configuración."
            } else { why = "El modelo no devolvió texto." }
            archive.update(id) { $0.role = .notice; $0.text = why; $0.stats = stats; $0.interruption = nil }
        }
        if !visible.isEmpty, let index = archive.active?.messages.firstIndex(where: { $0.id == id }), index > 0 {
            let user = archive.active?.messages[index - 1]
            if user?.role == .user, let shape = user?.summaryShape.flatMap(SummaryShape.init(rawValue:)) {
                archive.append(ChatMessage(role: .notice, text: SummaryCheck.verdict(visible, shape: shape, maxWords: user?.summaryWords ?? 0)))
            }
        }
        if let asked = job.classify, search == nil, ActionClaim.isFalse(visible, to: asked) {
            archive.append(ChatMessage(role: .notice, text: ActionClaim.correction))
            diag.record(DiagEvent(kind: .reply, code: "accion_no_hecha", model: job.entry?.name))
        }
        // Mensajes viejos que el modelo ya no ve: aviso dentro del chat (no un cartel que se va).
        archive.noteDropped(outcome.droppedMessages, contextSize: contextSize)
        diag.record(DiagEvent(kind: .reply, code: outcome.finish, model: archive.active?.messages.last { $0.id == id }?.modelName, promptTokens: outcome.promptTokens,
                              generatedTokens: outcome.generatedTokens, tokensPerSecond: outcome.tokensPerSecond,
                              milliseconds: outcome.elapsedMs))
        endReply(learnFrom: outcome.finish == "stop" ? job.classify : nil)
    }

    /// - Parameter learnFrom: lo que dijo la persona, por si trae un dato para proponer guardar.
    func endReply(learnFrom: String? = nil) {
        let id = streamingID
        busy = false
        streamingID = nil
        streamingText = ""
        confirmedPrefix = ""
        pendingSearch = nil
        liveStarted = nil
        liveNote = nil
        liveInThought = false
        cancel = nil
        remoteTask = nil
        outside = false
        saveChats()
        importNext()
        startIdle(learnFrom: learnFrom, replyID: id)
    }
}
