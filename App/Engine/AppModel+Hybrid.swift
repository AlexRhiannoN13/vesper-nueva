import Foundation
import SwiftUI
import UIKit

/// Qué frena al elegido en Manual y dónde se arregla.
struct ManualProblem: Equatable {
    var text: String
    /// La ficha donde se arregla. Sin ella, en Proveedores o en Gastos.
    var provider: String? = nil
    var money = false
}

/// Contestar con un modelo de afuera. La app decide, arma lo que viaja, controla el gasto y muestra de dónde salió cada respuesta.
/// La charla es una sola: lo que contesta uno lo lee el próximo, sea del iPhone o no.
extension AppModel {
    /// Hay alguien que puede contestar: el modelo del iPhone o uno de afuera autorizado.
    var canAnswer: Bool { activeModel != nil || (hybrid.online && hybrid.mode != .local && hybridRunner != nil) }

    /// Si el de afuera no puede, contesta el del iPhone.
    var canFallHome: Bool { hybrid.fallbackLocal && activeModel != nil }

    /// El modelo elegido en Manual, con lo que se sabe de él.
    var pickedModel: (provider: ProviderConfig, model: ModelInfo)? {
        guard let ref = hybrid.picked, let provider = hybrid.provider(ref.provider) else { return nil }
        return (provider, info(ref.model, of: provider).priced(for: provider))
    }

    /// La lista guardada; si el modelo no está, lo que diga la tabla.
    func info(_ id: String, of provider: ProviderConfig) -> ModelInfo {
        let all = catalogs[provider.id] ?? []
        if let exact = all.first(where: { $0.id == id }) { return exact }
        // Lo escribió a mano, como se lee y no como lo llama la API.
        if let same = ModelNames.match(id, in: all.map(\.id)) ?? all.first(where: { $0.name.caseInsensitiveCompare(id) == .orderedSame })?.id, let model = all.first(where: { $0.id == same }) { return model }
        let real = ModelTable.known(id, kind: provider.kind) ?? id
        return ModelTable.complete(ModelInfo(id: real, name: real), kind: provider.kind)
    }

    /// Las fotos salen solo si quien contesta es de afuera, las puede mirar y tiene permiso. Con un modelo del iPhone que las mira, en Automático se quedan.
    var photosGoOut: Bool {
        guard hybrid.online, hybridRunner != nil else { return false }
        switch hybrid.mode {
        case .local: return false
        case .manual: return pickedModel.map { $0.provider.enabled && $0.provider.share.photos && $0.model.seesPhotos($0.provider.kind) } ?? false
        case .automatic, .hybrid:
            if let entry = activeModel, projectorPath(of: entry) != nil { return false }
            return options(hybrid).contains { provider, models in provider.share.photos && models.contains { $0.seesPhotos(provider.kind) } }
        }
    }

    /// Hace falta guardar el PDF tal cual: alguien tiene permiso para recibirlo.
    var keepsOriginals: Bool { hybrid.online && hybrid.providers.contains { $0.enabled && $0.share.files && $0.share.originals } }

    /// Las fotos y los PDF de un mensaje, listos para viajar.
    private func media(photos: [String], originals: [(file: String, name: String, pages: Int)], large: Bool) async -> [RemoteMedia] {
        let pictures = photos.prefix(10).compactMap { attachmentURL($0) }, papers = originals.compactMap { one in attachmentURL(one.file).map { ($0, one.name, one.pages) } }
        return await Task.detached(priority: .userInitiated) {
            pictures.compactMap { ImagePixels.packed($0, side: large ? 2400 : 1568) }
                + papers.compactMap { url, name, pages in (try? Data(contentsOf: url)).map { RemoteMedia(kind: .pdf, base64: $0.base64EncodedString(), name: name, ceiling: max(1, pages) * RemoteMedia.pageCeiling) } }
        }.value
    }

    /// Manual: por qué el elegido no va a contestar, dicho antes de mandar. `nil`: nada a la vista que lo frene.
    func refreshManual() {
        let now = manualTrouble()
        if now != manualProblem { manualProblem = now }
    }

    private func manualTrouble() -> ManualProblem? {
        let s = hybrid
        guard s.online, s.mode == .manual else { return nil }
        guard let runner = hybridRunner else { return ManualProblem(text: "El registro de gastos no abrió, y sin él no mando nada.") }
        guard let (provider, model) = pickedModel else { return ManualProblem(text: "Todavía no elegiste un modelo de afuera.") }
        guard provider.enabled else { return ManualProblem(text: "\(provider.name) está apagado.", provider: provider.id) }
        if provider.needsKey, !ProviderKeys.has(provider) { return ManualProblem(text: "Falta la clave de \(provider.name).", provider: provider.id) }
        let effort: Effort?
        switch ThinkingRule.choose(model, wanted: model.closest(to: provider.efforts[model.id] ?? s.effort), loose: provider.loose) {
        case .send(let level, _): effort = level
        case .refuse: return ManualProblem(text: "\(provider.name) no deja ponerle techo a lo que piensa \(model.name). Si lo querés igual, permitilo en su ficha.", provider: provider.id)
        }
        // Con una pregunta corta. Una larga puede costar más, y eso se ve recién al mandarla.
        switch SpendQuote.make(provider, model, prompt: RemotePrompt(system: "", turns: [PromptMessage(role: .user, content: "Hola")]), answer: s.maxAnswer, effort: effort, settings: s) {
        case .failure(let block): return ManualProblem(text: block.message, provider: provider.id)
        case .success(let quote):
            guard let block = runner.ledger.check(provider, ceiling: quote.ceiling, settings: s) else { return nil }
            // Lo que se arregla en la ficha lleva a la ficha; lo demás, a Gastos.
            return ManualProblem(text: block.message, provider: [.noFunds, .notEnough, .needsCap].contains(block.reason) ? provider.id : nil, money: true)
        }
    }

    /// Lo que queda en un proveedor según lo anotado. `nil`: no hay nada anotado.
    func fundsLeft(_ id: String) -> Money? {
        guard let slots = ledger?.slots(of: id), !slots.isEmpty else { return nil }
        return slots.reduce(.zero) { $0 + $1.left }
    }

    /// El saldo de hoy, en un solo dato. Si ya había uno, lo pone al día.
    func noteBalance(_ amount: Money, for id: String, fund fixed: String? = nil, label: String = "") {
        guard let ledger, amount > .zero else { return }
        let old = ledger.funds(id).first { fixed == nil ? $0.kind == .balance : $0.id == fixed }
        var fund = old ?? Fund(provider: id, amount: amount)
        if let fixed { fund.id = fixed }
        if old == nil { fund.label = label }
        fund.amount = amount
        fund.starts = Date()
        fund.confirmed = true
        do { try ledger.save(fund) } catch { notice = "No se pudo guardar el saldo." }
        hybridRunner?.wake(id)
        refreshSpend()
    }

    func setMode(_ mode: BrainMode) {
        guard !busy, BrainMode.offered.contains(mode), mode != hybrid.mode else { return }
        hybrid.mode = mode
        // Con uno de afuera elegido, el del iPhone no tiene por qué ocupar varios GB. Vuelve solo cuando haga falta.
        if mode == .manual, hybrid.online, engineState == .ready {
            stopIdle()
            let read = readScope
            Task {
                await keepRead(read)
                guard !busy, hybrid.mode == .manual else { return }
                await LlamaEngine.shared.unload()
                engineState = .off
                loadedInfo = nil
            }
        }
    }

    // MARK: Responder

    /// `true` si la respuesta ya quedó resuelta. `false`: sigue el modelo del iPhone.
    func answerOutside(_ job: ReplyJob, flag: CancelFlag) async -> Bool {
        let s = hybrid
        outsideTimedOut = false
        guard s.online, s.mode != .local, job.prefill == nil else { return false }
        var pictures: [String] = []
        func home(_ why: String, missed: String? = nil) -> Bool {
            if activeModel != nil, pictures.isEmpty || !job.images.isEmpty {
                archive.update(job.replyID) { $0.route = RouteStamp(mode: s.mode, outside: false, why: why, missed: missed) }
                return false
            }
            if !pictures.isEmpty { return closed(job, (missed ?? "No mandé las fotos: " + why + (why.hasSuffix(".") ? "" : ".")) + " Para que las mire el modelo del iPhone, pasá a Local y mandalas de nuevo.") }
            return closed(job, missed ?? "No hay quién conteste: \(why).")
        }
        let project = activeProject
        if let project, !project.outside { return home("el proyecto «\(project.name)» no tiene permiso para salir del iPhone") }
        guard let runner = hybridRunner else { return home("el registro de gastos no abrió, y sin él no mando nada") }
        guard job.images.isEmpty else { return home("las fotos las mira solo el modelo del iPhone") }
        guard let thread = archive.active, let reply = thread.messages.firstIndex(where: { $0.id == job.replyID }),
              let user = thread.messages[..<reply].last(where: { $0.role == .user }) else { return false }
        // «Retomar» una pregunta con fotos rearma el pedido sin ellas: también se queda.
        if let photos = user.photos, !photos.isEmpty {
            guard photosGoOut else { return home("las fotos las mira solo el modelo del iPhone") }
            pictures = photos
        }
        liveNote = "Viendo quién contesta…"

        // Un pedido claro a una herramienta se resuelve igual que siempre: la app pregunta y no sale nada.
        if let text = job.classify, smart.proposeTools, board.agendaEnabled, let clear = ToolRouter.direct(text, now: Date(), timeZone: .current) {
            propose(clear, job: job)
            return true
        }

        let typed = user.text, attached = (user.files ?? []).reduce(0) { $0 + $1.text.count } + (user.attachmentBody?.count ?? 0)
        let files = (user.files ?? []).count + (user.attachmentBody == nil ? 0 : 1)
        let gauge = TaskGauge.read(typed, attachedCharacters: attached)

        // Los recuerdos se buscan siempre en el iPhone. Que viajen o no depende de cada proveedor.
        var wide = MemoryEngine.Recall.none, cards = MemoryEngine.Recall.none
        if let question = job.question, memory.enabled {
            let visible = Set(thread.messages.dropFirst(thread.summarizedCount).map(\.id)), chats = smart.recallChats, memories = recall
            wide = await Patience.wait(6, { await memories.recall(question, visible: visible, allowChats: chats, room: 2400) }) ?? .none
            cards = wide.items.contains { $0.kind == MemoryChunk.Kind.chat.rawValue }
                ? await Patience.wait(6, { await memories.recall(question, visible: visible, allowChats: false, room: 2400) }) ?? .none : wide
        }
        if flag.isCancelled { return stopped(job) }

        var notes = job.notes
        if conversationOpen { notes.append(Farewell.instruction) }
        if let text = job.classify, ToolRouter.worthAsking(text) { notes.append(ActionClaim.instruction) }
        // Lo del proyecto: con y sin pedazos de archivos, según lo que cada proveedor pueda recibir.
        var studio: (whole: (text: String, item: RecalledItem)?, short: (text: String, item: RecalledItem)?) = (nil, nil)
        if let project, let question = job.question {
            studio.whole = await projectNote(project, question: question, room: 9000, leaves: true)
            studio.short = await projectNote(project, question: question, room: 9000, files: false, leaves: true)
        }
        let today = ClockLine.today(now: Date(), timeZone: .current)
        // Fotos y PDF se preparan una sola vez, y solo si alguno los puede recibir.
        let papers = (user.files ?? []).compactMap { file in file.original.map { (file: $0, name: file.name, pages: file.pages ?? 1) } }
        let choices = options(s)
        let wholeTravels = !papers.isEmpty && choices.contains { $0.0.share.files && $0.0.share.originals && $0.1.contains { [kind = $0.0.kind] in $0.readsPDF(kind) } }
        if !pictures.isEmpty || wholeTravels { liveNote = pictures.isEmpty ? "Preparando el PDF…" : "Preparando las fotos…" }
        let carried = pictures.isEmpty && !wholeTravels ? [] : await media(photos: pictures, originals: wholeTravels ? papers : [], large: s.preference == .quality)
        let shots = carried.filter { $0.kind == .jpeg }, sheets = carried.filter { $0.kind == .pdf }
        if shots.count != min(10, pictures.count) { return home("no pude leer las fotos guardadas") }
        liveNote = "Viendo quién contesta…"
        var packed: [String: Result<(RemotePrompt, SentReceipt, MemoryEngine.Recall), VesperError>] = [:]
        var brief: PhoneBrief?
        /// - Parameter whole: con los PDF enteros en lugar de su texto.
        func pack(_ provider: ProviderConfig, whole: Bool = false) -> Result<(RemotePrompt, SentReceipt, MemoryEngine.Recall), VesperError> {
            let slot = provider.id + (whole ? "|entero" : "")
            if let done = packed[slot] { return done }
            let found = provider.share.pastChats ? wide : cards, own = provider.share.files ? studio.whole : studio.short
            var source = RemoteContext.Source(history: RemoteContext.history(thread, through: user.id, files: provider.share.files, whole: whole ? Set(papers.map(\.file)) : []), today: today)
            source.media = shots + (whole ? sheets : [])
            source.steady = provider.kind == .anthropic
            if let brief, provider.share.summary {
                source.summary = brief.block
                source.brief = true
                source.summaryCovers = RemoteContext.turns(thread, through: user.id, files: provider.share.files).firstIndex { $0.id == brief.throughID }.map { $0 + 1 } ?? 0
            } else if thread.summary != nil {
                if RemoteContext.summaryMayTravel(thread, files: provider.share.files) { source.summary = thread.summary?.block } else { source.summaryBlocked = true }
            }
            source.customNote = settings.customNote
            source.clock = ClockLine.matters(for: typed) ? job.clock : nil
            source.notes = notes + [own?.text].compactMap { $0 }
            source.memory = found.note
            source.memories = found.items.count
            source.evidence = job.evidence
            source.files = files
            let made: Result<(RemotePrompt, SentReceipt, MemoryEngine.Recall), VesperError>
            do {
                let (prompt, sent) = try RemoteContext.build(source, share: provider.share, maxTokens: s.maxContext + (files > 0 ? attached / 3 : 0) + (own?.text.count ?? 0) / 3)
                var consulted = provider.share.memory ? found : .none
                if let own { consulted.items.insert(own.item, at: 0) }
                made = .success((prompt, sent, consulted))
            } catch { made = .failure(error as? VesperError ?? VesperError("error", "No pude armar el pedido.")) }
            packed[slot] = made
            return made
        }

        // Quiénes pueden, y qué le falta al que no.
        var refused: String?
        var calm = Set<String>()
        var ready: [String: HybridAttempt] = [:]
        var list: [RouteCandidate] = []
        func gather() {
            packed = [:]
            refused = nil
            ready = [:]
            list = []
            if s.mode == .manual, let picked = pickedModel, !picked.provider.enabled { refused = "\(picked.provider.name) está apagado en Proveedores." }
            for (provider, models) in choices {
                if provider.needsKey, !ProviderKeys.has(provider) { refused = refused ?? "Falta la clave de \(provider.name)."; continue }
                if s.mode != .manual, runner.isResting(provider.id) { refused = refused ?? "\(provider.name) está fallando; lo pruebo más tarde."; continue }
                if case .failure(let why) = pack(provider) { refused = refused ?? why.message; continue }
                let slot = runner.ledger.slots(of: provider.id).first { $0.left > .zero }
                for model in models {
                    if !shots.isEmpty, !model.seesPhotos(provider.kind) { refused = refused ?? "\(model.name) no mira fotos."; continue }
                    let effort: Effort?
                    // Si el proveedor no frena lo que piensa, el tope no se puede asegurar: se le pide que no piense, o no se manda.
                    switch ThinkingRule.choose(model, wanted: self.effort(model, of: provider.id, gauge: gauge, settings: s), loose: s.mode == .manual && provider.loose) {
                    case .send(let level, let lowered): effort = level; if lowered { calm.insert(provider.id + "|" + model.id) }
                    case .refuse:
                        refused = refused ?? "\(provider.name) no deja ponerle techo a lo que piensa \(model.name): podría costar más que tu tope. Si lo querés igual, permitilo en la ficha de \(provider.name)."
                        continue
                    }
                    // Con las páginas ya buscadas por la app no hace falta que vuelva a buscar. Las que no se pueden limitar, solo cuando la persona eligió el modelo.
                    let tools = NativeTool.active(provider, model.id).filter { (job.evidence == nil || $0.tool != .search) && ($0.capped || s.mode == .manual) }
                    // Primero con el PDF entero. Si así no entra en el tope, con su texto.
                    let whole = !sheets.isEmpty && provider.share.originals && model.readsPDF(provider.kind)
                    var made: (RemotePrompt, SentReceipt, MemoryEngine.Recall)?, offer: Result<SpendQuote, SpendBlock>?
                    for entire in whole ? [true, false] : [false] {
                        guard let one = try? pack(provider, whole: entire).get() else { continue }
                        made = one
                        offer = SpendQuote.make(provider, model, prompt: one.0, answer: job.answerCap ?? s.maxAnswer, effort: effort, settings: s, tools: tools)
                        if case .success(let quote)? = offer, runner.ledger.check(provider, ceiling: quote.ceiling, settings: s) == nil { break }
                    }
                    guard let made, let offer else { continue }
                    switch offer {
                    case .failure(let block): refused = refused ?? block.message
                    case .success(let quote):
                        if let block = runner.ledger.check(provider, ceiling: quote.ceiling, settings: s) { refused = refused ?? block.message; continue }
                        ready[provider.id + "|" + model.id] = HybridAttempt(provider: provider, model: model, prompt: made.0, sent: made.1, effort: effort, quote: quote, tools: quote.uses > 0 ? tools : [])
                        let speed = runner.ledger.speed(provider.id, model.id)
                        list.append(RouteCandidate(provider: provider, model: model, ceiling: quote.ceiling, expiresIn: slot?.days(from: Date()),
                                                   seconds: speed.map { Double($0.firstMs) / 1000 + 400 / max(1, $0.perSecond) }))
                    }
                }
            }
        }
        gather()
        var state = RouteState(hasLocal: activeModel != nil && pictures.isEmpty, connected: reach.connected || list.contains { $0.provider.isLocal }, needsMemory: !cards.items.isEmpty, hasFiles: files > 0)
        state.strained = Self.strained()
        state.tooLongForLocal = (typed.utf8.count + attached) / 3 > max(1000, settings.contextSize - settings.maxOutputTokens - 400)

        var attempts: [HybridAttempt] = []
        var why: String
        switch Router.choose(gauge, settings: s, state: state, candidates: list, refused: refused) {
        case .local(let reason): return home(reason)
        case .blocked(let reason): return closed(job, reason)
        case .remote(let chosen, let reason):
            attempts = chosen.compactMap { ready[$0.provider.id + "|" + $0.model.id] }
            why = reason
            // Híbrido: el iPhone resume lo anterior y viaja eso. Si no puede, se sigue como en Automático.
            if s.mode == .hybrid, chosen.contains(where: { $0.provider.share.summary && $0.provider.share.history > 0 }), let made = await phoneBrief(thread, before: user.id, state: state, flag: flag) {
                brief = made
                gather()
                attempts = chosen.compactMap { ready[$0.provider.id + "|" + $0.model.id] }
                guard !attempts.isEmpty else { return home(refused ?? "ningún proveedor autorizado disponible") }
            }
            if flag.isCancelled { return stopped(job) }
        }

        if let first = attempts.first, calm.contains(first.provider.id + "|" + first.model.id), s.mode == .manual { why += ", y sin pensar para no pasar tu tope" }
        if attempts.first?.model.price?.source == .assumed { why += ", con un precio supuesto alto porque no conozco el suyo" }

        if let first = attempts.first, first.quote.toolless { why += ", sin sus herramientas porque no entraban en tu tope por consulta" }

        outside = true
        defer { outside = false }
        // Si se sale de la app, iOS da unos segundos para terminar de escuchar. Después se corta y queda lo escrito.
        var token = UIBackgroundTaskIdentifier.invalid
        token = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.outsideTimedOut = true
            flag.cancel()
            self?.remoteTask?.cancel()
            UIApplication.shared.endBackgroundTask(token)
            token = .invalid
        }
        defer { if token != .invalid { UIApplication.shared.endBackgroundTask(token) } }

        let work = Task { () -> HybridRunner.Outcome in
            await runner.run(attempts, settings: s, thread: thread.id, message: job.replyID, key: { ProviderKeys.value(for: $0) }, cancelled: { flag.isCancelled },
                             onStart: { attempt in await MainActor.run { self.waiting(for: attempt, replyID: job.replyID) } },
                             onTool: { what in await MainActor.run { if self.streamingID == job.replyID { self.liveNote = what } } },
                             onText: { text in await MainActor.run { self.showOutside(text, id: job.replyID) } })
        }
        remoteTask = Task { await withTaskCancellationHandler { _ = await work.value } onCancel: { work.cancel() } }
        let outcome = await work.value
        refreshSpend()

        switch outcome {
        case .nobody(let text, let failures):
            for failure in failures { diag.record(DiagEvent(kind: .replyFailed, code: failure.code)) }
            if flag.isCancelled { return stopped(job) }
            if s.fallbackLocal, activeModel != nil, pictures.isEmpty {
                liveNote = nil
                streamingText = ""
                return home("el de afuera no contestó", missed: text)
            }
            return closed(job, text)
        case .reply(let reply):
            finishOutside(job, reply: reply, why: why, mode: s.mode, recalled: (try? pack(hybrid.provider(reply.provider) ?? attempts[0].provider).get())?.2 ?? .none)
            return true
        }
    }

    /// Resume en el iPhone lo que no hace falta mandar textual. `nil`: no conviene o no se pudo.
    private func phoneBrief(_ thread: ChatThread, before userID: String, state: RouteState, flag: CancelFlag) async -> PhoneBrief? {
        // Sin el texto de los archivos: el resumen lo puede leer un proveedor que no tiene permiso para recibirlos.
        let before = Array(RemoteContext.turns(thread, through: userID, files: false).dropLast())
        switch BriefPlan.next(before, saved: briefs[thread.id]) {
        case .none: return nil
        case .use(let saved): return saved
        case .make(let count):
            guard let entry = activeModel, !state.strained, appActive else { return nil }
            liveNote = "El iPhone resume la charla antes de mandar…"
            defer { liveNote = nil }
            do { _ = try await loadEngine(entry) } catch {
                // Sin lugar para el modelo del iPhone: se sigue como en Automático y no queda «cargando».
                engineState = .off
                loadedInfo = nil
                return nil
            }
            guard !flag.isCancelled else { return nil }
            var base = ChatPrompt(system: systemPrompt, summary: RemoteContext.summaryMayTravel(thread, files: false) ? thread.summary?.block : nil, history: before[..<count].map(\.turn))
            guard let size = await LlamaEngine.shared.measure(base, maxOutput: 320, thinking: settings.thinking), size.each.count == count else { return nil }
            let first = BriefPlan.window(tokens: size.each, roles: base.history.map(\.role), room: size.budget - size.fixed - 300)
            guard first < count else { return nil }
            base.history = Array(base.history[first...])
            guard let raw = try? await LlamaEngine.shared.auxiliary(base: base, instructions: BriefPrompt.request(maxWords: 150), input: "Escribí el resumen.",
                                                                    grammar: nil, maxTokens: 320, thinking: settings.thinking, cancel: flag),
                  let made = BriefCleaner.brief(raw, throughID: before[count - 1].id) else { return nil }
            briefs[thread.id] = made
            diag.record(DiagEvent(kind: .reply, code: "resumen_para_afuera", model: entry.name, promptTokens: count))
            return made
        }
    }

    /// A quién se le puede preguntar en este modo, y con qué modelos.
    private func options(_ s: HybridSettings) -> [(ProviderConfig, [ModelInfo])] {
        if s.mode == .manual {
            guard let picked = pickedModel, picked.provider.enabled else { return [] }
            return [(picked.provider, [picked.model])]
        }
        return s.providers.filter { $0.enabled && $0.automatic }.map { provider in
            if !provider.favorites.isEmpty { return (provider, provider.favorites.map { info($0, of: provider) }) }
            // Con un catálogo enorme hace falta que la persona diga cuáles.
            let all = catalogs[provider.id] ?? []
            return (provider, all.count <= 60 ? all.filter { $0.price != nil || !provider.billing.chargesMoney } : [])
        }
    }

    private func effort(_ model: ModelInfo, of provider: String, gauge: TaskGauge, settings s: HybridSettings) -> Effort? {
        if s.mode == .manual { return model.closest(to: s.provider(provider)?.efforts[model.id] ?? s.effort) }
        guard gauge.level == .hard else { return model.least }
        let deep: [Effort] = [.medium, .high, .xhigh, .max]
        return model.closest(to: s.preference == .saving ? .low : deep.contains(s.effort) ? s.effort : s.preference == .quality ? .medium : .low)
    }

    static func strained() -> Bool {
        let plan = idlePlan()
        return !plan.settle
    }

    private func stopped(_ job: ReplyJob) -> Bool {
        guard outsideTimedOut else { return closed(job, "Detuviste la respuesta antes de que VESPER escribiera algo.") }
        markInterrupted(job.replyID, text: "", reason: "segundo_plano")
        endReply()
        return true
    }

    /// Nadie contestó. Si era una búsqueda, al menos queda lo que encontró la app.
    private func closed(_ job: ReplyJob, _ text: String) -> Bool {
        let search = pendingSearch.flatMap { $0.replyID == job.replyID ? $0 : nil }
        archive.update(job.replyID) {
            $0.role = search == nil ? .notice : .assistant
            $0.text = search?.spoken ?? text
            $0.interruption = nil
            $0.modelName = nil
        }
        if search != nil { notice = text }
        endReply()
        return true
    }

    private func waiting(for attempt: HybridAttempt, replyID: String) {
        guard streamingID == replyID else { return }
        liveNote = "Esperando a \(attempt.model.name)…"
        archive.update(replyID) { $0.modelName = attempt.model.name }
    }

    private func showOutside(_ text: String, id: String) {
        guard streamingID == id, !text.isEmpty else { return }
        liveNote = nil
        streamingText = text
        if readsAloud { speech.stream(id: id, visible: text, voiceID: voice.readVoiceID, rate: voice.rate) }
        guard Date().timeIntervalSince(lastPartialSave) > 1.5 else { return }
        lastPartialSave = Date()
        archive.update(id) { $0.text = text; $0.interruption = Interruption(reason: "app_cerrada", duringThought: false) }
        saveChats()
    }

    private func finishOutside(_ job: ReplyJob, reply: HybridReply, why: String, mode: BrainMode, recalled: MemoryEngine.Recall) {
        archive.update(job.replyID) {
            $0.modelName = reply.modelName
            $0.recalled = recalled.items.isEmpty ? nil : recalled.items
            if !reply.sources.isEmpty { $0.sources = ($0.sources ?? []) + reply.sources.map { SearchSource(title: $0.title, url: $0.url) } }
            $0.route = RouteStamp(mode: mode, outside: true, provider: reply.providerName, model: reply.modelName, why: why, cost: reply.cost, costNote: reply.state.title, sent: reply.sent,
                                  missed: reply.missed.isEmpty ? nil : reply.missed.joined(separator: " "))
        }
        if let failure = reply.failure { diag.record(DiagEvent(kind: .replyFailed, code: failure.code, model: reply.modelName)) }
        streamingText = reply.text
        let finish: String
        switch reply.end {
        case .stop, .refusal: finish = "stop"
        case .length: finish = "length"
        case .cancelled: finish = outsideTimedOut ? "background" : "cancelled"
        case .cut: finish = "cut"
        }
        finishReply(job, outcome: GenerationOutcome(raw: reply.text, promptTokens: reply.use.totalInput, reusedTokens: reply.use.cached, generatedTokens: reply.use.output,
                                                    tokensPerSecond: reply.tokensPerSecond, finish: finish, droppedMessages: 0, elapsedMs: reply.totalMs,
                                                    thinking: reply.use.reasoning > 0, thinkingTokens: reply.use.reasoning, firstVisibleMs: reply.firstMs), contextSize: 0)
        if let failure = reply.failure { notice = failure.message }
    }

    // MARK: Proveedores

    /// Al abrir el selector: trae las listas que faltan o que tienen más de un día. No gasta tokens.
    func readCatalogs() {
        guard hybrid.online, reach.connected else { return }
        for provider in hybrid.providers where provider.enabled && (ProviderKeys.has(provider) || !provider.needsKey) {
            if let at = catalogDates[provider.id], Date().timeIntervalSince(at) < 86_400 { continue }
            verify(provider.id)
        }
    }

    /// Comprueba la clave pidiendo la lista de modelos. No gasta tokens.
    func verify(_ id: String) {
        guard let provider = hybrid.provider(id), !checking.contains(id) else { return }
        guard hybrid.online else { providerNotes[id] = "Primero prendé «Usar modelos de afuera»."; return }
        let key = ProviderKeys.value(for: provider)
        guard key != nil || !provider.needsKey else { providerNotes[id] = "Falta la clave."; return }
        checking.insert(id)
        providerNotes[id] = nil
        Task {
            defer { checking.remove(id); refreshManual() }
            do {
                let client = ProviderClient(), auth = key.map { ProviderWire.auth(provider.kind, key: $0) } ?? [:]
                var models: [ModelInfo] = [], next: String?
                for _ in 0..<10 {
                    let page = try ModelList.parse(provider.kind, try await client.fetch(ProviderWire.listCall(provider, next: next), auth: auth, name: provider.name, kind: provider.kind))
                    models += page.models
                    next = page.next
                    if next == nil { break }
                }
                // Precios y límites que se publican aparte, sin la clave. Si no se puede, queda la tabla.
                if let call = ProviderWire.publicListCall(provider), let data = try? await client.fetch(call, auth: [:], name: provider.name, kind: provider.kind),
                   let open = try? ModelList.parse(provider.kind, data).models {
                    models = models.map { mine in open.first { $0.id == mine.id } ?? mine }
                }
                catalogs[id] = models
                ledger?.remember("modelos|\(id)", models)
                catalogDates[id] = Date()
                if let call = ProviderWire.keyCall(provider), let data = try? await client.fetch(call, auth: auth, name: provider.name, kind: provider.kind), let limit = KeyLimit.parse(data) {
                    ledger?.remember("limite|\(id)", limit)
                    keyLimits[id] = limit
                    // Lo único que se puede leer solo. Se usa como saldo mientras no haya otro anotado a mano.
                    if provider.billing == .prepaid, let left = limit.remaining, left > .zero, let ledger, ledger.funds(id).allSatisfy({ $0.id == "clave-" + id }) {
                        noteBalance(left, for: id, fund: "clave-" + id, label: "Lo que le queda a la clave")
                    }
                }
                hybridRunner?.wake(id)
                let unknown = models.filter { $0.price == nil && provider.prices[$0.id] == nil }.count
                providerNotes[id] = "Clave aceptada. \(models.count == 1 ? "1 modelo" : "\(models.count) modelos")" + (provider.billing.chargesMoney && unknown > 0 ? ". De \(unknown == 1 ? "1" : "\(unknown)") no se publica el precio: ahí cuento uno alto hasta que lo escribas." : ".")
            } catch {
                providerNotes[id] = (error as? ProviderFailure)?.hiding(key).message ?? (error as? VesperError)?.message ?? "No pude hablar con \(provider.name)."
            }
        }
    }

    /// Le pregunta a Anthropic cuánto mide un «Hola». Prueba la clave y el modelo sin gastar: contar no se cobra.
    func testFree(_ id: String, model: ModelInfo) {
        guard let provider = hybrid.provider(id), provider.kind == .anthropic, !checking.contains(id) else { return }
        guard hybrid.online else { providerNotes[id] = "Primero prendé «Usar modelos de afuera»."; return }
        guard let key = ProviderKeys.value(for: provider) else { providerNotes[id] = "Falta la clave."; return }
        checking.insert(id)
        providerNotes[id] = nil
        Task {
            defer { checking.remove(id) }
            do {
                let call = try ProviderWire.countCall(provider, model: model, prompt: RemotePrompt(system: Persona.remoteSystem, turns: [PromptMessage(role: .user, content: "Hola")]))
                let data = try await ProviderClient().fetch(call, auth: ProviderWire.auth(provider.kind, key: key), name: provider.name, kind: provider.kind)
                providerNotes[id] = ProviderWire.counted(data).map { "\(model.name) contesta con tu clave. No gasté nada: solo contó \($0) tokens. Esto no comprueba que haya crédito." } ?? "\(provider.name) contestó algo que no entiendo."
            } catch { providerNotes[id] = (error as? ProviderFailure)?.hiding(key).message ?? (error as? VesperError)?.message ?? "No pude hablar con \(provider.name)." }
        }
    }

    /// Lo deja contestando: en Manual, con ese modelo.
    func use(_ model: String, of provider: String) {
        hybrid.picked = ModelRef(provider: provider, model: model)
        setMode(.manual)
        refreshManual()
    }

    func saveKey(_ value: String, for id: String) -> Bool {
        guard let provider = hybrid.provider(id) else { return false }
        let first = !ProviderKeys.has(provider)
        guard ProviderKeys.save(value, for: provider) else { return false }
        // Cargar la clave es pedir usarlo. Que VESPER lo elija sola sigue apagado.
        if first, let i = hybrid.providers.firstIndex(where: { $0.id == id }) { hybrid.providers[i].enabled = true }
        hybridRunner?.wake(id)
        providerNotes[id] = "Clave guardada en el Llavero." + (hybrid.online ? "" : " Cuando prendas «Usar modelos de afuera», tocá «Verificar» para leer sus modelos.")
        if hybrid.online { verify(id) }
        refreshManual()
        return true
    }

    func removeProvider(_ id: String) {
        guard !busy, let provider = hybrid.provider(id) else { return }
        ProviderKeys.clear(provider)
        ledger?.forget("modelos|\(id)")
        ledger?.forget("limite|\(id)")
        keyLimits[id] = nil
        catalogs[id] = nil
        catalogDates[id] = nil
        providerNotes[id] = nil
        hybrid.remove(id)
        refreshManual()
    }

    /// Las listas guardadas, para elegir modelo sin conexión.
    func loadCatalogs() {
        for provider in hybrid.providers {
            if let saved = ledger?.recall("limite|\(provider.id)", as: KeyLimit.self) { keyLimits[provider.id] = saved.value }
            guard let saved = ledger?.recall("modelos|\(provider.id)", as: [ModelInfo].self) else { continue }
            catalogs[provider.id] = saved.value.map { ModelTable.complete($0, kind: provider.kind) }
            catalogDates[provider.id] = saved.at
        }
    }

    // MARK: Gasto a la vista

    func refreshSpend() {
        refreshManual()
        guard let ledger else { return }
        spentToday = ledger.today().cost
        spentMonth = ledger.month().cost
        let now = ledger.alerts(hybrid)
        // Un aviso se dice una vez, no en cada respuesta.
        if let fresh = now.first(where: { !spendAlerts.contains($0) && $0.contains("tope") }), !spendAlerts.isEmpty || outside { notice = fresh }
        spendAlerts = now
    }
}
