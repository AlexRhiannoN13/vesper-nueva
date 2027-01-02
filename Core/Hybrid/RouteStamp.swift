import Foundation

/// De dónde salió una respuesta, guardado con ella. Se muestra debajo, chico.
struct RouteStamp: Codable, Equatable, Sendable {
    var mode: BrainMode
    /// La escribió un modelo de afuera.
    var outside: Bool
    var provider: String? = nil
    var model: String? = nil
    /// Por qué contestó ese.
    var why: String? = nil
    var cost: Money? = nil
    /// «informado», «calculado», «máximo posible».
    var costNote: String? = nil
    var sent: SentReceipt? = nil
    /// Qué falló antes.
    var missed: String? = nil

    /// «Anthropic · remoto · US$ 0,0042». En Local no se agrega nada: es lo de siempre.
    var line: String {
        var parts = [outside ? (provider ?? "Afuera") : "En el iPhone", mode == .manual || mode == .local ? (outside ? "remoto" : "local") : mode.title.lowercased()]
        // Se eligió uno de afuera y no contestó: que no pase desapercibido.
        if !outside, mode == .manual { return "En el iPhone · ver por qué no contestó el de afuera" }
        if let cost, outside {
            switch costNote {
            case SpendEntry.State.ceiling.title: parts.append("hasta \(cost.text)")
            case SpendEntry.State.counted.title where cost == .zero: parts.append("sin costo")
            default: parts.append(cost.text)
            }
        }
        return parts.joined(separator: " · ")
    }

    /// Lo que se ve al tocar.
    var detail: String {
        var out: [String] = []
        if let missed, !missed.isEmpty { out.append(missed) }
        if let why, !why.isEmpty { out.append((outside ? "Contestó \(model ?? "un modelo de afuera"). Motivo: " : "Contestó el iPhone. Motivo: ") + (why.hasSuffix(".") ? why : why + ".")) }
        if let sent { out.append(sent.line) }
        if let costNote, outside { out.append("Costo \(costNote).") }
        return out.joined(separator: "\n")
    }
}
