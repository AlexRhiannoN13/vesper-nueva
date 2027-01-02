import Foundation

/// Un servicio que convierte texto en voz. Formas y precios mirados en la documentación de cada uno el 2/1/2027.
/// OpenAI cierra el suyo el 6 de enero y Groq no tiene español: no están.
enum VoiceService: String, Codable, CaseIterable, Sendable, Identifiable {
    case elevenlabs, xai, gemini
    var id: String { rawValue }
    var title: String {
        switch self {
        case .elevenlabs: return "ElevenLabs"
        case .xai: return "xAI"
        case .gemini: return "Google Gemini"
        }
    }
    /// Calidad y precio. El primero es el que se usa si no se elige otro.
    var models: [(id: String, title: String)] {
        switch self {
        case .elevenlabs: return [("eleven_v4_turbo", "Rápida"), ("eleven_v4", "Más expresiva"), ("eleven_flash_v2_5", "Anterior, rápida"), ("eleven_multilingual_v2", "Anterior, natural")]
        case .xai: return [("tts", "Única")]
        case .gemini: return [("gemini-3.8-flash-lite-tts", "Liviana"), ("gemini-3.8-flash-tts", "Mejor")]
        }
    }

    /// Lo más que puede salir leer un texto. Donde se cobra por segundo de audio, se cuenta una lectura muy lenta.
    func ceiling(_ text: String, model: String) -> Money {
        let letters = text.unicodeScalars.count
        switch self {
        case .elevenlabs: return Money(nano: Int64(letters) * (["eleven_v4", "eleven_multilingual_v2"].contains(model) ? 80_000 : 40_000))
        case .xai: return Money(nano: Int64(letters) * 15_000)
        // 25 tokens por segundo y, como mucho, un segundo cada 6 letras, más el texto.
        case .gemini: return Money.usd(model.contains("lite") ? 12 : 18).times(tokens: (letters / 6 + 2) * 25) + Money.usd(1).times(tokens: text.utf8.count + 50)
        }
    }
    /// Lo que salió de verdad. Donde se cobra el audio, se mide el que llegó.
    func cost(_ text: String, model: String, pcm: Int) -> Money {
        guard self == .gemini else { return ceiling(text, model: model) }
        let heard = Money.usd(model.contains("lite") ? 12 : 18).times(tokens: pcm * 25 / (VoiceWire.rate * 2) + 1) + Money.usd(1).times(tokens: text.utf8.count / 2 + 10)
        return min(heard, ceiling(text, model: model))
    }
    /// Cuánto sale leer una respuesta mediana, para mostrar antes de elegir.
    func sample(_ model: String) -> Money { ceiling(String(repeating: "a", count: 1000), model: model) }
}

/// Una voz de afuera. Se guarda donde antes iba el identificador de la voz del iPhone: «nube|elevenlabs|eleven_v4_turbo|abc|Nombre».
struct CloudVoice: Codable, Equatable, Hashable, Identifiable, Sendable {
    var service: VoiceService
    var model: String
    var voice: String
    var name: String
    var detail = ""
    var id: String { ["nube", service.rawValue, model, voice, name.replacingOccurrences(of: "|", with: " ")].joined(separator: "|") }

    init(service: VoiceService, model: String, voice: String, name: String, detail: String = "") {
        self.service = service
        self.model = model
        self.voice = voice
        self.name = name
        self.detail = detail
    }
    init?(id: String) {
        let parts = id.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == "nube", let service = VoiceService(rawValue: parts[1]), !parts[3].isEmpty else { return nil }
        self.init(service: service, model: parts[2], voice: parts[3], name: parts[4])
    }
    func using(_ model: String) -> CloudVoice { var out = self; out.model = model; return out }
}

/// Lo que cuesta y lo que queda en ElevenLabs, dicho por ellos.
struct ElevenAccount: Codable, Equatable, Sendable {
    var used: Int
    var limit: Int
    var renews: Date?
    var tier: String
    var left: Int { max(0, limit - used) }

    static func parse(_ data: Data) -> ElevenAccount? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let used = ModelList.whole(json["character_count"]), let limit = ModelList.whole(json["character_limit"]) else { return nil }
        return ElevenAccount(used: used, limit: limit, renews: ModelList.whole(json["next_character_count_reset_unix"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }, tier: json["tier"] as? String ?? "")
    }
}

enum VoiceWire {
    static let rate = 24_000

    static func auth(_ service: VoiceService, key: String) -> [String: String] {
        switch service {
        case .elevenlabs: return ["xi-api-key": key]
        case .gemini: return ["x-goog-api-key": key]
        case .xai: return ["Authorization": "Bearer \(key)"]
        }
    }

    private static func call(_ base: URL, _ path: String, _ body: [String: Any]) throws -> HTTPCall {
        guard let url = URL(string: base.absoluteString + path) else { throw VesperError("direccion_invalida", "Esa dirección no sirve.") }
        return HTTPCall(url: url, headers: ["Content-Type": "application/json"], body: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]))
    }

    /// Pide el audio de un texto en PCM de 16 bits, 24 kHz, un canal.
    static func speech(_ voice: CloudVoice, text: String, base: URL) throws -> HTTPCall {
        switch voice.service {
        case .elevenlabs:
            guard let safe = voice.voice.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))) else { throw VesperError("voz_invalida", "Esa voz no sirve.") }
            return try call(base, "/text-to-speech/\(safe)?output_format=pcm_\(rate)", ["text": text, "model_id": voice.model, "language_code": "es"])
        case .xai:
            return try call(base, "/tts", ["text": text, "voice_id": voice.voice, "language": "es-MX", "output_format": ["codec": "pcm", "sample_rate": rate]])
        case .gemini:
            return try call(base, "/interactions", [
                "model": voice.model, "store": false, "input": [["type": "user_input", "content": [["type": "text", "text": text]]] as [String: Any]],
                "response_format": ["type": "audio", "mime_type": "audio/l16", "sample_rate": rate] as [String: Any], "generation_config": ["speech_config": [["voice": voice.voice]]]])
        }
    }

    static func voicesCall(_ service: VoiceService, base: URL, next: String? = nil) -> HTTPCall? {
        switch service {
        case .elevenlabs:
            // Las voces viven en la versión 2; todo lo demás, en la 1.
            let root = base.absoluteString.hasSuffix("/v1") ? String(base.absoluteString.dropLast(3)) : base.absoluteString
            guard var parts = URLComponents(string: root + "/v2/voices") else { return nil }
            parts.queryItems = [URLQueryItem(name: "page_size", value: "100")] + (next.map { [URLQueryItem(name: "next_page_token", value: $0)] } ?? [])
            return parts.url.map { HTTPCall(url: $0, method: "GET") }
        case .xai: return URL(string: base.absoluteString + "/tts/voices").map { HTTPCall(url: $0, method: "GET") }
        case .gemini: return nil
        }
    }
    static func accountCall(base: URL) -> HTTPCall? { URL(string: base.absoluteString + "/user/subscription").map { HTTPCall(url: $0, method: "GET") } }

    /// Las voces que informa cada uno. Las de Google son fijas.
    static func voices(_ service: VoiceService, _ data: Data) -> (voices: [CloudVoice], next: String?) {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        switch service {
        case .elevenlabs:
            let list = (json["voices"] as? [[String: Any]] ?? []).compactMap { raw -> CloudVoice? in
                guard let id = raw["voice_id"] as? String, let name = raw["name"] as? String else { return nil }
                let labels = raw["labels"] as? [String: Any] ?? [:]
                let detail = [raw["category"] as? String == "cloned" || raw["category"] as? String == "professional" ? "tuya" : nil, labels["language"] as? String, labels["accent"] as? String, labels["gender"] as? String].compactMap { $0 }.joined(separator: ", ")
                return CloudVoice(service: .elevenlabs, model: VoiceService.elevenlabs.models[0].id, voice: id, name: name, detail: detail)
            }
            return (list, json["has_more"] as? Bool == true ? json["next_page_token"] as? String : nil)
        case .xai:
            let list = (json["voices"] as? [[String: Any]] ?? json["data"] as? [[String: Any]] ?? []).compactMap { raw -> CloudVoice? in
                guard let id = raw["voice_id"] as? String ?? raw["id"] as? String else { return nil }
                return CloudVoice(service: .xai, model: "tts", voice: id, name: raw["name"] as? String ?? id.capitalized, detail: raw["language"] as? String ?? "")
            }
            return (list, nil)
        case .gemini: return (google, nil)
        }
    }
    static let google: [CloudVoice] = ["Kore", "Aoede", "Leda", "Zephyr", "Puck", "Charon", "Fenrir", "Orus", "Callirrhoe", "Autonoe", "Enceladus", "Iapetus", "Umbriel", "Algieba", "Despina", "Erinome", "Sulafat", "Vindemiatrix"].map { CloudVoice(service: .gemini, model: VoiceService.gemini.models[0].id, voice: $0, name: $0) }

    /// Saca el audio de la respuesta. Google lo manda en base64 adentro de un JSON; los demás, tal cual.
    static func audio(_ service: VoiceService, _ data: Data) -> Data? {
        guard service == .gemini else { return data.count > 1 ? data.prefix(data.count / 2 * 2) : nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        func find(_ value: Any) -> Data {
            if let list = value as? [Any] { return list.reduce(into: Data()) { $0.append(find($1)) } }
            guard let object = value as? [String: Any] else { return Data() }
            if object["type"] as? String == "audio", let text = object["data"] as? String { return Data(base64Encoded: text) ?? Data() }
            return ["steps", "outputs", "output", "content", "delta"].reduce(into: Data()) { if let inner = object[$1] { $0.append(find(inner)) } }
        }
        let out = find(json)
        return out.isEmpty ? nil : out.prefix(out.count / 2 * 2)
    }

    /// PCM con su cabecera, para que el reproductor del sistema lo entienda.
    static func wav(_ pcm: Data, rate: Int = VoiceWire.rate) -> Data {
        if pcm.starts(with: Data("RIFF".utf8)) { return pcm }
        var out = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        out.append(Data("RIFF".utf8)); put(UInt32(36 + pcm.count)); out.append(Data("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        out.append(Data("data".utf8)); put(UInt32(pcm.count)); out.append(pcm)
        return out
    }

    /// Lo que pasó, dicho para la persona.
    static func failure(_ service: VoiceService, status: Int, body: Data) -> ProviderFailure {
        let detail = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["detail"] as? [String: Any]
        let code = detail?["code"] as? String ?? detail?["status"] as? String ?? ""
        switch code {
        case "quota_exceeded", "insufficient_credits": return ProviderFailure(reason: .noCredit, charge: .none, message: "No te quedan caracteres en \(service.title).", code: code)
        case "paid_plan_required": return ProviderFailure(reason: .forbidden, charge: .none, message: "Esa voz de \(service.title) pide un plan pago. Con el plan gratis andan solo las tuyas y las básicas.", code: code)
        case "missing_permissions": return ProviderFailure(reason: .forbidden, charge: .none, message: "A tu clave de \(service.title) le falta permiso para esto. Se cambia en su web, al editar la clave.", code: code)
        case "voice_not_found": return ProviderFailure(reason: .badRequest, charge: .none, message: "Esa voz ya no está en tu cuenta de \(service.title).", code: code)
        default: return .from(status: status, retryAfter: nil, body: body, name: service.title, kind: .custom)
        }
    }
}

/// Convierte una frase en sonido con el mismo control de gasto que una consulta: aparta lo máximo, pide, y anota lo que fue.
struct CloudVoiceRunner: Sendable {
    var ledger: SpendLedger
    var key: @Sendable (ProviderConfig) -> String?

    /// Por qué no se puede usar esta voz ahora. `nil`: se puede.
    func trouble(_ service: VoiceService, settings: HybridSettings) -> String? {
        guard settings.online else { return "«Usar modelos de afuera» está apagado en Proveedores." }
        guard settings.mode != .local || settings.voiceInLocal else { return "En modo Local lee la voz del iPhone, para que no salga nada." }
        guard let payer = settings.payer(service), payer.enabled else { return "\(service.title) está apagado en Proveedores." }
        return key(payer) == nil ? "Falta la clave de \(service.title)." : nil
    }

    /// El sonido, listo para reproducir.
    func say(_ text: String, with voice: CloudVoice, settings: HybridSettings) async throws -> Data {
        if let why = trouble(voice.service, settings: settings) { throw VesperError("voz_afuera", why) }
        guard let payer = settings.payer(voice.service), let secret = key(payer) else { throw VesperError("voz_afuera", "Falta la clave de \(voice.service.title).") }
        let call = try VoiceWire.speech(voice, text: text, base: payer.base()), most = voice.service.ceiling(text, model: voice.model)
        let id: Int64
        switch ledger.reserve(payer, model: voice.model == "tts" ? "voz de \(voice.service.title)" : voice.model, ceiling: most, settings: settings, thread: nil, message: nil, agent: "Voz") {
        case .success(let made): id = made
        case .failure(let block): throw VesperError("voz_tope", block.message)
        }
        do {
            let raw = try await ProviderClient().download(call, auth: VoiceWire.auth(voice.service, key: secret), failed: { VoiceWire.failure(voice.service, status: $0, body: $1) }, name: voice.service.title)
            guard let pcm = VoiceWire.audio(voice.service, raw) else {
                ledger.settle(id, state: .ceiling, cost: most, use: TokenUse())
                throw VesperError("voz_vacia", "\(voice.service.title) contestó sin sonido.")
            }
            ledger.settle(id, state: .counted, cost: voice.service.cost(text, model: voice.model, pcm: pcm.count), use: TokenUse())
            return VoiceWire.wav(pcm)
        } catch let failure as ProviderFailure {
            ledger.settle(id, state: failure.charge == .none ? .void : .ceiling, cost: failure.charge == .none ? .zero : most, use: TokenUse())
            throw VesperError("voz_\(failure.code)", failure.hiding(secret).message)
        } catch {
            // Ya cerrada, no se vuelve a tocar; cortada a la mitad, cuenta entera.
            ledger.settle(id, state: .ceiling, cost: most, use: TokenUse())
            throw error
        }
    }

    /// Las voces de la cuenta. No gasta.
    func voices(_ service: VoiceService, settings: HybridSettings) async throws -> (voices: [CloudVoice], account: ElevenAccount?) {
        guard settings.online else { throw VesperError("voz_afuera", "Primero prendé «Usar modelos de afuera».") }
        guard let payer = settings.payer(service), let secret = key(payer) else { throw VesperError("voz_afuera", "Falta la clave de \(service.title).") }
        let base = try payer.base(), client = ProviderClient(), auth = VoiceWire.auth(service, key: secret)
        guard VoiceWire.voicesCall(service, base: base) != nil else { return (VoiceWire.voices(service, Data()).voices, nil) }
        var all: [CloudVoice] = [], next: String?
        func get(_ call: HTTPCall) async throws -> Data {
            do { return try await client.download(call, auth: auth, failed: { VoiceWire.failure(service, status: $0, body: $1) }, name: service.title) }
            catch let failure as ProviderFailure { throw VesperError("voz_\(failure.code)", failure.hiding(secret).message) }
        }
        for _ in 0..<10 {
            guard let call = VoiceWire.voicesCall(service, base: base, next: next) else { break }
            let page = VoiceWire.voices(service, try await get(call))
            all += page.voices
            next = page.next
            if next == nil { break }
        }
        // Una clave limitada puede no dejar ver la cuenta: las voces igual sirven.
        var account: ElevenAccount?
        if service == .elevenlabs, let call = VoiceWire.accountCall(base: base), let data = try? await get(call) { account = ElevenAccount.parse(data) }
        return (all, account)
    }
}
