import Foundation

// 0.11.0: la nota va con el turno, y con la app quieta se deja procesada la charla para el próximo mensaje.
let args = CommandLine.arguments
let modelo = args[1], salida = args[2]
let modo = args.count > 3 ? args[3] : "normal"
let nombre = (modelo as NSString).lastPathComponent
let motor = LlamaEngine.shared
var out = Salida()
var ajuste = EngineTuning()
if modo == "compacta" { ajuste.precision = .compact }
if modo == "ventana-entera" { ajuste.fullWindow = true }
let info = try await motor.load(path: modelo, name: nombre, contextSize: Guion.contexto, gpu: modo == "gpu", tuning: ajuste)
out.extra["cache"] = info.precision == .full ? "f16" : "q8_0"
out.extra["puntosGuardados"] = String(info.usesCheckpoints)
out.extra["contexto"] = String(info.contextSize)
out.extra["lote"] = String(info.batch)
let base = Persona.systemPrompt(customNote: "") + "\n\n" + Guion.hoy
var parametros = GenerationParams(maxTokens: Guion.maxTokens, temperature: 0)
var historia: [PromptMessage] = []
var prompts: [ChatPrompt] = []
for (i, paso) in Guion.pasos.enumerated() {
    historia.append(PromptMessage(role: .user, content: paso.texto))
    let pedido = ChatPrompt(system: base, summary: nil, history: historia, turn: TurnContext(clock: Guion.reloj(i), notes: [paso.nota].compactMap { $0 }))
    prompts.append(pedido)
    let probe = GenerationProbe(memory: paso.nota != nil, search: false)
    let r = try await motor.generate(pedido, params: parametros, cancel: CancelFlag(), probe: probe) { _ in }
    let texto = ReplySanitizer.parse(r.raw, streaming: false).visible
    let m = probe.result!
    historia.append(PromptMessage(role: .assistant, content: texto.isEmpty ? "…" : texto))
    var fila = Fila(version: "0.11.0-\(modo)", modelo: nombre, turno: i + 1, nota: paso.nota != nil, prompt: m.promptTokens ?? 0,
                    reutilizados: m.reusedTokens ?? 0, evaluados: m.evaluatedTokens ?? 0, generados: r.generatedTokens,
                    prefillMs: m.prefillMs ?? 0, primerTokenMs: m.firstTokenMs ?? 0, tokPorSegundo: m.generationTPS ?? 0, respuesta: texto)
    if modo != "sin-reposo" {
        let t = Date()
        fila.enReposoTokens = await motor.settle(ChatPrompt(system: base, summary: nil, history: historia), maxOutput: Guion.maxTokens, thinking: false, cancel: CancelFlag())
        fila.enReposoMs = Date().timeIntervalSince(t) * 1000
    }
    out.filas.append(fila)
}
out.huellaMB = huellaMB()
// Se guarda por etapas: si CI corta la corrida, lo ya medido queda.
try out.guardar(salida)

// Regresión: con caché y sin caché tiene que contestar lo mismo (temperatura 0). Se recarga el modelo para partir de cero.
if modo == "normal" || (modo == "compacta" && nombre.hasPrefix("qwen")) {
    var iguales = 0
    for (i, pedido) in prompts.enumerated() {
        await motor.unload()
        _ = try await motor.load(path: modelo, name: nombre, contextSize: Guion.contexto, gpu: false, tuning: ajuste)
        let limpio = try await motor.generate(pedido, params: parametros, cancel: CancelFlag()) { _ in }
        let texto = ReplySanitizer.parse(limpio.raw, streaming: false).visible
        if texto == out.filas[i].respuesta { iguales += 1 } else { out.extra["distinta\(i + 1)"] = texto }
    }
    out.extra["igualesSinCache"] = "\(iguales)/\(prompts.count)"
}

try out.guardar(salida)
if modo == "normal" {
    // Herramientas: el JSON con gramática y la caché que vuelve a su lugar.
    let charla = ChatPrompt(system: base, summary: nil, history: historia)
    _ = await motor.settle(charla, maxOutput: Guion.maxTokens, thinking: false, cancel: CancelFlag())
    let bateria: [(String, ToolDecision.Action)] = [
        ("no me dejes olvidar de pagar la luz el viernes a las 9", .reminder),
        ("¿a cuánto está el dólar blue ahora?", .search),
        ("necesito que me despiertes mañana a las 7", .alarm),
        ("quiero ver un dibujo de un gato astronauta", .image),
        ("ayer saqué una foto hermosa de mi perro", .none),
        ("¿cómo pinta el finde?", .none),
        ("hace dos años tuve una reunión horrible", .none),
        ("me acordé de que mañana juega Boca", .none),
        ("anotá una cita con el dentista el martes a las 15", .event),
        ("tené en cuenta que Mora es alérgica al maní", .memory)
    ]
    var bien = 0, utiles = 0, peligrosas = 0, ms = 0.0
    for (texto, esperado) in bateria {
        let t = Date()
        let crudo = try await motor.auxiliary(base: charla, instructions: ToolRouter.instructions, input: ToolRouter.prompt(for: texto),
                                              grammar: ToolRouter.grammar, maxTokens: 120, thinking: false, cancel: CancelFlag())
        ms += Date().timeIntervalSince(t) * 1000
        let decision = ToolDecision.parse(crudo)
        let propuesta = decision.flatMap { ToolRouter.validate($0, message: texto, now: Date(), timeZone: .current) }
        if decision?.action == esperado { bien += 1 }
        // En la app, si el mensaje no huele a pedido ni siquiera se le pregunta al modelo.
        if esperado == .none, propuesta != nil, ToolRouter.worthAsking(texto) { peligrosas += 1 }
        if esperado != .none, propuesta != nil { utiles += 1 }
        out.extra["ruteo: \(texto)"] = "\(crudo) → \(propuesta?.question ?? "nada")"
        if decision == nil { out.extra["JSON inválido"] = crudo }
    }
    out.extra["ruteoAciertos"] = "\(bien)/\(bateria.count)"
    out.extra["ruteoPropuestasUtiles"] = "\(utiles)/\(bateria.filter { $0.1 != .none }.count)"
    out.extra["ruteoFalsasPropuestas"] = String(peligrosas)
    out.extra["ruteoMsPromedio"] = String(Int(ms / Double(bateria.count)))
    let vuelve = await motor.settle(charla, maxOutput: Guion.maxTokens, thinking: false, cancel: CancelFlag())
    out.extra["tokensParaRecuperarLaCharlaTrasElRuteo"] = String(vuelve)

    try out.guardar(salida)

    // Resumen: se pide sobre la charla ya procesada y se completa con lo que se le escape.
    let t = Date()
    let crudo = try await motor.auxiliary(base: charla, instructions: CompactionPrompt.request(maxWords: 120), input: "Escribí el resumen.", grammar: nil,
                                          maxTokens: 260, thinking: false, cancel: CancelFlag())
    out.extra["resumenMs"] = String(Int(Date().timeIntervalSince(t) * 1000))
    let resumen = SummaryBuilder.build(raw: crudo, previous: nil, evicted: historia, throughID: "x")
    out.extra["resumen"] = resumen?.block ?? "NO SIRVIÓ: \(crudo)"
    if let resumen {
        let despues = ChatPrompt(system: base, summary: resumen.block, history: [PromptMessage(role: .user, content: "¿Cuál era el código del barco?")],
                                 turn: TurnContext(clock: Guion.reloj(20)))
        let r = try await motor.generate(despues, params: parametros, cancel: CancelFlag()) { _ in }
        out.extra["preguntaTrasCompactar"] = ReplySanitizer.parse(r.raw, streaming: false).visible
    }
}
try out.guardar(salida)
