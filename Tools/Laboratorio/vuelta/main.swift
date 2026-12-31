import Foundation

// Volver a la charla después de que iOS cerró la app: con lo guardado y sin lo guardado. El texto tiene que ser el mismo.
let args = CommandLine.arguments
let modelo = args[1], nombre = (modelo as NSString).lastPathComponent
let motor = LlamaEngine.shared
let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent("vuelta-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
let base = Persona.systemPrompt(customNote: "") + "\n\n" + Guion.hoy
var p = GenerationParams(maxTokens: 60, temperature: 0)
p.seed = 7
func cargar() async throws -> Double {
    await motor.unload()
    let t = Date()
    _ = try await motor.load(path: modelo, name: nombre, contextSize: 4096, gpu: false, tuning: EngineTuning())
    return Date().timeIntervalSince(t)
}
var historia: [PromptMessage] = []
_ = try await cargar()
for i in 0..<3 {
    historia.append(PromptMessage(role: .user, content: Guion.pasos[i].texto))
    let r = try await motor.generate(ChatPrompt(system: base, summary: nil, history: historia, turn: TurnContext(clock: Guion.reloj(i))), params: p, cancel: CancelFlag()) { _ in }
    historia.append(PromptMessage(role: .assistant, content: ReplySanitizer.parse(r.raw, streaming: false).visible))
}
// Como al salir: la charla queda leída y se guarda.
_ = await motor.settle(ChatPrompt(system: base, summary: nil, history: historia), maxOutput: 60, thinking: false, cancel: CancelFlag())
var t = Date()
let bytes = await motor.hibernate(to: carpeta, scope: "prueba")
let guardar = Date().timeIntervalSince(t)
let repetido = await motor.hibernate(to: carpeta, scope: "prueba")
historia.append(PromptMessage(role: .user, content: Guion.pasos[3].texto))
let pedido = ChatPrompt(system: base, summary: nil, history: historia, turn: TurnContext(clock: Guion.reloj(3)))
func contestar(_ traer: Bool, scope: String = "prueba") async throws -> (texto: String, primera: Double, reusados: Int, trajo: Int, traerMs: Double) {
    _ = try await cargar()
    let t = Date()
    let trajo = traer ? await motor.wake(from: carpeta, scope: scope) : 0
    let traerMs = Date().timeIntervalSince(t) * 1000
    let sonda = GenerationProbe(memory: false, search: false)
    let r = try await motor.generate(pedido, params: p, cancel: CancelFlag(), probe: sonda) { _ in }
    return (ReplySanitizer.parse(r.raw, streaming: false).visible, sonda.result?.firstTokenMs ?? 0, r.reusedTokens, trajo, traerMs)
}
let sin = try await contestar(false), con = try await contestar(true), ajena = try await contestar(true, scope: "otra charla")
print("RESULTADO \(nombre): guardado \(bytes / 1_048_576) MB en \(Int(guardar * 1000)) ms; guardar de nuevo sin cambios escribió \(repetido) bytes")
print("RESULTADO sin lo guardado: primera palabra \(Int(sin.primera)) ms, reutilizó \(sin.reusados) tokens")
print("RESULTADO con lo guardado: primera palabra \(Int(con.primera)) ms más \(Int(con.traerMs)) ms de traerlo, trajo \(con.trajo) y reutilizó \(con.reusados) tokens")
print("RESULTADO mismo texto: \(sin.texto == con.texto); de otra charla no se usa: \(ajena.trajo == 0)")
if sin.texto != con.texto { print("RESULTADO sin: \(sin.texto.prefix(200))\nRESULTADO con: \(con.texto.prefix(200))") }
exit(con.trajo > 0 && con.reusados > 0 && ajena.trajo == 0 && repetido == 0 ? 0 : 1)
