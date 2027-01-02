import Foundation

/// Imágenes y videos hechos afuera. Precios y formas mirados en la documentación de cada uno el 2/1/2027.
/// OpenAI no está: cobra por tokens de salida y no publica cuántos usa cada tamaño, así que no se puede prometer un tope.
/// El video de Google tampoco: no deja elegir la duración, y se cobra por segundo.
enum MediaModel: String, Codable, CaseIterable, Sendable, Identifiable {
    case grokImage = "grok-imagine-image-2.0"
    case banana = "gemini-nano-banana-3"
    case bananaPro = "gemini-3-pro-image"
    case grokVideoLite = "grok-imagine-video-1.5-lite"
    case grokVideo = "grok-imagine-video-1.5"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .grokImage: return "Grok Imagine 2"
        case .banana: return "Nano Banana 3"
        case .bananaPro: return "Nano Banana Pro"
        case .grokVideoLite: return "Grok Video, liviano"
        case .grokVideo: return "Grok Video"
        }
    }
    var provider: ProviderKind { self == .banana || self == .bananaPro ? .gemini : .xai }
    var isVideo: Bool { self == .grokVideo || self == .grokVideoLite }
    /// Con detalle o en borrador. Solo Grok lo distingue.
    var hasQuality: Bool { self == .grokImage }
    var sizes: [String] {
        switch self {
        case .grokImage: return ["1k", "2k"]
        case .banana, .bananaPro: return ["1K", "2K", "4K"]
        case .grokVideoLite, .grokVideo: return ["480p", "720p", "1080p"]
        }
    }
    static let images = allCases.filter { !$0.isVideo }
    static let videos = allCases.filter(\.isVideo)
}

/// Lo elegido para crear. Con esto ya se sabe cuánto sale.
struct MediaOrder: Codable, Equatable, Sendable {
    var model: MediaModel
    var size: String
    var fine = false
    var seconds = 5
    var aspect = AspectRatio.square

    static let durations = 1...15
    init(_ model: MediaModel) { self.model = model; size = model.sizes[0]; aspect = model.isVideo ? .wide : .square }

    /// Si se cambió de modelo, un tamaño que ese no tiene vuelve al más chico.
    var clean: MediaOrder {
        var out = self
        if !model.sizes.contains(size) { out.size = model.sizes.first { $0.lowercased() == size.lowercased() } ?? model.sizes[0] }
        out.seconds = min(Self.durations.upperBound, max(Self.durations.lowerBound, seconds))
        if !model.hasQuality { out.fine = false }
        return out
    }

    /// El precio publicado.
    var price: Money {
        let o = clean
        switch model {
        case .grokImage: return .usd(o.size == "2k" ? (o.fine ? 0.08 : 0.06) : (o.fine ? 0.06 : 0.04))
        case .banana: return .usd(o.size == "4K" ? 0.113 : o.size == "2K" ? 0.0504 : 0.0336)
        case .bananaPro: return .usd(o.size == "4K" ? 0.24 : 0.134)
        case .grokVideoLite: return Money(nano: Money.usd(o.size == "1080p" ? 0.14 : o.size == "720p" ? 0.03 : 0.02).nano * Int64(o.seconds))
        case .grokVideo: return Money(nano: Money.usd(o.size == "1080p" ? 0.25 : o.size == "720p" ? 0.14 : 0.08).nano * Int64(o.seconds))
        }
    }
    /// Lo más que puede salir: Google cobra además el texto que lee y lo que piensa.
    var ceiling: Money { model.provider == .gemini ? Money(nano: price.nano * 5 / 4) + .usd(0.005) : price }

    func call(_ prompt: String, base: URL) throws -> HTTPCall {
        let o = clean, body: [String: Any], path: String
        switch model {
        case .grokImage:
            path = "/images/generations"
            body = ["model": model.rawValue, "prompt": prompt, "n": 1, "aspect_ratio": o.aspect.rawValue, "resolution": o.size, "quality": o.fine ? "medium" : "low", "response_format": "b64_json"]
        case .banana, .bananaPro:
            path = "/interactions"
            body = ["model": model.rawValue, "store": false, "input": [["type": "text", "text": prompt]],
                    "response_format": ["type": "image", "mime_type": "image/jpeg", "aspect_ratio": o.aspect.rawValue, "image_size": o.size]]
        case .grokVideo, .grokVideoLite:
            path = "/videos/generations"
            body = ["model": model.rawValue, "prompt": prompt, "duration": o.seconds, "aspect_ratio": o.aspect.rawValue, "resolution": o.size]
        }
        guard let url = URL(string: base.absoluteString + path) else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        return HTTPCall(url: url, headers: ["Content-Type": "application/json"], body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]))
    }
}

/// Un video que se está haciendo. Queda guardado: si la app se cierra, al volver se lo va a buscar sin pagar de nuevo.
struct PendingVideo: Codable, Equatable, Sendable {
    var request: String
    var prompt: String
    var order: MediaOrder
    var at: Date
}

enum MediaWire {
    /// La imagen, venga como venga.
    static func image(_ data: Data) -> Data? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let text = (json["data"] as? [[String: Any]])?.first?["b64_json"] as? String { return Data(base64Encoded: text) }
        let steps = json["steps"] as? [[String: Any]] ?? []
        for content in steps.filter({ $0["type"] as? String == "model_output" }).compactMap({ $0["content"] as? [[String: Any]] }).reversed() {
            if let text = content.last(where: { $0["type"] as? String == "image" })?["data"] as? String, let image = Data(base64Encoded: text), !image.isEmpty { return image }
        }
        return nil
    }

    enum VideoState: Equatable { case waiting, ready(URL), filtered, failed(String) }
    static func video(_ data: Data, base: URL) -> VideoState {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .waiting }
        switch json["status"] as? String {
        case "done":
            let video = json["video"] as? [String: Any]
            if video?["respect_moderation"] as? Bool == false { return .filtered }
            guard let text = video?["url"] as? String, let url = URL(string: text), allowed(url, base: base) else { return .failed("No reconozco la dirección de donde bajarlo.") }
            return .ready(url)
        case "failed", "expired":
            let said = ((json["error"] as? [String: Any])?["message"] as? String).map { " Dijo: «\(String($0.prefix(160)))»" } ?? ""
            return .failed("No pudo hacerlo." + said)
        default: return .waiting
        }
    }
    /// El archivo se baja solo de la casa de quien lo hizo.
    static func allowed(_ url: URL, base: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == base.host?.lowercased(), url.scheme == base.scheme, url.port == base.port { return true }
        return url.scheme == "https" && url.user == nil && ["x.ai", "grok.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

/// Crea con el mismo control de gasto que una consulta.
struct CloudMediaRunner: Sendable {
    var ledger: SpendLedger
    var key: @Sendable (ProviderConfig) -> String?
    var pause: TimeInterval = 5
    var patience: TimeInterval = 15 * 60

    private static let pending = "video|pendiente"
    var waiting: PendingVideo? { ledger.recall(Self.pending, as: PendingVideo.self)?.value }

    func payer(_ model: MediaModel, _ settings: HybridSettings) -> ProviderConfig? { settings.providers.first { $0.kind == model.provider } }

    /// Por qué no se puede crear ahora. `nil`: se puede.
    func trouble(_ order: MediaOrder, settings: HybridSettings) -> String? {
        let name = order.model.provider.title
        guard settings.online else { return "Prendé «Usar modelos de afuera» en Proveedores." }
        guard let payer = payer(order.model, settings), payer.enabled, key(payer) != nil else { return "Falta la clave de \(name) en Proveedores." }
        return ledger.check(payer, ceiling: order.ceiling, settings: settings)?.message
    }

    private func open(_ prompt: String, _ order: MediaOrder, _ settings: HybridSettings, task: String? = nil) throws -> (payer: ProviderConfig, secret: String, id: Int64) {
        if let why = trouble(order, settings: settings) { throw VesperError("crear_afuera", why) }
        guard let payer = payer(order.model, settings), let secret = key(payer) else { throw VesperError("crear_afuera", "Falta la clave.") }
        switch ledger.reserve(payer, model: order.model.rawValue, ceiling: order.ceiling, settings: settings, thread: nil, message: nil, task: task, agent: order.model.isVideo ? "Videos" : "Imágenes") {
        case .success(let id): return (payer, secret, id)
        case .failure(let block): throw VesperError("crear_tope", block.message)
        }
    }
    private func ask(_ call: HTTPCall, _ payer: ProviderConfig, _ secret: String?) async throws -> Data {
        try await ProviderClient().download(call, auth: secret.map { ProviderWire.auth(payer.kind, key: $0) } ?? [:],
                                            failed: { ProviderFailure.from(status: $0, retryAfter: nil, body: $1, name: payer.name, kind: payer.kind) }, name: payer.name, patience: 180)
    }
    /// Cierra el gasto de un pedido que no salió y devuelve el error para contar.
    private func close(_ id: Int64, _ error: Error, _ order: MediaOrder, _ secret: String) -> Error {
        guard let failure = error as? ProviderFailure else { ledger.settle(id, state: .ceiling, cost: order.ceiling, use: TokenUse()); return error }
        let free = failure.charge == .none
        ledger.settle(id, state: free ? .void : .ceiling, cost: free ? .zero : order.ceiling, use: TokenUse())
        return VesperError("crear_\(failure.code)", failure.hiding(secret).message)
    }

    /// - Parameter task: la tarea que la pidió, para que el gasto cuente en su límite.
    func image(_ prompt: String, _ order: MediaOrder, settings: HybridSettings, task: String? = nil) async throws -> Data {
        let (payer, secret, id) = try open(prompt, order, settings, task: task)
        do {
            let raw = try await ask(try order.call(prompt, base: payer.base()), payer, secret)
            ledger.settle(id, state: .counted, cost: order.price, use: TokenUse())
            guard let image = MediaWire.image(raw) else { throw VesperError("sin_imagen", "\(payer.name) contestó sin imagen: puede ser que el pedido no le guste. La cuento como cobrada.") }
            return image
        } catch { throw close(id, error, order, secret) }
    }

    /// Pide el video y espera. Lo que se paga es el pedido: esperar y bajar no cuestan.
    func video(_ prompt: String, _ order: MediaOrder, settings: HybridSettings) async throws -> Data {
        guard waiting == nil else { throw VesperError("video_pendiente", "Ya hay un video en camino.") }
        let (payer, secret, id) = try open(prompt, order, settings)
        do {
            let raw = try await ask(try order.call(prompt, base: payer.base()), payer, secret)
            ledger.settle(id, state: .counted, cost: order.price, use: TokenUse())
            guard let request = (try? JSONSerialization.jsonObject(with: raw) as? [String: Any])?["request_id"] as? String else { throw VesperError("sin_video", "\(payer.name) no dijo cómo retirar el video. Lo cuento como cobrado.") }
            ledger.remember(Self.pending, PendingVideo(request: request, prompt: prompt, order: order, at: Date()))
        } catch { throw close(id, error, order, secret) }
        return try await fetch(settings: settings).data
    }

    /// Espera el video pendiente y lo baja. Sirve también al volver a abrir la app.
    func fetch(settings: HybridSettings) async throws -> (data: Data, video: PendingVideo) {
        guard let video = waiting else { throw VesperError("sin_pendiente", "No hay ningún video en camino.") }
        guard settings.online, let payer = payer(video.order.model, settings), let secret = key(payer) else { throw VesperError("crear_afuera", "Para ir a buscarlo hace falta la clave y «Usar modelos de afuera».") }
        guard let path = video.request.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))) else { forget(); throw VesperError("sin_video", "No pude retirar el video.") }
        let base = try payer.base(), end = Date().addingTimeInterval(patience)
        guard let url = URL(string: base.absoluteString + "/videos/" + path) else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        while true {
            try Task.checkCancellation()
            var state = MediaWire.VideoState.waiting
            do { state = MediaWire.video(try await ask(HTTPCall(url: url, method: "GET"), payer, secret), base: base) }
            catch let failure as ProviderFailure {
                // 202 es «todavía no». Lo que ya no existe no va a aparecer; lo demás puede pasar.
                if failure.code == "http_404" { forget(); throw VesperError("video_vencido", "\(payer.name) ya no tiene ese video.") }
                if failure.code != "http_202", failure.reason == .badKey || failure.reason == .forbidden { throw VesperError("video", failure.hiding(secret).message) }
            }
            switch state {
            case .ready(let place):
                // Sin la clave: la dirección ya alcanza, y puede ser otra máquina.
                do {
                    let data = try await ask(HTTPCall(url: place, method: "GET"), payer, nil)
                    guard data.count > 100 else { throw VesperError("video_vacio", "El video llegó vacío.") }
                    forget()
                    return (data, video)
                } catch let failure as ProviderFailure { throw VesperError("video", "El video está hecho pero no pude bajarlo: \(failure.message)") }
            case .filtered: forget(); throw VesperError("video_filtrado", "\(payer.name) lo hizo pero no lo entrega por sus reglas de contenido. Lo cuento como cobrado.")
            case .failed(let why): forget(); throw VesperError("video_fallo", "\(payer.name): \(why) Lo cuento como cobrado.")
            case .waiting: break
            }
            guard Date() < end else { throw VesperError("video_tarda", "Todavía no está. Queda en camino: volvé a buscarlo más tarde, sin pagar de nuevo.") }
            try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
        }
    }
    func forget() { ledger.forget(Self.pending) }
}
