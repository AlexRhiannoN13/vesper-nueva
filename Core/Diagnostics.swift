import Foundation

/// Registro de diagnóstico. Privacidad: código abierto, datos cerrados.
/// Un evento SOLO tiene metadatos (tipo, código de error, modelo, tokens, tok/s, duración). No hay ningún campo
/// de texto libre, así que el texto de una charla, un prompt o un recuerdo no puede llegar al registro.
struct DiagEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case modelLoaded, modelLoadFailed, reply, replyFailed, modelImported, importFailed
        /// Voz (paso 2): solo el hecho y un código. Nunca el texto leído ni el dictado.
        case speechStarted, speechFailed, dictationStarted, dictationFailed
    }
    var at: Date = Date()
    var kind: Kind
    /// Código estable, por ejemplo `sin_espacio` o `contexto_lleno`. Se acota con `Redactor.code`.
    var code: String? = nil
    /// Nombre del modelo (es un dato del archivo, no del usuario). Se acota con `Redactor.modelName`.
    var model: String? = nil
    var promptTokens: Int? = nil
    var generatedTokens: Int? = nil
    var tokensPerSecond: Double? = nil
    var milliseconds: Int? = nil

    init(kind: Kind, code: String? = nil, model: String? = nil, promptTokens: Int? = nil, generatedTokens: Int? = nil,
         tokensPerSecond: Double? = nil, milliseconds: Int? = nil, at: Date = Date()) {
        self.at = at
        self.kind = kind
        self.code = code.map(Redactor.code)
        self.model = model.map(Redactor.modelName)
        self.promptTokens = promptTokens
        self.generatedTokens = generatedTokens
        self.tokensPerSecond = tokensPerSecond
        self.milliseconds = milliseconds
    }

    /// Línea para la pantalla de diagnóstico.
    var line: String {
        var parts = [kind.rawValue]
        if let code { parts.append(code) }
        if let model { parts.append(model) }
        if let p = promptTokens, let g = generatedTokens { parts.append("\(p)+\(g) tok") }
        if let t = tokensPerSecond { parts.append(String(format: "%.1f tok/s", t)) }
        if let ms = milliseconds { parts.append("\(ms) ms") }
        return parts.joined(separator: " · ")
    }
}

enum Redactor {
    /// Un código válido es corto y solo tiene minúsculas, números y «_». Cualquier otra cosa (por ejemplo un mensaje
    /// de error que copió texto del usuario) se reemplaza por `texto_redactado`.
    static func code(_ raw: String) -> String {
        let ok = raw.count <= 40 && !raw.isEmpty && raw.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
        return ok ? raw : "texto_redactado"
    }

    /// Nombre de modelo: hasta 60 caracteres de letras, números, espacios y «-_.()»; si no, se redacta.
    static func modelName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_.()"))
        let ok = raw.count <= 60 && !raw.isEmpty && raw.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII }
        return ok ? raw : "modelo_redactado"
    }

    /// Para cualquier texto libre que haya que mencionar (nunca se guarda el contenido): solo su largo.
    static func describe(_ text: String) -> String { "[\(text.count) caracteres redactados]" }
}

/// Registro en memoria con tope; la app lo muestra y lo puede guardar. Nunca recibe texto libre.
struct DiagLog: Codable, Equatable {
    private(set) var events: [DiagEvent] = []
    static let maxEvents = 200

    mutating func record(_ event: DiagEvent) {
        events.append(event)
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
    }

    /// Texto exportable del registro: solo metadatos.
    func exportText() -> String { events.map(\.line).joined(separator: "\n") }
}
