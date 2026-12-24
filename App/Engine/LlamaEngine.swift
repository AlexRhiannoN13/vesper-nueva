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
    /// Si el GGUF admite el pensamiento real de Gemma 4.
    var thinking: ThinkingSupport = .unsupported("Sin comprobar.")
    /// Ruta del mmproj con el que se cargó, si la visión quedó lista.
    var projector: String? = nil
    var vision: Bool = false
    /// Qwen 3.5 y 3.8: el pensamiento se cierra aparte. Gemma no lo usa.
    var qwen35: Bool = false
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
    private var vision: OpaquePointer?
    private let batchSize = 256

    var current: LoadedModel? { loaded }

    func unload() {
        if let vision { mtmd_free(vision) }
        vision = nil
        batch = nil
        context = nil
        model = nil
        processed = []
        loaded = nil
    }

    /// Carga el GGUF (o no hace nada si ya está cargado con los mismos parámetros).
    @discardableResult
    func load(path: String, name: String, contextSize: Int, gpu: Bool, projector: String? = nil) throws -> LoadedModel {
        if let loaded, loaded.path == path, loaded.requestedGPU == gpu, loaded.requestedContext == contextSize,
           loaded.projector == projector, context != nil {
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
                var note = real != contextSize ? "Pediste \(contextSize) de contexto; entró \(real)." : nil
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
                let info = LoadedModel(path: path, name: name, family: family, contextSize: real, requestedContext: contextSize,
                                       gpu: useGPU, requestedGPU: gpu, note: note, thinking: thinkingSupport, projector: sees ? projector : nil, vision: sees,
                                       qwen35: QwenThink.matches(name: m.metaValue(forKey: "general.name") ?? name, fileName: (path as NSString).lastPathComponent))
                loaded = info
                return info
            }
        }
        throw VesperError("contexto_fallido", "El modelo cargó pero no entró la memoria de la charla, ni con 2048 tokens. Probá un contexto menor o un modelo más chico.")
    }

    // MARK: Prompt

    private func render(_ messages: [PromptMessage], model: LlamaModel, family: PromptFamily,
                        thinking: Bool, clock: String?, prefill: String?, qwen35: Bool = false) -> String {
        switch family {
        case .gemma4(let edge):
            return Gemma4Template.render(messages, edge: edge, thinking: thinking, clock: clock, prefill: prefill)
        case .native:
            // Otros modelos: la plantilla del GGUF. El reloj va al final del sistema y el prefijo de «Retomar» después
            // del comienzo del turno del asistente. En Qwen 3.5 y 3.8, con Pensar apagado, el <think> queda cerrado.
            var list = messages
            if let clock, let first = list.first, first.role == .system {
                list[0] = PromptMessage(role: .system, content: first.content + "\n\n" + clock)
            }
            let mapped = list.map { m -> LlamaChatMessage in
                let role: LlamaChatMessage.Role = m.role == .system ? .system : (m.role == .assistant ? .assistant : .user)
                return LlamaChatMessage(role: role, content: Gemma4Template.neutralize(m.content))
            }
            let rendered = model.applyChatTemplate(to: mapped, addAssistant: true) + (prefill.map(Gemma4Template.neutralize) ?? "")
            return qwen35 && !thinking ? QwenThink.suppress(rendered) : rendered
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
                  clock: String? = nil, prefill: String? = nil, images: [VisionBitmap] = [], reserveTokens: Int = 0, cancel: CancelFlag,
                  probe: GenerationProbe? = nil,
                  onProgress: @escaping @Sendable (GenerationProgress) -> Void) throws -> GenerationOutcome {
        guard let model, let context, let batch, let loaded else {
            throw VesperError("sin_modelo", "No hay un modelo cargado.")
        }
        let started = Date()
        let probeStart = probe == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        let think = (thinking && loaded.thinking.isSupported) || (thinking && loaded.qwen35)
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
        let (messages, dropped) = PromptBuilder.fit(system: system, history: history, budget: room) {
            self.tokenize(self.render($0, model: model, family: loaded.family, thinking: think, clock: clock, prefill: prefill, qwen35: loaded.qwen35), model: model).count
        }

        probe?.fitted(dropped: dropped)
        var promptCount = 0
        var reused = 0
        var openedThink = false
        if !images.isEmpty {
            promptCount = try prefillVision(images, messages: messages, model: model, context: context, loaded: loaded,
                                            thinking: think, clock: clock, prefill: prefill, cancel: cancel, probe: probe)
        } else {
            let rendered = render(messages, model: model, family: loaded.family, thinking: think, clock: clock, prefill: prefill, qwen35: loaded.qwen35)
            openedThink = loaded.qwen35 && think && QwenThink.opensThought(rendered)
            let tokens = tokenize(rendered, model: model)
            guard !tokens.isEmpty else { throw VesperError("prompt_vacio", "No se pudo armar el mensaje para el modelo.") }
            guard tokens.count < loaded.contextSize - 8 else {
                throw VesperError("contexto_lleno", "El mensaje no entra en el contexto. Abrí un chat nuevo o subí el contexto en Configuración.")
            }
            var common = 0
            let shared = min(processed.count, tokens.count)
            while common < shared && processed[common] == tokens[common] { common += 1 }
            if common == tokens.count { common -= 1 }
            if common < processed.count {
                if common <= 0 || !context.clearKVCacheFromPosition(Int32(common)) {
                    context.clearKVCache()
                    common = 0
                }
                processed = Array(processed.prefix(common))
            }
            reused = processed.count
            probe?.beginPrefill()
            try feed(Array(tokens[processed.count...]), context: context, batch: batch, cancel: cancel)
            probe?.didPrefill(tokens: tokens.count, reused: reused)
            promptCount = tokens.count
        }
        let promptDone = Date()

        let sampling = LlamaSamplingConfig(temperature: params.temperature, seed: UInt32.random(in: 1...UInt32.max),
                                           topP: params.topP, topK: params.topK, minKeep: 1,
                                           grammarConfig: nil, repetitionPenaltyConfig: nil)
        let sampler = try LlamaSampler(config: sampling, model: model)
        var decoder = UTF8StreamDecoder()
        var meter = ThinkingMeter(startsInThought: openedThink)
        var raw = openedThink ? "<think>\n" : ""
        var finish = "length"
        var capped = false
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
                if cancel.isCancelled { finish = "cancelled"; break }
                if !ComputeGate.shared.gpuAllowed { finish = "background"; break }
                if processed.count >= loaded.contextSize - 1 { finish = "context"; break }
                if think && meter.inThought && meter.thinkingTokens >= plan.thinking {
                    // Gemma cierra con <channel|>. Qwen 3.5 y 3.8 cierran con </think>. Después sigue la respuesta.
                    let close = model.tokenize(text: closeToken, addBos: false, special: true)
                    try feed(close, context: context, batch: batch, cancel: cancel)
                    raw += closeToken
                    meter.forceClose(token: closeToken)
                    capped = true
                    continue
                }
                let token = sampler.sample(context: context)
                if model.isEogToken(token) { finish = "stop"; break }
                // renderSpecial: true → los marcadores de Gemma 4 llegan como texto y el limpiador los saca
                // (con false, un pensamiento podría llegar sin marcas y verse como respuesta).
                if generated == 0 { probe?.firstToken() }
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
        measuredFinish = finish
        return GenerationOutcome(raw: raw, promptTokens: promptCount, reusedTokens: reused, generatedTokens: generated,
                                 tokensPerSecond: tps.isFinite ? (tps * 10).rounded() / 10 : 0, finish: finish,
                                 droppedMessages: dropped, elapsedMs: elapsed(), thinking: think,
                                 thinkingTokens: meter.thinkingTokens, firstVisibleMs: meter.firstVisibleMs, thinkingCapped: capped)
    }

    /// Cuenta los tokens de cada foto con el mmproj y los del sistema, la charla y el texto, sin generar y sin borrar la charla.
    func countImages(_ images: [VisionBitmap], system: String, history: [PromptMessage], text: String, clock: String?, maxOutput: Int, thinking: Bool) throws -> ImageCount {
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
        let gate = VisionGate.assess(system: system, history: turn, perImage: perImage, budget: budget) { messages in
            self.tokenize(self.render(messages, model: model, family: loaded.family, thinking: think, clock: clock, prefill: nil, qwen35: loaded.qwen35), model: model).count
        }
        return ImageCount(perImage: perImage, imageTokens: gate.imageTokens, textTokens: gate.textTokens, budget: gate.budget)
    }

    /// Deja de cada archivo solo lo que entra, reservando los tokens que ya ocupan las fotos.
    func clipFiles(_ files: [OutgoingFile], prompt: String, formatLine: String?, earlier: [PromptMessage], system: String,
                   thinking: Bool, clock: String?, maxOutput: Int, reserveTokens: Int) -> (files: [OutgoingFile], report: String?) {
        guard let model, let loaded else { return (files, nil) }
        let think = (thinking && loaded.thinking.isSupported) || (thinking && loaded.qwen35)
        let budget = VisionRoom.textBudget(promptBudget: GenerationBudget.plan(contextSize: loaded.contextSize, maxAnswer: maxOutput, thinking: think).promptBudget, imageTokens: reserveTokens)
        func count(_ current: [OutgoingFile]) -> Int {
            let content = AttachmentCompose.modelText(prompt: prompt, files: current, photoCount: 0, formatLine: formatLine)
            var history = earlier
            if !content.isEmpty { history.append(PromptMessage(role: .user, content: content)) }
            let (messages, _) = PromptBuilder.fit(system: system, history: history, budget: budget) {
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
        context.clearKVCache()
        processed = []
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
        var nPast: llama_pos = 0
        probe?.beginPrefill()
        let eval = mtmd_helper_eval_chunks(vision, context.contextPointer, chunks, 0, 0, Int32(batchSize), true, &nPast)
        guard eval == 0 else {
            context.clearKVCache()
            throw VesperError("vision_fallida", "No se pudo ver la foto. Puede faltar memoria o el mmproj no es el de este modelo.")
        }
        guard nPast > 0, Int(nPast) < loaded.contextSize - 8 else {
            context.clearKVCache()
            throw VesperError("contexto_lleno", AttachmentCompose.visionOverflow(imageCount: images.count, imageTokens: imageTokens, totalTokens: Int(nPast), contextTokens: loaded.contextSize))
        }
        probe?.didPrefill(tokens: total, reused: 0)
        processed = Array(repeating: -1, count: Int(nPast))
        return Int(nPast)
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
