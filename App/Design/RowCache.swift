import ImageIO
import SwiftUI
import UIKit

/// Lo que cuesta preparar de cada mensaje, hecho una sola vez. Mientras VESPER escribe, la charla se redibuja
/// hasta veinte veces por segundo: sin esto, cada vez se limpiaba el texto de todas las burbujas y se volvían a abrir sus fotos.
@MainActor enum RowCache {
    private final class Box<T> { let value: T; init(_ value: T) { self.value = value } }
    private static let spoken: NSCache<NSString, NSNumber> = { let c = NSCache<NSString, NSNumber>(); c.countLimit = 300; return c }()
    private static let linked: NSCache<NSString, Box<AttributedString?>> = { let c = NSCache<NSString, Box<AttributedString?>>(); c.countLimit = 60; return c }()
    private static let photos: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 40_000_000; return c }()
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func hour(_ date: Date) -> String { clock.string(from: date) }

    /// Hay algo para leer en voz alta.
    static func speakable(_ text: String) -> Bool {
        let key = text as NSString
        if let known = spoken.object(forKey: key) { return known.boolValue }
        let found = SpeechText.prepare(text) != nil
        spoken.setObject(NSNumber(value: found), forKey: key)
        return found
    }

    static func links(_ text: String) -> AttributedString? {
        guard text.contains("<http") else { return nil }
        let key = text as NSString
        if let known = linked.object(forKey: key) { return known.value }
        let made = try? AttributedString(markdown: text, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        linked.setObject(Box(made), forKey: key)
        return made
    }

    /// Miniatura para la burbuja: una foto de la cámara abierta entera ocupa más de 100 MB. Tocarla sigue abriendo la original.
    static func thumbnail(_ url: URL, side: Int = 1080) -> UIImage? {
        let key = "\(side)|\(url.path)" as NSString
        if let known = photos.object(forKey: key) { return known }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return UIImage(contentsOfFile: url.path) }
        let image = UIImage(cgImage: small)
        photos.setObject(image, forKey: key, cost: small.bytesPerRow * small.height)
        return image
    }
}
