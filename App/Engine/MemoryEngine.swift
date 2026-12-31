import Foundation

/// Busca en las fichas y en las charlas anteriores, y mantiene el índice al día con la app quieta.
final class MemoryEngine: @unchecked Sendable {
    struct Recall: Sendable {
        var note: String?
        var items: [RecalledItem]
        static let none = Recall(note: nil, items: [])
    }

    private let store: ChatPersistence
    private let embedder = EmbeddingEngine.shared
    /// Ruta del GGUF de embeddings, si se importó uno.
    var modelPath: @MainActor () -> String? = { nil }

    init(store: ChatPersistence) { self.store = store }

    /// Para contestar no se espera: si el motor de memoria no está listo en cuatro segundos, esta vez se busca por palabras.
    private func prepared() async -> EmbeddingProfile? {
        let engine = embedder, path = await modelPath()
        return await Patience.wait(4) { await engine.prepare(gguf: path) } ?? nil
    }

    /// - Parameter visible: ids de mensajes que el modelo ya ve en esta charla: no hace falta recordarlos.
    func recall(_ question: String, visible: Set<String>, allowChats: Bool, room: Int) async -> Recall {
        let zone = TimeZone.current
        let words = MemoryRecall.contentWords(question)
        let talk = allowChats ? PastTalk.read(question, now: Date(), timeZone: zone) : nil
        if let talk, let found = await past(talk, question: question, visible: visible, zone: zone, room: room) { return found }
        guard !words.isEmpty else { return .none }
        let profile = await prepared()
        let vector = profile == nil ? nil : await embedder.query(question)
        let hits = await store.ask { db -> [RecallHit] in
            let lexical = try db.lexicalCandidates(words)
            var semantic: [(MemoryChunk, Float)] = []
            if let vector, let profile { semantic = try db.semanticCandidates(vector, model: profile.id).hits }
            return MemoryRecall.rank(question: question, lexical: lexical, semantic: semantic, profile: profile, excludedRefs: visible, allowChats: allowChats)
        } ?? []
        guard let note = MemoryRecall.note(hits, timeZone: zone, maxCharacters: room) else { return .none }
        return Recall(note: note, items: MemoryRecall.items(hits, timeZone: zone))
    }

    /// «¿De qué hablamos ayer?»: manda la fecha y después el tema. nil: lo que preguntan ya está a la vista en esta charla.
    private func past(_ talk: PastTalk, question: String, visible: Set<String>, zone: TimeZone, room: Int) async -> Recall? {
        let profile = talk.topic.isEmpty ? nil : await prepared()
        let vector = profile == nil ? nil : await embedder.query(question)
        guard let (found, seen) = await store.ask({ db -> ([(chunk: MemoryChunk, cosine: Float?)], Bool) in
            let found = try db.talked(in: talk.range, excluding: visible, query: vector, model: profile?.id)
            let seen = found.isEmpty ? try !db.talked(in: talk.range, excluding: [], query: nil, model: nil, limit: 1).isEmpty : false
            return (found, seen)
        }) else { return nil }
        if seen { return nil }
        let (hits, onTopic) = PastTalk.pick(talk, from: found, profile: profile)
        return Recall(note: PastTalk.note(talk, hits: hits, onTopic: onTopic, total: found.count, timeZone: zone, maxCharacters: room), items: MemoryRecall.items(hits, timeZone: zone))
    }

    /// Suma al índice el último intercambio de una charla.
    func index(_ thread: ChatThread) async {
        guard let last = MemoryExchange.all(in: thread).last else { return }
        let id = thread.id
        _ = await store.ask { try $0.indexExchange(last, threadID: id) }
    }

    /// Calcula de a poco los vectores que falten. Se corta apenas la persona vuelve a escribir.
    func fillVectors(limit: Int = 400, cancel: CancelFlag) async {
        guard let profile = await embedder.prepare(gguf: modelPath()) else { return }
        var left = limit
        while left > 0, !cancel.isCancelled {
            guard let pending = await store.ask({ try $0.pendingVectors(model: profile.id, limit: 16) }), !pending.isEmpty else { return }
            for chunk in pending {
                if cancel.isCancelled { return }
                let text = chunk.kind == .card ? chunk.title + ": " + chunk.text : chunk.text
                // Un texto que no da vector se marca igual, vacío, para no volver a intentarlo para siempre.
                let vector = await embedder.passage(text) ?? []
                _ = await store.ask { try $0.setVector(vector, model: profile.id, chunk: chunk.id) }
            }
            left -= pending.count
        }
    }

    struct Status: Equatable, Sendable {
        var engine: String
        var total: Int
        var ready: Int
    }

    func status() async -> Status {
        let profile = await embedder.prepare(gguf: modelPath())
        let counts = await store.ask { try $0.indexCounts(model: profile?.id) } ?? (0, 0)
        let name: String
        switch profile?.id {
        case nil: name = "Solo por palabras (iOS todavía no dio el modelo de frases en español)"
        case EmbeddingEngine.sentenceProfile.id: name = "Por significado, con las frases en español de iOS"
        case EmbeddingEngine.contextualProfile.id: name = "Por significado, con el modelo de contexto de iOS"
        default: name = "Por significado, con el GGUF de embeddings importado"
        }
        return Status(engine: name, total: counts.0, ready: counts.1)
    }

    /// Fichas repetidas o que quedaron viejas. Solo las propone.
    func suggestions(_ library: MemoryLibrary) async -> [MemoryMerge] {
        let profile = await embedder.prepare(gguf: modelPath())
        var vectors: [String: [Float]] = [:]
        if let profile, let rows = await store.ask({ try $0.cardVectors(model: profile.id) }) {
            for (chunk, vector) in rows { vectors[chunk.ref] = vector }
        }
        return MemoryConsolidator.suggestions(library, cosine: { a, b in
            guard let x = vectors[a], let y = vectors[b], x.count == y.count, !x.isEmpty else { return nil }
            return VectorMath.dot(x, y)
        }, profile: profile)
    }
}
