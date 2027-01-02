import Foundation

/// Todo lo que una tarea necesita de afuera: con qué se paga, a quién se le habla y las manos de verdad.
struct TaskKit: Sendable {
    var ledger: SpendLedger
    var provider: ProviderConfig
    var settings: HybridSettings
    var price: @Sendable (String) -> Price?
    var key: @Sendable () -> String?
    /// Los modelos que la clave puede usar.
    var available: [String]
    var persona: String
    var today: String
    var zone: TimeZone
    /// Búsqueda del proveedor, si está prendida en el modelo.
    var server: [(tool: ClaudeServerTool, uses: Int)] = []
    var patience: TimeInterval = ProviderClient.patience

    var searchWeb: @Sendable (String) async -> ToolOutput
    var readPage: @Sendable (String) async -> ToolOutput
    var recall: @Sendable (String) async -> ToolOutput
    var readAgenda: @Sendable (Date, Date) async -> ToolOutput
    var makeAgenda: @Sendable (AgendaDraft) async -> ToolOutput
    var remember: @Sendable (String, String) async -> ToolOutput
    /// El modelo del iPhone. `nil`: no hay o no conviene usarlo ahora.
    var local: (@Sendable (String, String) async -> ToolOutput)? = nil
    /// Crea la imagen y anota el gasto a nombre de la tarea.
    var makePicture: (@Sendable (_ prompt: String, _ order: MediaOrder, _ task: String, _ perCall: Money?) async -> Result<MadePicture, VesperError>)? = nil
    /// El modelo de otro proveedor que eligió la persona para esta tarea. `nil`: no hay, o dejó de tener permiso.
    var peer: TaskPeerCall? = nil
}

/// Pausar o cancelar desde afuera, en cualquier momento.
final class TaskSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: AgentStatus?
    private var _hard = false
    /// Cortar la vuelta en curso. Si no, se la deja terminar: ya está paga.
    var hard: Bool { get { lock.withLock { _hard } } set { lock.withLock { _hard = newValue } } }
    var now: AgentStatus? { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
}

/// Lleva una tarea de punta a punta: corre al director, a sus ayudantes, guarda cada avance en su carpeta y avisa los cambios.
/// No sabe nada de pantallas: se puede llevar entero a otro proyecto.
actor TaskDesk {
    private(set) var job: TaskJob
    private let folder: URL
    private let kit: TaskKit
    nonisolated let control = TaskSwitch()
    private let changed: @Sendable (TaskJob, String?) async -> Void
    /// Direcciones que se pueden abrir: las que escribió la persona y las que salieron en una búsqueda.
    private var links: Set<String>

    init(_ job: TaskJob, root: URL, kit: TaskKit, changed: @escaping @Sendable (TaskJob, String?) async -> Void) {
        self.job = job
        self.kit = kit
        self.changed = changed
        folder = TaskStore.folder(job.id, in: root)
        links = Set(Director.links(in: job.request))
        // Lo que se vio antes de una pausa sigue valiendo.
        for state in [job.state] + job.helpers.map(\.state) {
            links.formUnion(state.sources)
            for message in state.messages where message["role"]?.string == "user" {
                for block in message["content"]?.array ?? [] { if let text = block["content"]?.string, text.hasPrefix(Self.found) { links.formUnion(Director.links(in: text)) } }
            }
        }
    }
    /// Con esto empieza lo que devuelve una búsqueda: solo de ahí se sacan direcciones para abrir.
    static let found = "Resultados de buscar "

    /// La persona contestó a los pedidos que esperaban.
    func answer(_ id: String, _ yes: Bool) { job.state.allowed[id] = yes; _ = keep(); tell() }
    /// La persona sumó presupuesto a esta tarea.
    func extend(_ more: Money, calls: Int = 16, minutes: Int = 10) {
        job.state.limits.total += more
        job.state.limits.calls += calls
        job.state.limits.minutes += minutes
        _ = keep()
        tell()
    }

    func run() async -> TaskJob {
        job.sleeping = false
        control.now = nil
        control.hard = false
        let hands = hands(), hasLocal = kit.local != nil
        job.state.system = job.state.system.isEmpty ? Director.system(kit.persona, permits: job.permits, today: kit.today, hasLocal: hasLocal) : job.state.system
        let end = await engine(Director.tools(hands, permits: job.permits, hasLocal: hasLocal, sees: sees, zone: kit.zone), server: kit.server,
                               save: { [weak self] in await self?.keep(director: $0) ?? false }, live: { [weak self] in await self?.live($0) }).run(job.state)
        job.state = end
        if end.status == .done { _ = try? Director.report(job).write(to: folder.appendingPathComponent("informe.md"), atomically: true, encoding: .utf8) }
        _ = keep()
        tell()
        return job
    }

    /// No cambia durante la tarea: si cambiara la lista de herramientas, lo ya leído se pagaría entero de nuevo.
    private var sees: Bool { job.permits.pictures != nil || job.files.contains { $0.isPicture && !$0.made } }

    /// - Parameter sleeping: iOS dejó de dar tiempo.
    /// - Parameter now: no esperar a que termine la vuelta en curso.
    nonisolated func pause(sleeping: Bool = false, now: Bool = false) {
        if sleeping || now { control.hard = true }
        control.now = .paused
        if sleeping { Task { await self.sleep() } }
    }
    nonisolated func cancel() { control.hard = true; control.now = .cancelled }
    private func sleep() { job.sleeping = true }

    private func engine(_ tools: [AgentTool], server: [(tool: ClaudeServerTool, uses: Int)], save: @escaping @Sendable (AgentState) async -> Bool, live: @escaping @Sendable (String) async -> Void = { _ in }) -> AgentEngine {
        let control = control, folder = folder
        return AgentEngine(ledger: kit.ledger, provider: kit.provider, settings: kit.settings, price: kit.price, key: kit.key, tools: tools, server: server, thread: job.thread, patience: kit.patience,
                           halt: { control.now }, save: save, live: live,
                           picture: { id in
                               guard id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
                               let whole = folder.appendingPathComponent("archivo-" + id)
                               return ((try? Data(contentsOf: whole.appendingPathExtension("vista"))) ?? (try? Data(contentsOf: whole)))?.base64EncodedString()
                           }, cut: { control.now != nil && control.hard })
    }

    // MARK: Guardar y avisar

    private func live(_ text: String) async { await changed(job, text) }
    private func tell() { let now = job; Task { await changed(now, nil) } }
    private func keep() -> Bool {
        job.updatedAt = Date()
        return TaskStore.save(job, in: folder)
    }
    private func keep(director state: AgentState) async -> Bool {
        job.state = state
        links.formUnion(state.sources)
        let ok = keep()
        await changed(job, nil)
        return ok
    }
    private func keep(helper id: String, _ state: AgentState) async -> Bool {
        if let i = job.helpers.firstIndex(where: { $0.id == id }) { job.helpers[i].state = state }
        let ok = keep()
        await changed(job, nil)
        return ok
    }

    // MARK: Las manos

    private func hands() -> TaskHands {
        let kit = kit
        return TaskHands(
            searchWeb: { [weak self] query in
                let out = await kit.searchWeb(query)
                await self?.learn(out.text)
                return ToolOutput(text: Self.found + "«\(query)»:\n" + out.text, failed: out.failed, cost: out.cost, note: out.note)
            },
            readPage: { [weak self] url in
                guard await self?.knows(url) ?? false else { return ToolOutput(text: "Esa dirección no salió en una búsqueda ni la escribió la persona: no la abro.", failed: true) }
                return await kit.readPage(url)
            },
            recall: kit.recall, readAgenda: kit.readAgenda, makeAgenda: kit.makeAgenda, remember: kit.remember,
            readFile: { [weak self] in await self?.read($0) },
            findInFiles: { [weak self] in await self?.find($0) ?? ToolOutput(text: "No pude buscar.", failed: true) },
            writeFile: { [weak self] in await self?.write($0, $1) ?? ToolOutput(text: "No se pudo guardar.", failed: true) },
            setPlan: { [weak self] in await self?.plan($0) },
            files: { [weak self] in await self?.job.files ?? [] },
            delegate: { [weak self] in await self?.delegate($0, $1, $2, $3, $4) ?? ToolOutput(text: "No pude llamar al ayudante.", failed: true) },
            local: { ask, text in await kit.local?(ask, text) ?? ToolOutput(text: "El modelo del iPhone no está disponible ahora.", failed: true) },
            lookAt: { [weak self] in await self?.look($0) ?? ToolOutput(text: "No pude abrirla.", failed: true) },
            makePicture: { [weak self] in await self?.draw($0, $1, $2, $3) ?? ToolOutput(text: "No pude crearla.", failed: true) },
            peer: { [control, id = job.id, perCall = job.state.limits.perCall] call, ask, text, left in
                guard let peer = kit.peer else { return ToolOutput(text: "Ese modelo ya no está disponible para esta tarea. Hacelo vos.", failed: true) }
                return await peer.ask(ask, text, task: id, call: call, perCall: perCall, left: left, cancelled: { control.now != nil && control.hard })
            })
    }

    private func learn(_ text: String) { links.formUnion(Director.links(in: text)) }
    private func knows(_ url: String) -> Bool { links.contains(url) }
    private func plan(_ steps: [PlanStep]) async { job.plan = steps; await changed(job, nil) }

    private func read(_ name: String) -> String? {
        guard let file = job.files.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return try? String(contentsOf: TaskStore.file(file, in: folder), encoding: .utf8)
    }

    private func look(_ name: String) -> ToolOutput {
        guard let file = job.files.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return ToolOutput(text: "No hay un archivo con ese nombre. Usá «ver_archivos».", failed: true) }
        guard file.isPicture, FileManager.default.fileExists(atPath: TaskStore.file(file, in: folder).path) else { return ToolOutput(text: "Eso no es una imagen: usá «leer_archivo».", failed: true) }
        return ToolOutput(text: "Imagen \(file.name), \(file.measure).", note: file.measure, picture: file)
    }

    private func draw(_ name: String, _ prompt: String, _ aspect: AspectRatio, _ left: Money) async -> ToolOutput {
        guard var order = job.permits.pictures, let make = kit.makePicture else { return ToolOutput(text: "Esta tarea no puede crear imágenes.", failed: true) }
        order.aspect = aspect
        order = order.clean
        guard !SecretGuard.isSecret(prompt) else { return ToolOutput(text: "La descripción parece tener una clave o un dato privado: no la mando.", failed: true) }
        guard order.ceiling <= left else { return ToolOutput(text: "No entra en lo que le queda a la tarea: puede costar \(order.ceiling.text) y quedan \(left.text).", failed: true) }
        // El libro dice cuánto salió, también si falló a mitad de camino.
        let before = kit.ledger.task(job.id).cost, result = await make(prompt, order, job.id, job.state.limits.perCall), cost = max(.zero, kit.ledger.task(job.id).cost - before)
        switch result {
        case .failure(let error): return ToolOutput(text: "No salió: \(error.message)", failed: true, cost: cost, note: error.message)
        case .success(let made):
            do {
                let file = try TaskStore.add(made, named: name, by: true, to: &job, in: folder)
                await changed(job, nil)
                return ToolOutput(text: "Guardada como \(file.name), \(file.measure). Todavía no la viste.", cost: cost, note: "\(order.model.title), \(file.measure)")
            } catch { return ToolOutput(text: "Se hizo, pero no se pudo guardar en el iPhone.", failed: true, cost: cost) }
        }
    }

    private func find(_ raw: String) -> ToolOutput {
        let wanted = SecretGuard.fold(raw)
        guard wanted.count >= 2 else { return ToolOutput(text: "Hace falta un texto de dos letras o más.", failed: true) }
        var out: [String] = [], total = 0
        for file in job.files where !file.isPicture {
            guard let body = read(file.name) else { continue }
            for (i, line) in body.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where SecretGuard.fold(String(line)).contains(wanted) {
                total += 1
                if out.count < 60 { out.append("\(file.name):\(i + 1): \(String(line.trimmingCharacters(in: .whitespaces).prefix(200)))") }
            }
        }
        if out.isEmpty { return ToolOutput(text: "No aparece en ningún archivo.", note: "nada") }
        return ToolOutput(text: out.joined(separator: "\n") + (total > out.count ? "\n… y \(total - out.count) más. Buscá algo más preciso." : ""), note: total == 1 ? "1 renglón" : "\(total) renglones")
    }

    private func write(_ name: String, _ text: String) -> ToolOutput {
        guard !text.isEmpty, text.utf8.count <= 2_000_000 else { return ToolOutput(text: "El contenido está vacío o es demasiado largo.", failed: true) }
        if let same = job.files.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }), !same.made { return ToolOutput(text: "Ese nombre es de un archivo que adjuntó la persona. Usá otro.", failed: true) }
        do {
            let file = try TaskStore.add(name, text, made: true, to: &job, in: folder)
            return ToolOutput(text: "Guardado: \(file.name), \(file.characters) caracteres.", note: "\(file.characters) caracteres")
        } catch { return ToolOutput(text: "No se pudo guardar el archivo.", failed: true) }
    }

    private func delegate(_ id: String, _ role: AgentRole, _ ask: String, _ weight: AgentWeight, _ left: Money) async -> ToolOutput {
        var state: AgentState
        if let old = job.helpers.first(where: { $0.id == id }) {
            state = old.state
            state.limits.total = state.spent + left
            state.limits.perCall = job.state.limits.perCall
        } else {
            let model = Director.model(weight, preference: kit.settings.preference, available: kit.available, main: job.state.model)
            state = AgentState(agent: role.rawValue, model: model, effort: model == job.state.model && job.state.effort == nil ? nil : weight == .simple ? .low : weight == .media ? .medium : .high, system: Director.helperSystem(role, today: kit.today),
                               messages: [["role": "user", "content": .string(ask)]], limits: AgentLimits(total: left, calls: 14, minutes: 8, parallel: 3, answer: 8_000, perCall: job.state.limits.perCall))
            state.parent = job.id
            job.helpers.append(.init(id: id, role: role, ask: ask, state: state))
        }
        var permits = job.permits
        // Un ayudante solo mira, aunque el director pueda más.
        permits.agendaWrite = false
        permits.remember = false
        permits.helpers = false
        permits.pictures = nil
        permits.peer = nil
        let tools = Director.tools(hands(), permits: permits, role: role, hasLocal: false, sees: sees, zone: kit.zone)
        let end = await engine(tools, server: [], save: { [weak self] in await self?.keep(helper: id, $0) ?? false }).run(state)
        _ = await keep(helper: id, end)
        switch end.status {
        case .done: return ToolOutput(text: end.outcome ?? "", cost: end.spent, note: "\(end.spent.text), \(end.calls == 1 ? "1 vuelta" : "\(end.calls) vueltas")")
        case .paused, .cancelled, .running: return ToolOutput(text: "", cost: end.spent, unfinished: true)
        case .needsMoney, .needsYes, .failed:
            let last = end.messages.last { $0["role"]?.string == "assistant" }?["content"]?.array?.compactMap { $0["text"]?.string }.joined() ?? ""
            return ToolOutput(text: "No terminó: \(end.outcome ?? "sin motivo")" + (last.isEmpty ? "" : "\nLo último que escribió:\n\(last)"), failed: true, cost: end.spent, note: end.outcome)
        }
    }
}

/// Dónde viven las tareas: una carpeta por tarea, con su avance y sus archivos.
enum TaskStore {
    static func folder(_ id: String, in root: URL) -> URL { root.appendingPathComponent("Tareas", isDirectory: true).appendingPathComponent(id.filter { $0.isLetter || $0.isNumber || $0 == "-" }, isDirectory: true) }
    /// En el disco va con su identificador y no con el nombre que eligió un modelo.
    static func file(_ file: TaskFile, in folder: URL) -> URL { folder.appendingPathComponent("archivo-" + file.id) }

    static func save(_ job: TaskJob, in folder: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(job).write(to: folder.appendingPathComponent("tarea.json"), options: .atomic)
            return true
        } catch { return false }
    }

    static func add(_ name: String, _ text: String, made: Bool, to job: inout TaskJob, in folder: URL) throws -> TaskFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file = TaskFile(name: name, made: made, characters: text.count)
        if let i = job.files.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            file.id = job.files[i].id
            try text.write(to: self.file(file, in: folder), atomically: true, encoding: .utf8)
            job.files[i] = file
        } else {
            try text.write(to: self.file(file, in: folder), atomically: true, encoding: .utf8)
            job.files.append(file)
        }
        return file
    }

    /// Una imagen, en JPEG. Nunca pisa otra: con el nombre ocupado queda como «nombre 2».
    static func add(_ picture: MadePicture, named name: String, by made: Bool, to job: inout TaskJob, in folder: URL) throws -> TaskFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dot = name.lastIndex(of: ".") ?? name.endIndex
        var free = name, n = 2
        while job.files.contains(where: { $0.name.caseInsensitiveCompare(free) == .orderedSame }) { free = "\(name[..<dot]) \(n)\(name[dot...])"; n += 1 }
        let file = TaskFile(name: free, made: made, characters: 0, width: picture.width, height: picture.height)
        try picture.data.write(to: self.file(file, in: folder), options: .atomic)
        // Al modelo va la chica: una de 4K no entra en un pedido y no le agrega nada.
        if let small = picture.small { try small.write(to: self.file(file, in: folder).appendingPathExtension("vista"), options: .atomic) }
        job.files.append(file)
        return file
    }

    /// Las guardadas, de la más nueva a la más vieja. Una que estaba en marcha cuando se cerró la app queda en pausa.
    static func all(in root: URL) -> [TaskJob] {
        let base = root.appendingPathComponent("Tareas", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder -> TaskJob? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("tarea.json")), var job = try? JSONDecoder().decode(TaskJob.self, from: data) else { return nil }
            func rest(_ state: inout AgentState) {
                guard state.status == .running else { return }
                state.status = .paused
                state.outcome = "La app se cerró. Sigue desde el último paso."
                for i in state.steps.indices where state.steps[i].running == true { state.steps[i].running = nil }
            }
            if job.state.status == .running { job.sleeping = true }
            rest(&job.state)
            for i in job.helpers.indices { rest(&job.helpers[i].state) }
            return job
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func delete(_ id: String, in root: URL) { try? FileManager.default.removeItem(at: folder(id, in: root)) }
}
