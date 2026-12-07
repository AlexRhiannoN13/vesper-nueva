import Foundation

/// Tablero de especialistas. La app decide; el modelo no elige ni ejecuta.
/// «Activo» solo después de un resultado real que empieza con «Listo».
struct SpecialistBoard: Codable, Equatable {
    /// Apagar no borra nada: deja de recibir pedidos de la charla.
    var agendaEnabled: Bool = true
    var agendaProven: Bool = false
    /// Último resultado de una ejecución, no el aviso de «apagada».
    var agendaLast: String = ""

    static let agendaOff = "La agenda está apagada. Activala en Agentes. No puse nada."
    static let key = "vesper.nueva.specialists.v1"

    var agendaBadge: String {
        if !agendaEnabled { return "Apagado" }
        if agendaProven { return "Activo" }
        return "Sin probar"
    }

    /// Solo una ejecución real que quedó hecha enciende «Activo».
    mutating func noteAgenda(_ reply: String) {
        agendaLast = reply
        if reply.hasPrefix("Listo") { agendaProven = true }
    }

    static func load(_ defaults: UserDefaults) -> SpecialistBoard {
        guard let data = defaults.data(forKey: key),
              let board = try? JSONDecoder().decode(SpecialistBoard.self, from: data) else { return SpecialistBoard() }
        return board
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
