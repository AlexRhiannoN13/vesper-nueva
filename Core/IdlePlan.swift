import Foundation

/// Qué trabajo adelanta la app cuando está quieta. Adelantar da velocidad, pero gasta batería y calienta: se elige según cómo está el iPhone.
struct IdlePlan: Equatable, Sendable {
    enum Heat: Int, Sendable { case normal, warm, hot, critical }

    /// Leer la respuesta recién escrita, para que el próximo mensaje arranque antes. Casi siempre se lee igual después.
    var settle = false
    /// Resumir lo más viejo si la charla está por llenarse. Si no, se hace antes de responder.
    var compact = false
    /// Pensar si lo que contó la persona merece una ficha.
    var propose = false
    /// Calcular los vectores que falten. Puede esperar: mientras tanto se busca por palabras.
    var vectors = false

    /// - Parameter battery: 0…1; nil si iOS no lo informa.
    static func choose(heat: Heat, lowPower: Bool, battery: Double?, charging: Bool) -> IdlePlan {
        // Apple pide bajar la carga con «serio» y frenar con «crítico». Enfriarse también es velocidad para la próxima respuesta.
        guard heat.rawValue < Heat.hot.rawValue else { return IdlePlan() }
        if lowPower || (!charging && (battery ?? 1) < 0.20) { return IdlePlan(settle: true) }
        return IdlePlan(settle: true, compact: true, propose: heat == .normal || charging, vectors: heat == .normal)
    }
}
