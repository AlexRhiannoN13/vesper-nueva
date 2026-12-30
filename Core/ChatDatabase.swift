import Foundation

/// Charlas, fichas e índice de memoria en un solo archivo SQLite local.
/// Una instancia se usa desde una sola cola: la app la pone detrás de `ChatPersistence`.
final class ChatDatabase {
    static let schemaVersion: Int64 = 1
    static let fileName = "vesper.sqlite"

    let db: Database
    /// Falso si esta compilación de SQLite no trae FTS5: la búsqueda por palabras usa LIKE.
    private(set) var hasFTS = true

    init(path: String) throws {
        db = try Database(path: path)
        // WAL: escribir no traba leer. NORMAL: ante un corte de energía se puede perder lo último, no se rompe la base.
        _ = try? db.rows("PRAGMA journal_mode=WAL")
        try db.script("PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY;")
        try migrateSchema()
    }

    private func migrateSchema() throws {
        let version = try db.scalar("PRAGMA user_version")?.int ?? 0
        guard version <= Self.schemaVersion else {
            throw VesperError("base_mas_nueva", "Los datos son de una versión más nueva de VESPER. Actualizá la app para abrirlos.")
        }
        if version < 1 {
            try db.transaction {
                try db.script("""
                CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS threads(
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL,
                    dropped_notice INTEGER, summary TEXT);
                CREATE INDEX IF NOT EXISTS threads_by_date ON threads(updated_at DESC);
                CREATE TABLE IF NOT EXISTS messages(
                    id TEXT PRIMARY KEY, thread_id TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL, role TEXT NOT NULL, text TEXT NOT NULL, at REAL NOT NULL, extra BLOB NOT NULL);
                CREATE INDEX IF NOT EXISTS messages_by_thread ON messages(thread_id, position);
                CREATE TABLE IF NOT EXISTS file_texts(
                    message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
                    slot INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY(message_id, slot)) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS memory_groups(id TEXT PRIMARY KEY, name TEXT NOT NULL, position INTEGER NOT NULL);
                CREATE TABLE IF NOT EXISTS memory_cards(
                    id TEXT PRIMARY KEY, group_id TEXT NOT NULL REFERENCES memory_groups(id) ON DELETE CASCADE,
                    title TEXT NOT NULL, body TEXT NOT NULL, at REAL NOT NULL, position INTEGER NOT NULL);
                CREATE TABLE IF NOT EXISTS chunks(
                    id INTEGER PRIMARY KEY, kind TEXT NOT NULL, ref TEXT NOT NULL, thread_id TEXT, title TEXT NOT NULL,
                    text TEXT NOT NULL, at REAL NOT NULL, model TEXT, vector BLOB, UNIQUE(kind, ref));
                CREATE INDEX IF NOT EXISTS chunks_by_thread ON chunks(thread_id);
                CREATE INDEX IF NOT EXISTS chunks_by_model ON chunks(model);
                PRAGMA user_version = 1;
                """)
            }
        }
        do {
            try db.script("CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(title, text, tokenize='unicode61 remove_diacritics 2')")
        } catch { hasFTS = false }
    }

    // MARK: Meta

    func meta(_ key: String) -> String? { (try? db.scalar("SELECT value FROM meta WHERE key=?", [.text(key)]))?.text }
    func setMeta(_ key: String, _ value: String?) throws {
        if let value {
            try db.run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(value)])
        } else {
            try db.run("DELETE FROM meta WHERE key=?", [.text(key)])
        }
    }

    // MARK: Charlas

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Escribe un cambio entero o nada.
    func apply(_ change: ArchiveChange) throws {
        guard !change.isEmpty else { return }
        try db.transaction { try write(change) }
    }

    private func write(_ change: ArchiveChange) throws {
        for id in change.deletedThreads {
            try removeChunks("thread_id=?", [.text(id)])
            try db.run("DELETE FROM threads WHERE id=?", [.text(id)])
        }
        for thread in change.threads {
            let summary = try thread.summary.map { String(decoding: try Self.encoder().encode($0), as: UTF8.self) }
            try db.run("""
            INSERT INTO threads(id,title,created_at,updated_at,dropped_notice,summary) VALUES(?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET title=excluded.title, created_at=excluded.created_at, updated_at=excluded.updated_at,
                dropped_notice=excluded.dropped_notice, summary=excluded.summary
            """, [.text(thread.id), .text(thread.title), .real(thread.createdAt.timeIntervalSinceReferenceDate),
                  .real(thread.updatedAt.timeIntervalSinceReferenceDate), .optional(thread.droppedNoticeAt), .optional(summary)])
        }
        for id in change.deletedMessages {
            try removeChunks("kind='charla' AND ref=?", [.text(id)])
            try db.run("DELETE FROM messages WHERE id=?", [.text(id)])
        }
        for row in change.messages { try write(row) }
        if let active = change.activeID { try setMeta("active_thread", active) }
    }

    /// El texto de los archivos va en su propia tabla: escribir un mensaje no vuelve a escribir un PDF.
    private func write(_ row: ArchiveChange.Row) throws {
        var slim = row.message
        var bodies: [(Int, String)] = []
        if let files = slim.files {
            slim.files = files.enumerated().map { index, file in
                bodies.append((index, file.text))
                var copy = file
                copy.text = ""
                return copy
            }
        }
        if let body = slim.attachmentBody {
            bodies.append((-1, body))
            slim.attachmentBody = nil
        }
        let text = slim.text
        slim.text = ""
        let extra = try Self.encoder().encode(slim)
        try db.run("""
        INSERT INTO messages(id,thread_id,position,role,text,at,extra) VALUES(?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET thread_id=excluded.thread_id, position=excluded.position, role=excluded.role,
            text=excluded.text, at=excluded.at, extra=excluded.extra
        """, [.text(slim.id), .text(row.threadID), .int(Int64(row.position)), .text(slim.role.rawValue), .text(text),
              .real(slim.at.timeIntervalSinceReferenceDate), .blob(extra)])
        if bodies.isEmpty {
            try db.run("DELETE FROM file_texts WHERE message_id=?", [.text(slim.id)])
        } else {
            for (slot, body) in bodies {
                try db.run("""
                INSERT INTO file_texts(message_id,slot,body) VALUES(?,?,?)
                ON CONFLICT(message_id,slot) DO UPDATE SET body=excluded.body WHERE body<>excluded.body
                """, [.text(slim.id), .int(Int64(slot)), .text(body)])
            }
        }
    }

    /// Títulos y fechas de todas las charlas; mensajes solo de la abierta.
    func loadArchive() throws -> ChatArchive {
        var archive = ChatArchive()
        let rows = try db.rows("""
        SELECT t.id,t.title,t.created_at,t.updated_at,t.dropped_notice,t.summary,
               (SELECT COUNT(*) FROM messages m WHERE m.thread_id=t.id)
        FROM threads t ORDER BY t.updated_at DESC, t.rowid DESC
        """)
        archive.threads = rows.compactMap { row in
            guard let id = row[0].text, let title = row[1].text, let created = row[2].real, let updated = row[3].real else { return nil }
            var thread = ChatThread(id: id, title: title, createdAt: Date(timeIntervalSinceReferenceDate: created),
                                    updatedAt: Date(timeIntervalSinceReferenceDate: updated))
            thread.droppedNoticeAt = row[4].int.map(Int.init)
            thread.summary = row[5].text.flatMap { try? Self.decoder().decode(ThreadSummary.self, from: Data($0.utf8)) }
            thread.unloadedCount = Int(row[6].int ?? 0)
            return thread
        }
        let saved = meta("active_thread")
        archive.activeID = archive.threads.contains { $0.id == saved } ? saved : archive.threads.first?.id
        if let index = archive.threads.firstIndex(where: { $0.id == archive.activeID }) {
            archive.threads[index].messages = try loadMessages(thread: archive.threads[index].id)
            archive.threads[index].unloadedCount = nil
        }
        return archive
    }

    func loadMessages(thread id: String) throws -> [ChatMessage] {
        var bodies: [String: [Int: String]] = [:]
        try db.each("""
        SELECT f.message_id,f.slot,f.body FROM file_texts f JOIN messages m ON m.id=f.message_id WHERE m.thread_id=?
        """, [.text(id)]) { row in
            guard let message = row[0].text, let slot = row[1].int, let body = row[2].text else { return }
            bodies[message, default: [:]][Int(slot)] = body
        }
        var out: [ChatMessage] = []
        let decoder = Self.decoder()
        try db.each("SELECT id,role,text,at,extra FROM messages WHERE thread_id=? ORDER BY position,rowid", [.text(id)]) { row in
            guard let id = row[0].text, let role = row[1].text.flatMap(ChatMessage.Role.init(rawValue:)), let text = row[2].text,
                  let at = row[3].real else { return }
            // Si el detalle no se pudiera leer, el texto de la charla se conserva igual.
            var message = row[4].blob.flatMap { try? decoder.decode(ChatMessage.self, from: $0) } ?? ChatMessage(id: id, role: role, text: text)
            message.id = id
            message.role = role
            message.text = text
            message.at = Date(timeIntervalSinceReferenceDate: at)
            if let slots = bodies[id] {
                message.attachmentBody = slots[-1]
                if let files = message.files {
                    message.files = files.enumerated().map { index, file in
                        var copy = file
                        copy.text = slots[index] ?? ""
                        return copy
                    }
                }
            }
            out.append(message)
        }
        return out
    }

    /// Todo, con los mensajes de todas las charlas. Para respaldar y para comprobar la migración.
    func loadEverything() throws -> ChatArchive {
        var archive = try loadArchive()
        for index in archive.threads.indices where !archive.threads[index].isLoaded {
            archive.threads[index].messages = try loadMessages(thread: archive.threads[index].id)
            archive.threads[index].unloadedCount = nil
        }
        return archive
    }

    // MARK: Fichas

    func saveMemory(_ library: MemoryLibrary) throws {
        try db.transaction { try writeMemory(library) }
    }

    private func writeMemory(_ library: MemoryLibrary) throws {
        try setMeta("memory_enabled", library.enabled ? "1" : "0")
        let retired = String(decoding: try Self.encoder().encode(library.retired), as: UTF8.self)
        try setMeta("memory_retired", retired)
        try db.run("DELETE FROM memory_groups")
        for (g, group) in library.groups.enumerated() {
            try db.run("INSERT INTO memory_groups(id,name,position) VALUES(?,?,?)", [.text(group.id), .text(group.name), .int(Int64(g))])
            for (c, card) in group.cards.enumerated() {
                try db.run("INSERT INTO memory_cards(id,group_id,title,body,at,position) VALUES(?,?,?,?,?,?)",
                           [.text(card.id), .text(group.id), .text(card.title), .text(card.body),
                            .real(card.at.timeIntervalSinceReferenceDate), .int(Int64(c))])
            }
        }
        try syncCards(library)
    }

    func loadMemory() throws -> MemoryLibrary {
        var library = MemoryLibrary()
        library.enabled = meta("memory_enabled") != "0"
        if let json = meta("memory_retired") {
            library.retired = (try? Self.decoder().decode([RetiredCard].self, from: Data(json.utf8))) ?? []
        }
        library.groups = try db.rows("SELECT id,name FROM memory_groups ORDER BY position").compactMap { row in
            guard let id = row[0].text, let name = row[1].text else { return nil }
            let cards: [MemoryCard] = try db.rows("SELECT id,title,body,at FROM memory_cards WHERE group_id=? ORDER BY position", [.text(id)]).compactMap {
                guard let card = $0[0].text, let title = $0[1].text, let body = $0[2].text, let at = $0[3].real else { return nil }
                return MemoryCard(id: card, title: title, body: body, at: Date(timeIntervalSinceReferenceDate: at))
            }
            return MemoryGroup(id: id, name: name, cards: cards)
        }
        return library
    }

    // MARK: Índice de memoria

    /// Deja en el índice exactamente las fichas que hay. Una ficha editada pierde su vector: se vuelve a calcular.
    private func syncCards(_ library: MemoryLibrary) throws {
        var alive: Set<String> = []
        for group in library.groups {
            for card in group.cards {
                alive.insert(card.id)
                try upsertChunk(kind: .card, ref: card.id, threadID: nil, title: group.name, text: card.body, at: card.at)
            }
        }
        for row in try db.rows("SELECT ref FROM chunks WHERE kind='ficha'") {
            if let ref = row[0].text, !alive.contains(ref) { try removeChunks("kind='ficha' AND ref=?", [.text(ref)]) }
        }
    }

    func indexExchange(_ exchange: MemoryExchange, threadID: String) throws {
        try db.transaction {
            guard try db.scalar("SELECT 1 FROM messages WHERE id=?", [.text(exchange.ref)]) != nil else { return }
            try upsertChunk(kind: .chat, ref: exchange.ref, threadID: threadID, title: "", text: exchange.text, at: exchange.at)
        }
    }

    private func upsertChunk(kind: MemoryChunk.Kind, ref: String, threadID: String?, title: String, text: String, at: Date) throws {
        if let row = try db.rows("SELECT id,title,text FROM chunks WHERE kind=? AND ref=?", [.text(kind.rawValue), .text(ref)]).first,
           let id = row[0].int {
            if row[1].text == title && row[2].text == text { return }
            try db.run("UPDATE chunks SET title=?,text=?,at=?,model=NULL,vector=NULL WHERE id=?",
                       [.text(title), .text(text), .real(at.timeIntervalSinceReferenceDate), .int(id)])
            if hasFTS {
                try db.run("DELETE FROM chunks_fts WHERE rowid=?", [.int(id)])
                try db.run("INSERT INTO chunks_fts(rowid,title,text) VALUES(?,?,?)", [.int(id), .text(title), .text(text)])
            }
            return
        }
        try db.run("INSERT INTO chunks(kind,ref,thread_id,title,text,at) VALUES(?,?,?,?,?,?)",
                   [.text(kind.rawValue), .text(ref), .optional(threadID), .text(title), .text(text), .real(at.timeIntervalSinceReferenceDate)])
        if hasFTS, let id = try db.scalar("SELECT last_insert_rowid()")?.int {
            try db.run("INSERT INTO chunks_fts(rowid,title,text) VALUES(?,?,?)", [.int(id), .text(title), .text(text)])
        }
    }

    private func removeChunks(_ condition: String, _ values: [Database.Value]) throws {
        if hasFTS { try db.run("DELETE FROM chunks_fts WHERE rowid IN (SELECT id FROM chunks WHERE \(condition))", values) }
        try db.run("DELETE FROM chunks WHERE \(condition)", values)
    }

    /// Lo que todavía no tiene vector de este modelo. Se calcula de a poco, con la app quieta.
    func pendingVectors(model: String, limit: Int) throws -> [MemoryChunk] {
        try db.rows("SELECT id,kind,ref,thread_id,title,text,at FROM chunks WHERE model IS NULL OR model<>? ORDER BY kind DESC, at DESC LIMIT ?",
                    [.text(model), .int(Int64(limit))]).compactMap(Self.chunk)
    }

    func setVector(_ vector: [Float], model: String, chunk id: Int64) throws {
        try db.run("UPDATE chunks SET model=?,vector=? WHERE id=?", [.text(model), .blob(VectorMath.data(vector)), .int(id)])
    }

    func indexCounts(model: String?) throws -> (total: Int, ready: Int) {
        let total = try db.scalar("SELECT COUNT(*) FROM chunks")?.int ?? 0
        let ready = try model.map { try db.scalar("SELECT COUNT(*) FROM chunks WHERE model=?", [.text($0)])?.int ?? 0 } ?? 0
        return (Int(total), Int(ready))
    }

    private static func chunk(_ row: [Database.Value]) -> MemoryChunk? {
        guard let id = row[0].int, let kind = row[1].text.flatMap(MemoryChunk.Kind.init(rawValue:)), let ref = row[2].text,
              let title = row[4].text, let text = row[5].text, let at = row[6].real else { return nil }
        return MemoryChunk(id: id, kind: kind, ref: ref, threadID: row[3].text, title: title, text: text,
                           at: Date(timeIntervalSinceReferenceDate: at))
    }

    /// Candidatos por palabras, del mejor al peor.
    func lexicalCandidates(_ words: [String], limit: Int = 30) throws -> [MemoryChunk] {
        let clean = words.filter { !$0.isEmpty }
        guard !clean.isEmpty else { return [] }
        if hasFTS {
            let query = clean.map { "\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"" + ($0.count >= 5 ? "*" : "") }.joined(separator: " OR ")
            return try db.rows("""
            SELECT c.id,c.kind,c.ref,c.thread_id,c.title,c.text,c.at FROM chunks_fts f JOIN chunks c ON c.id=f.rowid
            WHERE chunks_fts MATCH ? ORDER BY bm25(chunks_fts, 4.0, 1.0) LIMIT ?
            """, [.text(query), .int(Int64(limit))]).compactMap(Self.chunk)
        }
        let condition = clean.map { _ in "(title LIKE ? OR text LIKE ?)" }.joined(separator: " OR ")
        let values = clean.flatMap { [Database.Value.text("%\($0)%"), .text("%\($0)%")] }
        return try db.rows("SELECT id,kind,ref,thread_id,title,text,at FROM chunks WHERE \(condition) ORDER BY at DESC LIMIT ?",
                           values + [.int(Int64(limit))]).compactMap(Self.chunk)
    }

    /// Candidatos por significado. Recorre todos los vectores del modelo activo (son miles, no millones).
    func semanticCandidates(_ query: [Float], model: String, limit: Int = 30) throws -> (hits: [(MemoryChunk, Float)], spread: VectorMath.Spread) {
        var best: [(Int64, Float)] = []
        var spread = VectorMath.Spread()
        try db.each("SELECT id,vector FROM chunks WHERE model=?", [.text(model)]) { row in
            guard let id = row[0].int, let data = row[1].blob, let score = VectorMath.dot(query, data) else { return }
            spread.add(score)
            if best.count < limit { best.append((id, score)); best.sort { $0.1 > $1.1 } }
            else if let last = best.last, score > last.1 { best[best.count - 1] = (id, score); best.sort { $0.1 > $1.1 } }
        }
        let hits: [(MemoryChunk, Float)] = try best.compactMap { id, score in
            guard let row = try db.rows("SELECT id,kind,ref,thread_id,title,text,at FROM chunks WHERE id=?", [.int(id)]).first,
                  let chunk = Self.chunk(row) else { return nil }
            return (chunk, score)
        }
        return (hits, spread)
    }

    /// Lo charlado entre dos fechas, con su parecido si hay vectores. Sin fechas: lo del último día en que se habló, fuera de lo que ya se ve.
    func talked(in range: DateInterval?, excluding visible: Set<String>, query: [Float]?, model: String?, limit: Int = 600) throws -> [(chunk: MemoryChunk, cosine: Float?)] {
        var window = range
        if window == nil {
            guard let last = try db.rows("SELECT ref,at FROM chunks WHERE kind='charla' ORDER BY at DESC LIMIT 400")
                .first(where: { !visible.contains($0[0].text ?? "") })?[1].real else { return [] }
            window = DateInterval(start: Date(timeIntervalSinceReferenceDate: last - 12 * 3600), end: Date(timeIntervalSinceReferenceDate: last + 1))
        }
        guard let window else { return [] }
        return try db.rows("SELECT id,kind,ref,thread_id,title,text,at,model,vector FROM chunks WHERE kind='charla' AND at>=? AND at<? ORDER BY at DESC LIMIT ?",
                           [.real(window.start.timeIntervalSinceReferenceDate), .real(window.end.timeIntervalSinceReferenceDate), .int(Int64(limit))]).compactMap { row in
            guard let chunk = Self.chunk(row), !visible.contains(chunk.ref) else { return nil }
            let cosine = row[7].text == model && model != nil ? query.flatMap { q in row[8].blob.flatMap { VectorMath.dot(q, $0) } } : nil
            return (chunk, cosine)
        }
    }

    /// Vectores de las fichas, para encontrar repetidas.
    func cardVectors(model: String) throws -> [(MemoryChunk, [Float])] {
        try db.rows("SELECT id,kind,ref,thread_id,title,text,at,vector FROM chunks WHERE kind='ficha' AND model=? ORDER BY at", [.text(model)]).compactMap { row in
            guard let chunk = Self.chunk(row), let data = row[7].blob else { return nil }
            return (chunk, VectorMath.floats(data))
        }
    }

    // MARK: Migración desde los JSON de la 0.10.17

    struct MigrationReport: Equatable {
        var threads: Int
        var messages: Int
        var cards: Int
    }

    static let migratedKey = "migrated_json"

    /// Pasa `chats.json` y `memory.json` a la base en una sola transacción y compara lo escrito con lo leído.
    /// Si algo no coincide no queda nada escrito y los JSON siguen siendo la fuente.
    func migrate(archive: ChatArchive, library: MemoryLibrary) throws -> MigrationReport {
        let report = MigrationReport(threads: archive.threads.count, messages: archive.threads.reduce(0) { $0 + $1.messages.count },
                                     cards: library.groups.reduce(0) { $0 + $1.cards.count })
        // Un id repetido pisaría un mensaje al insertarlo: se le da uno nuevo antes, no se pierde.
        let source = Self.uniqued(archive)
        try db.transaction {
            var change = ArchiveDiff.changes(from: ChatArchive(), to: source)
            // La más nueva arriba también cuando dos charlas tienen la misma fecha.
            change.threads.reverse()
            change.activeID = .some(source.activeID)
            try write(change)
            try writeMemory(library)
            for thread in source.threads {
                for exchange in MemoryExchange.all(in: thread) {
                    try upsertChunk(kind: .chat, ref: exchange.ref, threadID: thread.id, title: "", text: exchange.text, at: exchange.at)
                }
            }
            let back = try loadEverything()
            guard Self.same(source, back) else {
                throw VesperError("migracion_distinta", "Los datos pasados a la base no coincidieron con los originales. No se cambió nada.")
            }
            guard try loadMemory() == library else {
                throw VesperError("migracion_distinta", "Las fichas pasadas a la base no coincidieron con las originales. No se cambió nada.")
            }
            try setMeta(Self.migratedKey, "\(report.threads)/\(report.messages)/\(report.cards)")
        }
        return report
    }

    static func uniqued(_ archive: ChatArchive) -> ChatArchive {
        var out = archive
        var threads: Set<String> = [], messages: Set<String> = []
        for t in out.threads.indices {
            if !threads.insert(out.threads[t].id).inserted { out.threads[t].id = UUID().uuidString; threads.insert(out.threads[t].id) }
            for m in out.threads[t].messages.indices where !messages.insert(out.threads[t].messages[m].id).inserted {
                out.threads[t].messages[m].id = UUID().uuidString
                messages.insert(out.threads[t].messages[m].id)
            }
        }
        return out
    }

    /// Mismo contenido, sin importar el orden de las charlas (la base las ordena por fecha).
    static func same(_ a: ChatArchive, _ b: ChatArchive) -> Bool {
        guard a.threads.count == b.threads.count, a.activeID == b.activeID || a.activeID == nil else { return false }
        let other = Dictionary(b.threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return a.threads.allSatisfy { other[$0.id] == $0 }
    }

    /// Junta un respaldo con lo que ya hay. Lo que ya existe no se pisa.
    func merge(archive: ChatArchive, library: MemoryLibrary) throws -> MigrationReport {
        var report = MigrationReport(threads: 0, messages: 0, cards: 0)
        try db.transaction {
            let known = Set(try db.rows("SELECT id FROM threads").compactMap { $0[0].text })
            let used = Set(try db.rows("SELECT id FROM messages").compactMap { $0[0].text })
            var incoming = archive
            // Una charla que ya está: se le suman al final los mensajes que no tiene. No se toca lo que hay.
            for thread in archive.threads where known.contains(thread.id) {
                let extra = thread.messages.filter { !used.contains($0.id) }
                guard !extra.isEmpty else { continue }
                var position = Int(try db.scalar("SELECT COALESCE(MAX(position),-1) FROM messages WHERE thread_id=?", [.text(thread.id)])?.int ?? -1)
                var change = ArchiveChange()
                for message in extra {
                    position += 1
                    change.messages.append(.init(threadID: thread.id, position: position, message: message))
                }
                try write(change)
                try db.run("UPDATE threads SET updated_at=MAX(updated_at,?) WHERE id=?", [.real(thread.updatedAt.timeIntervalSinceReferenceDate), .text(thread.id)])
                report.messages += extra.count
            }
            incoming.threads.removeAll { known.contains($0.id) }
            for t in incoming.threads.indices {
                for m in incoming.threads[t].messages.indices where used.contains(incoming.threads[t].messages[m].id) {
                    incoming.threads[t].messages[m].id = UUID().uuidString
                }
            }
            incoming = Self.uniqued(incoming)
            var change = ArchiveDiff.changes(from: ChatArchive(), to: incoming)
            change.activeID = nil
            try write(change)
            for thread in incoming.threads {
                for exchange in MemoryExchange.all(in: thread) {
                    try upsertChunk(kind: .chat, ref: exchange.ref, threadID: thread.id, title: "", text: exchange.text, at: exchange.at)
                }
            }
            var merged = try loadMemory()
            report.cards = merged.absorb(library)
            try writeMemory(merged)
            report.threads = incoming.threads.count
            report.messages += incoming.threads.reduce(0) { $0 + $1.messages.count }
        }
        return report
    }
}
