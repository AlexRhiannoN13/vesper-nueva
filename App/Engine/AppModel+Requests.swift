import Foundation
import SwiftUI
import UIKit

/// Qué hacer con lo que se escribió: reglas directas primero, después el modelo. Nada se ejecuta por decisión del modelo.
extension AppModel {
    func stop() {
        cancel?.cancel()
        // Una búsqueda o una imagen en curso no tienen motor que cortar: su resultado se descarta al llegar.
        if let job = toolJob { job.cancel() }
        remoteTask?.cancel()
    }

    /// Envía el texto y, si hay, fotos o archivos. El texto no se reemplaza. Si las fotos no entran, no se manda.
    func send(_ rawText: String, images: [UIImage] = [], files: [OutgoingFile] = [], summaryShape: String? = nil, summaryWords: Int? = nil, accepted: @escaping () -> Void = {}) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let usableFiles = files.filter { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !text.isEmpty || !usableFiles.isEmpty || !images.isEmpty, !busy else { return }
        guard chatReady else {
            notice = "Todavía estoy abriendo esa charla. Probá en un segundo."
            return
        }
        let entry = activeModel
        guard canAnswer else {
            notice = "Primero importá un modelo en Modelos."
            return
        }
        if images.isEmpty && usableFiles.isEmpty {
            if route(text) { accepted(); return }
            begin()
            accepted()
            post(text: text, entry: entry)
            return
        }
        if images.isEmpty {
            begin()
            accepted()
            post(text: text, entry: entry, files: usableFiles, summaryShape: summaryShape, summaryWords: summaryWords)
            return
        }
        // El elegido de afuera las puede mirar y tiene permiso: van con la pregunta. Si no, las mira el iPhone.
        if photosGoOut {
            let photos = images.compactMap { storeJPEG($0) }
            guard photos.count == images.count else {
                notice = "No pude leer las fotos."
                return
            }
            begin()
            accepted()
            post(text: text, entry: entry, photos: photos, files: usableFiles, summaryShape: summaryShape, summaryWords: summaryWords)
            return
        }
        guard let entry else {
            notice = "Las fotos las mira el modelo del iPhone. Importá uno en Modelos."
            return
        }
        sendPhotos(text, images: images, files: usableFiles, entry: entry, summaryShape: summaryShape, summaryWords: summaryWords, accepted: accepted)
    }

    /// Deja todo quieto para trabajar.
    func begin() {
        stopIdle()
        speech.stop()
        dictation.cancel()
        busy = true
    }

    // MARK: Reglas directas

    /// `true` si el pedido lo resolvió la app sin el modelo.
    private func route(_ text: String) -> Bool {
        if let pending = pendingQuestion {
            switch ToolRouter.answer(text) {
            case .yes: begin(); execute(pending.proposal, messageID: pending.id, said: text); return true
            case .no:
                begin()
                archive.update(pending.id) { $0.proposal?.state = .rejected }
                finishTool(text: text, reply: "Dale, lo dejo.")
                return true
            case .other: break
            }
        }
        if let prompt = ImageAsk.extract(text) {
            begin()
            guard board.imagesEnabled else { finishTool(text: text, reply: SpecialistBoard.imagesOff); return true }
            makeImage(prompt, said: text)
            return true
        }
        if let query = SearchAsk.extract(text) {
            begin()
            guard board.searchEnabled else { finishTool(text: text, reply: SpecialistBoard.searchOff); return true }
            search(query, said: text)
            return true
        }
        // Adentro de un proyecto, lo que se pide anotar queda en ese proyecto.
        if let project = activeProject, let note = ProjectAsk.note(text) {
            begin()
            finishTool(text: text, reply: noteInProject(project.id, note))
            return true
        }
        if let order = MemoryAsk.extract(text) {
            begin()
            guard memory.enabled else { finishTool(text: text, reply: MemoryLibrary.off); return true }
            let group = MemoryTitle.groupName(hint: order.group, body: order.body)
            finishTool(text: text, reply: memory.admit(group: group, title: MemoryTitle.cardTitle(order.body), body: order.body))
            return true
        }
        let reading = Agenda.parse(text, now: Date(), timeZone: .current)
        if case .none = reading {
            // Con la agenda apagada, contesta el modelo.
            guard board.agendaEnabled, let query = AgendaAsk.parse(text, now: Date(), timeZone: .current) else { return false }
            begin()
            readAgenda(query, said: text)
            return true
        }
        begin()
        guard board.agendaEnabled else { finishTool(text: text, reply: SpecialistBoard.agendaOff); return true }
        runAgenda(reading, said: text)
        return true
    }

    // MARK: Propuestas

    /// La última pregunta de la app que espera un sí o un no.
    private var pendingQuestion: (id: String, proposal: ActionProposal)? {
        guard let last = archive.active?.messages.last(where: { $0.role != .notice }), last.role == .assistant,
              let proposal = last.proposal, proposal.state == .pending, proposal.isQuestion(in: last) else { return nil }
        return (last.id, proposal)
    }

    func accept(_ messageID: String) {
        guard !busy, let message = archive.active?.messages.first(where: { $0.id == messageID }),
              let proposal = message.proposal, proposal.state == .pending else { return }
        begin()
        execute(proposal, messageID: messageID, said: proposal.isQuestion(in: message) ? "Sí" : nil)
    }

    func reject(_ messageID: String) {
        guard !busy, let message = archive.active?.messages.first(where: { $0.id == messageID }),
              let proposal = message.proposal, proposal.state == .pending else { return }
        // La pregunta de la app ocupaba el lugar de la respuesta: ahora contesta el modelo ahí mismo.
        if proposal.isQuestion(in: message), archive.active?.messages.last(where: { $0.role != .notice })?.id == messageID, canAnswer {
            let entry = activeModel
            begin()
            archive.update(messageID) {
                $0.proposal = nil
                $0.text = ""
                $0.modelName = entry?.name
                $0.interruption = Interruption(reason: "app_cerrada", duringThought: true)
            }
            saveChats()
            run(ReplyJob(replyID: messageID, entry: entry))
            return
        }
        archive.update(messageID) { $0.proposal?.state = .rejected }
        saveChats()
    }

    private func execute(_ proposal: ActionProposal, messageID: String, said: String?) {
        archive.update(messageID) { $0.proposal?.state = .accepted }
        switch proposal.kind {
        case .search: search(proposal.payload, said: said)
        case .image: makeImage(proposal.payload, said: said)
        case .memory:
            let reply = memory.admit(group: proposal.group ?? MemoryTitle.guess(proposal.payload), title: MemoryTitle.cardTitle(proposal.payload), body: proposal.payload)
            if let said { finishTool(text: said, reply: reply) } else {
                notice = reply
                saveChats()
                busy = false
                startIdle()
            }
        case .alarm, .reminder, .event, .shift:
            // «En 10 minutos» se cuenta desde que se pidió, no desde que se confirmó.
            runAgenda(Agenda.parse(proposal.payload, now: Date(timeIntervalSince1970: proposal.askedAt), timeZone: .current), said: said)
        }
    }

    // MARK: Herramientas

    private func runAgenda(_ reading: AgendaReading, said: String?) {
        Task {
            let reply = await AgendaRunner.perform(reading, timeZone: .current)
            finishTool(text: said, reply: reply, record: { self.board.noteAgenda($0) })
        }
    }

    /// Contesta la app con lo que hay. Si se buscaba algo por su nombre y no está, sigue el modelo, avisado.
    private func readAgenda(_ query: AgendaQuery, said: String) {
        Task {
            if let reply = await AgendaRunner.answer(query, timeZone: .current) {
                finishTool(text: said, reply: reply, stays: true)
                return
            }
            let entry = activeModel
            guard canAnswer else { finishTool(text: said, reply: "No encontré eso en el Calendario ni en Recordatorios."); return }
            post(text: said, entry: entry, notes: ["La app buscó en el Calendario y en Recordatorios y no encontró nada con ese nombre. Si tampoco está en la memoria, decilo: no inventes un día ni una hora."])
        }
    }

    private func makeImage(_ prompt: String, said: String?) {
        if let said { archive.append(ChatMessage(role: .user, text: said)) }
        let id = placeholder("Creando la imagen…")
        let job = CancelFlag()
        toolJob = job
        Task {
            let outcome = await images.make(prompt: prompt)
            guard toolJob === job else { return }
            var photos: [String]?
            let line: String
            switch outcome {
            case .success(let item):
                let name = job.isCancelled ? nil : stage(item)
                photos = name.map { [$0] }
                line = "Listo. La hice con \(item.generator.label), \(item.width)×\(item.height). " + (name == nil ? "Quedó en Imágenes." : "Quedó en el chat y en Imágenes.")
            case .failure(let failure): line = "No quedó. \(failure.message)."
            }
            board.noteImages(line)
            closeTool(id, text: line, photos: photos)
        }
    }

    private func search(_ query: String, said: String?) {
        if let said { archive.append(ChatMessage(role: .user, text: said)) }
        let id = placeholder("Buscando en internet…")
        let job = CancelFlag()
        toolJob = job
        let brave = board.braveOn, read = smart.readPages, name = interface.chatName
        Task {
            let fetch = await SearchRunner.run(query: query, brave: brave)
            guard toolJob === job else { return }
            if job.isCancelled { closeTool(id, text: "Detuviste la búsqueda.", role: .notice); return }
            if let failure = fetch.failure {
                board.noteSearch(failure)
                closeTool(id, text: failure)
                return
            }
            var pages: [Int: PageText.Page] = [:]
            if read {
                liveNote = "Leyendo las páginas…"
                pages = await PageReader.read(fetch.hits)
                guard toolJob === job else { return }
                if job.isCancelled { closeTool(id, text: "Detuviste la búsqueda.", role: .notice); return }
            }
            // Lo que se lee tiene que dejar lugar para la charla y la respuesta.
            let room = min(9000, max(1200, settings.contextSize - settings.maxOutputTokens - 900))
            let brief = SearchBriefBuilder.make(query: query, via: fetch.via, hits: fetch.hits, pages: pages, room: room, now: Date(), timeZone: .current, name: name)
            toolJob = nil
            liveNote = nil
            let entry = activeModel
            guard canAnswer else {
                archive.update(id) { $0.sources = brief.sources }
                board.noteSearch(brief.spoken, found: true)
                closeTool(id, text: brief.spoken)
                return
            }
            archive.update(id) { $0.sources = brief.sources; $0.modelName = entry?.name }
            pendingSearch = (id, brief.spoken, Set(brief.sources.compactMap(\.number)))
            saveChats()
            var reply = ReplyJob(replyID: id, entry: entry)
            reply.notes = [brief.instruction]
            reply.evidence = brief.evidence
            reply.answerCap = max(280, min(settings.maxOutputTokens, 640))
            run(reply)
        }
    }

    // MARK: Otro modelo

    /// La pregunta que dio lugar a una respuesta, y lo que venía antes.
    func remoteQuestion(for replyID: String) -> (text: String, before: [ChatMessage])? {
        guard let messages = archive.active?.messages, let reply = messages.firstIndex(where: { $0.id == replyID }),
              let asked = messages[..<reply].lastIndex(where: { $0.role == .user }) else { return nil }
        return (messages[asked].text, Array(messages[..<asked]))
    }

    /// Lo mismo sin copiar la charla: se pregunta por cada burbuja que se dibuja.
    func hasRemoteQuestion(for replyID: String) -> Bool {
        guard let messages = archive.active?.messages, let reply = messages.lastIndex(where: { $0.id == replyID }) else { return false }
        return messages[..<reply].contains { $0.role == .user }
    }

    /// Se llama solo desde el botón Enviar de la hoja que muestra el texto.
    func askRemote(_ draft: RemoteDraft) {
        guard !busy, remote.ready else { return }
        if remote.charges { askCounted(draft); return }
        begin()
        let id = placeholder("Esperando a \(draft.host)…")
        let job = CancelFlag(), settings = remote
        toolJob = job
        archive.update(id) { $0.modelName = "Otro modelo: \(settings.model.isEmpty ? draft.host : settings.model)" }
        remoteTask = Task {
            do {
                let text = try await RemoteRunner.ask(draft, settings: settings, cancel: job) { partial in
                    guard self.toolJob === job, self.streamingID == id else { return }
                    self.liveNote = nil
                    self.streamingText = partial
                }
                guard toolJob === job else { return }
                if text.isEmpty { closeTool(id, text: job.isCancelled ? "Detuviste la respuesta." : "\(draft.host) no devolvió texto.", role: .notice) } else { closeTool(id, text: text) }
            } catch {
                guard toolJob === job else { return }
                let why = job.isCancelled ? "Detuviste la respuesta." : (error as? VesperError)?.message ?? "No pude hablar con \(draft.host)."
                // Lo que ya había llegado no se pierde.
                let partial = streamingText
                if partial.isEmpty { closeTool(id, text: why, role: .notice) } else {
                    closeTool(id, text: partial)
                    notice = why
                }
            }
        }
    }

    /// Lo mismo, a un servicio que cobra: aparta la plata antes de mandar, respeta los topes y queda en Gastos.
    private func askCounted(_ draft: RemoteDraft) {
        guard let runner = hybridRunner else { notice = "El registro de gastos no abrió, y sin él no mando nada."; return }
        let server = remote, general = hybrid
        let attempt: HybridAttempt
        switch server.attempt(draft, settings: general, ledger: runner.ledger) {
        case .failure(let block): notice = block.message; return
        case .success(let made): attempt = made
        }
        begin()
        let id = placeholder("Esperando a \(draft.host)…")
        let job = CancelFlag(), thread = archive.activeID
        toolJob = job
        outside = true
        archive.update(id) { $0.modelName = "Otro modelo: \(server.model.isEmpty ? draft.host : server.model)" }
        remoteTask = Task {
            let outcome = await runner.run([attempt], settings: general, thread: thread, message: id, key: { _ in RemoteKey.value(for: server.address) }, cancelled: { job.isCancelled }, onStart: { _ in },
                                           onText: { text in await MainActor.run { if self.toolJob === job, self.streamingID == id, !text.isEmpty { self.liveNote = nil; self.streamingText = text } } })
            refreshSpend()
            outside = false
            guard toolJob === job else { return }
            switch outcome {
            case .nobody(let why, _): closeTool(id, text: job.isCancelled ? "Detuviste la respuesta." : why, role: .notice)
            case .reply(let reply):
                archive.update(id) {
                    $0.route = RouteStamp(mode: .manual, outside: true, provider: reply.providerName, model: reply.modelName, why: "lo pediste con «Otro modelo»", cost: reply.cost, costNote: reply.state.title, sent: reply.sent)
                }
                if reply.text.isEmpty { closeTool(id, text: job.isCancelled ? "Detuviste la respuesta." : "\(draft.host) no devolvió texto.", role: .notice) } else { closeTool(id, text: reply.text) }
                if let failure = reply.failure { notice = failure.message }
            }
        }
    }

    /// Un mensaje de VESPER que todavía está trabajando, con la etapa real a la vista.
    private func placeholder(_ note: String) -> String {
        liveNote = note
        liveStarted = Date()
        let id = archive.append(ChatMessage(role: .assistant, text: "", interruption: Interruption(reason: "app_cerrada", duringThought: true)))
        streamingID = id
        streamingText = ""
        saveChats()
        return id
    }

    private func closeTool(_ id: String, text: String, photos: [String]? = nil, role: ChatMessage.Role = .assistant) {
        archive.update(id) { $0.role = role; $0.text = text; $0.photos = photos; $0.interruption = nil }
        toolJob = nil
        endReply()
    }

    /// Un resultado que ya está. `text` es lo que escribió la persona, si escribió algo.
    private func finishTool(text: String?, reply: String, stays: Bool? = nil, record: ((String) -> Void)? = nil) {
        if let text { archive.append(ChatMessage(role: .user, text: text)) }
        var answer = ChatMessage(role: .assistant, text: reply)
        answer.stays = stays
        archive.append(answer)
        record?(reply)
        saveChats()
        // La pantalla de conversación espera ver `busy` pasar por prendido antes de apagarse.
        DispatchQueue.main.async {
            self.busy = false
            self.startIdle()
        }
    }

    private func stage(_ item: GalleryItem) -> String? {
        let source = images.url(item)
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        do {
            try FileManager.default.createDirectory(at: attachmentsDir, withIntermediateDirectories: true)
            let dest = attachmentsDir.appendingPathComponent(item.file)
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: source, to: dest)
            return item.file
        } catch { return nil }
    }

    // MARK: Mensajes para el modelo

    private func post(text: String, entry: ModelEntry?, photos: [String] = [], bitmaps: [VisionBitmap] = [], files: [OutgoingFile] = [],
                      summaryShape: String? = nil, summaryWords: Int? = nil, reserveTokens: Int = 0, clock: String? = nil, notes: [String] = []) {
        let stored = files.map { ChatFile(name: $0.name, pages: $0.pages, text: $0.body, keptChars: $0.body.count, totalChars: $0.body.count, original: $0.original) }
        let userID = archive.append(ChatMessage(role: .user, text: text, photos: photos.isEmpty ? nil : photos, files: stored.isEmpty ? nil : stored,
                                                summaryShape: files.isEmpty ? nil : summaryShape, summaryWords: files.isEmpty ? nil : summaryWords))
        let replyID = archive.append(ChatMessage(role: .assistant, text: "", modelName: entry?.name,
                                                 interruption: Interruption(reason: "app_cerrada", duringThought: true)))
        saveChats()
        var job = ReplyJob(replyID: replyID, entry: entry)
        job.userID = userID
        job.images = bitmaps
        job.reserveTokens = reserveTokens
        job.notes = notes + (files.isEmpty ? ExactFacts.notes(for: text, now: Date(), timeZone: .current) : [])
        if let clock { job.clock = clock }
        if bitmaps.isEmpty && files.isEmpty && notes.isEmpty { job.classify = text }
        job.question = text
        run(job)
    }

    private func sendPhotos(_ text: String, images: [UIImage], files: [OutgoingFile], entry: ModelEntry, summaryShape: String?, summaryWords: Int?, accepted: @escaping () -> Void) {
        guard projectorPath(of: entry) != nil else {
            notice = "Este modelo no tiene mmproj. No se pueden adjuntar fotos."
            return
        }
        var photos: [String] = []
        var bitmaps: [VisionBitmap] = []
        for image in images {
            guard let pixels = ImagePixels.rgb(from: image), let stored = storeJPEG(image) else { continue }
            photos.append(stored)
            bitmaps.append(pixels)
        }
        guard !bitmaps.isEmpty else {
            notice = "No pude leer las fotos."
            return
        }
        begin()
        let s = settings
        let clock = ClockLine.block(now: Date(), timeZone: .current)
        let spoken = AttachmentCompose.modelText(prompt: text, files: [], photoCount: bitmaps.count, formatLine: nil)
        Task {
            do {
                _ = try await loadEngine(entry)
                let count = try await LlamaEngine.shared.countImages(bitmaps, system: systemPrompt, summary: archive.active?.summary?.block,
                                                                     history: archive.active?.promptHistory ?? [], text: spoken, clock: clock,
                                                                     maxOutput: s.maxOutputTokens, thinking: s.thinking)
                if count.perImage.isEmpty {
                    notice = "No se pudieron contar los tokens de las fotos."
                    busy = false
                    return
                }
                if let block = AttachmentCompose.visionBlock(perImage: count.perImage, textTokens: count.textTokens, budget: count.budget) {
                    notice = block
                    busy = false
                    return
                }
                accepted()
                post(text: text, entry: entry, photos: photos, bitmaps: bitmaps, files: files, summaryShape: summaryShape, summaryWords: summaryWords,
                     reserveTokens: count.imageTokens, clock: clock)
            } catch {
                let e = error as? VesperError ?? VesperError("error", error.localizedDescription)
                if engineState == .loading { engineState = .failed(e.message); loadedInfo = nil }
                notice = e.message
                busy = false
            }
        }
    }
}
