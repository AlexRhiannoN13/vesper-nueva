import Foundation

/// Lo que cambió entre dos estados de las charlas. La base escribe solo esto, no todo el archivo.
struct ArchiveChange: Equatable {
    struct Row: Equatable {
        var threadID: String
        var position: Int
        var message: ChatMessage
    }
    var threads: [ChatThread] = []
    var deletedThreads: [String] = []
    var messages: [Row] = []
    var deletedMessages: [String] = []
    /// Doble opcional: `nil` = no cambió; `.some(nil)` = ya no hay charla abierta.
    var activeID: String??

    var isEmpty: Bool {
        threads.isEmpty && deletedThreads.isEmpty && messages.isEmpty && deletedMessages.isEmpty && activeID == nil
    }
}

enum ArchiveDiff {
    static func changes(from old: ChatArchive, to new: ChatArchive) -> ArchiveChange {
        var out = ArchiveChange()
        if old.activeID != new.activeID { out.activeID = .some(new.activeID) }
        let before = Dictionary(old.threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(new.threads.map(\.id))
        out.deletedThreads = old.threads.map(\.id).filter { !kept.contains($0) }
        for thread in new.threads {
            guard let previous = before[thread.id] else {
                out.threads.append(header(thread))
                out.messages += rows(thread)
                continue
            }
            if header(previous) != header(thread) { out.threads.append(header(thread)) }
            // Una charla sin leer no tiene mensajes en memoria: eso no quiere decir que se hayan borrado.
            guard thread.isLoaded else { continue }
            guard previous.isLoaded else { continue }
            if previous.messages == thread.messages { continue }
            var positions: [String: Int] = [:]
            for (index, message) in previous.messages.enumerated() { positions[message.id] = index }
            for (index, message) in thread.messages.enumerated() {
                if let at = positions.removeValue(forKey: message.id), at == index, previous.messages[at] == message { continue }
                out.messages.append(.init(threadID: thread.id, position: index, message: message))
            }
            out.deletedMessages += positions.keys.sorted()
        }
        return out
    }

    /// La charla sin sus mensajes: título, fechas, resumen y avisos.
    static func header(_ thread: ChatThread) -> ChatThread {
        var copy = thread
        copy.messages = []
        copy.unloadedCount = nil
        return copy
    }

    private static func rows(_ thread: ChatThread) -> [ArchiveChange.Row] {
        thread.messages.enumerated().map { .init(threadID: thread.id, position: $0.offset, message: $0.element) }
    }
}
