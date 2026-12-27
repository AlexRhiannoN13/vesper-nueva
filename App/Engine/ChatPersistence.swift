import Foundation

/// Todo lo que se guarda pasa por acá, en una sola cola y fuera de la pantalla.
/// Guarda en SQLite y escribe solo lo que cambió. Si la base no abre, sigue con archivos JSON aparte y avisa.
final class ChatPersistence: @unchecked Sendable {
    struct Opening {
        var archive: ChatArchive
        var library: MemoryLibrary
        var notice: String?
    }

    /// Los JSON de la 0.10.17 quedan donde estaban: sirven de copia y permiten volver a esa versión.
    static let oldChats = "chats.json"
    static let oldMemory = "memory.json"
    private static let importedKey = "json_importado"

    private let root: URL
    private let queue = DispatchQueue(label: "vesper.datos", qos: .userInitiated)
    // Todo lo de abajo se toca solo desde `queue`.
    private var database: ChatDatabase?
    /// Lo último que quedó escrito: contra esto se calcula qué cambió.
    private var saved = ChatArchive()
    private var savedLibrary = MemoryLibrary()
    private var failures = 0
    /// Se llama desde la cola cuando algo no se pudo guardar.
    var onProblem: (@Sendable (String) -> Void)?

    init(root: URL) { self.root = root }

    private func url(_ name: String) -> URL { root.appendingPathComponent(name) }

    // MARK: Abrir y migrar

    func open() -> Opening { queue.sync { openNow() } }

    private func openNow() -> Opening {
        let file = url(ChatDatabase.fileName)
        do {
            return try start(ChatDatabase(path: file.path))
        } catch let error as VesperError where error.code == "base_mas_nueva" {
            return emergency(error.message)
        } catch {
            guard Self.isDamaged(file) else {
                return emergency("No se pudo abrir la base de datos. Tus charlas siguen guardadas; esta sesión se guarda aparte.")
            }
            // Dañada: se aparta entera, no se borra, y se vuelve a armar con la copia que haya.
            let stamp = Int(Date().timeIntervalSince1970)
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.moveItem(atPath: file.path + suffix, toPath: file.path + ".danada-\(stamp)" + suffix)
            }
            do {
                var opening = try start(ChatDatabase(path: file.path))
                opening.notice = "La base de datos estaba dañada. La aparté y seguí con la copia de la versión anterior."
                return opening
            } catch { return emergency("No se pudo crear la base de datos. Esta sesión se guarda aparte.") }
        }
    }

    private func start(_ db: ChatDatabase) throws -> Opening {
        var notice: String?
        let chats = url(Self.oldChats), memory = url(Self.oldMemory)
        let stamp = Self.stamp([chats, memory])
        if db.meta(ChatDatabase.migratedKey) == nil {
            if let stamp {
                let report = try db.migrate(archive: ChatArchive.load(from: chats), library: MemoryLibrary.load(from: memory))
                try db.setMeta(Self.importedKey, stamp)
                if report.messages > 0 {
                    notice = "Listo: pasé \(report.threads) charlas, \(report.messages) mensajes y \(report.cards) fichas al guardado nuevo. Los archivos anteriores quedaron de copia."
                }
            }
        } else if let stamp, stamp != db.meta(Self.importedKey) {
            // Se volvió a usar la 0.10.17 y después esta: se suma lo nuevo, sin pisar nada.
            let report = try db.merge(archive: ChatArchive.load(from: chats), library: MemoryLibrary.load(from: memory))
            try db.setMeta(Self.importedKey, stamp)
            if report.messages + report.cards > 0 { notice = "Sumé \(report.messages) mensajes y \(report.cards) fichas de la versión anterior." }
        }
        try mergeEmergency(into: db)
        database = db
        saved = try db.loadArchive()
        savedLibrary = try db.loadMemory()
        Self.protect(url(ChatDatabase.fileName))
        return Opening(archive: saved, library: savedLibrary, notice: notice)
    }

    private func emergency(_ message: String) -> Opening {
        database = nil
        saved = ChatArchive.load(from: url("chats-aparte.json"))
        savedLibrary = MemoryLibrary.load(from: url("memory-aparte.json"))
        return Opening(archive: saved, library: savedLibrary, notice: message)
    }

    /// Lo que se escribió mientras la base no abría vuelve a la base.
    private func mergeEmergency(into db: ChatDatabase) throws {
        let chats = url("chats-aparte.json"), memory = url("memory-aparte.json")
        guard Self.stamp([chats, memory]) != nil else { return }
        _ = try db.merge(archive: ChatArchive.load(from: chats), library: MemoryLibrary.load(from: memory))
        let when = Int(Date().timeIntervalSince1970)
        for file in [chats, memory] { try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("sumado-\(when)")) }
    }

    /// Fecha y tamaño de los archivos: cambia si otra versión los volvió a escribir.
    private static func stamp(_ files: [URL]) -> String? {
        let parts = files.compactMap { file -> String? in
            guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let date = values[.modificationDate] as? Date, let size = values[.size] as? NSNumber else { return nil }
            return "\(Int(date.timeIntervalSince1970))-\(size)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    private static func isDamaged(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 16)) ?? Data()
        guard head.count == 16, head.starts(with: Data("SQLite format 3".utf8)) else { return !head.isEmpty }
        guard let db = try? Database(path: file.path) else { return false }
        return (try? db.scalar("PRAGMA quick_check(1)")?.text) != "ok"
    }

    /// Cifrado del iPhone: los datos no se leen con el teléfono bloqueado, salvo lo que ya estaba abierto.
    private static func protect(_ file: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: file.path + suffix)
        }
    }

    // MARK: Charlas

    func save(_ archive: ChatArchive) { queue.async { self.write(archive) } }

    /// Espera a que quede escrito. Para cuando la app pasa a segundo plano.
    func flush(_ archive: ChatArchive) { queue.sync { self.write(archive) } }

    private func write(_ archive: ChatArchive) {
        do {
            if let database {
                try database.apply(ArchiveDiff.changes(from: saved, to: archive))
            } else if archive != saved {
                try archive.save(to: url("chats-aparte.json"))
            }
            saved = archive
            failures = 0
        } catch {
            // `saved` no avanza: el próximo guardado vuelve a intentar todo lo que falta.
            failures += 1
            if failures == 1 || failures % 20 == 0 { onProblem?("No se pudieron guardar las charlas. Voy a volver a intentar.") }
        }
    }

    /// Mensajes de una charla que todavía no estaba en memoria.
    func messages(of thread: String) async -> [ChatMessage]? {
        await withCheckedContinuation { done in
            queue.async {
                let messages = try? self.database?.loadMessages(thread: thread)
                if let messages, let index = self.saved.threads.firstIndex(where: { $0.id == thread }), !self.saved.threads[index].isLoaded {
                    self.saved.threads[index].messages = messages
                    self.saved.threads[index].unloadedCount = nil
                }
                done.resume(returning: messages)
            }
        }
    }

    // MARK: Fichas

    func save(_ library: MemoryLibrary) {
        queue.async {
            guard library != self.savedLibrary else { return }
            do {
                if let database = self.database { try database.saveMemory(library) } else { library.save(to: self.url("memory-aparte.json")) }
                self.savedLibrary = library
            } catch { self.onProblem?("No se pudieron guardar las fichas.") }
        }
    }

    // MARK: Índice

    /// Un pedido a la base, en su cola. `nil` si no hay base o si falla.
    func ask<T>(_ body: @escaping (ChatDatabase) throws -> T) async -> T? {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.database.flatMap { try? body($0) }) }
        }
    }

    // MARK: Respaldo

    func everything() async throws -> (ChatArchive, MemoryLibrary) {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                do { done.resume(returning: (try self.database?.loadEverything() ?? self.saved, self.savedLibrary)) } catch { done.resume(throwing: error) }
            }
        }
    }

    /// Suma un respaldo. No borra ni pisa lo que hay. Devuelve el estado nuevo.
    func merge(_ content: BackupContent) async throws -> (ChatArchive, MemoryLibrary, ChatDatabase.MigrationReport) {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                do {
                    guard let database = self.database else { throw VesperError("sin_base", "La base de datos no está disponible en esta sesión.") }
                    let report = try database.merge(archive: content.archive, library: content.memory)
                    self.saved = try database.loadArchive()
                    self.savedLibrary = try database.loadMemory()
                    done.resume(returning: (self.saved, self.savedLibrary, report))
                } catch { done.resume(throwing: error) }
            }
        }
    }

    // MARK: La copia de la 0.10.17

    func oldCopyBytes() -> Int64 {
        [Self.oldChats, Self.oldMemory].reduce(0) { total, name in
            total + (((try? FileManager.default.attributesOfItem(atPath: url(name).path)[.size]) as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Solo a pedido de la persona, y solo si lo nuevo ya está en la base.
    func deleteOldCopy() -> Bool {
        queue.sync {
            guard let database, database.meta(ChatDatabase.migratedKey) != nil else { return false }
            for name in [Self.oldChats, Self.oldMemory] { try? FileManager.default.removeItem(at: url(name)) }
            return true
        }
    }
}
