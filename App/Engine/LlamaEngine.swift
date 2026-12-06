import Foundation
import SwiftLlama
import llama

// Motor GGUF. Adaptado de ASTRA R0.10 (LlamaEngine.swift: carga con GPU/CPU, contexto con tamaños de respaldo,
// reutilización del prefijo ya procesado, lotes de 256, decodificador UTF-8, freno al ir a segundo plano).
// Sacado: LoRA, visión, MLX, ChatML/Qwen propio, presupuesto de razonamiento y el modo CPU en segundo plano.

/// Cancelación compartida entre la pantalla y el motor.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// iOS no deja usar Metal con la app en segundo plano: si pasa a segundo plano, el motor corta antes del próximo lote.
final class ComputeGate: @unchecked Sendable {
    static let shared = ComputeGate()
    private let lock = NSLock()
    private var allowed = true
    var gpuAllowed: Bool { lock.lock(); defer { lock.unlock() }; return allowed }
    func set(_ value: Bool) { lock.lock(); allowed = value; lock.unlock() }
}

struct LoadedModel: Sendable, Equatable {
    var path: String
    var name: String
    var family: PromptFamily
    /// El contexto que entró de verdad (puede ser menor que el pedido).
    var contextSize: Int
    var requestedContext: Int
    var gpu: Bool
    var requestedGPU: Bool
    var note: String?
    /// Build 3: si el GGUF admite el pensamiento real de Gemma 4 (plantilla + tokens del vocabulario).
    var thinking: ThinkingSupport = .unsupported("Sin comprobar.")
}

/// Lo que se ve mientras genera (todo contado por el motor).
struct GenerationProgress: Sendable {
    var raw: String
    var generated: Int
    var thinkingTokens: Int
    var inThought: Bool
}

struct GenerationParams: Sendable {
    var maxTokens: Int
    var temperature: Float
    var topP: Float = EngineSettings.topP
    var topK: Int32 = EngineSettings.topK
}

struct GenerationOutcome: Sendable {
    var raw: String
    var promptTokens: Int
    var reusedTokens: Int
    var generatedTokens: Int
    var tokensPerSecond: Double
    /// stop | length | cancelled | context | background
    var finish: String
    var droppedMessages: Int
    var elapsedMs: Int
    /// Build 3
    var thinking: Bool = false
    var thinkingTokens: Int = 0
    var firstVisibleMs: Int? = nil
    var thinkingCapped: Bool = false
}

actor LlamaEngine {
    static let shared = LlamaEngine()

    private var model: LlamaModel?
    private var context: LlamaContext?
    private var batch: LlamaBatch?
    private var processed: [llama_token] = []
    private var loaded: LoadedModel?
    private let batchSize = 256

    var current: LoadedModel? { loaded }

    func unload() {
        batch = nil
        context = nil
        model = nil
        processed = []
        loaded = nil
    }

    /// Carga el GGUF (o no hace nada si ya está cargado con los mismos parámetros).
    @discardableResult
    func load(path: String, name: String, contextSize: Int, gpu: Bool) throws -> LoadedModel {
        if let loaded, loaded.path == path, loaded.requestedGPU == gpu, loaded.requestedContext == contextSize, context != nil {
            return loaded
        }
        unload()
        guard FileManager.default.fileExists(atPath: path) else {
            throw VesperError("archivo_ausente", "El archivo del modelo ya no está. Importalo de nuevo en Modelos.")
        }
        LlamaBackend.initialize()
        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0
        #else
        modelParams.n_gpu_layers = gpu ? 999 : 0
        #endif
        guard let m = LlamaModel(path: path, parameters: modelParams) else {
            throw VesperError("carga_fallida", "No se pudo cargar el modelo. Puede faltar memoria o el archivo no es compatible con este motor.")
        }
        let family = PromptFamily.detect(architecture: m.metaValue(forKey: "general.architecture"),
                                         name: m.metaValue(forKey: "general.name") ?? name,
                                         sizeLabel: m.metaValue(forKey: "general.size_label"),
                                         fileName: (path as NSString).lastPathComponent)
        // ¿Admite pensar? Se mira la plantilla de chat que trae el GGUF y que los tokens existan en el vocabulario.
        let thinkingSupport = ThinkingSupport.evaluate(family: family, chatTemplate: m.metaValue(forKey: "tokenizer.chat_template")) {
            m.tokenize(text: $0, addBos: false, special: true).count == 1
        }
        let trained = Int(m.trainedContextSize())
        let first = trained > 0 ? min(contextSize, trained) : contextSize
        var sizes = [first]
        if first > 4096 { sizes.append(4096) }
        if first > 2048 { sizes.append(2048) }
        for size in sizes {
            var params = llama_context_default_params()
            params.n_ctx = UInt32(size)
            params.n_batch = UInt32(batchSize)
            params.n_ubatch = UInt32(batchSize)
            #if targetEnvironment(simulator)
            let useGPU = false
            #else
            let useGPU = gpu
            #endif
            if useGPU {
                // Igual que ASTRA con Metal: 1 hilo de CPU, memoria de la charla y operaciones en GPU.
                params.n_threads = 1
                params.offload_kqv = true
                params.op_offload = true
            } else {
                params.n_threads = Int32(max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
                params.offload_kqv = false
                params.op_offload = false
            }
            params.n_threads_batch = params.n_threads
            if let created = LlamaContext(model: m, parameters: params) {
                if useGPU { created.setAbortCallback { !ComputeGate.shared.gpuAllowed } }
                model = m
                context = created
                batch = LlamaBatch(initialSize: Int32(batchSize))
                let real = Int(created.contextSize())
                let note = real != contextSize ? "Pediste \(contextSize) de contexto; entró \(real)." : nil
                let info = LoadedModel(path: path, name: name, family: family, contextSize: real, requestedContext: contextSize,
                                       gpu: useGPU, requestedGPU: gpu, note: note, thinking: thinkingSupport)
                loaded = info
                return info
            }
        }
        throw VesperError("contexto_fallido", "El modelo cargó pero no entró la memoria de la charla, ni con 2048 tokens. Probá un contexto menor o un modelo más chico.")
    }

    // MARK: Prompt

    private func render(_ messages: [PromptMessage], model: LlamaModel, family: PromptFamily,
                        thinking: Bool, clock: String?, prefill: String?) -> String {
        switch family {
        case .gemma4(let edge):
            return Gemma4Template.render(messages, edge: edge, thinking: thinking, clock: clock, prefill: prefill)
        case .native:
            // Otros modelos: la plantilla del GGUF. El reloj va al final del sistema y el prefijo de «Retomar» después
            // del comienzo del turno del asistente.
            var list = messages
            if let clock, let first = list.first, first.role == .system {
                list[0] = PromptMessage(role: .system, content: first.content + "\n\n" + clock)
            }
            let mapped = list.map { m -> LlamaChatMessage in
                let role: LlamaChatMessage.Role = m.role == .system ? .system : (m.role == .assistant ? .assistant : .user)
                return LlamaChatMessage(role: role, content: Gemma4Template.neutralize(m.content))
            }
            return model.applyChatTemplate(to: mapped, addAssistant: true) + (prefill.map(Gemma4Template.neutralize) ?? "")
        }
    }

    private func tokenize(_ text: String, model: LlamaModel) -> [llama_token] {
        let bos = model.string(from: model.bosToken())
        let needsBos = model.shouldAddBos() && (bos.isEmpty || !text.hasPrefix(bos))
        return model.tokenize(text: text, addBos: needsBos, special: true)
    }

    // MARK: Generación

    /// - Parameters:
    ///   - thinking: se pidió «Pensar antes de responder» (se usa solo si el modelo lo admite).
    ///   - clock: turno de sistema con fecha y hora, calculado al enviar.
    ///   - prefill: «Retomar»: texto ya confirmado con el que empieza el turno del modelo.
    func generate(system: String, history: [PromptMessage], params: GenerationParams, thinking: Bool = false,
                  clock: String? = nil, prefill: String? = nil, cancel: CancelFlag,
                  onProgress: @escaping @Sendable (GenerationProgress) -> Void) throws -> GenerationOutcome {
        guard let model, let context, let batch, let loaded else {
            throw VesperError("sin_modelo", "No hay un modelo cargado.")
        }
        let started = Date()
        let think = thinking && loaded.thinking.isSupported
        let plan = GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: params.maxTokens, thinking: think)
        let systemForRun = think ? PensarBrief.append(system) : system
        let (messages, dropped) = PromptBuilder.fit(system: systemForRun, history: history, budget: plan.promptBudget) {
            self.tokenize(self.render($0, model: model, family: loaded.family, thinking: think, clock: clock, prefill: prefill), model: model).count
        }
        let tokens = tokenize(render(messages, model: model, family: loaded.family, thinking: think, clock: clock, prefill: prefill), model: model)
        guard !tokens.isEmpty else { throw VesperError("prompt_vacio", "No se pudo armar el mensaje para el modelo.") }
        guard tokens.count < loaded.contextSize - 8 else {
            throw VesperError("contexto_lleno", "El mensaje no entra en el contexto. Abrí un chat nuevo o subí el contexto en Configuración.")
        }

        // Reutilizar lo ya procesado (el historial anterior no se vuelve a calcular).
        var common = 0
        let shared = min(processed.count, tokens.count)
        while common < shared && processed[common] == tokens[common] { common += 1 }
        if common == tokens.count { common -= 1 }   // el último token se decodifica para tener logits
        if common < processed.count {
            if common <= 0 || !context.clearKVCacheFromPosition(Int32(common)) {
                context.clearKVCache()
                common = 0
            }
            processed = Array(processed.prefix(common))
        }
        let reused = processed.count
        try feed(Array(tokens[processed.count...]), context: context, batch: batch, cancel: cancel)
        let promptDone = Date()

        let sampling = LlamaSamplingConfig(temperature: params.temperature, seed: UInt32.random(in: 1...UInt32.max),
                                           topP: params.topP, topK: params.topK, minKeep: 1,
                                           grammarConfig: nil, repetitionPenaltyConfig: nil)
        let sampler = try LlamaSampler(config: sampling, model: model)
        var decoder = UTF8StreamDecoder()
        var meter = ThinkingMeter()
        var raw = ""
        var generated = 0
        var finish = "length"
        var capped = false
        func elapsed() -> Int { Int(Date().timeIntervalSince(started) * 1000) }
        do {
            while true {
                // Topes: sin pensar, el máximo de respuesta como siempre. Pensando, la respuesta conserva su máximo
                // y el pensamiento tiene su propio tope (GenerationBudget).
                if think {
                    if meter.answerTokens >= plan.answer || generated >= plan.total { break }
                    if capped {
                        let visibleEmpty = ReplySanitizer.parse(raw, streaming: true).visible.isEmpty
                        if ThoughtBudget.shouldStop(alreadyCapped: true, backInThought: meter.inThought,
                                                     answerTokens: meter.answerTokens, visibleEmpty: visibleEmpty) {
                            break
                        }
                    }
                } else if generated >= params.maxTokens { break }
                if cancel.isCancelled { finish = "cancelled"; break }
                if !ComputeGate.shared.gpuAllowed { finish = "background"; break }
                if processed.count >= loaded.contextSize - 1 { finish = "context"; break }
                if think && meter.inThought && meter.thinkingTokens >= plan.thinking {
                    // El pensamiento llegó a su tope: se cierra con el token real de Gemma 4 y sigue la respuesta.
                    let close = model.tokenize(text: "<channel|>", addBos: false, special: true)
                    try feed(close, context: context, batch: batch, cancel: cancel)
                    raw += "<channel|>"
                    meter.forceClose()
                    capped = true
                    continue
                }
                let token = sampler.sample(context: context)
                if model.isEogToken(token) { finish = "stop"; break }
                // renderSpecial: true → los marcadores de Gemma 4 llegan como texto y el limpiador los saca
                // (con false, un pensamiento podría llegar sin marcas y verse como respuesta).
                let bytes = model.pieceBytes(from: token, renderSpecial: true)
                try feed([token], context: context, batch: batch, cancel: cancel)
                generated += 1
                let piece = decoder.append(bytes)
                meter.add(piece: piece, elapsedMs: elapsed())
                if !piece.isEmpty {
                    raw += piece
                    onProgress(GenerationProgress(raw: raw, generated: generated, thinkingTokens: meter.thinkingTokens, inThought: meter.inThought))
                    if piece.contains(">"), ReplySanitizer.parse(raw, streaming: true).ended { finish = "stop"; break }
                }
            }
        } catch let error as VesperError where error.code == "cancelado" {
            finish = "cancelled"
        }
        raw += decoder.finish()
        let genSeconds = Date().timeIntervalSince(promptDone)
        let tps = genSeconds > 0.001 ? Double(generated) / genSeconds : 0
        return GenerationOutcome(raw: raw, promptTokens: tokens.count, reusedTokens: reused, generatedTokens: generated,
                                 tokensPerSecond: tps.isFinite ? (tps * 10).rounded() / 10 : 0, finish: finish,
                                 droppedMessages: dropped, elapsedMs: elapsed(), thinking: think,
                                 thinkingTokens: meter.thinkingTokens, firstVisibleMs: meter.firstVisibleMs, thinkingCapped: capped)
    }

    /// Decodifica en lotes. Si Metal corta (segundo plano) o falla, la memoria de la charla se limpia entera.
    private func feed(_ chunk: [llama_token], context: LlamaContext, batch: LlamaBatch, cancel: CancelFlag) throws {
        var pending = chunk
        while !pending.isEmpty {
            if cancel.isCancelled { throw VesperError("cancelado", "Detenido.") }
            let count = min(batchSize, pending.count)
            batch.reset()
            for offset in 0..<count {
                batch.addToken(pending[offset], at: Int32(processed.count + offset), logits: offset == pending.count - 1)
            }
            do {
                try context.decode(batch: batch)
            } catch {
                context.clearKVCache()
                processed = []
                if !ComputeGate.shared.gpuAllowed {
                    throw VesperError("segundo_plano", "La respuesta se cortó porque la app pasó a segundo plano.")
                }
                throw VesperError("decodificacion_fallida", "El motor no pudo procesar el mensaje (posible falta de memoria).")
            }
            processed.append(contentsOf: pending.prefix(count))
            pending.removeFirst(count)
        }
    }
}
