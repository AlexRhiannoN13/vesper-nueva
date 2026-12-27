import Foundation

// 0.10.17: la nota de memoria se suma al primer sistema, como hacía AppModel.run.
let args = CommandLine.arguments
let modelo = args[1], salida = args[2]
let nombre = (modelo as NSString).lastPathComponent
let motor = LlamaEngine.shared
var out = Salida()
_ = try await motor.load(path: modelo, name: nombre, contextSize: Guion.contexto, gpu: false)
let base = Persona.systemPrompt(customNote: "")
var historia: [PromptMessage] = []
for (i, paso) in Guion.pasos.enumerated() {
    historia.append(PromptMessage(role: .user, content: paso.texto))
    let sistema = paso.nota.map { base + "\n\n" + $0 } ?? base
    let probe = GenerationProbe(memory: paso.nota != nil, search: false)
    let r = try await motor.generate(system: sistema, history: historia, params: GenerationParams(maxTokens: Guion.maxTokens, temperature: 0),
                                     clock: Guion.reloj(i), cancel: CancelFlag(), probe: probe) { _ in }
    let texto = ReplySanitizer.parse(r.raw, streaming: false).visible
    let m = probe.result!
    out.filas.append(Fila(version: "0.10.17", modelo: nombre, turno: i + 1, nota: paso.nota != nil, prompt: m.promptTokens ?? 0,
                          reutilizados: m.reusedTokens ?? 0, evaluados: m.evaluatedTokens ?? 0, generados: r.generatedTokens,
                          prefillMs: m.prefillMs ?? 0, primerTokenMs: m.firstTokenMs ?? 0, tokPorSegundo: m.generationTPS ?? 0, respuesta: texto))
    historia.append(PromptMessage(role: .assistant, content: texto.isEmpty ? "…" : texto))
}
out.huellaMB = huellaMB()
try out.guardar(salida)
