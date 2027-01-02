import Foundation

/// Ajustes del motor. Todo se acota al guardar y al leer: un valor fuera de rango nunca llega a llama.cpp.
struct EngineSettings: Codable, Equatable {
    var contextSize: Int = 4096
    var maxOutputTokens: Int = 1024
    var temperature: Double = 0.8
    var gpu: Bool = true
    /// Indicaciones privadas para la persona. Solo en el sandbox del iPhone; nunca en el repo ni en el registro.
    var customNote: String = ""
    /// Build 3: «Pensar antes de responder» (pensamiento real de Gemma 4). Apagado de fábrica.
    var thinking: Bool = false
    /// 0.11: cómo se guarda la memoria de la charla. `nil` = decide la app según la memoria libre.
    var precision: KVPrecision? = nil
    /// 0.12: escribir de a varios tokens cuando este iPhone lo hace más rápido.
    var drafting: Bool = true

    init(contextSize: Int = 4096, maxOutputTokens: Int = 1024, temperature: Double = 0.8, gpu: Bool = true,
         customNote: String = "", thinking: Bool = false, precision: KVPrecision? = nil, drafting: Bool = true) {
        self.contextSize = contextSize
        self.maxOutputTokens = maxOutputTokens
        self.temperature = temperature
        self.gpu = gpu
        self.customNote = customNote
        self.thinking = thinking
        self.precision = precision
        self.drafting = drafting
    }

    /// Los ajustes guardados por versiones anteriores (sin los campos nuevos) se siguen leyendo.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EngineSettings()
        contextSize = try c.decodeIfPresent(Int.self, forKey: .contextSize) ?? d.contextSize
        maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens) ?? d.maxOutputTokens
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? d.temperature
        gpu = try c.decodeIfPresent(Bool.self, forKey: .gpu) ?? d.gpu
        customNote = try c.decodeIfPresent(String.self, forKey: .customNote) ?? d.customNote
        thinking = try c.decodeIfPresent(Bool.self, forKey: .thinking) ?? d.thinking
        precision = (try? c.decodeIfPresent(KVPrecision.self, forKey: .precision)) ?? nil
        drafting = (try? c.decodeIfPresent(Bool.self, forKey: .drafting)) ?? nil ?? true
    }

    static let contextChoices = [2048, 4096, 8192, 16384, 32768]
    static let maxOutputRange = 128...4096
    static let temperatureRange = 0.0...1.5
    /// Sugeridos por Google para Gemma 4.
    static let topP: Float = 0.95
    static let topK: Int32 = 64

    func clamped() -> EngineSettings {
        var c = self
        if !Self.contextChoices.contains(c.contextSize) {
            c.contextSize = Self.contextChoices.min { abs($0 - contextSize) < abs($1 - contextSize) } ?? 4096
        }
        c.maxOutputTokens = min(Self.maxOutputRange.upperBound, max(Self.maxOutputRange.lowerBound, c.maxOutputTokens))
        // La respuesta no puede ocupar más de la mitad del contexto.
        c.maxOutputTokens = min(c.maxOutputTokens, c.contextSize / 2)
        if !c.temperature.isFinite { c.temperature = 0.8 }
        c.temperature = min(Self.temperatureRange.upperBound, max(Self.temperatureRange.lowerBound, c.temperature))
        c.temperature = (c.temperature * 100).rounded() / 100
        c.customNote = String(c.customNote.prefix(Persona.maxCustomNote))
        return c
    }

    /// Lo que cambia la carga del modelo (si cambia, hay que recargar).
    var loadKey: String { "\(contextSize)|\(gpu)|\(precision?.rawValue ?? "auto")|\(drafting)" }

    static let key = "vesper.nueva.engine.v1"

    static func load(_ defaults: UserDefaults) -> EngineSettings {
        guard let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(EngineSettings.self, from: data) else { return EngineSettings() }
        return s.clamped()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(clamped()) { defaults.set(data, forKey: Self.key) }
    }
}

/// 0.11: ayudas automáticas. Cada una se apaga por separado y ninguna ejecuta nada sin permiso.
struct SmartPrefs: Codable, Equatable {
    /// La memoria también busca en charlas anteriores, no solo en las fichas.
    var recallChats = true
    /// «¿Lo anoto en Mora?». Propone; guarda solo con un sí.
    var proposeMemory = true
    /// Si un pedido no salió por las reglas directas, el modelo puede proponer una herramienta.
    var proposeTools = true
    /// Resumir la parte vieja de una charla larga en vez de dejar de verla.
    var compact = true
    /// Abrir las páginas de una búsqueda para contestar con su texto.
    var readPages = true
    /// En «Interrumpir», cancelación de eco del sistema.
    var echoCancel = true
    /// Apple Intelligence del iPhone para clasificar y proponer, si está disponible.
    var appleModel = true
    /// Cargar el modelo y dejar lista la charla al entrar al chat.
    var warmUp = false
    /// Guardar lo ya leído de la charla al salir, para no leerla de nuevo si iOS cierra la app.
    var quickReturn = true
    /// Cargar el modelo y leer sus indicaciones apenas se empieza a escribir.
    var whileTyping = true

    static let key = "vesper.nueva.smart.v1"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys, _ standard: Bool) -> Bool { ((try? c.decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? standard }
        recallChats = flag(.recallChats, true)
        proposeMemory = flag(.proposeMemory, true)
        proposeTools = flag(.proposeTools, true)
        compact = flag(.compact, true)
        readPages = flag(.readPages, true)
        echoCancel = flag(.echoCancel, true)
        appleModel = flag(.appleModel, true)
        warmUp = flag(.warmUp, false)
        quickReturn = flag(.quickReturn, true)
        whileTyping = flag(.whileTyping, true)
    }

    static func load(_ defaults: UserDefaults) -> SmartPrefs {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SmartPrefs.self, from: $0) } ?? SmartPrefs()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

enum ByteFormat {
    /// «5,15 GB» / «812 MB», en decimal como Archivos de iOS.
    static func short(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.2f GB", gb).replacingOccurrences(of: ".", with: ",") }
        return "\(bytes / 1_000_000) MB"
    }
}
