import Foundation

/// Un archivo que todavía no se guardó en la charla.
struct OutgoingFile: Equatable, Sendable {
    var name: String
    var pages: Int?
    var body: String
    /// El PDF tal cual, guardado en Adjuntos, para un modelo de afuera que pueda leerlo entero.
    var original: String? = nil
}

/// Lo que quedó guardado de un archivo. `text` es lo que el modelo llegó a ver.
struct ChatFile: Codable, Equatable, Sendable {
    var name: String
    var pages: Int? = nil
    var text: String
    var keptChars: Int
    var totalChars: Int
    var original: String? = nil
}

enum SummaryShape: String, CaseIterable, Equatable, Sendable {
    case paragraphs, lines, bullets

    var label: String {
        switch self {
        case .paragraphs: return "Párrafos"
        case .lines: return "Líneas"
        case .bullets: return "Viñetas"
        }
    }

    func instruction(maxWords: Int) -> String {
        let cap = maxWords > 0 ? "Máximo \(maxWords) palabras." : "Sin máximo de palabras."
        switch self {
        case .paragraphs: return "Formato del resumen: párrafos. \(cap)"
        case .lines: return "Formato del resumen: una idea por línea. \(cap)"
        case .bullets: return "Formato del resumen: viñetas. \(cap)"
        }
    }
}

/// Lo que el modelo lee cuando hay texto escrito y archivos: van juntos. Ninguno pisa al otro.
enum AttachmentCompose {
    static let imageFallback = "¿Qué hay en esta imagen?"

    static func modelText(prompt: String, files: [OutgoingFile], photoCount: Int, formatLine: String?) -> String {
        let typed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !typed.isEmpty {
            parts.append(typed)
        } else if !files.isEmpty {
            parts.append(files.count == 1 ? "Resumime este archivo." : "Resumime estos archivos.")
        }
        if let formatLine, !files.isEmpty, !formatLine.isEmpty { parts.append(formatLine) }
        for (index, file) in files.enumerated() {
            let body = file.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let name = file.name.replacingOccurrences(of: "\n", with: " ")
            var title = "Archivo \(index + 1): \(name)"
            if let pages = file.pages, pages > 0 { title += " (\(pages) páginas)" }
            parts.append(title + "\n" + body)
        }
        if parts.isEmpty && photoCount > 0 { return imageFallback }
        return parts.joined(separator: "\n\n")
    }

    static func modelText(prompt: String, fileName: String?, fileBody: String?, hasImage: Bool) -> String {
        var files: [OutgoingFile] = []
        if let fileName, let fileBody { files = [OutgoingFile(name: fileName, pages: nil, body: fileBody)] }
        return modelText(prompt: prompt, files: files, photoCount: hasImage ? 1 : 0, formatLine: nil)
    }

    /// El recorte usa los caracteres contados y, si se pasó, el comienzo de lo que quedó afuera.
    struct FileCut: Equatable {
        var name: String
        var pages: Int?
        var totalChars: Int
        var keptChars: Int
        var omittedStart: String
    }

    static func cutReport(_ cuts: [FileCut]) -> String? {
        let changed = cuts.filter { $0.keptChars < $0.totalChars }
        guard !changed.isEmpty else { return nil }
        return changed.map { cut in
            if cut.keptChars <= 0 {
                return "\(cut.name) no entró (\(cut.totalChars) caracteres)."
            }
            let pages = cut.pages.map { "\($0) páginas, " } ?? ""
            let sample = cut.omittedStart.trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = sample.isEmpty ? "" : " Quedó afuera desde el carácter \(cut.keptChars + 1): «\(sample)»."
            return "\(cut.name), \(pages)\(cut.keptChars) de \(cut.totalChars) caracteres.\(tail)"
        }.joined(separator: " ")
    }

    /// Tokens medidos por el motor. `budget` es el lugar real del contexto elegido.
    static func visionReport(perImage: [Int], budget: Int) -> String {
        let detail = perImage.enumerated().map { "Foto \($0.offset + 1): \($0.element) tokens" }.joined(separator: ". ")
        var used = 0
        var fit = 0
        for tokens in perImage {
            if used + tokens > budget { break }
            used += tokens
            fit += 1
        }
        return "\(detail). El contexto deja \(budget) tokens para el mensaje. Entran \(fit) de estas fotos, así que no se mandó."
    }

    /// nil si las fotos más el sistema, la charla y el texto entran en el lugar del mensaje.
    /// Si no, el aviso: hay que mostrarlo y no guardar el mensaje.
    static func visionBlock(perImage: [Int], textTokens: Int, budget: Int) -> String? {
        let imageTokens = perImage.reduce(0, +)
        guard textTokens + imageTokens > budget else { return nil }
        let detail = perImage.enumerated().map { "Foto \($0.offset + 1): \($0.element) tokens" }.joined(separator: ". ")
        let together = textTokens + imageTokens
        return "\(detail). El sistema, la charla y el texto suman \(textTokens) tokens. Juntos son \(together) y el contexto deja \(budget) para el mensaje, así que no se mandó."
    }

    static func visionOverflow(imageCount: Int, imageTokens: Int, totalTokens: Int, contextTokens: Int) -> String {
        "No entra: \(imageCount) foto\(imageCount == 1 ? "" : "s") ocupan \(imageTokens) tokens, el mensaje suma \(totalTokens) y el contexto es \(contextTokens)."
    }

    static func copyLine(text: String, photoCount: Int, fileNames: [String]) -> String {
        var parts: [String] = []
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { parts.append(typed) }
        if photoCount > 0 {
            parts.append((1...photoCount).map { "[Foto \($0)]" }.joined(separator: " "))
        }
        for name in fileNames where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("[Archivo: \(name)]")
        }
        return parts.joined(separator: "\n")
    }
}

/// La app mide la respuesta. No le pregunta al modelo si cumplió.
enum SummaryCheck {
    static func verdict(_ text: String, shape: SummaryShape, maxWords: Int) -> String {
        let words = text.split { $0.isWhitespace }.count
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bullets = lines.filter { line in
            line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("•") || line.range(of: #"^\d+\."#, options: .regularExpression) != nil
        }.count
        let paragraphs = text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.count
        var problems: [String] = []
        switch shape {
        case .bullets:
            if bullets == 0 { problems.append("pediste viñetas y no hay") }
        case .lines:
            if lines.count < 2 { problems.append("pediste líneas y hay \(lines.count)") }
        case .paragraphs:
            if !lines.isEmpty && bullets == lines.count { problems.append("pediste párrafos y hay viñetas") }
        }
        if maxWords > 0 && words > maxWords { problems.append("hay \(words) palabras y el máximo era \(maxWords)") }
        let measured: String
        switch shape {
        case .bullets: measured = "\(bullets) viñetas, \(words) palabras"
        case .lines: measured = "\(lines.count) líneas, \(words) palabras"
        case .paragraphs: measured = "\(max(paragraphs, lines.isEmpty ? 0 : 1)) párrafos, \(words) palabras"
        }
        if problems.isEmpty { return "Formato: cumplió (\(measured))." }
        return "Formato: no cumplió. \(problems.joined(separator: ". ")). Medido: \(measured)."
    }
}

/// Marca que sobrevive al limpiado de tokens de Gemma y se cambia por la marca real del proyector después de armar el prompt.
enum VisionMark {
    static let placeholder = "\u{2060}VESPERIMAGEN\u{2060}"

    static func withImages(_ text: String, count: Int) -> String {
        guard count > 0 else { return text }
        let photos = (1...count).map { "Foto \($0):\n\(placeholder)" }.joined(separator: "\n")
        let rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? photos : photos + "\n" + rest
    }

    static func insert(_ rendered: String, marker: String) -> String {
        rendered.replacingOccurrences(of: placeholder, with: marker)
    }

    /// Texto corto para medir los tokens de cada foto. Tiene que llevar la marca real del proyector.
    static func countingText(count: Int, marker: String) -> String {
        insert(withImages(".", count: count), marker: marker)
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

/// Tokens de foto medidos con el mmproj. `textTokens` es el sistema, la charla que entra y el texto.
/// `budget` es el lugar del contexto elegido, antes de restar las fotos.
struct ImageCount: Sendable, Equatable {
    var perImage: [Int]
    var imageTokens: Int
    var textTokens: Int
    var budget: Int
}

/// Lugar que le queda a la charla cuando las fotos ya ocuparon lo suyo.
enum VisionRoom {
    static func textBudget(promptBudget: Int, imageTokens: Int) -> Int {
        max(64, promptBudget - imageTokens)
    }
}

/// Misma cuenta que el motor, sin mmproj: fotos + sistema + historial + texto contra el lugar total.
/// Si no entra ni achicando la charla, `notice` hay que mostrarlo antes de guardar el mensaje.
struct VisionAssessment: Equatable, Sendable {
    var imageTokens: Int
    var textTokens: Int
    var budget: Int
    var dropped: Int
    var notice: String?
}

enum VisionGate {
    static func assess(system: String, history: [PromptMessage], perImage: [Int], budget: Int, count: ([PromptMessage]) -> Int) -> VisionAssessment {
        let imageTokens = perImage.reduce(0, +)
        let room = VisionRoom.textBudget(promptBudget: budget, imageTokens: imageTokens)
        let (fitted, dropped) = PromptBuilder.fit(system: system, history: history, budget: room, count: count)
        let textTokens = count(fitted)
        return VisionAssessment(imageTokens: imageTokens, textTokens: textTokens, budget: budget, dropped: dropped,
                                notice: AttachmentCompose.visionBlock(perImage: perImage, textTokens: textTokens, budget: budget))
    }
}
