import Foundation

/// Lo que va dentro de un respaldo. Se cifra en la app antes de salir a un archivo.
struct BackupContent: Codable, Equatable {
    static let currentFormat = 1
    var format = BackupContent.currentFormat
    var app: String
    var createdAt: Date
    var archive: ChatArchive
    var memory: MemoryLibrary
    /// 0.19: los proyectos de Studio. Una versión anterior abre el respaldo igual y los ignora.
    var projects: [ProjectCopy]? = nil

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> BackupContent {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let content = try? decoder.decode(BackupContent.self, from: data) else {
            throw VesperError("respaldo_invalido", "El respaldo se abrió, pero no tiene el formato de VESPER.")
        }
        guard content.format <= currentFormat else {
            throw VesperError("respaldo_nuevo", "Ese respaldo es de una versión más nueva de VESPER.")
        }
        return content
    }
}

/// Sobre del archivo: marca, versión, vueltas de la derivación, sal y datos cifrados (nonce + texto + sello).
struct BackupEnvelope: Equatable {
    static let magic = Data("VESPERB1".utf8)
    static let saltSize = 16
    static let minimumRounds: UInt32 = 100_000
    static let maximumRounds: UInt32 = 5_000_000
    static let minimumPassphrase = 8

    var rounds: UInt32
    var salt: Data
    var sealed: Data

    /// Lo que se autentica además de los datos: nadie puede bajar las vueltas ni cambiar la sal sin que se note.
    var header: Data {
        var out = Self.magic
        withUnsafeBytes(of: rounds.bigEndian) { out.append(contentsOf: $0) }
        out.append(salt)
        return out
    }

    func encoded() -> Data { header + sealed }

    static func decode(_ data: Data) throws -> BackupEnvelope {
        let bytes = [UInt8](data)
        let head = magic.count + 4 + saltSize
        guard bytes.count > head + 28, Data(bytes[0..<magic.count]) == magic else {
            throw VesperError("respaldo_ajeno", "Ese archivo no es un respaldo de VESPER.")
        }
        let rounds = bytes[magic.count..<(magic.count + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard (minimumRounds...maximumRounds).contains(rounds) else {
            throw VesperError("respaldo_invalido", "El respaldo está dañado o fue alterado.")
        }
        return BackupEnvelope(rounds: rounds, salt: Data(bytes[(magic.count + 4)..<head]), sealed: Data(bytes[head...]))
    }
}
