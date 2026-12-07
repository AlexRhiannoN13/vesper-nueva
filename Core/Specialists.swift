import Foundation

/// Tablero de especialistas. La app decide; el modelo no elige ni ejecuta.
/// «Activo» solo después de un resultado real que empieza con «Listo».
struct SpecialistBoard: Codable, Equatable {
    /// Apagar no borra nada: deja de recibir pedidos de la charla.
    var agendaEnabled: Bool = true
    var agendaProven: Bool = false
    /// Último resultado de una ejecución, no el aviso de «apagada».
    var agendaLast: String = ""
    var imagesEnabled: Bool = true
    var imagesProven: Bool = false
    var imagesLast: String = ""

    static let agendaOff = "La agenda está apagada. Activala en Agentes. No puse nada."
    static let imagesOff = "Las imágenes desde el chat están apagadas. Activalas en Agentes. No creé nada."
    static let key = "vesper.nueva.specialists.v1"

    private enum CodingKeys: String, CodingKey {
        case agendaEnabled, agendaProven, agendaLast, imagesEnabled, imagesProven, imagesLast
    }

    var agendaBadge: String { badge(enabled: agendaEnabled, proven: agendaProven) }
    var imagesBadge: String { badge(enabled: imagesEnabled, proven: imagesProven) }

    private func badge(enabled: Bool, proven: Bool) -> String {
        if !enabled { return "Apagado" }
        if proven { return "Activo" }
        return "Sin probar"
    }

    mutating func noteAgenda(_ reply: String) {
        agendaLast = reply
        if reply.hasPrefix("Listo") { agendaProven = true }
    }

    mutating func noteImages(_ reply: String) {
        imagesLast = reply
        if reply.hasPrefix("Listo") { imagesProven = true }
    }

    static func load(_ defaults: UserDefaults) -> SpecialistBoard {
        guard let data = defaults.data(forKey: key),
              let board = try? JSONDecoder().decode(SpecialistBoard.self, from: data) else { return SpecialistBoard() }
        return board
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agendaEnabled = try c.decodeIfPresent(Bool.self, forKey: .agendaEnabled) ?? true
        agendaProven = try c.decodeIfPresent(Bool.self, forKey: .agendaProven) ?? false
        agendaLast = try c.decodeIfPresent(String.self, forKey: .agendaLast) ?? ""
        imagesEnabled = try c.decodeIfPresent(Bool.self, forKey: .imagesEnabled) ?? true
        imagesProven = try c.decodeIfPresent(Bool.self, forKey: .imagesProven) ?? false
        imagesLast = try c.decodeIfPresent(String.self, forKey: .imagesLast) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(agendaEnabled, forKey: .agendaEnabled)
        try c.encode(agendaProven, forKey: .agendaProven)
        try c.encode(agendaLast, forKey: .agendaLast)
        try c.encode(imagesEnabled, forKey: .imagesEnabled)
        try c.encode(imagesProven, forKey: .imagesProven)
        try c.encode(imagesLast, forKey: .imagesLast)
    }
}
