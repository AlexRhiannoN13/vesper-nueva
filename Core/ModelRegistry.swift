import Foundation

/// Error con código estable (para el registro de diagnóstico) y mensaje en español (para la pantalla).
struct VesperError: Error, Equatable, LocalizedError {
    var code: String
    var message: String
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
    var errorDescription: String? { message }
}

/// Un GGUF importado. Adaptado del registro de modelos de ASTRA (R0.10), sin LoRA, visión ni modelo original incluido:
/// VESPER Nueva no trae ningún modelo adentro; se importa desde Archivos.
struct ModelEntry: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// Relativo a la carpeta Models/ del sandbox.
    var fileName: String
    var bytes: Int64 = 0
    var architecture: String?
    var quantization: String?
    var sizeLabel: String?
    var addedAt: Date = Date()
    var lastError: String?
    /// mmproj copiado al lado del modelo. Sin este archivo, el chat no manda fotos.
    var projectorFileName: String? = nil
    /// 0.12: acelerador («assistant») copiado al lado. Dos modelos del mismo tamaño pueden compartirlo.
    var drafterFileName: String? = nil

    var family: PromptFamily {
        PromptFamily.detect(architecture: architecture, name: name, sizeLabel: sizeLabel, fileName: fileName)
    }
}

struct ModelRegistry: Codable, Equatable {
    var entries: [ModelEntry] = []
    var activeID: String?

    static let maxEntries = 50

    /// El modelo con el que arranca el chat: el elegido si sigue existiendo; si no, Gemma 4 E4B (el de fábrica);
    /// si no hay E4B, el primero importado. `exists` comprueba el archivo en disco.
    func activeEntry(exists: (ModelEntry) -> Bool) -> ModelEntry? {
        if let id = activeID, let e = entries.first(where: { $0.id == id }), exists(e) { return e }
        let usable = entries.filter(exists)
        if let e4b = usable.first(where: { $0.family == .gemma4(edge: true) && Self.mentionsE4B($0) }) { return e4b }
        return usable.first
    }

    static func mentionsE4B(_ e: ModelEntry) -> Bool {
        [e.name, e.fileName, e.sizeLabel ?? ""].joined(separator: " ").lowercased().contains("e4b")
    }

    mutating func add(_ entry: ModelEntry) throws {
        guard entries.count < Self.maxEntries else { throw VesperError("demasiados_modelos", "Ya hay \(Self.maxEntries) modelos importados. Borrá alguno primero.") }
        entries.removeAll { $0.id == entry.id }
        entries.append(entry)
        if activeID == nil { activeID = entry.id }
    }

    mutating func setActive(_ id: String) throws {
        guard entries.contains(where: { $0.id == id }) else { throw VesperError("modelo_inexistente", "Ese modelo ya no está en la lista.") }
        activeID = id
    }

    @discardableResult
    mutating func remove(_ id: String) -> ModelEntry? {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let victim = entries.remove(at: i)
        if activeID == id { activeID = nil }
        return victim
    }

    mutating func rename(_ id: String, to raw: String) throws {
        guard let clean = Self.validName(raw) else { throw VesperError("nombre_invalido", "El nombre debe tener entre 1 y 80 caracteres.") }
        guard let i = entries.firstIndex(where: { $0.id == id }) else { throw VesperError("modelo_inexistente", "Ese modelo ya no está en la lista.") }
        entries[i].name = clean
    }

    mutating func reportFailure(_ id: String, code: String) {
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].lastError = code }
    }

    mutating func clearFailure(_ id: String) {
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].lastError = nil }
    }

    // MARK: Nombres (de ASTRA)

    static func validName(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 80, !t.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return t
    }

    static func safeFileName(_ raw: String) -> String {
        let base = ((raw as NSString).lastPathComponent as NSString).deletingPathExtension
        let cleaned = String(base.unicodeScalars.map { c -> Character in
            (CharacterSet.alphanumerics.contains(c) || "-_.".unicodeScalars.contains(c)) && c.isASCII ? Character(c) : "_"
        }).trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        let stem = String(cleaned.prefix(60))
        return (stem.isEmpty ? "modelo" : stem) + ".gguf"
    }

    /// Nombre de archivo único dentro de Models/.
    static func newFileName(for original: String, id: String) -> String { "\(id.prefix(6))-\(safeFileName(original))" }

    static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    /// Arma la entrada a partir de la cabecera GGUF ya leída.
    static func entry(id: String, originalName: String, fileName: String, bytes: Int64, info: GGUFInfo) -> ModelEntry {
        let fallback = ((originalName as NSString).lastPathComponent as NSString).deletingPathExtension
        return ModelEntry(id: id, name: info.name.flatMap(validName) ?? (validName(fallback) ?? "Modelo"),
                          fileName: fileName, bytes: bytes, architecture: info.architecture,
                          quantization: GGUFReader.fileTypeName(info.fileType), sizeLabel: info.sizeLabel)
    }

    /// Un GGUF que no sirve para chatear se rechaza antes de copiar varios GB.
    static func validateForChat(_ info: GGUFInfo) throws {
        if info.isAdapter { throw VesperError("es_adaptador", "Ese archivo es un adaptador LoRA, no un modelo para chatear.") }
        if info.isProjector { throw VesperError("es_proyector", "Ese archivo es un proyector de visión (mmproj), no un modelo para chatear.") }
        if info.isDrafter { throw VesperError("es_acelerador", "Ese archivo es un acelerador de Gemma 4, no un modelo para chatear.") }
        if info.isEncoder { throw VesperError("es_embeddings", "Ese archivo es un modelo de embeddings, no sirve para chatear.") }
    }

    // MARK: Guardado

    static func load(from url: URL) -> ModelRegistry {
        guard let data = try? Data(contentsOf: url) else { return ModelRegistry() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ModelRegistry.self, from: data)) ?? ModelRegistry()
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

/// Espacio libre (de ASTRA): el único tope para importar un GGUF. No hay tope de tamaño del archivo.
enum DiskSpace {
    /// Margen: 10 % + 256 MB para que iOS no quede sin espacio.
    static func required(forBytes size: Int64) -> Int64 { size + size / 10 + 256 * 1024 * 1024 }

    static func check(bytes: Int64, free: Int64?) throws {
        guard bytes > 0, let free else { return }
        let need = required(forBytes: bytes)
        if free < need {
            throw VesperError("sin_espacio", "No hay espacio: hacen falta \(ByteFormat.short(need)) y quedan \(ByteFormat.short(free)) libres.")
        }
    }

    static func available(at url: URL) -> Int64? {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 { probe.deleteLastPathComponent() }
        #if canImport(Darwin)
        if let v = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, v > 0 { return v }
        #endif
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: probe.path), let free = attrs[.systemFreeSize] as? NSNumber { return free.int64Value }
        return nil
    }
}

/// El GGUF que la memoria usa para buscar por significado. Uno solo, aparte de los modelos para charlar.
struct EmbedderEntry: Codable, Equatable, Sendable {
    var name: String
    var fileName: String
    var bytes: Int64

    static let key = "vesper.nueva.embedder.v1"
    static func load(_ defaults: UserDefaults) -> EmbedderEntry? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(EmbedderEntry.self, from: $0) }
    }
    static func save(_ entry: EmbedderEntry?, _ defaults: UserDefaults) {
        if let entry, let data = try? JSONEncoder().encode(entry) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
