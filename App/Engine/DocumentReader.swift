import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision

/// Lee los archivos adjuntos fuera de la pantalla. Un PDF escaneado o una foto de un texto pasa por el lector de iOS (Vision), local.
enum DocumentReader {
    struct Reading: Sendable {
        var file: OutgoingFile
        /// Aviso para la persona: páginas leídas con OCR, tope, etc.
        var note: String?
    }

    static let maxPages = 400
    static let maxOCRPages = 60
    /// Más que esto viaja como texto: entero costaría demasiado.
    static let maxWholePages = 100
    static let maxWholeBytes = 12_000_000

    /// - Parameter progress: página actual y total, cuando hay que reconocer texto en imágenes.
    /// - Parameter keep: la carpeta donde guardar el PDF tal cual, si algún proveedor tiene permiso para recibirlo entero.
    static func read(_ url: URL, keep: URL? = nil, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> Reading {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        switch url.pathExtension.lowercased() {
        case "pdf": 
            var reading = try await pdf(url, name: name, progress: progress)
            if let keep, let pages = reading.file.pages, pages <= maxWholePages { reading.file.original = copy(url, to: keep) }
            return reading
        case "txt", "md", "csv", "text": return try plain(url, name: name)
        case "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif":
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = thumbnail(source) else {
                throw VesperError("imagen_ilegible", "No pude abrir \(name).")
            }
            let body = try recognize(image)
            guard !body.isEmpty else { throw VesperError("sin_texto", "\(name) no tiene texto que se pueda leer.") }
            return Reading(file: OutgoingFile(name: name, pages: nil, body: body), note: "Leí el texto de \(name) con el lector del iPhone. Puede tener errores.")
        // Código y datos: texto como cualquier otro.
        case let kind where Director.isText(kind): return try plain(url, name: name)
        default: throw VesperError("formato", "Se leen PDF, texto, código, CSV e imágenes con texto.")
        }
    }

    private static func copy(_ url: URL, to folder: URL) -> String? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        guard size <= maxWholeBytes else { return nil }
        let name = UUID().uuidString + ".pdf"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
            return name
        } catch { return nil }
    }

    private static func plain(_ url: URL, name: String) throws -> Reading {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 20_000_000 else { throw VesperError("muy_grande", "\(name) es demasiado grande para leerlo entero.") }
        let data = try Data(contentsOf: url)
        let body = (String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw VesperError("vacio", "\(name) está vacío.") }
        return Reading(file: OutgoingFile(name: name, pages: nil, body: body), note: nil)
    }

    private static func pdf(_ url: URL, name: String, progress: @escaping @Sendable (Int, Int) -> Void) async throws -> Reading {
        guard let document = PDFDocument(url: url) else { throw VesperError("pdf_ilegible", "No pude abrir \(name).") }
        guard !document.isLocked else { throw VesperError("pdf_con_clave", "\(name) tiene contraseña: abrilo y exportalo sin clave.") }
        let total = document.pageCount
        var pieces: [String] = []
        var scanned = 0, skipped = 0
        for index in 0..<min(total, maxPages) {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            var text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Menos de unas pocas letras: la página es una imagen. Se decide página por página, no por el documento entero.
            if text.filter(\.isLetter).count < 24 {
                if scanned < maxOCRPages {
                    progress(index + 1, total)
                    let found: String? = autoreleasepool { render(page).flatMap { try? recognize($0) } }
                    if let found, found.count > text.count { text = found; scanned += 1 }
                    await Task.yield()
                } else { skipped += 1 }
            }
            if !text.isEmpty { pieces.append(text) }
        }
        let body = pieces.joined(separator: "\n\n")
        guard !body.isEmpty else { throw VesperError("sin_texto", "\(name) no tiene texto que se pueda leer.") }
        var notes: [String] = []
        if scanned > 0 { notes.append("\(name): reconocí el texto de \(scanned) \(scanned == 1 ? "página escaneada" : "páginas escaneadas"). Puede tener errores.") }
        if skipped > 0 { notes.append("Quedaron \(skipped) páginas escaneadas sin leer (tope \(maxOCRPages)).") }
        if total > maxPages { notes.append("Leí las primeras \(maxPages) de \(total) páginas.") }
        return Reading(file: OutgoingFile(name: name, pages: total, body: body), note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// Página a unos 200 puntos por pulgada, con tope para no gastar memoria.
    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let scale = min(200.0 / 72.0, 2400 / max(bounds.width, bounds.height))
        let turned = page.rotation % 180 != 0
        let width = Int((turned ? bounds.height : bounds.width) * scale), height = Int((turned ? bounds.width : bounds.height) * scale)
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: canvas)
        return canvas.makeImage()
    }

    private static func thumbnail(_ source: CGImageSource) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3000
        ] as CFDictionary)
    }

    /// Texto de una imagen, en orden de lectura. Sin red.
    static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["es-ES", "en-US"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
