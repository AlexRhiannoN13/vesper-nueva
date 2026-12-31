import Foundation
import SwiftLlama
import llama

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
/// Repasa lo escrito de a un token, en un contexto limpio y sin borrador: en cada lugar, ¿el modelo solo habría elegido lo mismo?
/// Donde no, mide cuánto le faltaba al elegido: una diferencia mínima es redondeo de punto flotante por el tamaño del lote, no un error.
final class Auditor {
    let model: LlamaModel, context: LlamaContext
    init() {
        var mp = llama_model_default_params(); mp.n_gpu_layers = 0
        model = LlamaModel(path: modelo, parameters: mp)!
        var cp = llama_context_default_params(); cp.n_ctx = 4096; cp.n_batch = 256; cp.n_ubatch = 256; cp.n_outputs_max = 1
        cp.n_threads = Int32(ProcessInfo.processInfo.activeProcessorCount); cp.n_threads_batch = cp.n_threads
        context = LlamaContext(model: model, parameters: cp)!
    }
    func revisar(_ tokens: [llama_token], desde prompt: Int, params: GenerationParams) throws -> (distintos: Int, peor: Float, total: Int) {
        llama_memory_clear(llama_get_memory(context.contextPointer), true)
        let muestreo = try SamplerChain(model: model, params: params)
        let vocab = llama_vocab_n_tokens(llama_model_get_vocab(model.modelPointer))
        let lote = LlamaBatch(initialSize: 256)
        var i = 0
        while i < prompt {
            lote.reset(); let fin = min(prompt, i + 256)
            for k in i..<fin { lote.addToken(tokens[k], at: Int32(k), logits: k == prompt - 1) }
            try context.decode(batch: lote); i = fin
        }
        var distintos = 0, peor: Float = 0
        for k in prompt..<tokens.count {
            // Se compara con los frenos de repetición ya aplicados: es con esos números con los que se elige.
            guard let l = llama_get_logits_ith(context.contextPointer, -1) else { break }
            var lista = (0..<vocab).map { llama_token_data(id: $0, logit: l[Int($0)], p: 0) }
            lista.withUnsafeMutableBufferPointer { b in
                var a = llama_token_data_array(data: b.baseAddress, size: b.count, selected: -1, sorted: false)
                let copia = llama_sampler_clone(muestreo.chain)!
                llama_sampler_apply(copia, &a)
                llama_sampler_free(copia)
                let solo = a.data[Int(a.selected)]
                if solo.id != tokens[k], let suyo = (0..<a.size).first(where: { a.data[$0].id == tokens[k] }) {
                    distintos += 1; peor = max(peor, solo.logit - a.data[suyo].logit)
                }
            }
            llama_sampler_accept(muestreo.chain, tokens[k])
            lote.reset(); lote.addToken(tokens[k], at: Int32(k), logits: true); try context.decode(batch: lote)
        }
        return (distintos, peor, tokens.count - prompt)
    }
}
struct Medida: Codable {
    var distintos: Int?, peorDiferencia: Float?
    var modo: String, pedido: String, temperatura: Double, tokens: Int, segundos: Double, tokPorSegundo: Double
    var propuestos: Int, acertados: Int, vueltas: Int, tokensPorVuelta: Double, igual: Bool?, texto: String
}
var medidas: [Medida] = []
var escritos: [(fila: Int, tokens: [llama_token], prompt: Int, params: GenerationParams)] = []
var notas: [String: String] = [:]
var referencia: [String: String] = [:]

/// Qué borrador usó la última carga: si el GGUF trae capas de predicción, se miden aparte.
var usado = DraftKind.off

func correr(_ modo: String, drafting: Bool, capas: Bool = false, archivo: String?, fijo: Int?, temperatura: Double, tope: Int) async throws {
    await motor.unload()
    var ajuste = EngineTuning()
    ajuste.drafting = drafting
    ajuste.drafter = archivo
    ajuste.heads = capas
    let info = try await motor.load(path: modelo, name: nombre, contextSize: 4096, gpu: false, tuning: ajuste)
    usado = info.draft
    notas["\(modo): borrador"] = info.draft.rawValue + (info.note.map { " · " + $0 } ?? "")
    if let fijo { var paso = DraftPace(); paso.fixed = fijo; await motor.resume(paso) }
    for (clave, texto) in pedidos {
        let pedido = ChatPrompt(system: Persona.systemPrompt(customNote: ""), summary: nil, history: [PromptMessage(role: .user, content: texto)], turn: TurnContext(clock: Guion.reloj(1)))
        let sonda = GenerationProbe(memory: false, search: false)
        var p = GenerationParams(maxTokens: tope, temperature: Float(temperatura))
        p.seed = 7
        let r = try await motor.generate(pedido, params: p, cancel: CancelFlag(), probe: sonda) { _ in }
        let m = sonda.result!
        if temperatura == 0 { escritos.append((medidas.count, await motor.cachedTokens, r.promptTokens, p)) }
        let limpio = ReplySanitizer.parse(r.raw, streaming: false).visible
        let marca = "\(clave)|\(temperatura)"
        if modo == "sin" { referencia[marca] = limpio }
        let segundos = m.generationTPS.map { $0 > 0 ? Double(r.generatedTokens) / $0 : 0 } ?? 0
        let vueltas = m.draftRounds ?? r.generatedTokens
        medidas.append(Medida(distintos: nil, peorDiferencia: nil, modo: modo, pedido: clave, temperatura: temperatura, tokens: r.generatedTokens, segundos: segundos, tokPorSegundo: m.generationTPS ?? 0,
                              propuestos: r.drafted, acertados: r.draftHits, vueltas: vueltas, tokensPorVuelta: Double(r.generatedTokens) / Double(max(1, vueltas)),
                              igual: modo == "sin" ? nil : referencia[marca] == limpio, texto: limpio))
    }
    notas["\(modo): huella MB"] = String(Int(huellaMB()))
    let ritmo = await motor.measuredPace
    notas["\(modo): eligió"] = String(format: "de a uno %.1f tok/s, logrado %.1f", ritmo.plainSpeed, ritmo.speed) + " · ms por cantidad: " + ritmo.table
    try guardar()
}
func guardar() throws {
    struct Todo: Codable { var medidas: [Medida]; var notas: [String: String] }
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
    try e.encode(Todo(medidas: medidas, notas: notas)).write(to: URL(fileURLWithPath: salida))
}

let tope = args.count > 4 ? Int(args[4])! : 160
try await correr("sin", drafting: false, archivo: nil, fijo: nil, temperatura: 0, tope: tope)
try await correr("eco", drafting: true, archivo: nil, fijo: nil, temperatura: 0, tope: tope)
if let acelerador {
    for n in [1, 3] { try await correr("acelerador fijo \(n)", drafting: true, archivo: acelerador, fijo: n, temperatura: 0, tope: tope) }
    try await correr("acelerador solo", drafting: true, archivo: acelerador, fijo: nil, temperatura: 0, tope: tope)
}
if acelerador == nil { try await correr("capas solo", drafting: true, capas: true, archivo: nil, fijo: nil, temperatura: 0, tope: tope) }
let conCapas = usado == .builtin
if conCapas { for n in [1, 3] { try await correr("capas fijo \(n)", drafting: true, capas: true, archivo: nil, fijo: n, temperatura: 0, tope: tope) } }
try await correr("sin", drafting: false, archivo: nil, fijo: nil, temperatura: 0.8, tope: tope)
try await correr(conCapas ? "capas solo" : acelerador == nil ? "eco" : "acelerador solo", drafting: true, capas: conCapas, archivo: acelerador, fijo: nil, temperatura: 0.8, tope: tope)

await motor.unload()
let auditor = Auditor()
for e in escritos where medidas[e.fila].modo == "sin" || medidas[e.fila].modo.hasSuffix("solo") || medidas[e.fila].modo.hasSuffix("3") || medidas[e.fila].modo == "eco" {
    let r = try auditor.revisar(e.tokens, desde: e.prompt, params: e.params)
    medidas[e.fila].distintos = r.distintos; medidas[e.fila].peorDiferencia = r.peor
}
try guardar()
