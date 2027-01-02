import Foundation

/// Una imagen adentro de una conversación guardada. En la tarea queda solo una marca con su archivo y su tamaño:
/// los bytes se ponen recién al mandar. Así el avance pesa poco y el máximo de tokens se sabe sin contar base64.
enum TaskPicture {
    /// Cuántas puede ver un agente en toda su conversación. Cada vuelta las vuelve a leer.
    static let most = 20
    /// El lado más largo de lo que se le muestra al modelo.
    static let side = 1568
    private static let mark = "vesper"

    static func block(_ file: TaskFile) -> JSONValue {
        let wide = Double(file.width ?? 0), high = Double(file.height ?? 0), scale = min(1, Double(side) / max(1, max(wide, high)))
        return ["type": "image", "source": ["type": .string(mark), "file": .string(file.id), "tokens": .int(Int64(RemoteMedia.photoCeiling(width: Int(wide * scale), height: Int(high * scale))))]]
    }

    private static func source(_ block: JSONValue) -> JSONValue? {
        guard block["type"]?.string == "image", let source = block["source"], source["type"]?.string == mark else { return nil }
        return source
    }

    /// Lo que suman las imágenes de un mensaje: cuántas son y cuántos tokens pueden ocupar.
    static func weight(_ message: JSONValue) -> (count: Int, tokens: Int) {
        var count = 0, tokens = 0
        for block in message["content"]?.array ?? [] {
            if let source = source(block) { count += 1; tokens += source["tokens"]?.int ?? 5_000 }
            let inner = weight(block)
            count += inner.count
            tokens += inner.tokens
        }
        return (count, tokens)
    }

    /// El mensaje como viaja. Siempre sale igual: si cambiara un byte, lo ya leído se pagaría entero de nuevo.
    static func filled(_ message: JSONValue, _ load: (String) -> String?) -> JSONValue {
        guard weight(message).count > 0, let blocks = message["content"]?.array else { return message }
        var out = message
        out["content"] = .array(blocks.map { block in
            guard let source = source(block) else { return filled(block, load) }
            guard let data = load(source["file"]?.string ?? "") else { return ["type": "text", "text": "[Esta imagen ya no está.]"] }
            return ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(data)]]
        })
        return out
    }
}

/// Una imagen recién hecha por un proveedor, ya en JPEG.
struct MadePicture: Equatable, Sendable {
    var data: Data
    var width: Int
    var height: Int
    /// La misma, achicada para mostrársela al modelo. `nil`: ya es chica.
    var small: Data? = nil
}
