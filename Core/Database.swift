import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// Envoltorio mínimo de SQLite: sentencias preparadas, parámetros enlazados y transacciones.
/// No es `Sendable`: cada conexión se usa desde una sola cola (ver `ChatDatabase`).
final class Database {
    enum Value: Equatable {
        case null
        case int(Int64)
        case real(Double)
        case text(String)
        case blob(Data)

        var int: Int64? { if case .int(let v) = self { return v }; return nil }
        var text: String? { if case .text(let v) = self { return v }; return nil }
        var blob: Data? { if case .blob(let v) = self { return v }; return nil }
        var real: Double? {
            switch self {
            case .real(let v): return v
            case .int(let v): return Double(v)
            default: return nil
            }
        }
        static func optional(_ text: String?) -> Value { text.map(Value.text) ?? .null }
        static func optional(_ number: Int?) -> Value { number.map { .int(Int64($0)) } ?? .null }
    }

    private var handle: OpaquePointer?
    private var cache: [String: OpaquePointer] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let why = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "sin memoria"
            sqlite3_close_v2(handle)
            handle = nil
            throw VesperError("base_no_abre", "No se pudo abrir la base de datos (\(why)).")
        }
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit {
        cache.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(handle)
    }

    private func failure(_ code: String = "base_error") -> VesperError {
        let why = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cerrada"
        return VesperError(code, "La base de datos falló (\(why)).")
    }

    /// Varias sentencias sin parámetros (esquema y PRAGMA).
    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let hit = cache[sql] {
            sqlite3_reset(hit)
            sqlite3_clear_bindings(hit)
            return hit
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        cache[sql] = statement
        return statement
    }

    private func bind(_ values: [Value], to statement: OpaquePointer) throws {
        guard sqlite3_bind_parameter_count(statement) == Int32(values.count) else {
            throw VesperError("base_parametros", "La consulta no tiene los parámetros que espera.")
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case .null: code = sqlite3_bind_null(statement, index)
            case .int(let v): code = sqlite3_bind_int64(statement, index, v)
            case .real(let v): code = sqlite3_bind_double(statement, index, v)
            case .text(let v): code = sqlite3_bind_text(statement, index, v, Int32(v.utf8.count), Self.transient)
            case .blob(let v):
                code = v.isEmpty
                    ? sqlite3_bind_zeroblob(statement, index, 0)
                    : v.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(v.count), Self.transient) }
            }
            guard code == SQLITE_OK else { throw failure() }
        }
    }

    /// Ejecuta y devuelve cuántas filas tocó.
    @discardableResult
    func run(_ sql: String, _ values: [Value] = []) throws -> Int {
        let statement = try prepared(sql)
        defer { sqlite3_reset(statement) }
        try bind(values, to: statement)
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw failure() }
        return Int(sqlite3_changes(handle))
    }

    func rows(_ sql: String, _ values: [Value] = []) throws -> [[Value]] {
        var out: [[Value]] = []
        try each(sql, values) { out.append($0) }
        return out
    }

    /// Recorre sin juntar todo en memoria.
    func each(_ sql: String, _ values: [Value] = [], _ body: ([Value]) throws -> Void) throws {
        let statement = try prepared(sql)
        defer { sqlite3_reset(statement) }
        try bind(values, to: statement)
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw failure() }
            let row: [Value] = (0..<sqlite3_column_count(statement)).map { column in
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: return .int(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, column))
                case SQLITE_TEXT:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    guard let base = sqlite3_column_text(statement, column) else { return .text("") }
                    return .text(String(decoding: UnsafeBufferPointer(start: base, count: count), as: UTF8.self))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    guard count > 0, let base = sqlite3_column_blob(statement, column) else { return .blob(Data()) }
                    return .blob(Data(bytes: base, count: count))
                default: return .null
                }
            }
            try body(row)
        }
    }

    func scalar(_ sql: String, _ values: [Value] = []) throws -> Value? { try rows(sql, values).first?.first }

    /// Todo o nada: si algo falla, no queda nada escrito.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }
}
