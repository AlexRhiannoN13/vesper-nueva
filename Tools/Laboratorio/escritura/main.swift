import Foundation

// Velocidad al escribir, con el motor de la app. Mismo pedido, con y sin borrador. A temperatura 0 el texto tiene que ser idéntico.
// Uso: Motor <modelo.gguf> <acelerador.gguf | -> <salida.json>
let args = CommandLine.arguments
let modelo = args[1], acelerador = args[2] == "-" ? nil : args[2], salida = args[3]
let nombre = (modelo as NSString).lastPathComponent
let motor = LlamaEngine.shared
let pagado = """
El faro de Punta Nébula se encendió por primera vez el 3 de agosto de 1911. Lo diseñó la ingeniera Clara Ibáñez y lo construyeron cuarenta y dos obreros en catorce meses. La torre mide 31 metros, tiene 186 escalones y una linterna de luz ámbar que se ve a 24 millas náuticas. En 1954 un temporal arrancó la cúpula y estuvo apagado once días. Desde 1988 funciona sin farero, aunque Ramiro Sosa, nieto del último, sube todos los jueves a limpiar los cristales. En 2019 la provincia lo declaró monumento histórico y abrió la escalera a las visitas, los sábados de 10 a 16.
"""
let pedidos: [(String, String)] = [
    ("charla", "Hoy tuve un día pesado en el trabajo y llegué sin ganas de nada. ¿Qué me recomendás para despejarme un rato?"),
    ("explicar", "Explicame en tres párrafos cómo funciona un motor de combustión interna, para alguien que no sabe nada de mecánica."),
    ("lista", "Armame una lista de compras para un asado de ocho personas, con cantidades aproximadas, y después los pasos para prender el fuego."),
    ("resumir", "Resumí este texto en cinco puntos y copiá textual la frase donde se nombra a Ramiro:\n\n" + pagado),
    ("código", "Escribí en Swift una función que reciba un arreglo de enteros y devuelva los tres más grandes, con un comentario breve y un ejemplo de uso.")
]
struct Medida: Codable {
    var modo: String, pedido: String, temperatura: Double, tokens: Int, segundos: Double, tokPorSegundo: Double
    var propuestos: Int, acertados: Int, vueltas: Int, tokensPorVuelta: Double, igual: Bool?, texto: String
}
var medidas: [Medida] = []
var notas: [String: String] = [:]
var referencia: [String: String] = [:]

func correr(_ modo: String, drafting: Bool, archivo: String?, fijo: Int?, temperatura: Double, tope: Int) async throws {
    await motor.unload()
    var ajuste = EngineTuning()
    ajuste.drafting = drafting
    ajuste.drafter = archivo
    let info = try await motor.load(path: modelo, name: nombre, contextSize: 4096, gpu: false, tuning: ajuste)
    notas["\(modo): borrador"] = info.draft.rawValue + (info.note.map { " · " + $0 } ?? "")
    if let fijo { var paso = DraftPace(); paso.fixed = fijo; await motor.resume(paso) }
    for (clave, texto) in pedidos {
        let pedido = ChatPrompt(system: Persona.systemPrompt(customNote: ""), summary: nil, history: [PromptMessage(role: .user, content: texto)], turn: TurnContext(clock: Guion.reloj(1)))
        let sonda = GenerationProbe(memory: false, search: false)
        var p = GenerationParams(maxTokens: tope, temperature: Float(temperatura))
        p.seed = 7
        let r = try await motor.generate(pedido, params: p, cancel: CancelFlag(), probe: sonda) { _ in }
        let m = sonda.result!
        let limpio = ReplySanitizer.parse(r.raw, streaming: false).visible
        let marca = "\(clave)|\(temperatura)"
        if modo == "sin" { referencia[marca] = limpio }
        let segundos = m.generationTPS.map { $0 > 0 ? Double(r.generatedTokens) / $0 : 0 } ?? 0
        let vueltas = m.draftRounds ?? r.generatedTokens
        medidas.append(Medida(modo: modo, pedido: clave, temperatura: temperatura, tokens: r.generatedTokens, segundos: segundos, tokPorSegundo: m.generationTPS ?? 0,
                              propuestos: r.drafted, acertados: r.draftHits, vueltas: vueltas, tokensPorVuelta: Double(r.generatedTokens) / Double(max(1, vueltas)),
                              igual: modo == "sin" ? nil : referencia[marca] == limpio, texto: limpio))
    }
    notas["\(modo): huella MB"] = String(Int(huellaMB()))
    let ritmo = await motor.measuredPace
    notas["\(modo): eligió"] = ritmo.fixed == nil ? "\(ritmo.bestChoice) (" + zip(DraftPace.choices, ritmo.arms).map { "\($0): \(String(format: "%.1f", $1.speed))" }.joined(separator: ", ") + ")" : "fijo"
    struct Todo: Codable { var medidas: [Medida]; var notas: [String: String] }
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
    try e.encode(Todo(medidas: medidas, notas: notas)).write(to: URL(fileURLWithPath: salida))
}

let tope = args.count > 4 ? Int(args[4])! : 160
try await correr("sin", drafting: false, archivo: nil, fijo: nil, temperatura: 0, tope: tope)
try await correr("eco", drafting: true, archivo: nil, fijo: nil, temperatura: 0, tope: tope)
if let acelerador {
    for n in [1, 2, 3, 5] { try await correr("acelerador fijo \(n)", drafting: true, archivo: acelerador, fijo: n, temperatura: 0, tope: tope) }
    try await correr("acelerador solo", drafting: true, archivo: acelerador, fijo: nil, temperatura: 0, tope: tope)
}
try await correr("sin", drafting: false, archivo: nil, fijo: nil, temperatura: 0.8, tope: tope)
try await correr(acelerador == nil ? "eco" : "acelerador solo", drafting: true, archivo: acelerador, fijo: nil, temperatura: 0.8, tope: tope)
