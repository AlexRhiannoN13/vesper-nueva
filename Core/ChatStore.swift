import Foundation

/// Medición real de una respuesta (la da el motor; nada estimado).
struct ReplyStats: Codable, Equatable {
    var promptTokens: Int
    var generatedTokens: Int
    var tokensPerSecond: Double
    /// stop | length | cancelled | context | background | error
    var finish: String
    /// Build 3 (opcionales: las respuestas viejas no los tienen).
    /// Se pidió pensar y el modelo lo admite.
    var thinking: Bool? = nil
    /// Tokens generados dentro del bloque de pensamiento (contados por el motor, token a token).
    var thinkingTokens: Int? = nil
    /// Desde que el motor empezó hasta el primer texto visible de la respuesta, y el total.
    var firstVisibleMs: Int? = nil
    var totalMs: Int? = nil
    /// El motor cerró el pensamiento porque llegó a su tope.
    var thinkingCapped: Bool? = nil
    /// 0.12: tokens que propuso el borrador y cuántos acertó.
    var drafted: Int? = nil
    var draftHits: Int? = nil

    var answerTokens: Int { max(0, generatedTokens - (thinkingTokens ?? 0)) }

    /// «704+26 tok · 17.2 tok/s», más «· pensó 312 tok · respuesta 140 tok · 1.ª palabra 31,0 s de 45,2 s».
    var line: String {
        var s = "\(promptTokens)+\(generatedTokens) tok · \(String(format: "%.1f", tokensPerSecond)) tok/s"
        if thinking == true || (thinkingTokens ?? 0) > 0 {
            s += " · pensó \(thinkingTokens ?? 0) tok · respuesta \(answerTokens) tok"
            if thinkingCapped == true { s += " (pensamiento cortado en su tope)" }
        }
        if let drafted, drafted > 0 { s += " · acertó \(draftHits ?? 0) de \(drafted)" }
        if let first = firstVisibleMs, let total = totalMs {
            s += " · 1.ª palabra \(Self.seconds(first)) de \(Self.seconds(total))"
        } else if let total = totalMs {
            s += " · \(Self.seconds(total))"
        }
        switch finish {
        case "length": s += " · cortada por el máximo"
        case "cancelled": s += " · detenida"
        case "context": s += " · contexto lleno"
        case "background": s += " · interrumpida"
        case "repeticion": s += " · cortada: se estaba repitiendo"
        default: break
        }
        return s
    }

    /// «31,0 s»
    static func seconds(_ ms: Int) -> String {
        String(format: "%.1f s", Double(ms) / 1000).replacingOccurrences(of: ".", with: ",")
    }
}

/// Una respuesta que se cortó (segundo plano, pantalla bloqueada, cambio de app o la app se cerró).
struct Interruption: Codable, Equatable {
    /// segundo_plano | app_cerrada | conexion
    var reason: String
    /// Se cortó mientras pensaba (todavía sin texto visible).
    var duringThought: Bool

    var title: String {
        if reason == "conexion" { return "Respuesta cortada: se perdió la conexión con el modelo de afuera." }
        return reason == "app_cerrada" ? "Respuesta interrumpida: la app se cerró mientras respondía."
                                : "Respuesta interrumpida: la app pasó a segundo plano (iOS no deja usar la GPU ahí)."
    }
}

struct ChatMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case user, assistant, notice }
    var id: String = UUID().uuidString
    var role: Role
    var text: String
    var at: Date = Date()
    var stats: ReplyStats? = nil
    var modelName: String? = nil
    /// Build 3: respuesta cortada que se puede «Retomar». `text` es lo ya confirmado.
    var interruption: Interruption? = nil
    /// Foto o archivo que viaja con el texto. El texto escrito no se reemplaza por el adjunto.
    var attachment: ChatAttachment? = nil
    /// Texto leído del archivo, para el modelo. No se muestra en la burbuja ni se exporta en el diagnóstico.
    var attachmentBody: String? = nil
    /// Fotos de este mensaje, relativas a la carpeta de adjuntos.
    var photos: [String]? = nil
    /// Archivos de este mensaje. El texto escrito queda en `text`.
    var files: [ChatFile]? = nil
    /// Formato pedido para el resumen, si había un archivo. Nil si no se pidió.
    var summaryShape: String? = nil
    var summaryWords: Int? = nil
    /// Fuentes de una búsqueda. No se leen en voz alta ni se mandan al modelo como lista.
    var sources: [SearchSource]? = nil
    /// 0.11: algo que la app propone hacer y que la persona confirma. Nunca se ejecuta solo.
    var proposal: ActionProposal? = nil
    /// 0.11: qué recuerdos entraron en esta respuesta (para mostrarlos; no se mandan otra vez al modelo).
    var recalled: [RecalledItem]? = nil
    /// 0.14: quién la escribió, qué se mandó y cuánto costó. Nil en las de siempre.
    var route: RouteStamp? = nil
    /// Trae datos del Calendario o de Recordatorios: un modelo de afuera no lo lee nunca.
    var stays: Bool? = nil
}

extension ChatMessage {
    private enum CodingKeys: String, CodingKey {
        case id, role, text, at, stats, modelName, interruption, attachment, attachmentBody, photos, files, summaryShape, summaryWords, sources, proposal, recalled, route, stays
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        role = try c.decode(Role.self, forKey: .role)
        text = try c.decode(String.self, forKey: .text)
        at = try c.decodeIfPresent(Date.self, forKey: .at) ?? Date()
        stats = try c.decodeIfPresent(ReplyStats.self, forKey: .stats)
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName)
        interruption = try c.decodeIfPresent(Interruption.self, forKey: .interruption)
        attachment = try c.decodeIfPresent(ChatAttachment.self, forKey: .attachment)
        attachmentBody = try c.decodeIfPresent(String.self, forKey: .attachmentBody)
        photos = try c.decodeIfPresent([String].self, forKey: .photos)
        files = try c.decodeIfPresent([ChatFile].self, forKey: .files)
        summaryShape = try c.decodeIfPresent(String.self, forKey: .summaryShape)
        summaryWords = try c.decodeIfPresent(Int.self, forKey: .summaryWords)
        sources = try c.decodeIfPresent([SearchSource].self, forKey: .sources)
        proposal = try c.decodeIfPresent(ActionProposal.self, forKey: .proposal)
        recalled = try c.decodeIfPresent([RecalledItem].self, forKey: .recalled)
        route = (try? c.decodeIfPresent(RouteStamp.self, forKey: .route)) ?? nil
        stays = (try? c.decodeIfPresent(Bool.self, forKey: .stays)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(role, forKey: .role)
        try c.encode(text, forKey: .text)
        try c.encode(at, forKey: .at)
        try c.encodeIfPresent(stats, forKey: .stats)
        try c.encodeIfPresent(modelName, forKey: .modelName)
        try c.encodeIfPresent(interruption, forKey: .interruption)
        try c.encodeIfPresent(attachment, forKey: .attachment)
        try c.encodeIfPresent(attachmentBody, forKey: .attachmentBody)
        try c.encodeIfPresent(photos, forKey: .photos)
        try c.encodeIfPresent(files, forKey: .files)
        try c.encodeIfPresent(summaryShape, forKey: .summaryShape)
        try c.encodeIfPresent(summaryWords, forKey: .summaryWords)
        try c.encodeIfPresent(sources, forKey: .sources)
        try c.encodeIfPresent(proposal, forKey: .proposal)
        try c.encodeIfPresent(recalled, forKey: .recalled)
        try c.encodeIfPresent(route, forKey: .route)
        try c.encodeIfPresent(stays, forKey: .stays)
    }
}

struct ChatThread: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var title: String = ChatThread.untitled
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var messages: [ChatMessage] = []
    /// Cuántos mensajes viejos ya se avisó que el modelo dejó de ver (para avisar en el chat solo cuando crece).
    var droppedNoticeAt: Int? = nil
    /// 0.11: resumen de lo que ya no entra textual. Los mensajes originales siguen guardados y visibles.
    var summary: ThreadSummary? = nil
    /// 0.11: cuántos mensajes hay en la base si todavía no se leyeron. `nil` = `messages` está completo.
    var unloadedCount: Int? = nil

    var isLoaded: Bool { unloadedCount == nil }
    var messageCount: Int { unloadedCount ?? messages.count }

    static let untitled = "Charla nueva"

    /// Historial que ve el modelo: solo usuario y VESPER (los avisos de la app no entran).
    var promptHistory: [PromptMessage] { promptHistory(before: nil) }

    /// Historial hasta antes del mensaje `id` (para «Retomar»: la respuesta cortada no va como turno, va como prefijo).
    /// Las respuestas de VESPER entran SIN pensamiento: se guardan limpias y además se vuelven a limpiar acá.
    func promptHistory(before id: String?) -> [PromptMessage] {
        let upTo = id.flatMap { target in messages.firstIndex { $0.id == target } } ?? messages.count
        let from = min(summarizedCount, upTo)
        return messages[from..<upTo].compactMap(Self.prompt)
    }

    /// Cuántos mensajes del principio ya están en el resumen. 0 si no hay o si dejó de corresponder.
    var summarizedCount: Int {
        guard let summary, let last = messages.firstIndex(where: { $0.id == summary.throughID }) else { return 0 }
        return last + 1
    }

    /// Un mensaje guardado, tal como lo lee el modelo. `nil` si no le corresponde verlo (avisos, vacíos).
    static func prompt(_ m: ChatMessage) -> PromptMessage? {
            switch m.role {
            case .user:
                var outgoing: [OutgoingFile] = (m.files ?? []).map { OutgoingFile(name: $0.name, pages: $0.pages, body: $0.text) }
                if outgoing.isEmpty, m.attachment?.kind == "file", let name = m.attachment?.name, let body = m.attachmentBody {
                    outgoing = [OutgoingFile(name: name, pages: nil, body: body)]
                }
                let format = m.summaryShape.flatMap(SummaryShape.init(rawValue:))?.instruction(maxWords: m.summaryWords ?? 0)
                let content = AttachmentCompose.modelText(prompt: m.text, files: outgoing, photoCount: (m.photos ?? []).count, formatLine: format)
                if content.isEmpty && (m.photos ?? []).isEmpty { return nil }
                return PromptMessage(role: .user, content: content)
            case .assistant:
                let clean = ReplySanitizer.parse(Gemma4Template.stripThinking(m.text), streaming: false).visible
                return clean.isEmpty ? nil : PromptMessage(role: .assistant, content: clean)
            case .notice: return nil
            }
    }
}

/// Charlas en memoria. Se guardan en SQLite (`ChatDatabase`); el JSON queda para migrar y para respaldos.
struct ChatArchive: Codable, Equatable {
    var threads: [ChatThread] = []
    var activeID: String? = nil

    static let maxTitle = 40

    var active: ChatThread? { threads.first { $0.id == activeID } }

    /// Abre una charla nueva. Si la activa está vacía, se reutiliza (no se juntan charlas vacías).
    @discardableResult
    mutating func newThread(now: Date = Date()) -> String {
        if let a = active, a.isLoaded, a.messages.isEmpty { return a.id }
        let t = ChatThread(createdAt: now, updatedAt: now)
        threads.insert(t, at: 0)
        activeID = t.id
        return t.id
    }

    mutating func select(_ id: String) {
        if threads.contains(where: { $0.id == id }) { activeID = id }
    }

    mutating func delete(_ id: String) {
        threads.removeAll { $0.id == id }
        if activeID == id { activeID = threads.first?.id }
    }

    /// Agrega un mensaje a la charla activa (la crea si no hay) y devuelve su id.
    @discardableResult
    mutating func append(_ message: ChatMessage) -> String {
        if active == nil { newThread(now: message.at) }
        guard let i = threads.firstIndex(where: { $0.id == activeID }) else { return message.id }
        threads[i].messages.append(message)
        threads[i].updatedAt = message.at
        if threads[i].title == ChatThread.untitled, message.role == .user {
            threads[i].title = Self.title(from: message.text)
        }
        // La charla tocada sube al principio.
        let t = threads.remove(at: i)
        threads.insert(t, at: 0)
        return message.id
    }

    mutating func update(_ messageID: String, _ change: (inout ChatMessage) -> Void) {
        for i in threads.indices {
            if let j = threads[i].messages.firstIndex(where: { $0.id == messageID }) {
                change(&threads[i].messages[j])
                return
            }
        }
    }

    /// Si el modelo dejó de ver MÁS mensajes viejos que la última vez, deja un aviso visible en el chat (los avisos
    /// no entran al historial del modelo). Devuelve si agregó el aviso.
    @discardableResult
    mutating func noteDropped(_ dropped: Int, contextSize: Int, now: Date = Date()) -> Bool {
        guard dropped > 0, let i = threads.firstIndex(where: { $0.id == activeID }),
              dropped > (threads[i].droppedNoticeAt ?? 0) else { return false }
        threads[i].droppedNoticeAt = dropped
        threads[i].messages.append(ChatMessage(role: .notice, text: Self.droppedText(dropped, contextSize: contextSize), at: now))
        return true
    }

    static func droppedText(_ dropped: Int, contextSize: Int) -> String {
        let what = dropped == 1 ? "el mensaje más viejo" : "los \(dropped) mensajes más viejos"
        let tip = contextSize < 8192 ? " Para charlas largas subí el contexto a 8192 en Configuración, o abrí un chat nuevo." : " Para seguir con todo a la vista, abrí un chat nuevo."
        return "VESPER ya no ve \(what) de esta charla: no entran en el contexto de \(contextSize) tokens." + tip
    }

    mutating func remove(_ messageID: String) {
        for i in threads.indices { threads[i].messages.removeAll { $0.id == messageID } }
    }

    static func title(from text: String) -> String {
        let one = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let t = one.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return ChatThread.untitled }
        return t.count > maxTitle ? String(t.prefix(maxTitle - 1)) + "…" : t
    }

    // MARK: Guardado

    static func load(from url: URL) -> ChatArchive {
        guard let data = try? Data(contentsOf: url) else { return ChatArchive() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var archive = try? decoder.decode(ChatArchive.self, from: data) else {
            // Archivo dañado: se aparta (no se borra) y se arranca vacío.
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("danado-\(Int(Date().timeIntervalSince1970))"))
            return ChatArchive()
        }
        if archive.active == nil { archive.activeID = archive.threads.first?.id }
        return archive
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
