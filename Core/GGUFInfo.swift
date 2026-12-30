import Foundation

// De ASTRA R0.10 (GGUFInfo.swift), sin cambios de lógica. Lector mínimo de la cabecera GGUF (sin llama.cpp): sirve para distinguir un modelo base de un
// adaptador LoRA y comprobar la arquitectura ANTES de cargarlos. Lee sólo el principio del archivo.

struct GGUFInfo: Equatable {
    var version: UInt32 = 0
    var tensorCount: UInt64 = 0
    var kvCount: UInt64 = 0
    var architecture: String?
    var generalType: String?          // "model" | "adapter" | …
    var name: String?
    var sizeLabel: String?
    var fileType: Int?
    var contextLength: Int?
    var adapterType: String?          // "lora"
    var loraAlpha: Double?
    var truncatedScan = false
    /// Ancho interno. En un acelerador, `embeddingOut` es el del modelo grande al que sirve.
    var embedding: Int?
    var embeddingOut: Int?

    var isAdapter: Bool { generalType == "adapter" || adapterType != nil }
    var isProjector: Bool { architecture == "clip" || generalType == "mmproj" }
    /// Arquitecturas de sólo codificador (embeddings): no sirven para chatear.
    static let encoderArchitectures: Set<String> = ["bert", "nomic-bert", "nomic-bert-moe", "jina-bert-v2", "jina-bert-v3",
                                                    "modern-bert", "neo-bert", "eurobert", "roberta", "xlm-roberta", "gemma-embedding"]
    var isEncoder: Bool { architecture.map { Self.encoderArchitectures.contains($0) } ?? false }
    /// El acelerador («assistant») de Gemma 4: no charla, ayuda a uno que sí.
    var isDrafter: Bool { architecture == "gemma4-assistant" }
    /// ¿Este acelerador sirve para ese modelo? Lo dice el ancho, no el nombre del archivo.
    func speedsUp(_ model: GGUFInfo) -> Bool { isDrafter && model.architecture == "gemma4" && embeddingOut != nil && embeddingOut == model.embedding }
    var kind: String { isDrafter ? "assistant" : isAdapter ? "lora" : (isProjector ? "mmproj" : (isEncoder ? "embed" : "base")) }
}

enum GGUFError: Error, Equatable {
    case notGGUF, unsupportedVersion(UInt32), truncated, tooManyKeys

    var failure: VesperError {
        switch self {
        case .notGGUF: return VesperError("no_es_gguf", "El archivo no es un GGUF válido (falta la firma «GGUF»).")
        case .unsupportedVersion(let v): return VesperError("gguf_version", "Versión de GGUF no soportada: \(v).")
        case .truncated: return VesperError("gguf_incompleto", "El archivo GGUF está incompleto o cortado.")
        case .tooManyKeys: return VesperError("gguf_invalido", "Cabecera GGUF sospechosa (demasiadas claves).")
        }
    }
}

enum GGUFReader {
    static let maxKeys: UInt64 = 200_000
    static let maxScanBytes: UInt64 = 48 * 1024 * 1024

    private final class Reader {
        let handle: FileHandle
        var buffer = Data()
        var index = 0
        var consumed: UInt64 = 0
        init(_ h: FileHandle) { handle = h }

        func fill(_ n: Int) throws {
            while buffer.count - index < n {
                let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
                if chunk.isEmpty { throw GGUFError.truncated }
                if index > 0 { buffer.removeSubrange(0..<index); index = 0 }
                buffer.append(chunk)
            }
        }
        func take(_ n: Int) throws -> Data {
            try fill(n)
            let d = buffer.subdata(in: index..<index + n)
            index += n; consumed += UInt64(n)
            return d
        }
        func skip(_ n: UInt64) throws {
            var left = n
            while left > 0 {
                let step = Int(min(left, 1 << 20))
                try fill(step); index += step; consumed += UInt64(step); left -= UInt64(step)
            }
        }
        func u8() throws -> UInt8 { try take(1)[0] }
        func u32() throws -> UInt32 { try take(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian }
        func u64() throws -> UInt64 { try take(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian }
        func string(maxKeep: Int = 256) throws -> String {
            let len = try u64()
            guard len < (1 << 28) else { throw GGUFError.truncated }
            if len > UInt64(maxKeep) {
                let head = try take(maxKeep)
                try skip(len - UInt64(maxKeep))
                return String(decoding: head, as: UTF8.self)
            }
            return String(decoding: try take(Int(len)), as: UTF8.self)
        }
    }

    private enum Value { case int(Int64), double(Double), string(String), other }

    private static func scalarSize(_ type: UInt32) -> Int? {
        switch type { case 0, 1, 7: return 1; case 2, 3: return 2; case 4, 5, 6: return 4; case 10, 11, 12: return 8; default: return nil }
    }

    private static func readValue(_ r: Reader, type: UInt32) throws -> Value {
        switch type {
        case 0: return .int(Int64(try r.u8()))
        case 1: return .int(Int64(Int8(bitPattern: try r.u8())))
        case 2: let d = try r.take(2); return .int(Int64(d.withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian))
        case 3: let d = try r.take(2); return .int(Int64(Int16(bitPattern: d.withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }.littleEndian)))
        case 4: return .int(Int64(try r.u32()))
        case 5: return .int(Int64(Int32(bitPattern: try r.u32())))
        case 6: return .double(Double(Float(bitPattern: try r.u32())))
        case 7: return .int(Int64(try r.u8()))
        case 8: return .string(try r.string())
        case 9:
            let elemType = try r.u32(); let count = try r.u64()
            if let size = scalarSize(elemType) { try r.skip(count &* UInt64(size)) }
            else if elemType == 8 { for _ in 0..<count { _ = try r.string(maxKeep: 0) } }
            else { throw GGUFError.truncated }
            return .other
        case 10: return .int(Int64(truncatingIfNeeded: try r.u64()))
        case 11: return .int(Int64(bitPattern: try r.u64()))
        case 12: return .double(Double(bitPattern: try r.u64()))
        default: throw GGUFError.truncated
        }
    }

    static func read(_ url: URL) throws -> GGUFInfo {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let r = Reader(handle)
        guard (try? r.take(4)) == Data("GGUF".utf8) else { throw GGUFError.notGGUF }
        var info = GGUFInfo()
        info.version = try r.u32()
        guard (2...3).contains(info.version) else { throw GGUFError.unsupportedVersion(info.version) }
        info.tensorCount = try r.u64()
        info.kvCount = try r.u64()
        guard info.kvCount <= maxKeys else { throw GGUFError.tooManyKeys }
        var archKeyPrefix = ""
        for _ in 0..<info.kvCount {
            if r.consumed > maxScanBytes { info.truncatedScan = true; break }
            let key = try r.string(maxKeep: 128)
            let type = try r.u32()
            // Los vocabularios (tokenizer.*) vienen al final y son enormes: ya no hace falta seguir.
            if key.hasPrefix("tokenizer.") { break }
            let value = try readValue(r, type: type)
            switch (key, value) {
            case ("general.architecture", .string(let s)): info.architecture = s; archKeyPrefix = s + "."
            case ("general.type", .string(let s)): info.generalType = s
            case ("general.name", .string(let s)): info.name = s
            case ("general.size_label", .string(let s)): info.sizeLabel = s
            case ("general.file_type", .int(let v)): info.fileType = Int(v)
            case ("adapter.type", .string(let s)): info.adapterType = s
            case ("adapter.lora.alpha", .double(let v)): info.loraAlpha = v
            case ("adapter.lora.alpha", .int(let v)): info.loraAlpha = Double(v)
            default:
                if !archKeyPrefix.isEmpty, case .int(let v) = value {
                    if key == archKeyPrefix + "context_length" { info.contextLength = Int(v) }
                    if key == archKeyPrefix + "embedding_length" { info.embedding = Int(v) }
                    if key == archKeyPrefix + "embedding_length_out" { info.embeddingOut = Int(v) }
                }
            }
        }
        return info
    }

    /// Nombres comunes de tipo de cuantización (general.file_type).
    static func fileTypeName(_ ft: Int?) -> String? {
        guard let ft else { return nil }
        let names: [Int: String] = [0: "F32", 1: "F16", 2: "Q4_0", 3: "Q4_1", 7: "Q8_0", 8: "Q5_0", 9: "Q5_1", 10: "Q2_K", 11: "Q3_K_S",
                                    12: "Q3_K_M", 13: "Q3_K_L", 14: "Q4_K_S", 15: "Q4_K_M", 16: "Q5_K_S", 17: "Q5_K_M", 18: "Q6_K", 32: "BF16"]
        return names[ft]
    }
}
