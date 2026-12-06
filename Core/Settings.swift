import Foundation

/// Ajustes del motor. Todo se acota al guardar y al leer: un valor fuera de rango nunca llega a llama.cpp.
struct EngineSettings: Codable, Equatable {
    var contextSize: Int = 4096
    var maxOutputTokens: Int = 1024
    var temperature: Double = 0.8
    var gpu: Bool = true
    /// Indicaciones privadas para la persona. Solo en el sandbox del iPhone; nunca en el repo ni en el registro.
    var customNote: String = ""

    static let contextChoices = [2048, 4096, 8192, 16384]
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
    var loadKey: String { "\(contextSize)|\(gpu)" }

    static let key = "vesper.nueva.engine.v1"

    static func load(_ defaults: UserDefaults) -> EngineSettings {
        guard let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(EngineSettings.self, from: data) else { return EngineSettings() }
        return s.clamped()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(clamped()) { defaults.set(data, forKey: Self.key) }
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
