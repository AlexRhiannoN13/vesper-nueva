import Foundation

/// Un pedazo de JSON tal como llegó. Lo que escribe un modelo hay que devolvérselo igual, también los campos que todavía no conocemos.
enum JSONValue: Codable, Equatable, Hashable, Sendable {
    case null, bool(Bool), int(Int64), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    init?(text: String) {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return nil }
        self = value
    }
    /// Siempre en el mismo orden: si el comienzo de un pedido cambia un byte, la caché no sirve.
    var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }
    var text: String { String(decoding: data, as: UTF8.self) }

    subscript(_ key: String) -> JSONValue? {
        get { if case .object(let o) = self { return o[key] }; return nil }
        set { if case .object(var o) = self { o[key] = newValue; self = .object(o) } }
    }
    var string: String? { if case .string(let v) = self { return v }; return nil }
    var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    var array: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    var object: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    var int: Int? {
        switch self {
        case .int(let v): return Int(exactly: v)
        case .double(let v): return v.isFinite && abs(v) < 1e15 && v.rounded() == v ? Int(v) : nil
        default: return nil
        }
    }
    var double: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .double(let v): return v
        default: return nil
        }
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int64) { self = .int(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements, uniquingKeysWith: { _, b in b })) }
}

/// Comprueba lo que manda un modelo contra la forma que se le pidió, antes de ejecutar nada.
enum SchemaCheck {
    /// Lo que está mal, dicho para que el modelo lo corrija. `nil`: está bien.
    static func problem(_ value: JSONValue, _ schema: JSONValue, at path: String = "") -> String? {
        let here = path.isEmpty ? "el pedido" : "«\(path)»"
        if let options = schema["enum"]?.array, !options.contains(value) { return "\(here) tiene que ser uno de: \(options.map { $0.string ?? $0.text }.joined(separator: ", "))" }
        switch schema["type"]?.string {
        case "object":
            guard let fields = value.object else { return "\(here) tiene que ser un objeto" }
            for name in schema["required"]?.array?.compactMap(\.string) ?? [] where fields[name] == nil || fields[name] == .null { return "falta «\(path.isEmpty ? name : path + "." + name)»" }
            let known = schema["properties"]?.object ?? [:]
            for (name, field) in fields.sorted(by: { $0.key < $1.key }) {
                guard let rule = known[name] else {
                    if schema["additionalProperties"] == .bool(false) { return "«\(name)» no existe" }
                    continue
                }
                if field == .null, !(schema["required"]?.array?.contains(.string(name)) ?? false) { continue }
                if let bad = problem(field, rule, at: path.isEmpty ? name : path + "." + name) { return bad }
            }
        case "array":
            guard let list = value.array else { return "\(here) tiene que ser una lista" }
            if let rule = schema["items"] { for (i, one) in list.enumerated() { if let bad = problem(one, rule, at: "\(path)[\(i)]") { return bad } } }
        case "string": if value.string == nil { return "\(here) tiene que ser texto" }
        case "integer": if value.int == nil { return "\(here) tiene que ser un número entero" }
        case "number": if value.double == nil { return "\(here) tiene que ser un número" }
        case "boolean": if value.bool == nil { return "\(here) tiene que ser sí o no" }
        default: break
        }
        return nil
    }
}
