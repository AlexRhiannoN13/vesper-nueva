import ImageIO
import UIKit

enum ImagePixels {
    /// RGB sin alfa, lado largo como máximo 768, para no llenar el contexto.
    static func rgb(from image: UIImage, maxSide: CGFloat = 768) -> VisionBitmap? {
        let size = image.size
        guard size.width > 1, size.height > 1 else { return nil }
        let scale = min(1, maxSide / max(size.width, size.height))
        let width = max(1, Int((size.width * scale).rounded()))
        let height = max(1, Int((size.height * scale).rounded()))
        let bytesPerRow = width * 4
        var raw = Data(count: bytesPerRow * height)
        let drawn = raw.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }
        var rgb = Data(count: width * height * 3)
        raw.withUnsafeBytes { src in
            rgb.withUnsafeMutableBytes { dst in
                guard let s = src.bindMemory(to: UInt8.self).baseAddress, let d = dst.bindMemory(to: UInt8.self).baseAddress else { return }
                for pixel in 0..<(width * height) {
                    d[pixel * 3] = s[pixel * 4]
                    d[pixel * 3 + 1] = s[pixel * 4 + 1]
                    d[pixel * 3 + 2] = s[pixel * 4 + 2]
                }
            }
        }
        return VisionBitmap(width: width, height: height, rgb: rgb)
    }
}

extension ImagePixels {
    /// Una imagen en JPEG, derecha y achicada, con sus medidas. Sin lugar, fecha ni modelo de cámara.
    static func picture(_ data: Data, side: Int) -> MadePicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return autoreleasepool { picture(source, side: side) }
    }
    static func picture(_ url: URL, side: Int) -> MadePicture? {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return autoreleasepool { picture(source, side: side) }
    }
    private static func picture(_ source: CGImageSource, side: Int) -> MadePicture? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { return nil }
        return MadePicture(data: data, width: image.width, height: image.height)
    }

    /// Una foto guardada, achicada y lista para viajar. Se dibuja de nuevo: no lleva lugar, fecha ni modelo de cámara.
    static func packed(_ url: URL, side: Int) -> RemoteMedia? {
        autoreleasepool {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { return nil }
            return RemoteMedia(kind: .jpeg, base64: data.base64EncodedString(), name: url.lastPathComponent, ceiling: RemoteMedia.photoCeiling(width: image.width, height: image.height))
        }
    }
}
