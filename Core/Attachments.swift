import Foundation

/// Lo que el modelo lee cuando hay texto escrito y un archivo: los dos, uno debajo del otro. Ninguno pisa al otro.
enum AttachmentCompose {
    static let imageFallback = "¿Qué hay en esta imagen?"

    static func modelText(prompt: String, fileName: String?, fileBody: String?, hasImage: Bool) -> String {
        let typed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !typed.isEmpty { parts.append(typed) }
        if let fileName, let fileBody, !fileBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let name = fileName.replacingOccurrences(of: "\n", with: " ")
            parts.append("Archivo «\(name)»:\n\(fileBody)")
        }
        if parts.isEmpty && hasImage { return imageFallback }
        return parts.joined(separator: "\n\n")
    }

    /// El número sale del archivo y del contexto cargado. No es un tope inventado.
    static func fileCut(chars: Int, contextTokens: Int) -> String {
        "Del archivo se cortaron \(chars) caracteres: no entraban en el contexto de \(contextTokens) tokens."
    }

    /// Los tokens los cuenta el motor al preparar las fotos. No hay un máximo de fotos fijo.
    static func visionOverflow(imageCount: Int, imageTokens: Int, totalTokens: Int, contextTokens: Int) -> String {
        "No entra: \(imageCount) foto\(imageCount == 1 ? "" : "s") ocupan \(imageTokens) tokens, el mensaje suma \(totalTokens) y el contexto es \(contextTokens)."
    }
}

/// Marca que sobrevive al limpiado de tokens de Gemma y se cambia por la marca real del proyector después de armar el prompt.
enum VisionMark {
    static let placeholder = "\u{2060}VESPERIMAGEN\u{2060}"

    static func withImages(_ text: String, count: Int) -> String {
        guard count > 0 else { return text }
        return Array(repeating: placeholder, count: count).joined(separator: "\n") + "\n" + text
    }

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
