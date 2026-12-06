import Foundation

/// Medición real de una respuesta (la da el motor; nada estimado).
struct ReplyStats: Codable, Equatable {
    var promptTokens: Int
    var generatedTokens: Int
    var tokensPerSecond: Double
    /// stop | length | cancelled | context | error
    var finish: String

    /// Igual que ASTRA: «704+26 tok · 17.2 tok/s».
    var line: String {
        var s = "\(promptTokens)+\(generatedTokens) tok · \(String(format: "%.1f", tokensPerSecond)) tok/s"
        switch finish {
        case "length": s += " · cortada por el máximo"
        case "cancelled": s += " · detenida"
        case "context": s += " · contexto lleno"
        default: break
        }
        return s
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
}

struct ChatThread: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var title: String = ChatThread.untitled
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var messages: [ChatMessage] = []

    static let untitled = "Charla nueva"

    /// Historial que ve el modelo: solo usuario y VESPER (los avisos de la app no entran).
    var promptHistory: [PromptMessage] {
        messages.compactMap { m in
            switch m.role {
            case .user: return PromptMessage(role: .user, content: m.text)
            case .assistant: return m.text.isEmpty ? nil : PromptMessage(role: .assistant, content: m.text)
            case .notice: return nil
            }
        }
    }
}

/// Charlas guardadas en un archivo JSON local. Sin red y sin nube.
struct ChatArchive: Codable, Equatable {
    var threads: [ChatThread] = []
    var activeID: String? = nil

    static let maxTitle = 40

    var active: ChatThread? { threads.first { $0.id == activeID } }

    /// Abre una charla nueva. Si la activa está vacía, se reutiliza (no se juntan charlas vacías).
    @discardableResult
    mutating func newThread(now: Date = Date()) -> String {
        if let a = active, a.messages.isEmpty { return a.id }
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
