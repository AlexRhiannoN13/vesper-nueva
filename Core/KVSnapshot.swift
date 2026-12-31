import Foundation

/// La versión del motor que lee lo guardado. Si cambia, lo guardado por la anterior no se usa.
enum LlamaBuild { static let id = "v1.2.0" }

/// Ficha de lo que el motor ya leyó de una charla. Va al lado del estado; vive solo en este iPhone y fuera de la copia de iCloud.
struct KVSnapshot: Codable, Equatable, Sendable {
    var engine: String
    var model: String
    /// De qué charla y con qué indicaciones: si cambian, empieza distinto y no sirve.
    var scope: String
    var context: Int
    var precision: KVPrecision
    var tokens: Int
    /// Marca de esos tokens: si no cambió nada desde la última vez, no se vuelve a escribir.
    var content: String
    var bytes: Int64

    /// Menos que esto se lee de nuevo en un momento.
    static let minimumTokens = 300

    static func files(in folder: URL) -> (header: URL, state: URL) {
        (folder.appendingPathComponent("charla.json"), folder.appendingPathComponent("charla.kv"))
    }

    static func remove(in folder: URL) {
        let files = files(in: folder)
        try? FileManager.default.removeItem(at: files.header)
        try? FileManager.default.removeItem(at: files.state)
    }

    static func load(in folder: URL) -> KVSnapshot? {
        (try? Data(contentsOf: files(in: folder).header)).flatMap { try? JSONDecoder().decode(KVSnapshot.self, from: $0) }
    }

    func save(in folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: Self.files(in: folder).header, options: .atomic)) != nil
    }

    /// Nombre, tamaño y fecha: alcanza para notar que el archivo del modelo es otro.
    static func fingerprint(_ path: String) -> String {
        let values = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (values?[.size] as? NSNumber)?.int64Value ?? 0
        let date = (values?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\((path as NSString).lastPathComponent)|\(size)|\(Int(date))"
    }

    static func content(_ tokens: [Int32]) -> String {
        String(tokens.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64(UInt32(bitPattern: $1))) &* 1_099_511_628_211 }, radix: 36)
    }

    /// ¿Ya está guardado exactamente esto?
    func holds(_ other: KVSnapshot) -> Bool {
        var same = other
        same.bytes = bytes
        return same == self
    }

    /// Una marca corta de un texto. No permite reconstruirlo.
    static func mark(_ parts: String...) -> String {
        String(parts.joined(separator: "\u{1}").utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36)
    }
}
