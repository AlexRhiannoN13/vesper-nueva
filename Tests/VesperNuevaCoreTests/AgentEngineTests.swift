import XCTest
@testable import VesperNuevaCore

/// El ciclo de un agente contra un Claude de mentira: herramientas de verdad, límites de la tarea entera, permisos, cortes y reanudación.
final class AgentEngineTests: XCTestCase {
    private var root = ""
    private var book: SpendLedger!
    private var settings = HybridSettings()

    override func setUpWithError() throws {
        guard let address = ProcessInfo.processInfo.environment["VESPER_APIS"] else { throw XCTSkip("sin APIs simuladas") }
        root = address
        book = try SpendLedger(path: ":memory:")
        settings.budget = Budget()
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _saved: [AgentState] = [], _runs: [String] = [], _halt: AgentStatus?, _now = 0, _most = 0
        var saved: [AgentState] { lock.withLock { _saved } }
        var runs: [String] { lock.withLock { _runs } }
        var halt: AgentStatus? { get { lock.withLock { _halt } } set { lock.withLock { _halt = newValue } } }
        var most: Int { lock.withLock { _most } }
        func save(_ s: AgentState) { lock.withLock { _saved.append(s) } }
        func ran(_ s: String) { lock.withLock { _runs.append(s) } }
        func enter() { lock.withLock { _now += 1; _most = max(_most, _now) } }
        func leave() { lock.withLock { _now -= 1 } }
    }
    private static func schema(_ field: String) -> JSONValue {
        ["type": "object", "properties": .object([field: ["type": "string"]]), "required": .array([.string(field)]), "additionalProperties": false]
    }
    private func tools(_ log: Log, stopAfter: AgentStatus? = nil) -> [AgentTool] {
        [AgentTool(spec: ClaudeTool(name: "mirar", about: "Mira algo.", schema: Self.schema("que")), risk: .read, title: { "Mirar \($0["que"]?.string ?? "")" }) { input, _ in
            log.enter()
            try? await Task.sleep(nanoseconds: 30_000_000)
            log.leave()
            log.ran("mirar " + (input["que"]?.string ?? ""))
            if let stopAfter { log.halt = stopAfter }
            return ToolOutput(text: "vi " + (input["que"]?.string ?? ""))
        },
        AgentTool(spec: ClaudeTool(name: "anotar", about: "Guarda una nota.", schema: Self.schema("texto")), risk: .write, title: { _ in "Anotar" }) { input, _ in
            log.ran("anotar " + (input["texto"]?.string ?? ""))
            return ToolOutput(text: "anotado")
        },
        AgentTool(spec: ClaudeTool(name: "mandar", about: "Manda algo afuera.", schema: Self.schema("texto")), risk: .ask, title: { "Mandar «\($0["texto"]?.string ?? "")»" }) { _, _ in
            log.ran("mandar")
            return ToolOutput(text: "mandado")
        }]
    }
    private let price = Price(input: .usd(4), output: .usd(20), cached: .usd(0.2), cacheWrite: .usd(5))
    private func engine(_ log: Log, server: [(tool: ClaudeServerTool, uses: Int)] = [], stopAfter: AgentStatus? = nil, budget: Money = .usd(20)) -> AgentEngine {
        var p = ProviderConfig(kind: .anthropic, id: "anthropic", address: "\(root)/anthropic/v1")
        p.enabled = true
        if book.funds("anthropic").isEmpty { try? book.save(Fund(provider: "anthropic", amount: budget, starts: Date(timeIntervalSinceNow: -60))) }
        let price = price
        return AgentEngine(ledger: book, provider: p, settings: settings, price: { _ in price }, key: { "clave-de-prueba" }, tools: tools(log, stopAfter: stopAfter), server: server, thread: "t", patience: 5,
                           halt: { log.halt }, save: { log.save($0); return true })
    }
    private func state(_ model: String, limits: AgentLimits = AgentLimits()) -> AgentState {
        AgentState(agent: "director", model: model, effort: .medium, system: "Sos VESPER.", messages: [["role": "user", "content": "Hacelo."]], limits: limits)
    }

    /// El tope por consulta puede frenar una tarea aunque le sobre presupuesto: lo dice, y alcanza con permitir más en esa tarea.
    func testTheCapPerQuestionCanBeWidenedForOneTask() async throws {
        settings.budget.perRequest = .usd(0.03)
        let log = Log()
        var long = state("agente")
        // Mide más de lo que entra: también contado por Anthropic no alcanza para escribir.
        long.messages = [["role": "user", "content": .string(String(repeating: "a", count: 9_000))]]
        let stuck = await engine(log).run(long)
        XCTAssertEqual(stuck.status, .needsMoney, stuck.outcome ?? "")
        let need = try XCTUnwrap(stuck.tight)
        XCTAssertGreaterThan(need, .usd(0.03))
        XCTAssertLessThan(need, stuck.limits.total)
        XCTAssertEqual(book.task(stuck.id).cost, .zero)
        var wide = stuck
        wide.limits.perCall = need + need
        let end = await engine(log).run(wide)
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertNil(end.tight)
        XCTAssertEqual(settings.budget.perRequest, .usd(0.03), "el tope general no se toca")
    }

    func testAGeneralCapIsNotFixedByAddingBudgetToTheTask() async throws {
        settings.budget.daily = .usd(0.01)
        let log = Log(), stuck = await engine(log).run(state("agente"))
        XCTAssertEqual(stuck.status, .needsMoney)
        XCTAssertEqual(stuck.walled, true)
        XCTAssertNil(stuck.tight)
        XCTAssertTrue(stuck.outcome?.contains("Gastos") ?? false, stuck.outcome ?? "")
        settings.budget.daily = .usd(5)
        let end = await engine(log).run(stuck)
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertNil(end.walled)
    }

    func testABusyProviderIsRetriedWithoutCostAndThenReported() async throws {
        var one = engine(Log())
        one.rests = [0.05, 0.05]
        let end = await one.run(state("caido"))
        XCTAssertEqual(end.status, .failed)
        XCTAssertEqual(end.steps.filter { $0.title.contains("reintento") }.count, 2)
        XCTAssertEqual(end.spent, .zero)
        XCTAssertEqual(end.calls, 1, "los reintentos no gastan vueltas")
        XCTAssertEqual(book.recent(limit: 10).count, 3)
    }

    /// Con otra lista de herramientas Anthropic rechaza una conversación ya empezada: al retomar van las mismas, aunque una ya no esté.
    func testTheToolsOfferedNeverChange() async throws {
        let log = Log(), paused = await engine(log, stopAfter: .paused).run(state("agente"))
        XCTAssertEqual(paused.status, .paused)
        XCTAssertEqual(paused.offered?.map(\.name), ["mirar", "anotar", "mandar"])
        log.halt = nil
        var later = engine(log)
        later.tools.removeAll { $0.spec.name == "anotar" }
        let end = await later.run(paused)
        XCTAssertEqual(end.offered, paused.offered)
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertTrue(end.messages.contains { $0.text.contains("no existe o no está permitida") }, "la que falta contesta con un error")
    }

    func testReadsTogetherThenWritesThenAnswers() async throws {
        let log = Log(), end = await engine(log).run(state("agente"))
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertEqual(end.outcome, "Listo: anotado")
        XCTAssertEqual(Set(log.runs.prefix(2)), ["mirar uno", "mirar dos"])
        XCTAssertEqual(log.most, 2, "las lecturas van juntas")
        XCTAssertEqual(log.runs.last, "anotar vi uno y vi dos", "cada respuesta vuelve con su pedido, en orden")
        XCTAssertEqual(end.calls, 3)
        // Todo queda en el libro, con su tarea y su agente, y la tarea suma lo mismo.
        XCTAssertEqual(book.task(end.id).cost, end.spent)
        XCTAssertEqual(book.task(end.id).queries, 3)
        XCTAssertEqual(book.breakdown(.agent).first?.name, "director")
        XCTAssertTrue(book.recent().allSatisfy { $0.state == .counted })
        // Lo que escribió el modelo se devuelve sin tocar, con la firma de su pensamiento.
        let first = try XCTUnwrap(end.messages.first { $0["role"]?.string == "assistant" })
        XCTAssertEqual(first["content"]?.array?.first?["signature"]?.string, "firma-0")
        XCTAssertEqual(end.messages.filter { $0["role"]?.string == "user" }.count, 3, "las dos respuestas van en un solo mensaje")
        XCTAssertFalse(log.saved.isEmpty)
        let again = try JSONDecoder().decode(AgentState.self, from: JSONEncoder().encode(end))
        XCTAssertEqual(again.messages, end.messages, "se guarda y se lee igual")
    }

    func testTheWholeTaskHasOneLimit() async {
        let log = Log()
        var limits = AgentLimits()
        limits.total = .usd(0.06)
        let end = await engine(log).run(state("agente-eterno", limits: limits))
        XCTAssertEqual(end.status, .needsMoney)
        XCTAssertLessThanOrEqual(end.spent, .usd(0.06), "ninguna vuelta puede pasar el límite de la tarea")
        XCTAssertEqual(book.task(end.id).cost, end.spent)
        limits = AgentLimits()
        limits.total = .usd(10)
        limits.calls = 4
        let turns = await engine(log).run(state("agente-eterno", limits: limits))
        XCTAssertEqual(turns.status, .needsMoney)
        XCTAssertEqual(turns.calls, 4)
    }

    /// Siete pedidos juntos, de a tres, y cada uno gasta todo lo que le dejan: igual no se pasa el límite de la tarea.
    func testManyCallsAtOnceShareOneLimit() async {
        var limits = AgentLimits()
        limits.total = .usd(1)
        final class Shares: @unchecked Sendable { let lock = NSLock(); var all: [Money] = []; func add(_ m: Money) { lock.withLock { all.append(m) } } }
        let shares = Shares()
        var greedy = engine(Log())
        greedy.tools[0].run = { _, context in
            shares.add(context.left)
            try? await Task.sleep(nanoseconds: 10_000_000)
            return ToolOutput(text: "listo", cost: context.left)
        }
        let end = await greedy.run(state("agente-muchas", limits: limits))
        XCTAssertEqual(shares.all.count, 7)
        XCTAssertGreaterThan(shares.all.first ?? .zero, .usd(0.3), "las primeras reciben su parte entera")
        XCTAssertLessThanOrEqual(shares.all.reduce(Money.zero, +), .usd(1))
        XCTAssertLessThanOrEqual(end.spent, .usd(1))
    }

    func testTheGeneralCapsAlsoStopAnAgent() async {
        settings.budget.daily = .usd(0.02)
        let end = await engine(Log()).run(state("agente"))
        XCTAssertEqual(end.status, .needsMoney)
        XCTAssertEqual(book.today().cost, .zero, "no llegó a mandar nada")
    }

    func testOutsideActionsWaitForAYes() async {
        let log = Log(), e = engine(log)
        let waiting = await e.run(state("agente-permiso"))
        XCTAssertEqual(waiting.status, .needsYes)
        XCTAssertEqual(waiting.outcome, "Mandar «hola»")
        XCTAssertEqual(log.runs, [], "sin el sí no se hace nada")
        var no = waiting
        no.allowed["toolu_0_0"] = false
        let refused = await e.run(no)
        XCTAssertEqual(refused.status, .done)
        XCTAssertTrue(refused.outcome?.contains("dijo que no") ?? false)
        XCTAssertEqual(log.runs, [])
        var yes = waiting
        yes.allowed["toolu_0_0"] = true
        let sent = await e.run(yes)
        XCTAssertEqual(sent.status, .done)
        XCTAssertEqual(log.runs, ["mandar"])
    }

    func testBadRequestsGoBackAndAreNotRun() async {
        let log = Log(), end = await engine(log).run(state("agente-mal"))
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertEqual(log.runs, [], "ni el que no es JSON ni el que no tiene el dato")
        XCTAssertEqual(end.calls, 3)
        let cut = await engine(log).run(state("agente-corto"))
        XCTAssertEqual(cut.status, .needsMoney)
        XCTAssertEqual(cut.messages.count, 1, "lo cortado no queda en la conversación: se puede reintentar")
        XCTAssertGreaterThan(cut.spent, .zero)
        XCTAssertEqual(log.runs, [], "un pedido cortado no se ejecuta")
        let no = await engine(log).run(state("agente-no"))
        XCTAssertEqual(no.status, .failed)
        XCTAssertTrue(no.outcome?.contains("no corresponde") ?? false)
    }

    func testPauseAndResumeWithoutPayingTwice() async throws {
        let log = Log()
        let paused = await engine(log, stopAfter: .paused).run(state("agente"))
        XCTAssertEqual(paused.status, .paused)
        XCTAssertEqual(paused.calls, 1)
        // Lo que no llegó a hacerse se dice como tal, y al volver sigue desde ahí.
        log.halt = nil
        let saved = try JSONDecoder().decode(AgentState.self, from: JSONEncoder().encode(paused))
        let end = await engine(log).run(saved)
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertEqual(end.calls, 3, "no repite la primera vuelta")
        XCTAssertEqual(book.task(end.id).cost, end.spent)
    }

    func testAWriteThatMayHaveHappenedIsNotRepeated() async {
        let log = Log()
        var s = state("agente")
        s.messages.append(["role": "assistant", "content": [["type": "tool_use", "id": "toolu_x", "name": "anotar", "input": ["texto": "algo"]]]])
        s.started = ["toolu_x"]
        let end = await engine(log).run(s)
        XCTAssertFalse(log.runs.contains("anotar algo"), "la app se cerró mientras lo hacía: no se repite a ciegas")
        let answer = end.messages.first { ($0["content"]?.array ?? []).contains { $0["tool_use_id"]?.string == "toolu_x" } }
        XCTAssertEqual(answer?["content"]?.array?.first?["is_error"]?.bool, true)
    }

    func testSearchPausesAreResumedAndCharged() async {
        let end = await engine(Log(), server: [(.search, 3)]).run(state("agente-pausa"))
        XCTAssertEqual(end.status, .done, end.outcome ?? "")
        XCTAssertEqual(end.outcome, "Va a llover.")
        XCTAssertEqual(end.sources, ["https://ejemplo.com/clima"])
        XCTAssertEqual(end.searches, 1)
        // 1400 tokens de entrada repartidos, 200 de salida y una búsqueda de un centavo.
        XCTAssertGreaterThan(end.spent, .usd(0.01))
        XCTAssertEqual(book.task(end.id).cost, end.spent)
        XCTAssertTrue(end.steps.contains { $0.kind == .web && $0.title == "Buscando: clima" })
    }

    func testCancelAndBadKeyAndOffline() async {
        let log = Log()
        log.halt = .cancelled
        let end = await engine(log).run(state("agente"))
        XCTAssertEqual(end.status, .cancelled)
        XCTAssertEqual(book.today().queries, 0)
        log.halt = nil
        let bad = await engine(log).run(state("clave-mala"))
        XCTAssertEqual(bad.status, .failed)
        XCTAssertEqual(bad.spent, .zero)
        let down = await engine(log).run(state("caido"))
        XCTAssertEqual(down.status, .failed)
        XCTAssertEqual(book.today().cost, .zero)
    }
}

final class ClaudeTurnTests: XCTestCase {
    func testTheCallKeepsAFixedBeginning() throws {
        let tool = ClaudeTool(name: "b", about: "B", schema: ["type": "object"]), other = ClaudeTool(name: "a", about: "A", schema: ["type": "object"])
        var call = ClaudeCall(model: "claude-opus-5-6", system: "Sos VESPER.", tools: [tool, other], server: [(.search, 3)], messages: [["role": "user", "content": "Hola"]], maxTokens: 2000, effort: .medium)
        let body = call.body
        XCTAssertEqual(body["tools"]?.array?.compactMap { $0["name"]?.string }, ["a", "b", "web_search"], "el mismo orden siempre")
        XCTAssertEqual(body["system"]?.array?.first?["cache_control"]?["type"]?.string, "ephemeral")
        XCTAssertEqual(body["cache_control"]?["type"]?.string, "ephemeral")
        XCTAssertEqual(body["output_config"]?["effort"]?.string, "medium")
        XCTAssertEqual(body["tools"]?.array?.last?["max_uses"]?.int, 3)
        // Opus 5.6 rechaza estos.
        for key in ["temperature", "top_p", "top_k", "thinking", "tool_choice"] { XCTAssertNil(body[key], key) }
        XCTAssertEqual(call.body.data, call.body.data)
        XCTAssertNil(call.countBody["max_tokens"])
        XCTAssertNil(call.countBody["stream"])
        call.effort = Effort.none
        XCTAssertNil(call.body["output_config"])
    }

    func testJSONGoesBackAsItCame() throws {
        let raw = #"{"a":1,"b":1.5,"c":true,"d":null,"e":["ñ",{"f":"/x"}],"g":9007199254740993}"#
        let value = try XCTUnwrap(JSONValue(text: raw))
        XCTAssertEqual(value.text, raw)
        XCTAssertEqual(value["c"], .bool(true))
        XCTAssertEqual(value["a"]?.int, 1)
        XCTAssertNil(JSONValue(text: "{\"a\": "))
    }

    func testSchemaCheck() {
        let schema: JSONValue = ["type": "object", "properties": ["que": ["type": "string"], "n": ["type": "integer"], "tipo": ["type": "string", "enum": ["x", "y"]], "lista": ["type": "array", "items": ["type": "string"]]],
                                 "required": ["que"], "additionalProperties": false]
        XCTAssertNil(SchemaCheck.problem(["que": "a", "n": 2, "tipo": "x", "lista": ["b"]], schema))
        XCTAssertNil(SchemaCheck.problem(["que": "a", "n": nil_], schema), "lo opcional puede venir vacío")
        XCTAssertNotNil(SchemaCheck.problem([:], schema))
        XCTAssertNotNil(SchemaCheck.problem(["que": 3], schema))
        XCTAssertNotNil(SchemaCheck.problem(["que": "a", "n": .double(2.5)], schema))
        XCTAssertNotNil(SchemaCheck.problem(["que": "a", "tipo": "z"], schema))
        XCTAssertNotNil(SchemaCheck.problem(["que": "a", "lista": [1]], schema))
        XCTAssertNotNil(SchemaCheck.problem(["que": "a", "otro": "b"], schema))
        XCTAssertNotNil(SchemaCheck.problem("texto", schema))
    }
    private let nil_ = JSONValue.null
}
