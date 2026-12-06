import Foundation

/// Generar imágenes: FLUX.2 klein 4B en Cloudflare (con la clave del iPhone) o Apple en el iPhone.
enum ImageGenerator: String, Codable, CaseIterable {
    case flux, apple
    var label: String { self == .flux ? "FLUX.2 klein (Cloudflare)" : "Apple (en el iPhone)" }
}

enum AspectRatio: String, Codable, CaseIterable, Identifiable {
    case square = "1:1", landscape = "4:3", portrait = "3:4", wide = "16:9", tall = "9:16"
    var id: String { rawValue }
    var ratio: Double {
        switch self {
        case .square: return 1
        case .landscape: return 4.0 / 3.0
        case .portrait: return 3.0 / 4.0
        case .wide: return 16.0 / 9.0
        case .tall: return 9.0 / 16.0
        }
    }
}

enum ImageResolution: Int, Codable, CaseIterable, Identifiable {
    case standard = 1024, high = 1440, max = 1920
    var id: Int { rawValue }
    var label: String { self == .standard ? "Estándar" : self == .high ? "Alta" : "Máxima" }
}

enum ImageGen {
    static let fluxModel = "@cf/black-forest-labs/flux-2-klein-4b"
    static let freeNeuronsPerDay = 10_000.0
    static let neuronsPerOutputTile = 26.05
    static let settingsKey = "vesper.nueva.imagegen"

    static func size(_ aspect: AspectRatio, _ res: ImageResolution) -> (width: Int, height: Int) {
        let long = Double(res.rawValue)
        let w = aspect.ratio >= 1 ? long : long * aspect.ratio
        let h = aspect.ratio >= 1 ? long / aspect.ratio : long
        func fit(_ v: Double) -> Int { Swift.min(1920, Swift.max(256, Int((v / 16).rounded()) * 16)) }
        return (fit(w), fit(h))
    }

    static func tiles(width: Int, height: Int) -> Int { Int(ceil(Double(width) / 512)) * Int(ceil(Double(height) / 512)) }
    static func neurons(width: Int, height: Int) -> Double { Double(tiles(width: width, height: height)) * neuronsPerOutputTile }
    static func freeImagesPerDay(width: Int, height: Int) -> Int { Int(freeNeuronsPerDay / neurons(width: width, height: height)) }

    static func endpoint(account: String) -> URL? {
        let clean = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.range(of: #"^[a-f0-9]{32}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://api.cloudflare.com/client/v4/accounts/\(clean)/ai/run/\(fluxModel)")
    }

    static func multipart(prompt: String, width: Int, height: Int, seed: Int?, boundary: String) -> Data {
        var fields: [(String, String)] = [("prompt", String(prompt.prefix(2048))), ("width", "\(width)"), ("height", "\(height)")]
        if let seed { fields.append(("seed", "\(seed)")) }
        var body = ""
        for (k, v) in fields { body += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n" }
        body += "--\(boundary)--\r\n"
        return Data(body.utf8)
    }

    enum Parsed: Equatable { case image(Data), failure(String) }

    static func parse(_ data: Data, status: Int) -> Parsed {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let result = json?["result"] as? [String: Any], let b64 = result["image"] as? String, let img = Data(base64Encoded: b64), !img.isEmpty {
            return .image(img)
        }
        let errors = (json?["errors"] as? [[String: Any]])?.compactMap { $0["message"] as? String } ?? []
        let message = errors.first ?? String(data: data.prefix(200), encoding: .utf8) ?? ""
        switch status {
        case 401, 403: return .failure("Cloudflare rechazó la clave (\(status)). Revisá el token y que tenga permiso de Workers AI.")
        case 429: return .failure("Se terminó el cupo gratis de hoy o hay demasiados pedidos. Se reinicia a las 21:00 de Buenos Aires (00:00 UTC).")
        default: return .failure("Cloudflare no devolvió una imagen (\(status)): \(SecretGuard.isSecret(message) ? "[oculto]" : String(message.prefix(160)))")
        }
    }
}

/// No manda a Cloudflare un texto que parece una clave.
enum SecretGuard {
    static func isSecret(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().contains("bearer ") || t.lowercased().contains("api token") || t.lowercased().contains("account id") { return true }
        return false
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }
}

struct GalleryItem: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var file: String
    var prompt: String
    var generator: ImageGenerator
    var width: Int
    var height: Int
    var at: Date
    var style: String?
}

struct ImageGallery: Codable, Equatable {
    var items: [GalleryItem] = []
    var prompts: [String] = []

    mutating func add(_ item: GalleryItem) {
        items.insert(item, at: 0)
        remember(item.prompt)
    }

    mutating func remember(_ prompt: String) {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        prompts.removeAll { SecretGuard.fold($0) == SecretGuard.fold(clean) }
        prompts.insert(clean, at: 0)
        if prompts.count > 50 { prompts.removeLast(prompts.count - 50) }
    }

    mutating func remove(_ id: String) { items.removeAll { $0.id == id } }

    static func load(_ url: URL) -> ImageGallery {
        guard let data = try? Data(contentsOf: url) else { return ImageGallery() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ImageGallery.self, from: data)) ?? ImageGallery()
    }

    func save(_ url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) { try? data.write(to: url, options: .atomic) }
    }
}

/// Lo que queda fijo entre pedidos. Si nunca se eligió, FLUX cuando hay clave o Apple no está; si no, Apple.
struct ImageGenSettings: Codable, Equatable {
    var generator: ImageGenerator
    var aspect: AspectRatio
    var resolution: ImageResolution
    var style: String

    static func factory(fluxKey: Bool, apple: Bool) -> ImageGenSettings {
        ImageGenSettings(generator: fluxKey || !apple ? .flux : .apple, aspect: .square, resolution: .standard, style: "Ilustración")
    }

    static func load(_ defaults: UserDefaults, fluxKey: Bool, apple: Bool) -> ImageGenSettings {
        guard let data = defaults.data(forKey: ImageGen.settingsKey),
              let saved = try? JSONDecoder().decode(ImageGenSettings.self, from: data) else {
            return factory(fluxKey: fluxKey, apple: apple)
        }
        return saved
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: ImageGen.settingsKey) }
    }
}

enum AppleImageDiagnosis {
    static func directRetired(osMajor: Int) -> Bool { osMajor >= 27 }
    static let retiredMessage = "En este iOS Apple dio de baja la generación directa. Usá «Abrir Image Playground»: es la ventana oficial y la imagen vuelve a VESPER."

    static func message(errorCase: String, detail: String, osMajor: Int) -> String {
        if directRetired(osMajor: osMajor) { return retiredMessage }
        let code = errorCase.components(separatedBy: "(").first ?? errorCase
        let tail = " · Error de iOS: \(code)\(detail.isEmpty || detail == code ? "" : " («\(detail)»)")"
        switch code {
        case "creationCancelled": return "Cancelado."
        case "notSupported": return "iOS dice que la generación directa no está soportada para VESPER. Probá «Abrir Image Playground»." + tail
        case "unavailable": return "Por ahora no está disponible. Probá «Abrir Image Playground»." + tail
        case "backgroundCreationForbidden": return "Apple no crea imágenes con VESPER en segundo plano: dejá la app abierta." + tail
        case "unsupportedLanguage": return "Apple no acepta ese idioma para imágenes: probá describirla en inglés." + tail
        default: return "Apple no pudo crearla." + tail
        }
    }
}
