import Foundation
import NaturalLanguage
import SwiftLlama
import llama

/// Convierte frases en vectores, dentro del iPhone. Usa, en este orden: el GGUF de embeddings que importó la persona,
/// las frases en español de iOS, y las palabras en contexto de iOS. Si no hay ninguno, la memoria busca por palabras.
actor EmbeddingEngine {
    static let shared = EmbeddingEngine()

    enum Backend: Equatable, Sendable {
        case gguf(path: String)
        case sentences
        case contextual
    }

    /// El parecido de coseno no significa lo mismo en cada motor. Granite y e5 están medidos con Tools/MemoriaCheck (ver docs);
    /// los de iOS no: las Mac de CI no tienen esos recursos. Son prudentes a propósito.
    static let graniteProfile = EmbeddingProfile(id: "granite", floor: 0.48, ceiling: 0.72, duplicate: 0.88, cardFloor: 0.44, cardCeiling: 0.76)
    static let gemmaProfile = EmbeddingProfile(id: "embeddinggemma", floor: 0.20, ceiling: 0.50, duplicate: 0.85, cardFloor: 0.10, cardCeiling: 0.40)
    static let sentenceProfile = EmbeddingProfile(id: "ios-frases-es-1", floor: 0.40, ceiling: 0.78, duplicate: 0.88)
    static let contextualProfile = EmbeddingProfile(id: "ios-contexto-es-1", floor: 0.80, ceiling: 0.94, duplicate: 0.965)
    static let e5Profile = EmbeddingProfile(id: "e5", floor: 0.80, ceiling: 0.90, duplicate: 0.935)

    private var backend: Backend?
    private(set) var profile: EmbeddingProfile?
    private(set) var problem: String?

    private var model: LlamaModel?
    private var context: LlamaContext?
    private var sentences: NLEmbedding?
    private var contextual: NLContextualEmbedding?
    private var prefixes = (query: "", passage: "")
    /// Se pidió una vez la descarga del idioma a iOS; no se insiste.
    private var askedAssets = false
    /// Preguntarle a iOS por el idioma puede tardar minutos la primera vez. Se hace una sola consulta, en un hilo aparte.
    private var opening: Task<System, Never>?
    private var askAgain = Date.distantPast
    private struct System: @unchecked Sendable {
        var sentences: NLEmbedding?
        var contextual: NLContextualEmbedding?
    }

    /// Deja listo el mejor motor disponible. Llamarla de nuevo no cuesta nada si no cambió.
    @discardableResult
    func prepare(gguf: String?) async -> EmbeddingProfile? {
        if let gguf, FileManager.default.fileExists(atPath: gguf) {
            if backend == .gguf(path: gguf), context != nil { return profile }
            if openGGUF(gguf) { return profile }
        } else if let backend, case .gguf = backend { close() }
        if backend == .sentences || backend == .contextual { return profile }
        return await openSystem()
    }

    func close() {
        context = nil
        model = nil
        sentences = nil
        contextual?.unload()
        contextual = nil
        backend = nil
        profile = nil
    }

    /// Libera el GGUF si falta memoria. Se vuelve a abrir solo cuando haga falta.
    func relax() { if let backend, case .gguf = backend { close() } }

    // MARK: Motores

    private func openGGUF(_ path: String) -> Bool {
        close()
        LlamaBackend.initialize()
        var modelParams = llama_model_default_params()
        // En CPU: son frases cortas, y así no compite con el modelo de la charla por la GPU.
        modelParams.n_gpu_layers = 0
        guard let m = LlamaModel(path: path, parameters: modelParams) else {
            problem = "No se pudo abrir el modelo de embeddings."
            return false
        }
        var params = llama_context_default_params()
        params.n_ctx = 512
        params.n_batch = 512
        params.n_ubatch = 512
        params.embeddings = true
        params.offload_kqv = false
        params.op_offload = false
        params.n_threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.n_threads_batch = params.n_threads
        if m.metaValue(forKey: (m.metaValue(forKey: "general.architecture") ?? "") + ".pooling_type") == nil { params.pooling_type = LLAMA_POOLING_TYPE_MEAN }
        guard let c = LlamaContext(model: m, parameters: params) else {
            problem = "El modelo de embeddings no entró en memoria."
            return false
        }
        model = m
        context = c
        backend = .gguf(path: path)
        let name = ((m.metaValue(forKey: "general.name") ?? "") + " " + (path as NSString).lastPathComponent).lowercased()
        let size = m.modelSizeBytes()
        let gemma = (m.metaValue(forKey: "general.architecture") ?? "").contains("gemma")
        if name.contains("harrier") { prefixes = ("Instruct: Given a web search query, retrieve relevant passages that answer the query\nQuery: ", "") }
        else if gemma { prefixes = ("task: search result | query: ", "title: none | text: ") }
        else if name.contains("e5") { prefixes = ("query: ", "passage: ") }
        else { prefixes = ("", "") }
        var made = name.contains("granite") ? Self.graniteProfile : name.contains("e5") ? Self.e5Profile : gemma && !name.contains("harrier") ? Self.gemmaProfile : EmbeddingProfile(id: "", floor: 0.45, ceiling: 0.80, duplicate: 0.90)
        made.id = "gguf-\(size)-\(m.nEmbedOutput())"
        profile = made
        problem = nil
        return true
    }

    private func openSystem() async -> EmbeddingProfile? {
        if opening == nil {
            guard Date() >= askAgain else { return nil }
            let ask = !askedAssets
            askedAssets = true
            opening = Task { await Self.system(askForAssets: ask) }
        }
        guard let found = await opening?.value else { return profile }
        opening = nil
        // Mientras iOS contestaba pudo abrirse el GGUF, u otro pedido dejar esto listo.
        guard backend == nil else { return profile }
        if let ready = found.sentences {
            sentences = ready
            backend = .sentences
            profile = Self.sentenceProfile
        } else if let ready = found.contextual {
            contextual = ready
            backend = .contextual
            profile = Self.contextualProfile
        } else { askAgain = Date().addingTimeInterval(60) }
        return profile
    }

    private static func system(askForAssets: Bool) async -> System {
        await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                if let found = NLEmbedding.sentenceEmbedding(for: .spanish), found.vector(for: "La casa tiene un jardín.") != nil {
                    answer.resume(returning: System(sentences: found))
                    return
                }
                guard let found = NLContextualEmbedding(language: .spanish) else { answer.resume(returning: System()); return }
                guard found.hasAvailableAssets else {
                    // iOS baja el idioma por su cuenta (es un recurso del sistema, no sale ningún texto). Queda para la próxima vez.
                    if askForAssets { found.requestAssets { _, _ in } }
                    answer.resume(returning: System())
                    return
                }
                answer.resume(returning: (try? found.load()) != nil ? System(contextual: found) : System())
            }
        }
    }

    // MARK: Vectores

    func query(_ text: String) -> [Float]? { vector(text, prefix: prefixes.query) }
    func passage(_ text: String) -> [Float]? { vector(text, prefix: prefixes.passage) }

    private func vector(_ raw: String, prefix: String) -> [Float]? {
        let text = String(raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500))
        guard !text.isEmpty, let backend else { return nil }
        switch backend {
        case .gguf: return embedded(prefix + text)
        case .sentences: return sentences?.vector(for: text).flatMap { VectorMath.normalized($0.map(Float.init)) }
        case .contextual: return pooled(text)
        }
    }

    private func embedded(_ text: String) -> [Float]? {
        guard let model, let context else { return nil }
        let tokens = Array(model.tokenize(text: text, addBos: true, special: true).prefix(510))
        guard !tokens.isEmpty else { return nil }
        if let memory = llama_get_memory(context.contextPointer) { llama_memory_clear(memory, true) }
        let batch = LlamaBatch(initialSize: Int32(tokens.count))
        for (index, token) in tokens.enumerated() { batch.addToken(token, at: Int32(index), logits: true) }
        guard (try? context.decode(batch: batch)) != nil else { return nil }
        return context.pooledEmbeddings(for: 0).flatMap(VectorMath.normalized)
    }

    private func pooled(_ text: String) -> [Float]? {
        guard let contextual, let result = try? contextual.embeddingResult(for: text, language: .spanish) else { return nil }
        var sum = [Float](repeating: 0, count: contextual.dimension)
        var count = 0
        result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { vector, _ in
            for (index, value) in vector.enumerated() where index < sum.count { sum[index] += Float(value) }
            count += 1
            return true
        }
        return count > 0 ? VectorMath.normalized(sum) : nil
    }
}
