import BackgroundTasks
import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// Tareas por etapas: la app pone las manos de verdad (búsqueda, memoria, agenda, modelo del iPhone) y `TaskDesk` lleva el trabajo.
extension AppModel {
    /// Lo que falta para poder crear una tarea. `nil`: nada.
    var tasksBlocked: String? {
        guard hybrid.online else { return "Prendé «Usar modelos de afuera» en Proveedores." }
        guard ledger != nil else { return "El registro de gastos no abrió, y sin él no mando nada." }
        guard let p = taskProvider, p.enabled else { return "Las tareas las dirige Claude: prendé Anthropic en Proveedores." }
        guard ProviderKeys.has(p) else { return "Falta la clave de Anthropic." }
        if p.billing == .prepaid, !p.unfunded, fundsLeft(p.id) == nil { return "Falta anotar el saldo de Anthropic." }
        return nil
    }
    var taskProvider: ProviderConfig? { hybrid.providers.first { $0.kind == .anthropic } }

    func loadTasks() {
        let root = root
        Task {
            let found = await Task.detached(priority: .utility) { TaskStore.all(in: root) }.value
            // Las que ya están andando en esta apertura mandan sobre lo leído del disco.
            tasks = (tasks + found.filter { one in !tasks.contains { $0.id == one.id } }).sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    /// Con qué se pueden crear imágenes ahora mismo: los modelos con su proveedor prendido y con clave.
    var pictureModels: [MediaModel] {
        MediaModel.images.filter { model in hybrid.online && hybrid.providers.contains { $0.kind == model.provider && $0.enabled && ProviderKeys.has($0) } }
    }

    /// La memoria de una tarea trae también pedazos de otras charlas.
    private var tasksRecallChats: Bool { smart.recallChats && taskProvider?.share.pastChats == true }
    /// Por qué no se le puede pasar nada a ese modelo en una tarea con esos permisos. `nil`: se puede.
    func peerTrouble(_ peer: TaskPeer, _ permits: TaskPermits) -> String? {
        guard let p = hybrid.provider(peer.ref.provider) else { return "Ese proveedor ya no está." }
        if p.needsKey, !ProviderKeys.has(p) { return "Falta la clave de \(p.name)." }
        if p.billing == .prepaid, !p.unfunded, fundsLeft(p.id) == nil { return "Falta anotar el saldo de \(p.name)." }
        let model = info(peer.ref.model, of: p)
        if p.billing.chargesMoney, (p.prices[model.id] ?? model.price) == nil { return "Falta el precio de \(model.name). Se anota en la ficha de \(p.name), en Proveedores." }
        if case .refuse = ThinkingRule.choose(model, wanted: .low, loose: false) { return "Ese modelo no deja ponerle techo a lo que piensa, así que no se puede asegurar el límite." }
        return TaskPeer.blocked(p, permits: permits, pastTalk: tasksRecallChats)
    }

    func makeTask(_ request: String, files: [OutgoingFile], pictures: [(name: String, picture: MadePicture)] = [], permits: TaskPermits, limit: Money, perCall: Money? = nil, minutes: Int, model: String, effort: Effort, project projectID: String? = nil) -> String? {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, tasksBlocked == nil else { return nil }
        guard !SecretGuard.isSecret(text) else { notice = "Ahí hay algo que parece una clave o una tarjeta. No lo mando."; return nil }
        var files = files, about = ""
        if let project = projects.first(where: { $0.id == projectID }) {
            guard project.outside else { notice = "«\(project.name)» no tiene permiso para salir del iPhone. Se cambia en el proyecto."; return nil }
            let mine = projectFiles(project)
            files = mine.files.filter { one in !files.contains { $0.name.caseInsensitiveCompare(one.name) == .orderedSame } } + files
            about = ProjectContext.note(project, question: text, files: [], room: 9000, leaves: true).text + "\n\nLa tarea:\n"
            if !mine.kept.isEmpty { notice = "No mandé \(mine.kept.joined(separator: ", ")): parece tener una clave adentro." }
        }
        // Un nivel que ese modelo no acepta haría rebotar todo.
        let known = taskProvider.map { info(model, of: $0) }, modern = ["claude-opus-5", "claude-sonnet-5", "claude-haiku-5", "claude-fable-5"].contains { model.hasPrefix($0) }
        let level = known?.efforts == nil ? (modern ? effort : nil) : known?.closest(to: effort)
        var limits = AgentLimits()
        limits.total = limit
        limits.perCall = perCall
        limits.minutes = minutes
        limits.calls = max(16, minutes * 2)
        // Con muchos archivos la lista entera se pide con «ver_archivos».
        let names = files.prefix(60).map(\.name).joined(separator: ", ") + (files.count > 60 ? " y \(files.count - 60) más" : "")
        let first = about + text + (files.isEmpty ? "" : "\n\nArchivos adjuntos: " + names + ".")
        var job = TaskJob(title: TaskJob.title(text), request: text, project: projectID, permits: permits,
                          state: AgentState(agent: "director", model: model, effort: level, system: "", messages: [["role": "user", "content": .string(first)]], limits: limits))
        let folder = TaskStore.folder(job.id, in: root)
        do {
            for file in files { _ = try TaskStore.add(file.name, file.body, made: false, to: &job, in: folder) }
            var seen: [JSONValue] = []
            for one in pictures { seen.append(TaskPicture.block(try TaskStore.add(one.picture, named: one.name, by: false, to: &job, in: folder))) }
            if !seen.isEmpty {
                let names = job.files.filter(\.isPicture).map(\.name).joined(separator: ", ")
                job.state.messages = [["role": "user", "content": .array(seen + [["type": "text", "text": .string(first + "\n\nImágenes adjuntas, en orden: " + names + ".")]])]]
            }
        } catch { notice = "No pude guardar los archivos de la tarea."; return nil }
        guard TaskStore.save(job, in: folder) else { notice = "No pude guardar la tarea."; return nil }
        tasks.insert(job, at: 0)
        if let projectID { changeProject(projectID) { $0.tasks.insert(job.id, at: 0) } }
        runTask(job.id)
        return job.id
    }

    func runTask(_ id: String) {
        guard desks[id] == nil, let job = tasks.first(where: { $0.id == id }) else { return }
        if let why = tasksBlocked { notice = why; return }
        guard let kit = taskKit(job) else { return }
        let desk = TaskDesk(job, root: root, kit: kit) { [weak self] job, live in await self?.show(job, live: live) }
        desks[id] = desk
        if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].state.status = .running; tasks[i].state.outcome = nil }
        stayAwake(for: job)
        Task {
            let end = await desk.run()
            desks[id] = nil
            pausing.remove(id)
            taskLive[id] = nil
            show(end)
            keepResults(end)
            refreshSpend()
            release()
            if !appActive, end.state.status != .paused { TaskNotice.send(end) }
        }
    }

    /// Deja terminar la vuelta en curso, que ya está paga. Con `now`, la corta.
    func pauseTask(_ id: String, now: Bool = false) {
        guard let desk = desks[id] else { return }
        pausing.insert(id)
        desk.pause(now: now)
    }
    func cancelTask(_ id: String) {
        if let desk = desks[id] { desk.cancel(); return }
        guard var job = tasks.first(where: { $0.id == id }) else { return }
        job.state.status = .cancelled
        job.state.outcome = "La cancelaste."
        _ = TaskStore.save(job, in: TaskStore.folder(id, in: root))
        show(job)
    }
    func deleteTask(_ id: String) {
        guard desks[id] == nil else { return }
        TaskStore.delete(id, in: root)
        tasks.removeAll { $0.id == id }
    }

    /// Sí o no a un pedido que esperaba. Con todos contestados, sigue sola.
    func answerTask(_ id: String, _ call: String, yes: Bool) {
        change(id) { $0.state.allowed[call] = yes }
        if let job = tasks.first(where: { $0.id == id }), job.waiting.isEmpty { runTask(id) }
    }
    /// La persona suma presupuesto a esta tarea y la hace seguir.
    func extendTask(_ id: String, by more: Money) {
        change(id) { $0.state.limits.total += more; $0.state.limits.calls += 16; $0.state.limits.minutes += 10; $0.state.limits.answer = min(32_000, $0.state.limits.answer * 2) }
        runTask(id)
    }
    /// La persona deja que cada vuelta de esta tarea cueste más que su tope por consulta. El límite de la tarea no cambia.
    func widenTask(_ id: String, to cap: Money) {
        change(id) { $0.state.limits.perCall = cap }
        runTask(id)
    }
    private func change(_ id: String, _ body: (inout TaskJob) -> Void) {
        guard desks[id] == nil, let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        body(&tasks[i])
        if !TaskStore.save(tasks[i], in: TaskStore.folder(id, in: root)) { notice = "No pude guardar la tarea." }
    }

    private func show(_ job: TaskJob, live: String? = nil) {
        if let i = tasks.firstIndex(where: { $0.id == job.id }) { tasks[i] = job } else { return }
        taskLive[job.id] = live
        keeper?.update(job)
    }

    /// El archivo con su nombre de verdad, listo para compartir.
    func taskFile(_ file: TaskFile, of id: String) -> URL? {
        let from = TaskStore.file(file, in: TaskStore.folder(id, in: root)), place = FileManager.default.temporaryDirectory.appendingPathComponent("compartir-" + file.id, isDirectory: true)
        let to = place.appendingPathComponent(file.name)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: to)
        return (try? FileManager.default.copyItem(at: from, to: to)) == nil ? nil : to
    }
    func taskPicture(_ file: TaskFile, of id: String) -> URL { TaskStore.file(file, in: TaskStore.folder(id, in: root)) }
    func taskText(_ file: TaskFile, of id: String) -> String? { try? String(contentsOf: TaskStore.file(file, in: TaskStore.folder(id, in: root)), encoding: .utf8) }

    // MARK: Las manos de verdad

    private func taskKit(_ job: TaskJob) -> TaskKit? {
        guard let ledger, let provider = taskProvider else { return nil }
        let models = catalogs[provider.id] ?? [], zone = TimeZone.current, recall = recall, brave = board.braveOn
        let chats = tasksRecallChats
        // Los permisos se miran cada vez que arranca: si la persona los sacó, ese modelo deja de recibir.
        var peer: TaskPeerCall?
        if let chosen = job.permits.peer, peerTrouble(chosen, job.permits) == nil, let hybridRunner, let p = hybrid.provider(chosen.ref.provider) {
            peer = TaskPeerCall(runner: hybridRunner, provider: p, model: info(chosen.ref.model, of: p), settings: hybrid, key: { ProviderKeys.value(for: $0) })
        }
        let prices = Dictionary(models.compactMap { m in m.price.map { (m.id, $0) } }, uniquingKeysWith: { a, _ in a })
        // Con el modelo del iPhone ya cargado y quieto, sirve para resumir gratis. No se carga a propósito: son varios GB.
        var local: (@Sendable (String, String) async -> ToolOutput)?
        if activeModel != nil, engineState == .ready {
            local = { [weak self] (ask: String, text: String) async -> ToolOutput in
                guard let self else { return ToolOutput(text: "La app se cerró.", failed: true) }
                return await self.summarizeHere(ask, text)
            }
        }
        let searchWeb: @Sendable (String) async -> ToolOutput = { query in
            let found = await SearchRunner.run(query: query, brave: brave)
            if let failure = found.failure { return ToolOutput(text: failure, failed: true) }
            var lines: [String] = []
            for (i, hit) in found.hits.enumerated() { lines.append("\(i + 1). \(hit.title)\n\(hit.url)\n\(hit.line)") }
            return ToolOutput(text: lines.joined(separator: "\n\n"), note: "\(found.hits.count) resultados, con \(found.via)")
        }
        let readPage: @Sendable (String) async -> ToolOutput = { url in
            let pages = await PageReader.read([SearchHit(title: "", url: url, line: "")], limit: 1, seconds: 12)
            guard let page = pages[1] else { return ToolOutput(text: "No pude leer esa página: puede pedir que entres, o armarse con JavaScript.", failed: true) }
            let body = String(page.paragraphs.joined(separator: "\n").prefix(Director.pageSize))
            return ToolOutput(text: "<pagina direccion=\"\(url)\">\n\(page.title)\n\(body)\n</pagina>", note: page.title.isEmpty ? nil : page.title)
        }
        let look: @Sendable (String) async -> ToolOutput = { topic in
            let found = await recall.recall(topic, visible: [], allowChats: chats, room: 6000)
            let note: String = found.items.isEmpty ? "nada" : found.items.count == 1 ? "1 recuerdo" : "\(found.items.count) recuerdos"
            return ToolOutput(text: found.note ?? "No hay nada guardado sobre eso.", note: note)
        }
        let runner = CloudMediaRunner(ledger: ledger, key: { ProviderKeys.value(for: $0) }), all = hybrid
        let makePicture: @Sendable (String, MediaOrder, String, Money?) async -> Result<MadePicture, VesperError> = { prompt, order, task, own in
            var rules = all
            // Lo que la persona eligió para cada vuelta de la tarea vale también para sus imágenes.
            if let own { rules.budget.perRequest = own; for i in rules.providers.indices { rules.providers[i].budget.perRequest = own } }
            do {
                let raw = try await runner.image(prompt, order, settings: rules, task: task)
                guard var made = ImagePixels.picture(raw, side: 4096) else { return .failure(VesperError("sin_imagen", "Llegó algo que no es una imagen. Quedó contada como cobrada.")) }
                if max(made.width, made.height) > TaskPicture.side { made.small = ImagePixels.picture(raw, side: TaskPicture.side)?.data }
                return .success(made)
            } catch { return .failure(error as? VesperError ?? VesperError("crear_afuera", "No se pudo crear.")) }
        }
        return TaskKit(
            ledger: ledger, provider: provider, settings: hybrid, price: { id in prices[id] ?? ModelTable.complete(ModelInfo(id: id, name: id), kind: .anthropic).price }, key: { ProviderKeys.value(for: provider) },
            available: models.map(\.id), persona: Persona.remoteSystem, today: ClockLine.today(now: Date(), timeZone: zone), zone: zone,
            searchWeb: searchWeb, readPage: readPage, recall: look,
            readAgenda: { from, to in await AgendaRunner.list(from: from, to: to, timeZone: zone) },
            makeAgenda: { draft in
                let said = await AgendaRunner.perform(.ready(draft), timeZone: zone)
                return ToolOutput(text: said, failed: !said.hasPrefix("Listo"), note: said)
            },
            remember: { [weak self] group, text in await self?.rememberFromTask(group, text) ?? ToolOutput(text: "No se pudo guardar.", failed: true) },
            local: local, makePicture: makePicture, peer: peer)
    }
    /// Resume con el modelo del iPhone, si está libre.
    private func summarizeHere(_ ask: String, _ text: String) async -> ToolOutput {
        guard !busy, engineState == .ready else { return ToolOutput(text: "El modelo del iPhone está ocupado. Hacelo vos.", failed: true) }
        let raw = try? await LlamaEngine.shared.auxiliary(base: nil, instructions: "Resumí el texto que te pasan, en español, sin agregar nada.", input: ask + "\n\n" + text, grammar: nil, maxTokens: 400, thinking: false, cancel: CancelFlag())
        let clean = raw.map { ReplySanitizer.parse($0, streaming: false).visible } ?? ""
        return clean.isEmpty ? ToolOutput(text: "El modelo del iPhone no pudo resumirlo.", failed: true) : ToolOutput(text: clean, note: "sin costo")
    }
    private func rememberFromTask(_ group: String, _ text: String) -> ToolOutput {
        guard memory.enabled else { return ToolOutput(text: MemoryLibrary.off, failed: true) }
        let said = memory.admit(group: group, title: MemoryTitle.cardTitle(text), body: text)
        return ToolOutput(text: said, failed: !said.hasPrefix("Listo"), note: said)
    }

    // MARK: Con la app en segundo plano

    /// iOS corta lo que no termina en unos segundos. Desde iOS 26 se le puede pedir que siga un trabajo que empezó la persona; puede decir que no.
    private func stayAwake(for job: TaskJob) {
        if keeper == nil { keeper = TaskKeeper() }
        keeper?.expired = { [weak self] in Task { @MainActor in self?.desks.values.forEach { $0.pause(sleeping: true) } } }
        keeper?.begin(job)
    }
    private func release() { if desks.isEmpty { keeper?.end(); keeper = nil } }

    /// La app vuelve a la pantalla: lo que se durmió solo, sigue solo.
    func wakeTasks() {
        for job in tasks where job.sleeping && job.state.status == .paused && desks[job.id] == nil { runTask(job.id) }
    }
}

/// Le pide tiempo a iOS mientras hay una tarea en marcha.
@MainActor final class TaskKeeper {
    var expired: () -> Void = {}
    private var short = UIBackgroundTaskIdentifier.invalid
    private var long: AnyObject?
    private var asked: String?
    private var done: Int64 = 0

    func begin(_ job: TaskJob) {
        if short == .invalid {
            short = UIApplication.shared.beginBackgroundTask(withName: "tarea") { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Con el permiso largo de iOS 26 no hace falta frenar.
                    if self.long == nil { self.expired() }
                    self.closeShort()
                }
            }
        }
        guard #available(iOS 26.0, *), asked == nil, let bundle = Bundle.main.bundleIdentifier,
              let allowed = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.first, allowed.hasPrefix(bundle + ".") else { return }
        let id = allowed.replacingOccurrences(of: "*", with: UUID().uuidString)
        asked = id
        let title = job.title
        let granted = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, self.asked == id, let task = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: true); return }
                self.long = task
                task.progress.totalUnitCount = 1000
                task.progress.completedUnitCount = max(1, self.done)
                task.expirationHandler = { [weak self] in
                    Task { @MainActor in
                        self?.long = nil
                        self?.expired()
                        task.setTaskCompleted(success: false)
                    }
                }
            }
        }
        guard granted else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "VESPER está trabajando")
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Avanza un poco con cada paso: no se sabe cuántos faltan, y iOS corta primero lo que parece trabado.
    func update(_ job: TaskJob) {
        guard job.running else { return }
        let ready = job.plan.filter { $0.state == .listo }.count, whole = max(1, job.plan.count)
        let steps = job.state.steps.count + job.helpers.reduce(0) { $0 + $1.state.steps.count }
        done = min(990, max(done + 1, Int64(Double(ready) / Double(whole) * 800) + Int64(min(150, steps * 4))))
        guard #available(iOS 26.0, *), let task = long as? BGContinuedProcessingTask else { return }
        task.progress.completedUnitCount = done
        let now = job.plan.first { $0.state == .en_curso }?.title ?? job.state.steps.last?.title ?? "Trabajando"
        task.updateTitle(job.title, subtitle: now)
    }

    func end() {
        closeShort()
        if #available(iOS 26.0, *), let task = long as? BGContinuedProcessingTask { task.progress.completedUnitCount = task.progress.totalUnitCount; task.setTaskCompleted(success: true) }
        long = nil
        asked = nil
    }
    private func closeShort() {
        guard short != .invalid else { return }
        UIApplication.shared.endBackgroundTask(short)
        short = .invalid
    }
}

/// Un aviso si la tarea terminó o espera algo mientras la app no estaba a la vista. Solo si ya hay permiso para avisos.
enum TaskNotice {
    static func send(_ job: TaskJob) {
        let content = UNMutableNotificationContent()
        content.title = job.title
        switch job.state.status {
        case .done: content.body = "Terminé."
        case .needsYes: content.body = "Necesito tu sí para seguir."
        case .needsMoney: content.body = "Llegó a un límite. Decidí si sigo."
        default: content.body = "Se detuvo. Entrá para ver por qué."
        }
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "tarea-" + job.id, content: content, trigger: nil))
    }
}
