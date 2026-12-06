import Foundation

/// Lo que el modelo lee cuando hay texto escrito y un archivo: los dos, uno debajo del otro. Ninguno pisa al otro.
enum AttachmentCompose {
    static let maxFileChars = 12_000
    static let imageFallback = "¿Qué hay en esta imagen?"

    static func modelText(prompt: String, fileName: String?, fileBody: String?, hasImage: Bool) -> String {
        let typed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !typed.isEmpty { parts.append(typed) }
        if let fileName, let fileBody, !fileBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let name = fileName.replacingOccurrences(of: "\n", with: " ")
            let clipped = String(fileBody.prefix(maxFileChars))
            let more = fileBody.count > maxFileChars ? "\n[Se cortó: el archivo es más largo.]" : ""
            parts.append("Archivo «\(name)»:\n\(clipped)\(more)")
        }
        if parts.isEmpty && hasImage { return imageFallback }
        return parts.joined(separator: "\n\n")
    }
}

/// Marca que sobrevive al limpiado de tokens de Gemma y se cambia por la marca real del proyector después de armar el prompt.
enum VisionMark {
    static let placeholder = "\u{2060}VESPERIMAGEN\u{2060}"

    static func withImage(_ text: String) -> String { placeholder + "\n" + text }

    static func insert(_ rendered: String, marker: String) -> String {
        rendered.replacingOccurrences(of: placeholder, with: marker)
    }
}

/// Píxeles RGB para el proyector. La conversión desde la foto del carrete se hace en la app.
struct VisionBitmap: Sendable, Equatable {
    var width: Int
    var height: Int
    var rgb: Data
}

struct ChatAttachment: Codable, Equatable {
    /// image | file
    var kind: String
    var name: String
    /// Relativo a la carpeta de adjuntos. Solo las fotos.
    var file: String? = nil
}
