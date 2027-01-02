import Foundation
import SwiftLlama
import llama

// Motor GGUF. Adaptado de ASTRA R0.10 (LlamaEngine.swift: carga con GPU/CPU, contexto con tamaños de respaldo,
// reutilización del prefijo ya procesado, lotes de 256, decodificador UTF-8, freno al ir a segundo plano).
// 0.11: la caché sobrevive a la hora, los recuerdos y las búsquedas; puntos guardados para Gemma (ventana) y Qwen 3.5 (recurrente);
// memoria de la charla compacta cuando hace falta; pedidos internos que no la ensucian.
// Sacado: LoRA, visión, MLX, ChatML/Qwen propio, presupuesto de razonamiento y el modo CPU en segundo plano.

/// Cancelación compartida entre la pantalla y el motor.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// iOS no deja usar Metal con la app en segundo plano: ahí el motor corta antes del próximo lote.
/// Con el Centro de control o un cartel del sistema encima, la app sigue adelante: el motor espera y después sigue donde estaba.
final class ComputeGate: @unchecked Sendable {
    enum State { case open, paused, closed }
    static let shared = ComputeGate()
    private let lock = NSLock()
    private var state = State.open
    /// El lote que ya empezó se puede terminar. Solo se corta en segundo plano.
    var gpuAllowed: Bool { current != .closed }
    var current: State { lock.lock(); defer { lock.unlock() }; return state }
    func set(_ value: State) { lock.lock(); state = value; lock.unlock() }

    /// Se llama antes de cada lote.
    func hold(_ cancel: CancelFlag) {
        while current == .paused, !cancel.isCancelled { Thread.sleep(forTimeInterval: 0.02) }
    }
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
    /// Si el GGUF admite el pensamiento real de Gemma 4.
    var thinking: ThinkingSupport = .unsupported("Sin comprobar.")
    /// Ruta del mmproj con el que se cargó, si la visión quedó lista.
    var projector: String? = nil
    var vision: Bool = false
    /// Qwen 3.5 y 3.8: el pensamiento se cierra aparte. Gemma no lo usa.
    var qwen35: Bool = false
    /// Cómo quedó la caché de la charla en esta carga.
    var precision: KVPrecision = .full
    var batch: Int = 256
    /// El modelo no puede deshacer lo procesado token a token: se usan puntos guardados.
    var usesCheckpoints: Bool = false
    /// Estimado de la memoria de la charla, en bytes.
    var estimatedKV: Int64 = 0
    /// Contexto más grande que entraría cómodo, si se pudo calcular.
    var suggestedContext: Int? = nil
    /// 0.12: con qué borrador escribe de a varios tokens.
    var draft: DraftKind = .off
}

/// Lo que cambia cómo se carga. Todo tiene un valor de fábrica que mira la memoria real del iPhone.
struct EngineTuning: Equatable, Sendable {
    /// `nil` = automático: precisión completa si entra, compacta si no.
    var precision: KVPrecision? = nil
    /// Ventana deslizante entera (como la 0.10.17). Gasta mucha más memoria en Gemma; queda para comparar.
    var fullWindow: Bool = false
    /// 0.12: escribir de a varios tokens cuando rinde. Lo que se escribe lo elige siempre el modelo.
    var drafting: Bool = true
    /// Archivo del acelerador de Gemma 4, si hay.
    var drafter: String? = nil
    /// 0.12: usar las capas de predicción que trae el propio GGUF (Qwen 3.5 y 3.8 de 9B).
    var heads: Bool = true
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
    var minP: Float = 0.02
    /// Frena repeticiones largas dentro de la respuesta (DRY). No castiga palabras sueltas.
    var antiRepeat: Bool = true
    /// Semilla fija solo para medir.
    var seed: UInt32? = nil
}

struct GenerationOutcome: Sendable {
    var raw: String
    var promptTokens: Int
    var reusedTokens: Int
    var generatedTokens: Int
    var tokensPerSecond: Double
    /// stop | length | cancelled | context | background | repeticion
    var finish: String
    var droppedMessages: Int
    var elapsedMs: Int
    /// Build 3
    var thinking: Bool = false
    var thinkingTokens: Int = 0
    var firstVisibleMs: Int? = nil
    var thinkingCapped: Bool = false
    /// Cuánto del lugar para el prompt se usó: decide si conviene compactar.
    var promptBudget: Int = 0
    /// 0.12: propuestos por el borrador y cuántos acertó.
    var drafted: Int = 0
    var draftHits: Int = 0
}

/// Cadena de muestreo propia: el envoltorio no expone min-p ni DRY.
final class SamplerChain {
    let chain: UnsafeMutablePointer<llama_sampler>

    init(model: LlamaModel, params: GenerationParams, grammar: String? = nil) throws {
        guard let vocab = llama_model_get_vocab(model.modelPointer),
              let created = llama_sampler_chain_init(llama_sampler_chain_default_params()) else {
            throw VesperError("muestreo_fallido", "No se pudo preparar el muestreo del modelo.")
        }
        chain = created
        if let grammar {
            guard let rules = llama_sampler_init_grammar(vocab, grammar, "root") else {
                llama_sampler_free(created)
                throw VesperError("gramatica_invalida", "El motor no aceptó la gramática interna.")
            }
            llama_sampler_chain_add(chain, rules)
        }
        if params.antiRepeat, grammar == nil {
            let texts: [String] = ["\n", ":", "\"", "*"]
            let marks: [UnsafeMutablePointer<CChar>?] = texts.map { (text: String) in strdup(text) }
            defer { marks.forEach { free($0) } }
            var pointers: [UnsafePointer<CChar>?] = marks.map { UnsafePointer($0) }
            llama_sampler_chain_add(chain, llama_sampler_init_dry(vocab, 0.5, 1.75, 8, 1024, &pointers, pointers.count))
        }
        if params.temperature <= 0 {
            llama_sampler_chain_add(chain, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(chain, llama_sampler_init_top_k(params.topK))
            llama_sampler_chain_add(chain, llama_sampler_init_top_p(params.topP, 1))
            if params.minP > 0 { llama_sampler_chain_add(chain, llama_sampler_init_min_p(params.minP, 1)) }
            llama_sampler_chain_add(chain, llama_sampler_init_temp(params.temperature))
            llama_sampler_chain_add(chain, llama_sampler_init_dist(params.seed ?? UInt32.random(in: 1...UInt32.max)))
        }
    }

    deinit { llama_sampler_free(chain) }

    /// - Parameter index: qué salida del último lote. -1 = la última.
    func sample(_ context: LlamaContext, at index: Int = -1) -> llama_token { llama_sampler_sample(chain, context.contextPointer, Int32(index)) }
}

actor LlamaEngine {
    static let shared = LlamaEngine()

    private var model: LlamaModel?
    private var context: LlamaContext?
    private var batch: LlamaBatch?
    private var processed: [llama_token] = []
    private var loaded: LoadedModel?
    private var vision: OpaquePointer?
    private var batchSize = 256
    /// Puntos guardados de la parte que no se puede recortar (ventana deslizante o estado recurrente).
    private struct Checkpoint { var count: Int; var data: Data }
    private var checkpoints: [Checkpoint] = []
    private var window = 0
    private var recurrent = false
    private var restoredCheckpoint = false
    private var tuning = EngineTuning()
    /// Lo que quedó procesado de antemano después de la última respuesta.
    private var settled = 0

    // 0.12: borradores.
    private var drafter: Drafter?
    private var heads: HeadDrafter?
    private var draftKind: DraftKind = .off
    private var pace = DraftPace()
    private var echo = EchoDraft()
    /// Lo que el modelo grande «pensaba» en la última salida. Lo necesita el acelerador.
    private var hidden: [Float] = []
    /// Lo más que se propone por vuelta: también fija cuántas salidas reserva el motor.
    private static let draftLimit = DraftPace.limit

    /// Lo medido con este modelo, para seguir desde ahí la próxima vez.
    var measuredPace: DraftPace { pace }
    /// Lo que está leído ahora. Solo para comprobar el motor desde Tools/Laboratorio.
    var cachedTokens: [llama_token] { processed }
    func resume(_ saved: DraftPace) { pace = saved }

    /// Se borró una charla: lo leído de ella no queda en la memoria.
    func clear() { if let context { forget(context) } }
    /// Metal no se recupera de un error en el mismo contexto: la próxima carga lo arma de nuevo.
    private var broken = false

    var current: LoadedModel? { loaded }

    func unload() {
        // El acelerador usa la memoria del modelo grande: se va primero.
        broken = false
        drafter = nil
        heads = nil
        draftKind = .off
        pace = DraftPace()
        echo = EchoDraft()
        hidden = []
        if let vision { mtmd_free(vision) }
        vision = nil
        batch = nil
        context = nil
        model = nil
        processed = []
        checkpoints = []
        settled = 0
        loaded = nil
    }

    /// Carga el GGUF (o no hace nada si ya está cargado con los mismos parámetros).
    @discardableResult
    func load(path: String, name: String, contextSize: Int, gpu: Bool, projector: String? = nil, tuning: EngineTuning = EngineTuning()) throws -> LoadedModel {
        if let loaded, loaded.path == path, loaded.requestedGPU == gpu, loaded.requestedContext == contextSize,
           loaded.projector == projector, tuning == self.tuning, context != nil, !broken {
            return loaded
        }
        let learned = broken ? pace : nil
        unload()
        if let learned { pace = learned }
        self.tuning = tuning
        guard FileManager.default.fileExists(atPath: path) else {
            throw VesperError("archivo_ausente", "El archivo del modelo ya no está. Importalo de nuevo en Modelos.")
        }
        EngineLog.shared.listen()
        LlamaBackend.initialize()
        EngineLog.shared.listen()
        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0
        #else
        modelParams.n_gpu_layers = gpu ? 999 : 0
        #endif
        // Si el archivo no las trae, no cambia nada.
        modelParams.load_mtp = tuning.drafting && tuning.heads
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
        window = Int(max(0, llama_model_n_swa(m.modelPointer)))
        recurrent = llama_model_is_recurrent(m.modelPointer) || llama_model_is_hybrid(m.modelPointer)
        // La memoria libre se mira con el modelo ya mapeado: es lo que queda de verdad para la charla.
        let bytes = Int64((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0)
        let shape = Self.shape(of: m, window: window)
        let physical = DeviceInfo.physicalMemory
        let big = physical >= 7_500_000_000
        let room = min(DeviceInfo.availableMemory(), physical * 8 / 10 - bytes)
        let plan = LoadPlan.choose(shape: shape, requested: contextSize, trained: trained, available: room > 0 ? room : nil,
                                   preference: tuning.precision, bigDevice: big)
        let suggested = room > 0 ? LoadPlan.suggestion(shape: shape, trained: trained, available: room, choices: EngineSettings.contextChoices, bigDevice: big) : nil
        batchSize = plan.batch
        var attempts: [(size: Int, precision: KVPrecision)] = [(plan.context, plan.precision)]
        if plan.precision == .full { attempts.append((plan.context, .compact)) } else { attempts.append((plan.context, .full)) }
        for size in [4096, 2048] where size < plan.context { attempts.append((size, .compact)); attempts.append((size, .full)) }
        for attempt in attempts {
            let size = attempt.size
            var params = llama_context_default_params()
            params.n_ctx = UInt32(size)
            params.n_batch = UInt32(batchSize)
            params.n_ubatch = UInt32(batchSize)
            params.swa_full = tuning.fullWindow
            // Sin esto, el motor reserva lugar para las probabilidades de todo el lote: con vocabularios de 250.000 palabras son unos 500 MB.
            params.n_outputs_max = UInt32(1 + (tuning.drafting ? Self.draftLimit : 0))
            // Qwen 3.5 guarda un estado que no se deshace solo: estas copias permiten volver unos pocos tokens.
            params.n_rs_seq = recurrent && tuning.drafting ? UInt32(Self.draftLimit) : 0
            if attempt.precision == .compact {
                params.type_k = GGML_TYPE_Q8_0
                params.type_v = GGML_TYPE_Q8_0
            }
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
                var note = real < min(contextSize, trained > 0 ? trained : contextSize) ? "Pediste \(contextSize) de contexto; entró \(real)." : nil
                var sees = false
                if let projector, FileManager.default.fileExists(atPath: projector) {
                    var params = mtmd_context_params_default()
                    params.use_gpu = useGPU
                    params.warmup = false
                    params.print_timings = false
                    params.n_threads = 2
                    if let ctx = mtmd_init_from_file(projector, m.modelPointer, params), mtmd_support_vision(ctx) {
                        vision = ctx
                        sees = true
                    } else {
                        note = [note, "El mmproj no se pudo usar: las fotos no se van a ver."].compactMap { $0 }.joined(separator: " ")
                    }
                }
                draftKind = !tuning.drafting ? .off : (!recurrent || llama_n_rs_seq(created.contextPointer) > 0) ? .echo : .off
                if tuning.drafting, let file = tuning.drafter, FileManager.default.fileExists(atPath: file) {
                    do {
                        let size = ((try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? NSNumber)?.int64Value ?? 0
                        let left = min(DeviceInfo.availableMemory(), physical * 8 / 10 - bytes - LoadPlan.kvBytes(shape, context: attempt.size, precision: attempt.precision, batch: batchSize) - LoadPlan.compute)
                        guard LoadPlan.acceleratorFits(bytes: size, available: left) else {
                            throw VesperError("acelerador_sin_lugar", "El acelerador no entra en la memoria que queda (\(ByteFormat.short(max(0, left)))).")
                        }
                        drafter = try Drafter(path: file, target: created.contextPointer, targetModel: m.modelPointer, gpu: useGPU, threads: params.n_threads)
                        draftKind = .assistant
                    } catch {
                        note = [note, ((error as? VesperError)?.message ?? "El acelerador no se pudo usar.") + " Se sigue sin él."].compactMap { $0 }.joined(separator: " ")
                    }
                }
                if draftKind == .echo, tuning.heads, llama_model_n_layer_nextn(m.modelPointer) == 1 {
                    // Una capa más, con su propia memoria. Si no hay lugar de sobra, se sigue como siempre.
                    let left = min(DeviceInfo.availableMemory(), physical * 8 / 10 - bytes - LoadPlan.kvBytes(shape, context: attempt.size, precision: attempt.precision, batch: batchSize) - LoadPlan.compute)
                    if LoadPlan.acceleratorFits(bytes: bytes / Int64(max(1, shape.layers)), available: left),
                       let made = try? HeadDrafter(model: m, target: created.contextPointer, gpu: useGPU, threads: params.n_threads, batchSize: min(batchSize, 128)) {
                        heads = made
                        draftKind = .builtin
                    }
                }
                let info = LoadedModel(path: path, name: name, family: family, contextSize: real, requestedContext: contextSize,
                                       gpu: useGPU, requestedGPU: gpu, note: note, thinking: thinkingSupport, projector: sees ? projector : nil, vision: sees,
                                       qwen35: QwenThink.matches(name: m.metaValue(forKey: "general.name") ?? name, fileName: (path as NSString).lastPathComponent),
                                       precision: attempt.precision, batch: batchSize,
                                       usesCheckpoints: recurrent || (window > 0 && !tuning.fullWindow),
                                       estimatedKV: LoadPlan.kvBytes(shape, context: real, precision: attempt.precision, batch: batchSize),
                                       suggestedContext: suggested, draft: draftKind)
                loaded = info
                return info
            }
        }
        throw VesperError("contexto_fallido", "El modelo cargó pero no entró la memoria de la charla, ni con 2048 tokens. Probá un contexto menor o un modelo más chico.")
    }

    /// Datos del GGUF para estimar la memoria de la charla. En Gemma 4 las capas no son todas iguales: es una aproximación.
    private static func shape(of model: LlamaModel, window: Int) -> ModelShape {
        let arch = model.metaValue(forKey: "general.architecture") ?? ""
        func number(_ key: String) -> Int? { model.metaValue(forKey: "\(arch).\(key)").flatMap(Int.init) }
        let layers = Int(model.nLayer())
        let heads = max(1, Int(model.nHead()))
        let head = number("attention.key_length") ?? Int(model.nEmbed()) / heads
        let shared = number("attention.shared_kv_layers") ?? 0
        let windowed = window > 0 ? (layers - shared) * 5 / 6 : 0
        return ModelShape(fileBytes: 0, layers: layers, kvPerLayer: max(1, Int(model.nHeadKV())) * head,
                          windowLayers: windowed, window: window, sharedLayers: shared)
    }

    // MARK: Prompt

    private func render(_ messages: [PromptMessage], model: LlamaModel, family: PromptFamily,
                        thinking: Bool, clock: String?, prefill: String?, qwen35: Bool = false) -> String {
        switch family {
        case .gemma4(let edge):
            return Gemma4Template.render(messages, edge: edge, thinking: thinking, clock: clock, prefill: prefill)
        case .native:
            // Otros modelos: la plantilla del GGUF. Lo de este turno va adentro del último mensaje, no en el primer sistema:
            // así lo ya procesado de la charla sigue sirviendo. En Qwen 3.5 y 3.8, con Pensar apagado, el <think> queda cerrado.
            let rendered = native(messages, model: model, block: clock, open: true) + (prefill.map(Gemma4Template.neutralize) ?? "")
            return qwen35 && !thinking ? QwenThink.suppress(rendered) : rendered
        }
    }

    private func native(_ messages: [PromptMessage], model: LlamaModel, block: String?, open: Bool) -> String {
        let mapped = NativePrompt.arrange(messages, block: block).map { m -> LlamaChatMessage in
            let role: LlamaChatMessage.Role = m.role == .system ? .system : (m.role == .assistant ? .assistant : .user)
            return LlamaChatMessage(role: role, content: Gemma4Template.neutralize(m.content))
        }
        return model.applyChatTemplate(to: mapped, addAssistant: open)
    }

    /// Los turnos que van a estar iguales en el próximo mensaje: sin la hora, sin notas y sin abrir el turno del modelo.
    private func stable(_ messages: [PromptMessage], model: LlamaModel, loaded: LoadedModel, thinking: Bool) -> [llama_token] {
        guard !messages.isEmpty else { return [] }
        switch loaded.family {
        case .gemma4: return tokenize(Gemma4Template.turns(messages, thinking: thinking), model: model)
        case .native: return tokenize(native(messages, model: model, block: nil, open: false), model: model)
        }
    }

    private func tokenize(_ text: String, model: LlamaModel) -> [llama_token] {
        let bos = model.string(from: model.bosToken())
        let needsBos = model.shouldAddBos() && (bos.isEmpty || !text.hasPrefix(bos))
        return model.tokenize(text: text, addBos: needsBos, special: true)
    }

    // MARK: Caché de la charla

    private func forget(_ context: LlamaContext) {
        context.clearKVCache()
        processed = []
        checkpoints = []
        settled = 0
        hidden = []
        heads?.reset()
    }

    private func saveCheckpoint(_ context: LlamaContext) {
        guard loaded?.usesCheckpoints == true, !processed.isEmpty, checkpoints.last?.count != processed.count else { return }
        let flags = llama_state_seq_flags(LLAMA_STATE_SEQ_FLAGS_PARTIAL_ONLY)
        let size = llama_state_seq_get_size_ext(context.contextPointer, 0, flags)
        guard size > 0, size < 700_000_000 else { return }
        var data = Data(count: size)
        let written = data.withUnsafeMutableBytes { raw in
            llama_state_seq_get_data_ext(context.contextPointer, raw.bindMemory(to: UInt8.self).baseAddress, size, 0, flags)
        }
        guard written == size else { return }
        checkpoints.removeAll { $0.count >= processed.count }
        checkpoints.append(Checkpoint(count: processed.count, data: data))
        // Dos alcanzan: el del turno anterior y el de ahora. Si son pesados, uno.
        let limit = size > 220_000_000 ? 1 : 2
        if checkpoints.count > limit { checkpoints.removeFirst(checkpoints.count - limit) }
    }

    /// Deja la caché en los primeros `target` tokens, o en menos si no se puede. Nunca deja un estado a medias.
    private func rewind(to target: Int, context: LlamaContext) {
        guard target < processed.count else { return }
        if target <= 0 { forget(context); return }
        // Qwen 3.5: si lo que sobra son los tokens del último lote chico, alcanza con sus copias.
        if recurrent, processed.count - target <= Int(llama_n_rs_seq(context.contextPointer)), context.clearKVCacheFromPosition(Int32(target)) {
            processed.removeLast(processed.count - target)
            checkpoints.removeAll { $0.count > target }
            return
        }
        let memory = llama_get_memory(context.contextPointer)
        let minimum = Int(llama_memory_seq_pos_min(memory, 0))
        let slides = tuning.fullWindow ? 0 : window
        if PrefixReuse.canTrim(to: target, processed: processed.count, minimum: minimum, window: slides, recurrent: recurrent),
           context.clearKVCacheFromPosition(Int32(target)) {
            processed.removeLast(processed.count - target)
            checkpoints.removeAll { $0.count > target }
            return
        }
        guard let count = PrefixReuse.checkpoint(checkpoints.map(\.count), common: target),
              let saved = checkpoints.first(where: { $0.count == count }) else { forget(context); return }
        let flags = llama_state_seq_flags(LLAMA_STATE_SEQ_FLAGS_PARTIAL_ONLY)
        let read = saved.data.withUnsafeBytes { raw in
            llama_state_seq_set_data_ext(context.contextPointer, raw.bindMemory(to: UInt8.self).baseAddress, saved.data.count, 0, flags)
        }
        guard read == saved.data.count, context.clearKVCacheFromPosition(Int32(count)) else { forget(context); return }
        processed.removeLast(processed.count - count)
        checkpoints.removeAll { $0.count > count }
        restoredCheckpoint = true
    }

    /// Lleva la caché a `tokens`, reutilizando el comienzo igual. Devuelve cuántos no hubo que procesar.
    private func sync(_ tokens: [llama_token], stable: Int, context: LlamaContext, batch: LlamaBatch, cancel: CancelFlag,
                      reused: ((Int) -> Void)? = nil) throws -> Int {
        restoredCheckpoint = false
        var common = PrefixReuse.common(processed, tokens)
        // Hace falta procesar al menos un token para tener de dónde muestrear.
        if common == tokens.count { common -= 1 }
        rewind(to: common, context: context)
        let kept = processed.count
        reused?(kept)
        if loaded?.usesCheckpoints == true, stable > processed.count, stable < tokens.count {
            try feed(Array(tokens[processed.count..<stable]), context: context, batch: batch, cancel: cancel)
            saveCheckpoint(context)
        }
        try feed(Array(tokens[processed.count...]), context: context, batch: batch, cancel: cancel)
        return kept
    }

    /// Con la app quieta, deja procesada la charla tal como va a empezar el próximo mensaje. Se corta apenas se escribe otro.
    @discardableResult
    func settle(_ prompt: ChatPrompt, maxOutput: Int, thinking: Bool, cancel: CancelFlag) -> Int {
        guard let model, let context, let batch, let loaded, !cancel.isCancelled, ComputeGate.shared.gpuAllowed else { return 0 }
        let think = thinks(thinking, loaded)
        let budget = GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: maxOutput, thinking: think).promptBudget
        let (messages, dropped) = PromptBuilder.fit(system: prompt.system, pinned: prompt.pinned, history: prompt.history, budget: budget) {
            self.stable($0, model: model, loaded: loaded, thinking: think).count
        }
        // Si ya se están cayendo mensajes, el próximo prompt va a empezar distinto: no tiene sentido adelantarse.
        guard dropped == 0 else { return 0 }
        let tokens = stable(messages, model: model, loaded: loaded, thinking: think)
        guard !tokens.isEmpty, tokens.count < loaded.contextSize - 8 else { return 0 }
        let common = PrefixReuse.common(processed, tokens)
        if common == tokens.count, processed.count == common { settled = common; return 0 }
        rewind(to: common, context: context)
        let before = processed.count
        do { try feed(Array(tokens[processed.count...]), context: context, batch: batch, cancel: cancel) } catch { return processed.count - before }
        saveCheckpoint(context)
        settled = processed.count
        return processed.count - before
    }

    // MARK: Guardar lo procesado

    /// Escribe en disco lo que ya está leído de la charla, para no leerla de nuevo si iOS cierra la app. No usa la GPU.
    /// - Returns: bytes escritos, o 0 si no valía la pena.
    @discardableResult
    func hibernate(to folder: URL, scope: String) -> Int64 {
        guard let context, let loaded, !processed.isEmpty else { return 0 }
        // Lo último lleva la hora y los recuerdos de ese mensaje, que en el próximo ya no van a estar: se guarda desde el punto estable.
        if loaded.usesCheckpoints, settled != processed.count {
            guard let stable = checkpoints.last?.count else { return 0 }
            rewind(to: stable, context: context)
        }
        guard processed.count >= KVSnapshot.minimumTokens, !processed.contains(where: { $0 < 0 }) else { return 0 }
        let files = KVSnapshot.files(in: folder)
        var header = KVSnapshot(engine: LlamaBuild.id, model: KVSnapshot.fingerprint(loaded.path), scope: scope, context: loaded.contextSize,
                                precision: loaded.precision, tokens: processed.count, content: KVSnapshot.content(processed), bytes: 0)
        // Entrar y salir de la app sin charlar no gasta la memoria del teléfono: son cientos de MB.
        if let kept = KVSnapshot.load(in: folder), kept.holds(header), FileManager.default.fileExists(atPath: files.state.path) { return 0 }
        KVSnapshot.remove(in: folder)
        let written = llama_state_seq_save_file(context.contextPointer, files.state.path, 0, processed, processed.count)
        guard written > 0 else { KVSnapshot.remove(in: folder); return 0 }
        header.bytes = Int64(written)
        guard header.save(in: folder) else { KVSnapshot.remove(in: folder); return 0 }
        return Int64(written)
    }

    /// Trae lo guardado si es de este modelo, de esta charla y con estos ajustes. Si algo no coincide, no se usa.
    @discardableResult
    func wake(from folder: URL, scope: String) -> Int {
        guard let context, let loaded, processed.isEmpty, let header = KVSnapshot.load(in: folder) else { return 0 }
        guard header.engine == LlamaBuild.id, header.model == KVSnapshot.fingerprint(loaded.path), header.scope == scope,
              header.context == loaded.contextSize, header.precision == loaded.precision, header.tokens < loaded.contextSize else { return 0 }
        var tokens = [llama_token](repeating: 0, count: header.tokens)
        var count = 0
        let read = llama_state_seq_load_file(context.contextPointer, KVSnapshot.files(in: folder).state.path, 0, &tokens, tokens.count, &count)
        guard read > 0, count == header.tokens, KVSnapshot.content(tokens) == header.content else { forget(context); return 0 }
        processed = tokens
        saveCheckpoint(context)
        settled = count
        return count
    }

    private func thinks(_ wanted: Bool, _ loaded: LoadedModel) -> Bool { wanted && (loaded.thinking.isSupported || loaded.qwen35) }

    /// Cuántos tokens ocupa cada mensaje del historial, y cuántos el sistema con el resumen. Para decidir si se compacta.
    func measure(_ prompt: ChatPrompt, maxOutput: Int, thinking: Bool) -> (each: [Int], fixed: Int, budget: Int)? {
        guard let model, let loaded else { return nil }
        let think = thinks(thinking, loaded)
        let head = [PromptMessage(role: .system, content: prompt.system)] + prompt.pinned
        let each = prompt.history.map { tokenize(Gemma4Template.neutralize($0.content), model: model).count + 8 }
        return (each, stable(head, model: model, loaded: loaded, thinking: think).count,
                GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: maxOutput, thinking: think).promptBudget)
    }

    /// Pedido interno (clasificar, resumir). Se apoya en lo que ya está procesado y al terminar vuelve atrás:
    /// la caché de la charla queda como estaba.
    /// - Parameter base: la charla. `nil` = el pedido no la necesita y se arma aparte (pierde la caché).
    func auxiliary(base: ChatPrompt?, instructions: String, input: String, grammar: String?, maxTokens: Int, thinking: Bool,
                   cancel: CancelFlag) throws -> String {
        guard let model, let context, let batch, let loaded else { throw VesperError("sin_modelo", "No hay un modelo cargado.") }
        let think = thinks(thinking, loaded)
        let budget = max(256, loaded.contextSize - maxTokens - 32)
        let ask = PromptMessage(role: .user, content: input)
        let system = base?.system ?? instructions
        let block = base == nil ? nil : instructions
        func build(_ messages: [PromptMessage]) -> String {
            // Con Pensar prendido el modelo abriría un pensamiento: el prefijo vacío lo salta.
            render(messages, model: model, family: loaded.family, thinking: think, clock: block, prefill: think && !loaded.qwen35 ? "" : nil, qwen35: false)
                + (loaded.qwen35 ? "<think>\n\n</think>\n\n" : "")
        }
        let (messages, _) = PromptBuilder.fit(system: system, pinned: base?.pinned ?? [], history: (base?.history ?? []) + [ask], budget: budget) {
            self.tokenize(build($0), model: model).count
        }
        let tokens = tokenize(build(messages), model: model)
        guard !tokens.isEmpty, tokens.count < loaded.contextSize - 8 else { throw VesperError("contexto_lleno", "El pedido interno no entró.") }
        let fixed = PrefixReuse.common(stable(Array(messages.dropLast()), model: model, loaded: loaded, thinking: think), tokens)
        defer { rewind(to: min(fixed, processed.count), context: context) }
        _ = try sync(tokens, stable: fixed, context: context, batch: batch, cancel: cancel)
        var writer = Writer(try SamplerChain(model: model, params: GenerationParams(maxTokens: maxTokens, temperature: 0, antiRepeat: grammar == nil), grammar: grammar))
        var decoder = UTF8StreamDecoder()
        var raw = ""
        for _ in 0..<maxTokens {
            if cancel.isCancelled { throw VesperError("cancelado", "Detenido.") }
            if !ComputeGate.shared.gpuAllowed { throw VesperError("segundo_plano", "La app pasó a segundo plano.") }
            if processed.count >= loaded.contextSize - 1 { break }
            if writer.ready.isEmpty { try write(&writer, model: model, context: context, batch: batch, cancel: cancel) }
            guard let token = writer.take(), !model.isEogToken(token) else { break }
            raw += decoder.append(model.pieceBytes(from: token, renderSpecial: true))
            if ReplySanitizer.parse(raw, streaming: true).ended { break }
        }
        return raw + decoder.finish()
    }

    // MARK: Escribir

    /// Los tokens ya elegidos por el modelo, en orden. El último de `ready` (o `last`, si no queda ninguno) todavía no está en la caché.
    private struct Writer {
        let sampler: SamplerChain
        var ready: ArraySlice<llama_token> = []
        var last: llama_token?
        var drafted = 0
        var hits = 0
        var rounds = 0

        init(_ sampler: SamplerChain) { self.sampler = sampler }

        mutating func take() -> llama_token? {
            guard let token = ready.popFirst() else { return nil }
            last = token
            return token
        }
    }

    /// Elige los próximos tokens: uno, o varios si el borrador acierta.
    private func write(_ writer: inout Writer, model: LlamaModel, context: LlamaContext, batch: LlamaBatch, cancel: CancelFlag) throws {
        guard let last = writer.last else {
            // Recién se procesó el mensaje: la salida ya está.
            writer.ready = [writer.sampler.sample(context)]
            remember(context, row: -1)
            return
        }
        let room = Int(context.contextSize()) - processed.count - 2
        func clock() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
        let began = clock()
        var guesses: [llama_token] = [], asked = 0
        if draftKind != .off {
            let open = pace.begin(room: room, draftCosts: drafter != nil || heads != nil)
            if open > 0 {
                echo.track(processed)
                let repeated = echo.propose(after: processed, last: last, limit: open)
                if !repeated.isEmpty {
                    for token in repeated {
                        let verdict = pace.weigh(token: token, confidence: nil)
                        if verdict != .stop { guesses.append(token) }
                        if verdict != .more { break }
                    }
                } else if let drafter {
                    guesses = drafter.propose(after: last, at: processed.count, hidden: hidden, limit: open) { token, confidence in
                        asked += 1
                        return pace.weigh(token: token, confidence: confidence)
                    }
                } else if let heads {
                    guesses = heads.propose(after: last, at: processed.count, limit: open) { token, confidence in
                        asked += 1
                        return pace.weigh(token: token, confidence: confidence)
                    }
                }
            }
        }
        let checking = clock()
        if cancel.isCancelled { throw VesperError("cancelado", "Detenido.") }
        let start = processed.count
        try decode([last] + guesses, everyOutput: true, followed: false, context: context, batch: batch)
        var chosen: [llama_token] = []
        var hits = 0
        for index in 0...guesses.count {
            let token = writer.sampler.sample(context, at: index)
            chosen.append(token)
            guard index < guesses.count, token == guesses[index], !model.isEogToken(token) else { break }
            hits += 1
        }
        remember(context, row: hits)
        heads?.follow([last] + guesses.prefix(hits), from: start, target: context.contextPointer)
        if hits < guesses.count { try trim(to: start + 1 + hits, context: context, batch: batch, cancel: cancel) }
        writer.ready = chosen[...]
        writer.rounds += 1
        writer.drafted += guesses.count
        writer.hits += hits
        if draftKind != .off { pace.record(chosen: chosen, verify: clock() - checking, draft: checking - began, asked: asked) }
    }

    private func remember(_ context: LlamaContext, row: Int) {
        guard let drafter else { return }
        guard let values = llama_get_embeddings_nextn_ith(context.contextPointer, Int32(row)) else { hidden = []; return }
        hidden = Array(UnsafeBufferPointer(start: values, count: drafter.width))
    }

    /// Deja la caché en `target` tokens exactos. Si no se puede volver de a poco, se rehace lo que falte.
    private func trim(to target: Int, context: LlamaContext, batch: LlamaBatch, cancel: CancelFlag) throws {
        guard target < processed.count else { return }
        let wanted = Array(processed.prefix(target))
        rewind(to: target, context: context)
        if processed.count < target { try feed(Array(wanted[processed.count...]), context: context, batch: batch, cancel: cancel) }
    }

    /// Corta lo que se estaba escribiendo y sigue con estos tokens (cerrar un pensamiento que llegó a su tope).
    private func force(_ tokens: [llama_token], writer: inout Writer, context: LlamaContext, batch: LlamaBatch, cancel: CancelFlag) throws {
        // De lo que falta entregar, todo menos el último ya está en la caché.
        try trim(to: processed.count - max(0, writer.ready.count - 1) - (writer.ready.isEmpty ? 0 : 1), context: context, batch: batch, cancel: cancel)
        let bridge = writer.last.map { [$0] } ?? []
        try feed(bridge + tokens, context: context, batch: batch, cancel: cancel)
        writer.ready = []
        writer.last = nil
    }

    // MARK: Generación

    /// - Parameters:
    ///   - prompt: sistema, resumen, historial y lo que la app agrega solo para este turno.
    ///   - thinking: se pidió «Pensar antes de responder» (se usa solo si el modelo lo admite).
    func generate(_ prompt: ChatPrompt, params: GenerationParams, thinking: Bool = false,
                  images: [VisionBitmap] = [], reserveTokens: Int = 0, cancel: CancelFlag,
                  probe: GenerationProbe? = nil,
                  onProgress: @escaping @Sendable (GenerationProgress) -> Void) throws -> GenerationOutcome {
        guard let model, let context, let batch, let loaded else {
            throw VesperError("sin_modelo", "No hay un modelo cargado.")
        }
        let clock = prompt.turn.block
        let prefill = prompt.prefill
        let started = Date()
        let probeStart = probe == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        let think = thinks(thinking, loaded)
        let plan = GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: params.maxTokens, thinking: think)
        var generated = 0
        var measuredFinish: String?
        if let probe {
            probe.begin(GenerationMetrics(configuredContext: loaded.requestedContext,
                effectiveContext: loaded.contextSize, memory: probe.memory, search: probe.search,
                images: !images.isEmpty, thinking: think, answerLimit: think ? plan.answer : params.maxTokens,
                thinkingLimit: plan.thinking, totalLimit: think ? plan.total : params.maxTokens), started: probeStart)
        }
        defer { probe?.finish(generated: generated, reason: measuredFinish ?? "failed") }
        // Las fotos se suman después del fit. Si la charla usa el lugar entero, el mensaje se pasa y termina en «contexto lleno».
        let room = images.isEmpty ? plan.promptBudget : VisionRoom.textBudget(promptBudget: plan.promptBudget, imageTokens: reserveTokens)
        let (messages, dropped) = PromptBuilder.fit(system: prompt.system, pinned: prompt.pinned, history: prompt.history, budget: room) {
            self.tokenize(self.render(prompt.turn.dressing($0), model: model, family: loaded.family, thinking: think, clock: clock, prefill: prefill, qwen35: loaded.qwen35), model: model).count
        }

        let dressed = prompt.turn.dressing(messages)
        probe?.fitted(dropped: dropped)
        probe?.note(precision: loaded.precision, settled: settled > 0 && settled <= processed.count)
        var promptCount = 0
        var reused = 0
        var openedThink = false
        if !images.isEmpty {
            promptCount = try prefillVision(images, messages: dressed, model: model, context: context, loaded: loaded,
                                            thinking: think, clock: clock, prefill: prefill, cancel: cancel, probe: probe)
        } else {
            let rendered = render(dressed, model: model, family: loaded.family, thinking: think, clock: clock, prefill: prefill, qwen35: loaded.qwen35)
            openedThink = loaded.qwen35 && think && QwenThink.opensThought(rendered)
            let tokens = tokenize(rendered, model: model)
            guard !tokens.isEmpty else { throw VesperError("prompt_vacio", "No se pudo armar el mensaje para el modelo.") }
            guard tokens.count < loaded.contextSize - 8 else {
                throw VesperError("contexto_lleno", "El mensaje no entra en el contexto. Abrí un chat nuevo o subí el contexto en Configuración.")
            }
            let fixed = PrefixReuse.common(stable(Array(messages.dropLast()), model: model, loaded: loaded, thinking: think), tokens)
            probe?.beginPrefill()
            reused = try sync(tokens, stable: fixed, context: context, batch: batch, cancel: cancel)
            settled = 0
            probe?.didPrefill(tokens: tokens.count, reused: reused, restored: restoredCheckpoint)
            promptCount = tokens.count
        }
        let promptDone = Date()

        var writer = Writer(try SamplerChain(model: model, params: params))
        defer { probe?.drafted(kind: draftKind, proposed: writer.drafted, accepted: writer.hits, rounds: writer.rounds) }
        var decoder = UTF8StreamDecoder()
        var meter = ThinkingMeter(startsInThought: openedThink)
        var raw = openedThink ? "<think>\n" : ""
        var finish = "length"
        var capped = false
        // La pantalla no necesita más de unas 20 actualizaciones por segundo.
        var lastShown = DispatchTime.now().uptimeNanoseconds
        var pendingShow = false
        func show(force: Bool = false) {
            let now = DispatchTime.now().uptimeNanoseconds
            guard force || now - lastShown >= 50_000_000 else { pendingShow = true; return }
            lastShown = now
            pendingShow = false
            onProgress(GenerationProgress(raw: raw, generated: generated, thinkingTokens: meter.thinkingTokens, inThought: meter.inThought))
        }
        let closeToken = loaded.qwen35 ? QwenThink.close : "<channel|>"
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
                ComputeGate.shared.hold(cancel)
                if cancel.isCancelled { finish = "cancelled"; break }
                if !ComputeGate.shared.gpuAllowed { finish = "background"; break }
                if writer.ready.isEmpty, processed.count >= loaded.contextSize - 2 { finish = "context"; break }
                if think && meter.inThought && meter.thinkingTokens >= plan.thinking {
                    // Gemma cierra con <channel|>. Qwen 3.5 y 3.8 cierran con </think>. Después sigue la respuesta.
                    let close = model.tokenize(text: closeToken, addBos: false, special: true)
                    try force(close, writer: &writer, context: context, batch: batch, cancel: cancel)
                    raw += closeToken
                    meter.forceClose(token: closeToken)
                    capped = true
                    continue
                }
                if writer.ready.isEmpty { try write(&writer, model: model, context: context, batch: batch, cancel: cancel) }
                guard let token = writer.take(), !model.isEogToken(token) else { finish = "stop"; break }
                // renderSpecial: true → los marcadores de Gemma 4 llegan como texto y el limpiador los saca
                // (con false, un pensamiento podría llegar sin marcas y verse como respuesta).
                if generated == 0 { probe?.firstToken() }
                let bytes = model.pieceBytes(from: token, renderSpecial: true)
                generated += 1
                let piece = decoder.append(bytes)
                meter.add(piece: piece, elapsedMs: elapsed())
                if !piece.isEmpty {
                    raw += piece
                    show()
                    if generated % 48 == 0, !meter.inThought, RepetitionGuard.isLooping(raw) { finish = "repeticion"; break }
                    if piece.contains(">"), ReplySanitizer.parse(raw, streaming: true).ended { finish = "stop"; break }
                }
            }
        } catch let error as VesperError where error.code == "cancelado" {
            finish = "cancelled"
        }
        raw += decoder.finish()
        if pendingShow { show(force: true) }
        let genSeconds = Date().timeIntervalSince(promptDone)
        let tps = genSeconds > 0.001 ? Double(generated) / genSeconds : 0
        measuredFinish = finish
        return GenerationOutcome(raw: raw, promptTokens: promptCount, reusedTokens: reused, generatedTokens: generated,
                                 tokensPerSecond: tps.isFinite ? (tps * 10).rounded() / 10 : 0, finish: finish,
                                 droppedMessages: dropped, elapsedMs: elapsed(), thinking: think,
                                 thinkingTokens: meter.thinkingTokens, firstVisibleMs: meter.firstVisibleMs, thinkingCapped: capped,
                                 promptBudget: plan.promptBudget, drafted: writer.drafted, draftHits: writer.hits)
    }

    /// Cuenta los tokens de cada foto con el mmproj y los del sistema, la charla y el texto, sin generar y sin borrar la charla.
    func countImages(_ images: [VisionBitmap], system: String, summary: String? = nil, history: [PromptMessage], text: String, clock: String?, maxOutput: Int, thinking: Bool) throws -> ImageCount {
        guard let vision, let model, let loaded else {
            throw VesperError("sin_vision", "Este modelo no tiene mmproj. No se pueden adjuntar fotos.")
        }
        guard !images.isEmpty else { throw VesperError("imagen_invalida", "No pude leer la foto.") }
        let rendered = VisionMark.countingText(count: images.count, marker: String(cString: mtmd_get_marker(vision)))
        guard let chunks = mtmd_input_chunks_init() else {
            throw VesperError("vision_fallida", "No se pudo preparar la foto para el modelo.")
        }
        defer { mtmd_input_chunks_free(chunks) }
        let tokenized: Int32 = try rendered.withCString { cstr in
            var input = mtmd_input_text(text: cstr, text_len: strlen(cstr), add_special: false, parse_special: true)
            var bitmaps: [OpaquePointer?] = []
            for image in images {
                let bitmap: OpaquePointer? = image.rgb.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                    return mtmd_bitmap_init(UInt32(image.width), UInt32(image.height), base)
                }
                guard let bitmap else { throw VesperError("imagen_invalida", "El motor no pudo preparar la foto.") }
                bitmaps.append(bitmap)
            }
            defer { bitmaps.forEach { if let bitmap = $0 { mtmd_bitmap_free(bitmap) } } }
            return bitmaps.withUnsafeBufferPointer { buf in
                mtmd_tokenize(vision, chunks, &input, buf.baseAddress, bitmaps.count)
            }
        }
        guard tokenized == 0 else {
            throw VesperError("vision_fallida", tokenized == 1 ? "La cantidad de fotos no coincidió con el mensaje." : "No se pudo contar los tokens de las fotos.")
        }
        var perImage: [Int] = []
        let count = mtmd_input_chunks_size(chunks)
        for index in 0..<count {
            guard let chunk = mtmd_input_chunks_get(chunks, index) else { continue }
            if mtmd_input_chunk_get_type(chunk) == MTMD_INPUT_CHUNK_TYPE_IMAGE {
                perImage.append(Int(mtmd_input_chunk_get_n_tokens(chunk)))
            }
        }
        let think = (thinking && loaded.thinking.isSupported) || (thinking && loaded.qwen35)
        let budget = GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: maxOutput, thinking: think).promptBudget
        var turn = history
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { turn.append(PromptMessage(role: .user, content: trimmed)) }
        let gate = VisionGate.assess(system: [system, summary].compactMap { $0 }.joined(separator: "\n\n"), history: turn, perImage: perImage, budget: budget) { messages in
            self.tokenize(self.render(messages, model: model, family: loaded.family, thinking: think, clock: clock, prefill: nil, qwen35: loaded.qwen35), model: model).count
        }
        return ImageCount(perImage: perImage, imageTokens: gate.imageTokens, textTokens: gate.textTokens, budget: gate.budget)
    }

    /// Deja de cada archivo solo lo que entra, reservando los tokens que ya ocupan las fotos.
    func clipFiles(_ files: [OutgoingFile], prompt: String, formatLine: String?, earlier: [PromptMessage], system: String,
                   thinking: Bool, clock: String?, maxOutput: Int, reserveTokens: Int, summary: String? = nil) -> (files: [OutgoingFile], report: String?) {
        guard let model, let loaded else { return (files, nil) }
        let think = (thinking && loaded.thinking.isSupported) || (thinking && loaded.qwen35)
        let budget = VisionRoom.textBudget(promptBudget: GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: maxOutput, thinking: think).promptBudget, imageTokens: reserveTokens)
        func count(_ current: [OutgoingFile]) -> Int {
            let content = AttachmentCompose.modelText(prompt: prompt, files: current, photoCount: 0, formatLine: formatLine)
            var history = earlier
            if !content.isEmpty { history.append(PromptMessage(role: .user, content: content)) }
            let pinned = summary.map { [PromptMessage(role: .system, content: $0)] } ?? []
            let (messages, _) = PromptBuilder.fit(system: system, pinned: pinned, history: history, budget: budget) {
                self.tokenize(self.render($0, model: model, family: loaded.family, thinking: think, clock: clock, prefill: nil, qwen35: loaded.qwen35), model: model).count
            }
            return self.tokenize(self.render(messages, model: model, family: loaded.family, thinking: think, clock: clock, prefill: nil, qwen35: loaded.qwen35), model: model).count
        }
        func taken(_ keep: Int) -> [OutgoingFile] {
            var left = keep
            return files.map { file in
                if left <= 0 { return OutgoingFile(name: file.name, pages: file.pages, body: "") }
                if file.body.count <= left {
                    left -= file.body.count
                    return file
                }
                let body = String(file.body.prefix(left))
                left = 0
                return OutgoingFile(name: file.name, pages: file.pages, body: body)
            }
        }
        let total = files.reduce(0) { $0 + $1.body.count }
        if count(files) <= budget { return (files, nil) }
        var low = 0
        var high = total
        var best = 0
        while low <= high {
            let mid = (low + high) / 2
            if count(taken(mid)) <= budget { best = mid; low = mid + 1 } else { high = mid - 1 }
        }
        let kept = taken(best)
        let cuts: [AttachmentCompose.FileCut] = zip(files, kept).map { original, keptFile in
            let omitted = original.body.dropFirst(keptFile.body.count)
            let sample = String(omitted.prefix(60)).replacingOccurrences(of: "\n", with: " ")
            return AttachmentCompose.FileCut(name: original.name, pages: original.pages, totalChars: original.body.count,
                                            keptChars: keptFile.body.count, omittedStart: sample)
        }
        return (kept, AttachmentCompose.cutReport(cuts))
    }

    func clipFile(body: String, name: String, prompt: String, earlier: [PromptMessage], system: String,
                  thinking: Bool, clock: String?, maxOutput: Int) -> (body: String, cut: Int) {
        let result = clipFiles([OutgoingFile(name: name, pages: nil, body: body)], prompt: prompt, formatLine: nil, earlier: earlier,
                               system: system, thinking: thinking, clock: clock, maxOutput: maxOutput, reserveTokens: 0)
        let kept = result.files.first?.body ?? ""
        return (kept, body.count - kept.count)
    }

    /// Las fotos entran una sola vez, junto con el texto ya armado. Después el muestreo es el de siempre.
    private func prefillVision(_ images: [VisionBitmap], messages: [PromptMessage], model: LlamaModel, context: LlamaContext,
                               loaded: LoadedModel, thinking: Bool, clock: String?, prefill: String?, cancel: CancelFlag, probe: GenerationProbe?) throws -> Int {
        guard let vision else {
            throw VesperError("sin_vision", "Este modelo no tiene mmproj. No se pueden adjuntar fotos.")
        }
        if cancel.isCancelled { throw VesperError("cancelado", "Detenido.") }
        guard !images.isEmpty else { throw VesperError("imagen_invalida", "No pude leer la foto.") }
        for image in images where image.width < 1 || image.height < 1 || image.rgb.count != image.width * image.height * 3 {
            throw VesperError("imagen_invalida", "No pude leer la foto.")
        }
        var msgs = messages
        guard let last = msgs.lastIndex(where: { $0.role == .user }) else {
            throw VesperError("prompt_vacio", "No se pudo armar el mensaje para el modelo.")
        }
        msgs[last].content = VisionMark.withImages(msgs[last].content, count: images.count)
        let rendered = VisionMark.insert(render(msgs, model: model, family: loaded.family, thinking: thinking, clock: clock, prefill: prefill, qwen35: loaded.qwen35),
                                         marker: String(cString: mtmd_get_marker(vision)))
        guard let chunks = mtmd_input_chunks_init() else {
            throw VesperError("vision_fallida", "No se pudo preparar la foto para el modelo.")
        }
        defer { mtmd_input_chunks_free(chunks) }
        let tokenized: Int32 = try rendered.withCString { cstr in
            var input = mtmd_input_text(text: cstr, text_len: strlen(cstr), add_special: model.shouldAddBos(), parse_special: true)
            var bitmaps: [OpaquePointer?] = []
            for image in images {
                let bitmap: OpaquePointer? = image.rgb.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
                    return mtmd_bitmap_init(UInt32(image.width), UInt32(image.height), base)
                }
                guard let bitmap else { throw VesperError("imagen_invalida", "El motor no pudo preparar la foto.") }
                bitmaps.append(bitmap)
            }
            defer { bitmaps.forEach { if let b = $0 { mtmd_bitmap_free(b) } } }
            return bitmaps.withUnsafeBufferPointer { buf in
                mtmd_tokenize(vision, chunks, &input, buf.baseAddress, bitmaps.count)
            }
        }
        guard tokenized == 0 else {
            throw VesperError("vision_fallida", tokenized == 1 ? "La cantidad de fotos no coincidió con el mensaje." : "No se pudo preparar la foto para el modelo.")
        }
        var imageTokens = 0
        var total = 0
        let count = mtmd_input_chunks_size(chunks)
        for index in 0..<count {
            guard let chunk = mtmd_input_chunks_get(chunks, index) else { continue }
            let n = Int(mtmd_input_chunk_get_n_tokens(chunk))
            total += n
            if mtmd_input_chunk_get_type(chunk) == MTMD_INPUT_CHUNK_TYPE_IMAGE { imageTokens += n }
        }
        guard total > 0, total < loaded.contextSize - 8 else {
            throw VesperError("contexto_lleno", AttachmentCompose.visionOverflow(imageCount: images.count, imageTokens: imageTokens, totalTokens: total, contextTokens: loaded.contextSize))
        }
        probe?.beginPrefill()
        // Lo que hay antes de la primera foto es la charla de siempre: si ya estaba procesado, se reutiliza.
        var firstChunk = 0
        var kept = 0
        if count > 1, let opening = mtmd_input_chunks_get(chunks, 0), mtmd_input_chunk_get_type(opening) == MTMD_INPUT_CHUNK_TYPE_TEXT {
            var size = 0
            if let list = mtmd_input_chunk_get_tokens_text(opening, &size), size > 1 {
                let tokens = Array(UnsafeBufferPointer(start: list, count: size))
                let fixed = PrefixReuse.common(stable(Array(messages.dropLast()), model: model, loaded: loaded, thinking: thinking), tokens)
                kept = try sync(tokens, stable: fixed, context: context, batch: LlamaBatch(initialSize: Int32(batchSize)), cancel: cancel)
                firstChunk = 1
            }
        }
        if firstChunk == 0 { forget(context) }
        settled = 0
        var nPast = llama_pos(processed.count)
        for index in firstChunk..<Int(count) {
            if cancel.isCancelled { forget(context); throw VesperError("cancelado", "Detenido.") }
            guard ComputeGate.shared.gpuAllowed else {
                forget(context)
                throw VesperError("segundo_plano", "La respuesta se cortó porque la app pasó a segundo plano.")
            }
            guard let chunk = mtmd_input_chunks_get(chunks, index) else { continue }
            let eval = mtmd_helper_eval_chunk_single(vision, context.contextPointer, chunk, nPast, 0, Int32(batchSize), index == Int(count) - 1, &nPast)
            guard eval == 0 else {
                forget(context)
                throw VesperError("vision_fallida", "No se pudo ver la foto. Puede faltar memoria o el mmproj no es el de este modelo.")
            }
        }
        guard nPast > 0, Int(nPast) < loaded.contextSize - 8 else {
            forget(context)
            throw VesperError("contexto_lleno", AttachmentCompose.visionOverflow(imageCount: images.count, imageTokens: imageTokens, totalTokens: Int(nPast), contextTokens: loaded.contextSize))
        }
        probe?.didPrefill(tokens: total, reused: kept, restored: restoredCheckpoint)
        // Las posiciones de las fotos no son texto: -1 nunca coincide con un token.
        processed += Array(repeating: -1, count: max(0, Int(nPast) - processed.count))
        return Int(nPast)
    }

    /// Decodifica en lotes. Si Metal corta (segundo plano) o falla, la memoria de la charla se limpia entera.
    private func feed(_ chunk: [llama_token], context: LlamaContext, batch: LlamaBatch, cancel: CancelFlag) throws {
        var start = 0
        while start < chunk.count {
            ComputeGate.shared.hold(cancel)
            if cancel.isCancelled { throw VesperError("cancelado", "Detenido.") }
            // En segundo plano iOS rechaza la GPU, y ese error deja al motor inservible: se corta antes. Lo leído hasta acá vale.
            guard ComputeGate.shared.gpuAllowed else { throw VesperError("segundo_plano", "La respuesta se cortó porque la app pasó a segundo plano.") }
            let end = min(chunk.count, start + batchSize)
            try decode(chunk[start..<end], lastOutput: end == chunk.count, context: context, batch: batch)
            start = end
        }
    }

    private func decode(_ tokens: some RandomAccessCollection<llama_token>, everyOutput: Bool = false, lastOutput: Bool = true, followed: Bool = true, context: LlamaContext, batch: LlamaBatch) throws {
        batch.reset()
        for (offset, token) in tokens.enumerated() {
            batch.addToken(token, at: Int32(processed.count + offset), logits: everyOutput || (lastOutput && offset == tokens.count - 1))
        }
        do {
            try context.decode(batch: batch)
        } catch {
            forget(context)
            broken = true
            if !ComputeGate.shared.gpuAllowed {
                throw VesperError("segundo_plano", "La respuesta se cortó porque la app pasó a segundo plano.")
            }
            throw VesperError("decodificacion_fallida", "El motor no pudo procesar el mensaje (posible falta de memoria).")
        }
        if followed { heads?.follow(Array(tokens), from: processed.count, target: context.contextPointer) }
        processed.append(contentsOf: tokens)
    }
}
