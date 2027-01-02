import XCTest
@testable import VesperNuevaCore

final class HybridRouteTests: XCTestCase {
    private func candidate(_ id: String, out: Double = 10, ceiling: Double = 0.05, expires: Int? = nil, priority: Int = 3, memory: Bool = false, favorites: [String] = [], seconds: Double? = nil) -> RouteCandidate {
        var p = ProviderConfig(kind: .custom, id: id, name: id, address: "https://\(id).com/v1")
        p.priority = priority
        p.share.memory = memory
        p.favorites = favorites
        return RouteCandidate(provider: p, model: ModelInfo(id: "m-\(id)", name: id, price: Price(input: .usd(1), output: .usd(out))), ceiling: .usd(ceiling), expiresIn: expires, seconds: seconds)
    }
    private func settings(_ mode: BrainMode = .automatic, _ preference: RoutePreference = .balanced) -> HybridSettings {
        var s = HybridSettings()
        s.online = true
        s.mode = mode
        s.preference = preference
        return s
    }
    private func names(_ d: RouteDecision) -> [String] { if case .remote(let list, _) = d { return list.map(\.provider.id) }; return [] }
    private func isLocal(_ d: RouteDecision) -> Bool { if case .local = d { return true }; return false }
    private let hard = "Analizá a fondo las ventajas y desventajas de estas dos arquitecturas y armame un plan paso a paso para migrar"

    func testDifficulty() {
        func level(_ t: String) -> TaskGauge.Level { TaskGauge.read(t).level }
        for easy in ["Hola, ¿cómo andás?", "gracias!", "¿Qué hora es en Madrid?", "¿cuál es la capital de Perú?", "contame un chiste"] { XCTAssertEqual(level(easy), .simple, easy) }
        for middle in ["Escribime un mail corto para pedir turno con el dentista", "Explicame qué es la inflación", "corregime este texto: ayer fuimo a la plasa"] { XCTAssertEqual(level(middle), .medium, middle) }
        for tough in [hard, "Haceme una función en Python que lea un JSON y arme un índice", "```\nfunc x() {}\n```\n¿por qué no compila?", "Compará estos dos contratos y evaluá los riesgos"] { XCTAssertEqual(level(tough), .hard, tough) }
        XCTAssertEqual(TaskGauge.read("resumí", attachedCharacters: 20_000).level, .hard)
        XCTAssertTrue(TaskGauge.read("mi clave es hunter2!").secret)
        XCTAssertTrue(TaskGauge.read("¿qué le regalo a mi vieja?").personal)
        for theme in ["Analizá a fondo las ventajas y desventajas de lo que venimos hablando", "¿Cómo hacemos un bucle en Python?", "supongamos que hay dos servidores"] { XCTAssertFalse(TaskGauge.read(theme).personal, theme) }
        for life in ["analizá lo que hablamos de mi hermana", "¿a dónde fuimos en enero?", "ayer cambié de trabajo"] { XCTAssertTrue(TaskGauge.read(life).personal, life) }
    }

    func testNothingLeavesInLocalOrWithTheMasterSwitchOff() {
        let task = TaskGauge.read(hard), list = [candidate("a")]
        XCTAssertTrue(isLocal(Router.choose(task, settings: settings(.local), state: RouteState(), candidates: list)))
        var off = settings(.manual)
        off.online = false
        XCTAssertTrue(isLocal(Router.choose(task, settings: off, state: RouteState(), candidates: list)))
        XCTAssertTrue(isLocal(Router.choose(task, settings: settings(.manual), state: RouteState(connected: false), candidates: list)))
        XCTAssertTrue(isLocal(Router.choose(TaskGauge.read("analizá en detalle esta clave: sk-" + "abcdefghijklmnopqrstuvwx"), settings: settings(.manual), state: RouteState(), candidates: list)))
        guard case .blocked = Router.choose(task, settings: settings(.local), state: RouteState(hasLocal: false), candidates: list) else { return XCTFail("sin modelo local hay que decirlo") }
    }

    func testAutomaticKeepsTheEasyAndThePrivateAtHome() {
        let list = [candidate("a")]
        XCTAssertTrue(isLocal(Router.choose(TaskGauge.read("hola"), settings: settings(), state: RouteState(), candidates: list)))
        XCTAssertEqual(names(Router.choose(TaskGauge.read(hard), settings: settings(), state: RouteState(), candidates: list)), ["a"])
        let mine = TaskGauge.read("Analizá a fondo mi relación con mi hermano y armame un plan para hablar con él")
        XCTAssertTrue(isLocal(Router.choose(mine, settings: settings(), state: RouteState(), candidates: list)), "es personal y ese proveedor no tiene permiso")
        XCTAssertEqual(names(Router.choose(mine, settings: settings(), state: RouteState(), candidates: list + [candidate("b", memory: true)])), ["b"])
        XCTAssertTrue(isLocal(Router.choose(TaskGauge.read(hard), settings: settings(), state: RouteState(hasFiles: true), candidates: list)))
        XCTAssertTrue(isLocal(Router.choose(TaskGauge.read(hard), settings: settings(), state: RouteState(), candidates: [], refused: "tope")))
        XCTAssertEqual(names(Router.choose(TaskGauge.read("hola"), settings: settings(), state: RouteState(hasLocal: false), candidates: list)), ["a"])
    }

    func testMiddlingWorkUsesCreditThatIsAboutToExpire() {
        let middle = TaskGauge.read("Explicame qué es la inflación")
        XCTAssertTrue(isLocal(Router.choose(middle, settings: settings(), state: RouteState(), candidates: [candidate("a")])))
        XCTAssertEqual(names(Router.choose(middle, settings: settings(), state: RouteState(), candidates: [candidate("a", expires: 4)])), ["a"])
        XCTAssertTrue(isLocal(Router.choose(middle, settings: settings(.automatic, .saving), state: RouteState(), candidates: [candidate("a", expires: 4)])))
        XCTAssertEqual(names(Router.choose(middle, settings: settings(.automatic, .quality), state: RouteState(), candidates: [candidate("a")])), ["a"])
        XCTAssertEqual(names(Router.choose(middle, settings: settings(), state: RouteState(strained: true), candidates: [candidate("a")])), ["a"])
    }

    func testOrder() {
        func order(_ list: [RouteCandidate], _ wanted: Int = 4) -> [String] { Router.ranked(list, wanted: wanted).map(\.provider.id) }
        XCTAssertEqual(order([candidate("caro", ceiling: 0.9), candidate("barato", ceiling: 0.1)]), ["barato", "caro"])
        XCTAssertEqual(order([candidate("flojo", out: 0.5, expires: 2), candidate("bueno")]), ["bueno", "flojo"], "primero que alcance")
        XCTAssertEqual(order([candidate("prioridad", priority: 1), candidate("vence", ceiling: 0.9, expires: 3, priority: 5)]), ["vence", "prioridad"])
        XCTAssertEqual(order([candidate("veinte", expires: 20), candidate("cinco", expires: 5), candidate("treinta", expires: 30)]), ["cinco", "veinte", "treinta"])
        XCTAssertEqual(order([candidate("segundo", priority: 2), candidate("primero", ceiling: 0.9, priority: 1)]), ["primero", "segundo"])
        XCTAssertEqual(order([candidate("lento", seconds: 9), candidate("rapido", seconds: 1)]), ["rapido", "lento"])
        XCTAssertEqual(order([candidate("a", favorites: ["otro"]), candidate("b")]), ["b"], "con favoritos, lo demás no se elige")
        XCTAssertEqual(order([candidate("a"), candidate("a"), candidate("b")]).count, 2, "el suplente es de otro proveedor")
    }

    // MARK: Identidad y permisos

    func testTheLocalPersonaDidNotChange() {
        XCTAssertEqual(Persona.system.utf8.count, 958, "el texto local es idéntico al de la 0.13.0")
        XCTAssertTrue(Persona.system.hasPrefix("Sos VESPER, una asistente que piensa y conversa entera en este iPhone."))
        XCTAssertFalse(Persona.remoteSystem.contains("no salen de acá"), "afuera eso sería mentira")
        for line in Persona.system.split(separator: "\n").dropFirst() { XCTAssertTrue(Persona.remoteSystem.contains(line), String(line)) }
    }

    private func source(_ history: [PromptMessage], memory: String? = nil) -> RemoteContext.Source {
        RemoteContext.Source(history: history, customNote: "llamame Capi", clock: "Hora: 10", notes: [], memory: memory, memories: memory == nil ? 0 : 2, today: "Hoy es viernes.")
    }
    private func chat(_ turns: Int) -> [PromptMessage] {
        (0..<turns).flatMap { [PromptMessage(role: .user, content: "pregunta \($0)"), PromptMessage(role: .assistant, content: "respuesta \($0)")] } + [PromptMessage(role: .user, content: "¿y ahora?")]
    }
    private func whole(_ p: RemotePrompt) -> String { p.system + p.turns.map(\.content).joined() }

    func testOnlyWhatIsAllowedTravels() throws {
        var share = SharePolicy()
        let (prompt, sent) = try RemoteContext.build(source(chat(10), memory: "Mora le teme a la oscuridad"), share: share, maxTokens: 6000)
        XCTAssertFalse(whole(prompt).contains("Capi"))
        XCTAssertFalse(whole(prompt).contains("Mora"))
        XCTAssertEqual(sent.history, 6)
        XCTAssertFalse(whole(prompt).contains("pregunta 6"))
        XCTAssertTrue(whole(prompt).contains("pregunta 7"))
        XCTAssertEqual(sent.kept.count, 3)
        XCTAssertTrue(sent.line.contains("2 recuerdos"))
        XCTAssertEqual(prompt.turns.last?.role, .user)
        XCTAssertTrue(prompt.turns.last?.content.hasSuffix("¿y ahora?") ?? false)
        share.memory = true
        share.notes = true
        share.history = 0
        let (open, receipt) = try RemoteContext.build(source(chat(10), memory: "Mora le teme a la oscuridad"), share: share, maxTokens: 6000)
        XCTAssertTrue(whole(open).contains("Capi") && whole(open).contains("Mora"))
        XCTAssertEqual(receipt.history, 0)
        XCTAssertEqual(open.turns.count, 1)
    }

    func testSecretsStayHome() throws {
        var history = chat(2)
        history[0].content = "mi clave del banco es 4829ab!"
        let (prompt, _) = try RemoteContext.build(source(history), share: SharePolicy(), maxTokens: 6000)
        XCTAssertFalse(whole(prompt).contains("4829"))
        XCTAssertTrue(whole(prompt).contains(RemoteContext.hidden))
        XCTAssertThrowsError(try RemoteContext.build(source([PromptMessage(role: .user, content: "¿es segura la clave sk-" + "abcdefghijklmnopqrstuvwx?")]), share: SharePolicy(), maxTokens: 6000))
    }

    func testTheSummaryReplacesWhatItCovers() throws {
        var from = source(chat(4))
        from.summary = "Resumen: hablaron de faros."
        from.summaryCovers = 6
        let (prompt, sent) = try RemoteContext.build(from, share: SharePolicy(), maxTokens: 6000)
        XCTAssertTrue(sent.summary)
        XCTAssertEqual(sent.history, 2)
        XCTAssertTrue(prompt.system.contains("faros"))
        XCTAssertFalse(whole(prompt).contains("pregunta 2"))
        // Un presupuesto corto deja afuera lo más viejo, nunca la pregunta.
        let long = (0..<6).map { PromptMessage(role: $0 % 2 == 0 ? .user : .assistant, content: String(repeating: "x", count: 3000)) } + [PromptMessage(role: .user, content: "corta")]
        let (tight, _) = try RemoteContext.build(source(long), share: SharePolicy(), maxTokens: 2500)
        XCTAssertTrue(tight.turns.last?.content.hasSuffix("corta") ?? false)
        XCTAssertLessThanOrEqual(tight.roughTokens, 2600)
    }

    func testOldFilesDoNotSlipOut() throws {
        var thread = ChatThread()
        thread.messages = [ChatMessage(id: "a", role: .user, text: "mirá esto", files: [ChatFile(name: "sueldo.pdf", pages: 1, text: "GANO MIL", keptChars: 8, totalChars: 8)]),
                           ChatMessage(id: "b", role: .assistant, text: "Listo."), ChatMessage(id: "n", role: .notice, text: "aviso"), ChatMessage(id: "c", role: .user, text: "¿y?")]
        let closed = RemoteContext.history(thread, through: "c", files: false).map(\.content).joined()
        XCTAssertFalse(closed.contains("MIL") || closed.contains("sueldo") || closed.contains("aviso"))
        XCTAssertTrue(RemoteContext.history(thread, through: "c", files: true).map(\.content).joined().contains("GANO MIL"))
    }
}
