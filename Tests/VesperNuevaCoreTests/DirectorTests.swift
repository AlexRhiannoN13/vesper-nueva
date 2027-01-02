import XCTest
@testable import VesperNuevaCore

/// El director con sus ayudantes contra un Claude de mentira: reparto, un solo límite, archivos, permisos, pausa y reanudación.
final class DirectorTests: XCTestCase {
    private var address = ""
    private var book: SpendLedger!
    private var root: URL!

    override func setUpWithError() throws {
        guard let found = ProcessInfo.processInfo.environment["VESPER_APIS"] else { throw XCTSkip("sin APIs simuladas") }
        address = found
        book = try SpendLedger(path: ":memory:")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tareas-" + UUID().uuidString)
    }
    override func tearDown() { if let root { try? FileManager.default.removeItem(at: root) } }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var _done: [String] = [], _jobs: [TaskJob] = []
        var done: [String] { lock.withLock { _done } }
        var jobs: [TaskJob] { lock.withLock { _jobs } }
        func did(_ s: String) { lock.withLock { _done.append(s) } }
        func saw(_ j: TaskJob) { lock.withLock { _jobs.append(j) } }
    }
    private static let price = Price(input: .usd(4), output: .usd(20), cached: .usd(0.2), cacheWrite: .usd(5))
    private func kit(_ seen: Seen, preference: RoutePreference = .balanced) -> TaskKit {
        var p = ProviderConfig(kind: .anthropic, id: "anthropic", address: "\(address)/anthropic/v1"), s = HybridSettings()
        p.enabled = true
        s.budget = Budget()
        s.preference = preference
        if book.funds("anthropic").isEmpty { try? book.save(Fund(provider: "anthropic", amount: .usd(20), starts: Date(timeIntervalSinceNow: -60))) }
        return TaskKit(ledger: book, provider: p, settings: s, price: { _ in Self.price }, key: { "clave-de-prueba" }, available: ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"],
                       persona: "Sos VESPER.", today: "Hoy es sábado.", zone: TimeZone(identifier: "America/Argentina/Buenos_Aires")!, patience: 5,
                       searchWeb: { _ in ToolOutput(text: "1. Clima https://ejemplo.com/clima") }, readPage: { seen.did("página \($0)"); return ToolOutput(text: "texto de la página") },
                       recall: { _ in ToolOutput(text: "nada") }, readAgenda: { _, _ in ToolOutput(text: "vacía") },
                       makeAgenda: { seen.did("agenda \($0.title)"); return ToolOutput(text: "Listo, quedó.") }, remember: { seen.did("recuerdo \($0) \($1)"); return ToolOutput(text: "Guardado.") })
    }
    private func job(_ request: String = "Resumí mis notas", permits: TaskPermits = TaskPermits(), limits: AgentLimits = AgentLimits()) throws -> TaskJob {
        var job = TaskJob(title: TaskJob.title(request), request: request, permits: permits,
                          state: AgentState(agent: "director", model: "claude-opus-5-6", effort: .medium, system: "", messages: [["role": "user", "content": .string(request)]], limits: limits))
        _ = try TaskStore.add("notas.txt", "Comprar pan y llamar a Mora.", made: false, to: &job, in: TaskStore.folder(job.id, in: root))
        return job
    }

    func testTheDirectorSplitsTheWorkAndDeliversAFile() async throws {
        let seen = Seen(), desk = TaskDesk(try job(), root: root, kit: kit(seen)) { job, _ in seen.saw(job) }
        let end = await desk.run()
        XCTAssertEqual(end.state.status, .done, end.state.outcome ?? "")
        XCTAssertEqual(Set(end.helpers.map(\.role)), [.documentos, .verificacion])
        XCTAssertTrue(end.helpers.allSatisfy { $0.state.status == .done })
        // Lo simple va al modelo más barato; lo intermedio, al del medio.
        XCTAssertEqual(end.helpers.first { $0.role == .documentos }?.state.model, "claude-haiku-5-5")
        XCTAssertEqual(end.helpers.first { $0.role == .verificacion }?.state.model, "claude-sonnet-5-6")
        XCTAssertEqual(end.plan.map(\.state), [.listo, .listo])
        let made = try XCTUnwrap(end.files.first(where: \.made))
        XCTAssertEqual(made.name, "resumen.md")
        XCTAssertTrue(try String(contentsOf: TaskStore.file(made, in: TaskStore.folder(end.id, in: root)), encoding: .utf8).contains("Comprar pan"), "lo que leyó el ayudante llegó al archivo")
        // Una sola cuenta para todos.
        XCTAssertEqual(book.task(end.id).cost, end.spent)
        XCTAssertEqual(book.task(end.id).queries, end.state.calls + end.helpers.reduce(0) { $0 + $1.state.calls })
        XCTAssertEqual(Set(book.breakdown(.agent).map(\.name)), ["director", "documentos", "verificacion"])
        XCTAssertTrue(seen.jobs.contains { $0.helpers.contains { $0.state.status == .running } }, "se ve trabajar a los ayudantes")
        XCTAssertTrue(Director.report(end).contains("resumen.md"))
        // Se guarda y se lee igual.
        let back = try XCTUnwrap(TaskStore.all(in: root).first)
        XCTAssertEqual(back.state.messages, end.state.messages)
        XCTAssertEqual(back.helpers.count, 2)
    }

    func testHelpersShareTheLimitOfTheTask() async throws {
        var limits = AgentLimits()
        limits.total = .usd(0.16)
        let end = await TaskDesk(try job(limits: limits), root: root, kit: kit(Seen())) { _, _ in }.run()
        XCTAssertLessThanOrEqual(end.spent, .usd(0.16))
        XCTAssertLessThanOrEqual(book.task(end.id).cost, .usd(0.16), "con ayudantes y todo")
        XCTAssertNotEqual(end.state.status, .running)
    }

    func testPausingInTheMiddleOfAHelperDoesNotRepeatWhatWasDone() async throws {
        let seen = Seen(), box = TaskBox()
        let desk = TaskDesk(try job(), root: root, kit: kit(seen)) { job, _ in
            seen.saw(job)
            // Se detiene cuando un ayudante ya hizo su primera vuelta.
            if job.helpers.contains(where: { $0.state.calls == 1 && $0.state.knownMessages > 0 }), !box.used { box.used = true; box.desk?.pause() }
        }
        box.desk = desk
        let paused = await desk.run()
        XCTAssertEqual(paused.state.status, .paused)
        let before = book.task(paused.id).queries
        let saved = try XCTUnwrap(TaskStore.all(in: root).first)
        let end = await TaskDesk(saved, root: root, kit: kit(seen)) { _, _ in }.run()
        XCTAssertEqual(end.state.status, .done, end.state.outcome ?? "")
        XCTAssertEqual(end.helpers.count, 2, "sigue con los mismos ayudantes")
        XCTAssertGreaterThan(before, 1)
        XCTAssertEqual(book.task(end.id).queries, end.state.calls + end.helpers.reduce(0) { $0 + $1.state.calls })
        XCTAssertEqual(end.state.calls, 3, "el director no repite su primera vuelta")
        XCTAssertGreaterThanOrEqual(end.spent, book.task(end.id).cost)
    }
    private final class TaskBox: @unchecked Sendable { var desk: TaskDesk?; var used = false }

    func testTheAgendaWaitsForAYes() async throws {
        var permits = TaskPermits()
        permits.agendaWrite = true
        let seen = Seen(), desk = TaskDesk(try job(permits: permits), root: root, kit: kit(seen)) { _, _ in }
        let waiting = await desk.run()
        XCTAssertEqual(waiting.state.status, .needsYes)
        XCTAssertTrue(waiting.state.outcome?.contains("Revisar el resumen") ?? false)
        let call = try XCTUnwrap(waiting.waiting.first)
        XCTAssertEqual(waiting.waiting.count, 1)
        XCTAssertEqual(seen.done, [])
        await desk.answer(call.id, true)
        let end = await desk.run()
        XCTAssertEqual(end.state.status, .done, end.state.outcome ?? "")
        XCTAssertEqual(seen.done, ["agenda Revisar el resumen"])
        XCTAssertTrue(end.waiting.isEmpty)
    }

    /// Crear una imagen pide el sí con su precio, cuenta en el límite de la tarea, y el director la ve de verdad.
    func testAPictureIsApprovedPaidOnceAndSeen() async throws {
        var permits = TaskPermits(), order = MediaOrder(.grokImage)
        order.size = "2k"
        permits.pictures = order
        var x = ProviderConfig(kind: .xai, id: "xai", address: "\(address)/xai/v1"), s = HybridSettings()
        x.enabled = true
        s.online = true
        s.mode = .manual
        s.budget = Budget()
        s.providers = [x]
        try book.save(Fund(provider: "xai", amount: .usd(5), starts: Date(timeIntervalSinceNow: -60)))
        let runner = CloudMediaRunner(ledger: book, key: { _ in "clave-de-prueba" }), all = s, seen = Seen()
        var kit = kit(seen)
        kit.makePicture = { prompt, order, task, _ in
            do { return .success(MadePicture(data: try await runner.image(prompt, order, settings: all, task: task), width: 1280, height: 720)) }
            catch { return .failure(error as? VesperError ?? VesperError("x", "\(error)")) }
        }
        let desk = TaskDesk(try job(permits: permits), root: root, kit: kit) { _, _ in }
        let waiting = await desk.run()
        XCTAssertEqual(waiting.state.status, .needsYes, waiting.state.outcome ?? "")
        let call = try XCTUnwrap(waiting.waiting.first)
        XCTAssertEqual(Director.describe(call, permits), "Crear una imagen con Grok Imagine 2, US$ 0,06: «Una panadería al amanecer»")
        XCTAssertNil(book.breakdown(.model).first { $0.name == MediaModel.grokImage.rawValue }, "sin el sí no se gasta")
        await desk.answer(call.id, true)
        let end = await desk.run()
        XCTAssertEqual(end.state.status, .done, end.state.outcome ?? "")
        let made = try XCTUnwrap(end.files.first(where: \.isPicture))
        XCTAssertEqual(made.name, "tapa final.jpg")
        XCTAssertEqual(made.measure, "1280×720")
        let bytes = try Data(contentsOf: TaskStore.file(made, in: TaskStore.folder(end.id, in: root)))
        XCTAssertEqual(end.state.outcome, "Vi 1 imagen de \(bytes.base64EncodedString().count) letras")
        XCTAssertEqual(book.breakdown(.model).first { $0.name == MediaModel.grokImage.rawValue }?.totals.cost, .usd(0.06))
        XCTAssertEqual(book.task(end.id).cost, end.spent, "una sola cuenta, con la imagen adentro")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(end), as: UTF8.self).contains(bytes.base64EncodedString()), "el avance guardado no lleva los bytes")
    }

    func testAPictureThatDoesNotFitIsNotAsked() async throws {
        var permits = TaskPermits(), limits = AgentLimits()
        permits.pictures = MediaOrder(.bananaPro)
        permits.helpers = true
        limits.total = .usd(0.40)
        var kit = kit(Seen())
        kit.makePicture = { _, _, _, _ in XCTFail("no tenía que pedirse"); return .failure(VesperError("x", "x")) }
        var one = try job(permits: permits, limits: limits)
        one.state.messages.append(["role": "assistant", "content": [["type": "tool_use", "id": "t1", "name": "crear_imagen", "input": ["nombre": "a", "descripcion": "b", "formato": "1:1"]]]])
        one.state.allowed["t1"] = true
        one.state.spent = .usd(0.35)
        let end = await TaskDesk(one, root: root, kit: kit) { _, _ in }.run()
        XCTAssertTrue(end.state.messages.contains { $0.text.contains("No entra en lo que le queda a la tarea") })
    }

    func testPicturesInAConversation() {
        let file = TaskFile(name: "a.jpg", characters: 0, width: 1000, height: 1000), block = TaskPicture.block(file)
        let message: JSONValue = ["role": "user", "content": [block, ["type": "tool_result", "tool_use_id": "x", "content": [["type": "text", "text": "va"], block]], ["type": "text", "text": "hola"]]]
        XCTAssertEqual(TaskPicture.weight(message).count, 2)
        XCTAssertEqual(TaskPicture.weight(message).tokens, 2 * RemoteMedia.photoCeiling(width: 1000, height: 1000))
        let sent = TaskPicture.filled(message) { $0 == file.id ? "QUJD" : nil }
        XCTAssertEqual(sent.text.components(separatedBy: "QUJD").count, 3)
        XCTAssertFalse(sent.text.contains("vesper"))
        XCTAssertTrue(TaskPicture.filled(message) { _ in nil }.text.contains("ya no está"))
        let big = TaskPicture.block(TaskFile(name: "b.jpg", characters: 0, width: 4096, height: 2048))
        XCTAssertEqual(big["source"]?["tokens"]?.int, RemoteMedia.photoCeiling(width: 1568, height: 784), "se cuenta la que se manda")
        let plain: JSONValue = ["role": "user", "content": "hola"]
        XCTAssertEqual(TaskPicture.filled(plain) { _ in nil }, plain)
        XCTAssertEqual(Director.pictureName("../tapa/final.exe"), "tapa final exe.jpg")
        XCTAssertNil(Director.pictureName("///"))
    }

    func testOnlyWhatWasAllowedIsOffered() throws {
        let none = TaskHands(searchWeb: { _ in ToolOutput(text: "") }, readPage: { _ in ToolOutput(text: "") }, recall: { _ in ToolOutput(text: "") }, readAgenda: { _, _ in ToolOutput(text: "") }, makeAgenda: { _ in ToolOutput(text: "") },
                             remember: { _, _ in ToolOutput(text: "") }, readFile: { _ in nil }, findInFiles: { _ in ToolOutput(text: "") }, writeFile: { _, _ in ToolOutput(text: "") }, setPlan: { _ in }, files: { [] }, delegate: { _, _, _, _, _ in ToolOutput(text: "") }, local: { _, _ in ToolOutput(text: "") })
        let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        func names(_ permits: TaskPermits, _ role: AgentRole? = nil) -> Set<String> { Set(Director.tools(none, permits: permits, role: role, hasLocal: false, zone: zone).map(\.spec.name)) }
        var permits = TaskPermits(web: false, memory: false, agendaRead: false, agendaWrite: false, remember: false, helpers: false)
        XCTAssertEqual(names(permits), ["ver_archivos", "leer_archivo", "buscar_en_archivos", "actualizar_plan", "guardar_archivo"])
        XCTAssertEqual(names(permits, .memoria), [])
        permits = TaskPermits(web: true, memory: true, agendaRead: true, agendaWrite: true, remember: true, helpers: true)
        for role in AgentRole.allCases {
            let all = Director.tools(none, permits: permits, role: role, hasLocal: true, zone: zone)
            XCTAssertTrue(all.allSatisfy { $0.risk == .read }, "un ayudante solo mira: \(role)")
            XCTAssertFalse(all.contains { $0.spec.name == "delegar" })
        }
        permits.pictures = MediaOrder(.grokImage)
        XCTAssertFalse(names(permits, .documentos).contains("crear_imagen"))
        let asks = Director.tools(none, permits: permits, hasLocal: true, zone: zone).filter { $0.risk == .ask }.map(\.spec.name)
        XCTAssertEqual(Set(asks), Director.asks)
    }

    /// Una página no puede hacer que se abra otra dirección que ella misma propone.
    func testOnlySeenAddressesAreOpened() async throws {
        let text = "Mirá https://uno.com/a?x=1, y (http://dos.com). Nada más."
        XCTAssertEqual(Director.links(in: text), ["https://uno.com/a?x=1", "http://dos.com"])
        XCTAssertEqual(Director.fileName(" nota.md "), "nota.md")
        for bad in ["../nota.md", "a/b.md", ".oculto.md", "nota", "virus.exe", "", "con\nsalto.md"] { XCTAssertNil(Director.fileName(bad), bad) }
    }

    func testDatesAndModels() {
        let zone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        XCTAssertEqual(Director.moment("2030-01-06T09:00", zone)?.timeIntervalSince1970, 1_893_931_200)
        XCTAssertNil(Director.moment("mañana", zone))
        XCTAssertNil(Director.day("2030-13-40", zone))
        let all = ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"]
        XCTAssertEqual(Director.model(.alta, preference: .quality, available: all, main: "claude-opus-5-6"), "claude-opus-5-6")
        XCTAssertEqual(Director.model(.media, preference: .saving, available: all, main: "claude-opus-5-6"), "claude-haiku-5-5")
        XCTAssertEqual(Director.model(.simple, preference: .quality, available: ["claude-opus-5-6"], main: "claude-opus-5-6"), "claude-opus-5-6", "si la clave no tiene otro, el mismo")
    }

    func testAClosedAppLeavesTheTaskPaused() throws {
        var one = try job()
        one.state.status = .running
        one.state.steps = [.init(kind: .model, title: "Pensando", running: true)]
        XCTAssertTrue(TaskStore.save(one, in: TaskStore.folder(one.id, in: root)))
        let back = try XCTUnwrap(TaskStore.all(in: root).first)
        XCTAssertEqual(back.state.status, .paused)
        XCTAssertTrue(back.sleeping)
        XCTAssertNil(back.state.steps.first?.running)
        TaskStore.delete(one.id, in: root)
        XCTAssertTrue(TaskStore.all(in: root).isEmpty)
    }

    // MARK: Lo sencillo, a otro proveedor

    private func peer(_ model: String = "bien", kind: ProviderKind = .groq, left: Money? = nil) throws -> (TaskPeer, TaskPeerCall) {
        var p = ProviderConfig(kind: kind, id: "otro", name: "Otro", address: "\(address)/groq/openai/v1"), s = HybridSettings()
        p.enabled = true
        p.billing = .prepaid
        p.share.files = true
        s.online = true
        s.budget = Budget()
        if book.funds("otro").isEmpty { try book.save(Fund(provider: "otro", amount: left ?? .usd(5), starts: Date(timeIntervalSinceNow: -60))) }
        let info = ModelInfo(id: model, name: "Chico", price: Price(input: .usd(1), output: .usd(2)))
        return (TaskPeer(ref: ModelRef(provider: "otro", model: model), title: "Chico de Otro"),
                TaskPeerCall(runner: HybridRunner(ledger: book, patience: 5), provider: p, model: info, settings: s, key: { _ in "clave-de-prueba" }))
    }

    func testTheDirectorHandsSimpleWorkToAnotherProvider() async throws {
        var permits = TaskPermits(), kit = kit(Seen())
        let (choice, call) = try peer()
        permits.peer = choice
        kit.peer = call
        let end = await TaskDesk(try job(permits: permits), root: root, kit: kit) { _, _ in }.run()
        XCTAssertEqual(end.state.status, .done, end.state.outcome ?? "")
        XCTAssertTrue(end.state.outcome?.contains("<respuesta de=\\\"Chico\\\">") == true || end.state.outcome?.contains("<respuesta de=\"Chico\">") == true, end.state.outcome ?? "")
        XCTAssertTrue(end.state.steps.contains { $0.title == "Pedirle a Chico de Otro: Traducilo al inglés" })
        let spent = book.month("otro").cost
        XCTAssertGreaterThan(spent, .zero)
        XCTAssertEqual(book.task(end.id).cost, end.spent, "una sola cuenta, con el otro proveedor adentro")
        XCTAssertEqual(book.breakdown(.agent).first { $0.name == "consulta" }?.totals.cost, spent)
        XCTAssertTrue(end.helpers.allSatisfy { !($0.state.offered ?? []).contains { $0.name == "consultar_otro_modelo" } }, "solo el director")
    }

    func testAnotherProviderKeepsEveryLimit() async throws {
        let (_, call) = try peer()
        func ask(_ text: String = "hola", perCall: Money? = nil, left: Money = .usd(1), with one: TaskPeerCall? = nil) async -> ToolOutput {
            await (one ?? call).ask("Resumilo", text, task: "t", call: UUID().uuidString, perCall: perCall, left: left, cancelled: { false })
        }
        // Lo que le queda a la tarea y lo que se deja por vuelta mandan, y una clave no sale.
        for out in [await ask(left: .zero), await ask(left: Money(nano: 1000)), await ask(perCall: Money(nano: 1000)), await ask("mi clave es sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123456789")] {
            XCTAssertTrue(out.failed, out.text)
            XCTAssertEqual(out.cost, .zero)
        }
        XCTAssertEqual(book.month("otro").queries, 0, "nada salió")
        // Con poco margen se achica la respuesta, y nunca se aparta más de lo que queda.
        let tight = await ask(left: .usd(0.002))
        XCTAssertFalse(tight.failed, tight.text)
        XCTAssertLessThanOrEqual(tight.cost, .usd(0.002))
        // Si falla, lo cuenta y la tarea sigue.
        let (_, broken) = try peer("caido")
        let bad = await ask(with: broken)
        XCTAssertTrue(bad.failed)
        XCTAssertTrue(bad.text.contains("Hacelo vos"))
        // Uno que piensa sin techo no se usa.
        var loose = call
        loose.model = ModelInfo(id: "bien", name: "Suelto", price: call.model.price)
        loose.model.capsThinking = false
        loose.model.thinks = true
        loose.model.efforts = [.low, .high]
        let no = await ask(with: loose)
        XCTAssertTrue(no.failed && no.text.contains("techo"), no.text)
    }

    func testAnotherProviderNeedsItsPermissions() throws {
        var p = ProviderConfig(kind: .groq, name: "Otro"), permits = TaskPermits()
        func why(_ past: Bool = false) -> String? { TaskPeer.blocked(p, permits: permits, pastTalk: past) }
        XCTAssertNotNil(why(), "apagado")
        p.enabled = true
        p.share.files = false
        XCTAssertNotNil(why(), "sin permiso para archivos")
        p.share.files = true
        XCTAssertNil(why())
        permits.memory = true
        p.share.memory = false
        XCTAssertNotNil(why(), "sin permiso para recuerdos")
        p.share.memory = true
        XCTAssertNil(why())
        p.share.pastChats = false
        XCTAssertNotNil(why(true), "la memoria trae otras charlas")
        permits.agendaRead = true
        XCTAssertNotNil(why(), "la agenda no viaja a otro")
        // Una tarea guardada por una versión anterior se abre igual.
        let old = try JSONDecoder().decode(TaskPermits.self, from: Data(#"{"web":true,"memory":false,"agendaRead":false,"agendaWrite":false,"remember":false,"helpers":true}"#.utf8))
        XCTAssertNil(old.peer)
    }
}
