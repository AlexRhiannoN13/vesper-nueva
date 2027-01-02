import Foundation

/// Qué puede pasar si una herramienta se ejecuta.
enum ToolRisk: String, Codable, Sendable {
    /// Solo mira. Varias pueden ir a la vez.
    case read
    /// Cambia algo que se puede deshacer adentro de VESPER.
    case write
    /// Sale del iPhone o no se puede deshacer: la persona tiene que decir que sí a ese pedido en particular.
    case ask
}

struct ToolOutput: Codable, Equatable, Sendable {
    var text: String
    var failed = false
    /// Lo que costó, si la herramienta también consultó a un modelo.
    var cost = Money.zero
    /// Un renglón para la persona.
    var note: String? = nil
    /// La persona detuvo la tarea antes de que terminara: no cuenta como respuesta, y al volver sigue desde donde quedó. `cost` es lo gastado hasta acá.
    var unfinished = false
    /// Una imagen que el modelo tiene que ver, además del texto.
    var picture: TaskFile? = nil
}

/// Lo que una herramienta necesita saber del pedido.
struct ToolContext: Sendable {
    /// El identificador del pedido: es el mismo si se retoma después de una pausa.
    var id: String
    /// Cuánto presupuesto le queda a la tarea entera.
    var left: Money
}

/// Una herramienta de verdad: la forma del pedido y el código que lo cumple.
struct AgentTool: Sendable {
    var spec: ClaudeTool
    var risk: ToolRisk
    /// Cómo se cuenta lo que va a hacer: «Buscar en la memoria: alergias».
    var title: @Sendable (JSONValue) -> String
    var run: @Sendable (_ input: JSONValue, _ context: ToolContext) async -> ToolOutput
}

/// Lo que puede gastar y durar una tarea entera, con sus ayudantes y reintentos.
struct AgentLimits: Codable, Equatable, Sendable {
    var total = Money.usd(0.50)
    var calls = 24
    var minutes = 15
    /// Cuántas herramientas de solo lectura van a la vez.
    var parallel = 3
    /// Lo más que puede escribir en una vuelta, con lo que piensa adentro.
    var answer = 16_000
    /// Cuánto puede costar cada vuelta en esta tarea, si la persona eligió algo distinto de su tope por consulta.
    var perCall: Money? = nil
}

enum AgentStatus: String, Codable, Sendable {
    case running, paused, needsYes, needsMoney, done, failed, cancelled
}

/// Una tarea en marcha. Se guarda después de cada paso: si iOS cierra la app, se retoma desde acá.
struct AgentState: Codable, Equatable, Identifiable, Sendable {
    struct Step: Codable, Equatable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable { case note, model, tool, web, answer, problem }
        var id = UUID().uuidString
        var at = Date()
        var kind: Kind
        var title: String
        var detail: String? = nil
        var cost: Money? = nil
        var model: String? = nil
        var running: Bool? = nil
    }
    var id = UUID().uuidString
    var agent: String
    var model: String
    var effort: Effort?
    var system: String
    var messages: [JSONValue]
    var limits = AgentLimits()
    var spent = Money.zero
    var calls = 0
    var seconds: Double = 0
    var status = AgentStatus.running
    /// Por qué se detuvo, o la respuesta.
    var outcome: String? = nil
    var steps: [Step] = []
    /// Herramientas que empezaron y no se sabe si terminaron. Una que cambia algo no se repite a ciegas.
    var started: [String] = []
    /// Respuestas de la persona a los pedidos que esperaban su sí.
    var allowed: [String: Bool] = [:]
    /// Respuestas que ya llegaron de un pedido que quedó a medias. No se repiten.
    var partial: [String: ToolOutput] = [:]
    /// Lo que ya se sumó a `spent` por cada pedido: un ayudante que se pausa informa lo gastado más de una vez.
    var counted: [String: Money] = [:]
    /// La tarea a la que pertenece, si la empezó otro agente.
    var parent: String? = nil
    var sources: [String] = []
    /// Tokens exactos de la última vuelta, con lo que contestó. Lo nuevo se suma encima: así el máximo se calcula sin adivinar.
    var knownTokens = 0
    var knownMessages = 0
    var searches = 0
    /// Lo que haría falta permitir por vuelta para seguir: la frenó el tope por consulta y no el límite de la tarea.
    var tight: Money? = nil
    /// La frenó un tope general o el saldo: sumarle presupuesto a la tarea no alcanza.
    var walled: Bool? = nil
    /// Las herramientas tal como se le presentaron en la primera vuelta. No cambian nunca: con otra lista, Anthropic rechaza la conversación entera.
    var offered: [ClaudeTool]? = nil

    var left: Money { max(.zero, limits.total - spent) }
}

/// El ciclo de un agente: pregunta, ejecuta lo que le piden, devuelve el resultado y sigue, hasta terminar o hasta un límite.
/// No sabe nada de pantallas. Todo lo que gasta pasa antes por el libro de gastos y por el límite de la tarea.
struct AgentEngine: Sendable {
    var ledger: SpendLedger
    var client = ProviderClient()
    var provider: ProviderConfig
    var settings: HybridSettings
    var price: @Sendable (String) -> Price?
    var key: @Sendable () -> String?
    var tools: [AgentTool] = []
    var server: [(tool: ClaudeServerTool, uses: Int)] = []
    var thread: String? = nil
    var patience: TimeInterval = ProviderClient.patience
    /// La persona tocó Pausar o Cancelar.
    var halt: @Sendable () -> AgentStatus?
    /// Guarda el estado. Si no se puede guardar, no se sigue.
    var save: @Sendable (AgentState) async -> Bool
    var live: @Sendable (String) async -> Void = { _ in }
    /// Los bytes de una imagen de la tarea, en base64.
    var picture: @Sendable (String) -> String? = { _ in nil }
    /// Cortar ya, aunque la vuelta en curso se pague igual. `nil`: se corta apenas `halt` lo dice.
    var cut: (@Sendable () -> Bool)? = nil
    /// Cuánto espera antes de cada reintento si Anthropic está ocupado.
    var rests: [TimeInterval] = [3, 10, 25]

    static let interrupted = "No se sabe si esto llegó a hacerse: la app se cerró en el medio. Comprobalo antes de repetirlo."
    private static let least = 1_500

    func run(_ initial: AgentState) async -> AgentState {
        var state = initial
        state.status = .running
        state.outcome = nil
        state.tight = nil
        state.walled = nil
        // El libro manda: si la app se cerró con un ayudante en marcha, lo que gastó está ahí.
        if state.parent == nil { state.spent = max(state.spent, ledger.task(state.id).cost) }
        let begun = Date(), before = state.seconds
        func tick() { state.seconds = before + Date().timeIntervalSince(begun) }
        func close(_ status: AgentStatus, _ why: String?) async -> AgentState {
            tick()
            state.status = status
            state.outcome = why
            for i in state.steps.indices where state.steps[i].running == true { state.steps[i].running = nil }
            _ = await save(state)
            return state
        }

        if state.offered == nil { state.offered = tools.map(\.spec) }
        let offered = state.offered ?? []
        var resumes = 0, tries = 0, nudged = false
        while true {
            tick()
            if let stop = halt() ?? (Task.isCancelled ? .paused : nil) { return await close(stop, stop == .cancelled ? "La cancelaste." : "En pausa.") }

            // Lo que quedó pedido y sin hacer: recién llegado, o de antes de una pausa.
            if let pending = Self.pending(state.messages) {
                let waiting = pending.filter { call in tool(call.name)?.risk == .ask && state.allowed[call.id] == nil && call.broken == nil && problem(call) == nil }
                if !waiting.isEmpty { return await close(.needsYes, waiting.map { tool($0.name)?.title($0.input) ?? $0.name }.joined(separator: "\n")) }
                switch await execute(pending, &state) {
                case .unsaved: return await close(.failed, "No pude guardar el avance, así que no seguí.")
                case .halted: continue
                case .answered(let message): state.messages.append(message)
                }
                state.started = []
                state.partial = [:]
                guard await save(state) else { return await close(.failed, "No pude guardar el avance, así que no seguí.") }
                continue
            }

            guard state.calls < state.limits.calls else { return await close(.needsMoney, "Llegó a \(state.limits.calls) vueltas, el límite de esta tarea.") }
            guard state.seconds < Double(state.limits.minutes) * 60 else { return await close(.needsMoney, "Llegó a \(state.limits.minutes) minutos, el límite de esta tarea.") }
            guard let price = provider.prices[state.model] ?? price(state.model) else { return await close(.failed, "No sé cuánto cobra \(state.model).") }
            guard let secret = key() else { return await close(.failed, "Falta la clave de \(provider.name).") }

            // El máximo de esta vuelta: la entrada entera, lo que puedan traer las búsquedas y la respuesta más larga que entre.
            let server = server.filter { $0.uses > 0 }
            var call = ClaudeCall(model: state.model, system: state.system, tools: offered, server: server, messages: state.messages, maxTokens: state.limits.answer, effort: state.effort)
            var input = inputCeiling(call, state)
            let looks = server.reduce(0) { $0 + $1.uses }
            let aside = server.reduce(Money.zero) { sum, one in sum + Money(nano: one.tool.priceEach.nano * Int64(one.uses)) }
            func ceiling(_ out: Int) -> Money {
                // En cada búsqueda Claude vuelve a leer todo, con lo que trajo la anterior: se cuenta la suma.
                price.worst(input: (0...looks).reduce(0) { $0 + input + $1 * ClaudeServerTool.pageTokens }, output: out) + aside
            }
            let cap = state.limits.perCall ?? [provider.budget.perRequest, settings.budget.perRequest].compactMap { $0 }.min()
            let room = min(state.left, cap ?? state.left)
            // La cota cuenta un token por byte. Si así no entra, se le pregunta a Anthropic cuánto mide de verdad: esa consulta no se cobra.
            if ceiling(call.maxTokens) > room, let exact = await count(call, secret: secret) { input = min(input, exact + exact / 20 + 256) }
            /// Cuánto habría que permitir por vuelta, si lo que frena es el tope por consulta.
            func wanted(_ out: Int) -> Money? {
                guard let cap, cap < state.left, ceiling(out) > cap else { return nil }
                return ceiling(out)
            }
            guard ceiling(Self.least) <= room else {
                state.tight = wanted(4_000)
                return await close(.needsMoney, state.tight == nil ? "La próxima vuelta puede costar \(ceiling(Self.least).text) y quedan \(room.text). Llevás \(state.spent.text) de \(state.limits.total.text)."
                                   : "La próxima vuelta puede costar \(ceiling(Self.least).text) y tu tope por consulta es \(room.text).")
            }
            var low = Self.least, high = max(Self.least, call.maxTokens)
            while low < high { let mid = (low + high + 1) / 2; if ceiling(mid) <= room { low = mid } else { high = mid - 1 } }
            call.maxTokens = low
            let most = ceiling(low)
            let ticket: Int64
            var payer = provider, rules = settings
            // La persona eligió cuánto puede costar una vuelta de esta tarea. Los topes por día y por mes siguen igual.
            if let own = state.limits.perCall { payer.budget.perRequest = own; rules.budget.perRequest = own }
            switch ledger.reserve(payer, model: state.model, ceiling: most, settings: rules, thread: thread, message: nil, task: state.parent ?? state.id, agent: state.agent) {
            case .success(let id): ticket = id
            case .failure(let block):
                state.walled = true
                return await close(.needsMoney, block.message + " Cambialo en Gastos y seguí.")
            }
            state.calls += 1
            // Lo apartado cuenta como gastado desde ahora: si la app se cierra, el límite de la tarea ya lo sabe.
            let spentBefore = state.spent
            state.spent += most
            state.steps.append(.init(kind: .model, title: "Pensando", model: state.model, running: true))
            guard await save(state) else {
                ledger.settle(ticket, state: .void, cost: .zero, use: TokenUse(), firstMs: nil, totalMs: 0)
                state.spent = spentBefore
                return await close(.failed, "No pude guardar el avance, así que no seguí.")
            }

            let (reader, failure, first, total) = await ask(call, secret: secret, state: &state)
            let aside2 = Money(nano: ClaudeServerTool.search.priceEach.nano * Int64(reader.searches))
            let sure = reader.heardUse && reader.use.complete
            // Cortada a la mitad: la entrada se sabe, la salida no. Se cuenta la respuesta más larga que podía escribir.
            let known = reader.heardUse && server.isEmpty ? min(most, price.cost(TokenUse(input: reader.use.input, cached: reader.use.cached, cacheWrite: reader.use.cacheWrite)) + price.worst(input: 0, output: low)) : most
            let cost = failure?.charge == ProviderFailure.Charge.none && !reader.heardUse ? Money.zero : sure ? price.cost(reader.use) + aside2 : known
            ledger.settle(ticket, state: cost == .zero && !sure ? .void : sure ? .counted : .ceiling, cost: cost, use: reader.use, firstMs: first, totalMs: total)
            state.spent = spentBefore + cost
            state.searches += reader.searches
            if let last = state.steps.lastIndex(where: { $0.kind == .model }) {
                state.steps[last].running = nil
                state.steps[last].cost = cost
                state.steps[last].detail = "\(reader.use.totalInput)+\(reader.use.output) tokens" + (reader.use.cached > 0 ? ", \(reader.use.cached) de caché" : "")
                state.steps[last].title = reader.stop == .tools ? "Decidió el próximo paso" : "Escribió"
            }
            if let failure, failure.charge == ProviderFailure.Charge.none, [.rateLimit, .overloaded].contains(failure.reason), reader.blocks.isEmpty, tries < rests.count, (failure.retryAfter ?? 0) <= 60 {
                // No empezó y no se cobró: está ocupado. Se espera lo que pide y se prueba de nuevo.
                let wait = max(TimeInterval(failure.retryAfter ?? 0), rests[tries])
                tries += 1
                state.calls -= 1
                if let last = state.steps.lastIndex(where: { $0.kind == .model }) { state.steps[last].title = "\(provider.name) está ocupado: reintento" }
                guard await save(state) else { return await close(.failed, "No pude guardar el avance, así que no seguí.") }
                let until = Date().addingTimeInterval(wait)
                while Date() < until, halt() == nil, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
                continue
            }
            tries = 0
            if let failure {
                // Lo que llegó a medias no se agrega: la conversación queda como estaba y se puede reintentar.
                let clean = failure.hiding(secret)
                state.steps.append(.init(kind: .problem, title: clean.message))
                return await close(clean.reason == .cancelled ? (halt() ?? .paused) : .failed, clean.message)
            }
            guard !reader.blocks.isEmpty else { return await close(.failed, "\(provider.name) no devolvió nada.") }
            if reader.stop == .refusal { return await close(.failed, "El modelo no quiso seguir con esto." + (reader.refusal.map { " Dijo: «\($0.prefix(200))»." } ?? "")) }
            if reader.stop == .length {
                // Una respuesta cortada no se agrega: sin su final no se puede seguir desde ahí. La conversación queda como estaba.
                state.tight = wanted(state.limits.answer)
                return await close(.needsMoney, "La respuesta no entró en \(low) tokens. Con más lugar la escribe de nuevo desde el principio.")
            }
            state.messages.append(reader.message)
            state.knownTokens = reader.use.totalInput + reader.use.output
            state.knownMessages = state.messages.count
            for source in reader.sources where !state.sources.contains(source.url) { state.sources.append(source.url) }
            guard await save(state) else { return await close(.failed, "No pude guardar el avance, así que no seguí.") }

            switch reader.stop {
            case .tools: resumes = 0
            case .paused:
                resumes += 1
                if resumes > 4 { return await close(.failed, "La búsqueda no terminó.") }
            case .full: return await close(.failed, "La tarea ya no entra en el contexto del modelo.")
            default:
                let said = reader.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if said.isEmpty {
                    guard !nudged else { return await close(.failed, "Terminó sin escribir la respuesta.") }
                    // Pensó y no escribió nada: se le pide una vez.
                    nudged = true
                    state.messages.append(["role": "user", "content": "Falta que escribas la respuesta final."])
                    continue
                }
                state.steps.append(.init(kind: .answer, title: "Terminó"))
                return await close(.done, said)
            }
        }
    }

    private func tool(_ name: String) -> AgentTool? { tools.first { $0.spec.name == name } }

    private func problem(_ call: ClaudeReader.Call) -> String? {
        guard let tool = tool(call.name) else { return "Esa herramienta no existe o no está permitida." }
        return SchemaCheck.problem(call.input, tool.spec.schema)
    }

    /// Los pedidos del último turno que todavía no tienen respuesta.
    static func pending(_ messages: [JSONValue]) -> [ClaudeReader.Call]? {
        guard let last = messages.last, last["role"]?.string == "assistant" else { return nil }
        let calls = (last["content"]?.array ?? []).compactMap { block -> ClaudeReader.Call? in
            guard block["type"]?.string == "tool_use", let id = block["id"]?.string, let name = block["name"]?.string else { return nil }
            return .init(id: id, name: name, input: block["input"] ?? [:])
        }
        return calls.isEmpty ? nil : calls
    }

    private enum Executed { case answered(JSONValue), halted, unsaved }

    /// Ejecuta todo lo pedido y devuelve un solo mensaje con todas las respuestas.
    private func execute(_ calls: [ClaudeReader.Call], _ state: inout AgentState) async -> Executed {
        var outputs = state.partial
        func settle(_ call: ClaudeReader.Call, _ output: ToolOutput) {
            state.spent += max(.zero, output.cost - (state.counted[call.id] ?? .zero))
            state.counted[call.id] = max(output.cost, state.counted[call.id] ?? .zero)
            guard !output.unfinished else { return }
            outputs[call.id] = output
            state.partial[call.id] = output
            if let i = state.steps.firstIndex(where: { $0.id == call.id }) {
                state.steps[i].running = nil
                state.steps[i].detail = output.note ?? String(output.text.prefix(160))
                state.steps[i].cost = output.cost > .zero ? output.cost : nil
                if output.failed { state.steps[i].kind = .problem }
            }
        }
        var ready: [(call: ClaudeReader.Call, tool: AgentTool)] = []
        for call in calls where outputs[call.id] == nil {
            if let bad = problem(call) { outputs[call.id] = ToolOutput(text: bad, failed: true); continue }
            guard let tool = tool(call.name) else { continue }
            if tool.risk == .ask, state.allowed[call.id] == false { outputs[call.id] = ToolOutput(text: "La persona dijo que no. No lo intentes de otra forma.", failed: true); continue }
            if state.started.contains(call.id), tool.risk != .read { outputs[call.id] = ToolOutput(text: Self.interrupted, failed: true); continue }
            ready.append((call, tool))
            if !state.steps.contains(where: { $0.id == call.id }) { state.steps.append(.init(id: call.id, kind: .tool, title: tool.title(call.input), running: true)) }
        }
        state.started = ready.map(\.call.id)
        guard await save(state) else { return .unsaved }

        // Las que solo miran, de a varias. Las que cambian algo, de a una y en orden.
        let readers = ready.filter { $0.tool.risk == .read }, writers = ready.filter { $0.tool.risk != .read }
        var next = 0
        let lanes = max(1, state.limits.parallel)
        // Cada una recibe una parte de lo que queda, sin lo prometido a las que siguen corriendo: aunque todas gasten lo suyo, no se pasa el límite.
        var running = 0, promised = Money.zero
        await withTaskGroup(of: (ClaudeReader.Call, ToolOutput, Money).self) { group in
            func add() {
                guard next < readers.count, halt() == nil else { return }
                let one = readers[next], free = min(readers.count - next, lanes - running)
                let share = Money(nano: max(.zero, state.left - promised).nano / Int64(max(1, free)))
                next += 1
                running += 1
                promised += share
                group.addTask { (one.call, await one.tool.run(one.call.input, ToolContext(id: one.call.id, left: share)), share) }
            }
            for _ in 0..<lanes { add() }
            while let (call, output, share) = await group.next() {
                running -= 1
                promised = max(.zero, promised - share)
                settle(call, output)
                add()
            }
        }
        for one in writers where halt() == nil { settle(one.call, await one.tool.run(one.call.input, ToolContext(id: one.call.id, left: state.left))) }

        // Detenida a mitad de camino: lo que terminó queda guardado y lo demás se hace al volver.
        if halt() != nil, calls.contains(where: { outputs[$0.id] == nil }) {
            // Acá ya no hay nada corriendo: lo que no terminó, no empezó o es un ayudante que sigue desde su propio avance.
            state.started = []
            return .halted
        }
        var seen = state.messages.reduce(0) { $0 + TaskPicture.weight($1).count }
        let content = calls.map { call -> JSONValue in
            let output = outputs[call.id] ?? ToolOutput(text: "No llegó a hacerse.", failed: true)
            var block: JSONValue = ["type": "tool_result", "tool_use_id": .string(call.id), "content": .string(String(output.text.prefix(40_000)))]
            if output.failed { block["is_error"] = true }
            if let picture = output.picture {
                // Cada vuelta vuelve a leer todas: pasado el máximo, sigue con el texto.
                if seen < TaskPicture.most { seen += 1; block["content"] = .array([["type": "text", "text": .string(output.text)], TaskPicture.block(picture)]) }
                else { block["content"] = .string("Ya viste \(TaskPicture.most) imágenes en esta tarea, que es el máximo.") }
            }
            return block
        }
        return .answered(["role": "user", "content": .array(content)])
    }

    /// Cota de la entrada: lo exacto de la vuelta anterior más lo que se agregó, contado a un token por byte.
    private func inputCeiling(_ call: ClaudeCall, _ state: AgentState) -> Int {
        guard state.knownMessages > 0, state.knownMessages <= state.messages.count else {
            return call.body.data.count + 512 + state.messages.reduce(0) { $0 + TaskPicture.weight($1).tokens }
        }
        return state.knownTokens + state.messages[state.knownMessages...].reduce(512) { $0 + $1.data.count + TaskPicture.weight($1).tokens }
    }

    /// Cuántos tokens mide el pedido, según Anthropic. Sin costo. `nil`: no contestó, y queda la cota de siempre.
    private func count(_ call: ClaudeCall, secret: String) async -> Int? {
        var call = call
        call.messages = call.messages.map { TaskPicture.filled($0, picture) }
        guard let base = try? provider.base().absoluteString, let url = URL(string: base + "/messages/count_tokens") else { return nil }
        let http = HTTPCall(url: url, headers: ProviderWire.headers(.anthropic).merging(["Content-Type": "application/json"]) { a, _ in a }, body: call.countBody.data)
        guard let data = try? await client.fetch(http, auth: ProviderWire.auth(.anthropic, key: secret), name: provider.name, kind: .anthropic) else { return nil }
        return ProviderWire.counted(data)
    }

    private func ask(_ call: ClaudeCall, secret: String, state: inout AgentState) async -> (ClaudeReader, ProviderFailure?, Int?, Int) {
        let started = Date()
        func elapsed() -> Int { Int(Date().timeIntervalSince(started) * 1000) }
        var reader = ClaudeReader(name: provider.name), failure: ProviderFailure?, first: Int?
        guard let base = try? provider.base().absoluteString, let url = URL(string: base + "/messages") else {
            return (reader, ProviderFailure(reason: .badRequest, charge: .none, message: "La dirección de \(provider.name) no sirve.", code: "direccion"), nil, 0)
        }
        var call = call
        call.messages = call.messages.map { TaskPicture.filled($0, picture) }
        let http = HTTPCall(url: url, headers: ProviderWire.headers(.anthropic).merging(["Content-Type": "application/json", "Accept": "text/event-stream"]) { a, _ in a }, body: call.body.data)
        var status = 0, wait: String?, text = "", shown = Date.distantPast
        do {
            listening: for try await part in client.stream(http, auth: ProviderWire.auth(.anthropic, key: secret), patience: patience) {
                if stopNow() { failure = Self.stopped; break }
                switch part {
                case .head(let code, let after): status = code; wait = after
                case .body(let data): failure = .from(status: status, retryAfter: wait, body: data, name: provider.name, kind: .anthropic)
                case .line(let line):
                    for event in reader.read(line) {
                        switch event {
                        case .text(let more):
                            if first == nil { first = elapsed() }
                            text += more
                            if Date().timeIntervalSince(shown) > 0.05 { shown = Date(); await live(text) }
                        case .server(let title): state.steps.append(.init(kind: .web, title: title))
                        case .failed(let why): failure = why; break listening
                        default: break
                        }
                    }
                }
            }
            if failure == nil, !reader.ended, case .failed(let why) = reader.closed() { failure = why }
        } catch {
            if stopNow() { failure = Self.stopped }
            else if !reader.ended { failure = .network((error as? URLError)?.code ?? .networkConnectionLost, name: provider.name) }
        }
        return (reader, failure, first, elapsed())
    }
    private func stopNow() -> Bool { Task.isCancelled || (cut?() ?? (halt() != nil)) }
    private static let stopped = ProviderFailure(reason: .cancelled, charge: .unknown, message: "Detuviste la tarea.", code: "detenida")
}
