import Foundation

/// A este ritmo, cómo llega un crédito a su renovación. Es una cuenta simple sobre lo ya gastado: no adivina lo que vas a pedir.
struct Forecast: Equatable, Sendable {
    var spent: Money
    var perDay: Money
    /// Lo que se habría gastado en todo el período. `nil`: el fondo no vence.
    var byRenewal: Money?
    /// Qué día se termina, si se termina antes de renovarse.
    var runsOut: Date?
    var daysLeft: Int?
    /// Lo que se puede gastar por día para llegar justo.
    var even: Money?

    static let least: TimeInterval = 86_400

    static func make(_ slot: FundSlot, now: Date) -> Forecast? {
        let spent = max(.zero, slot.fund.amount - slot.left)
        let lived = now.timeIntervalSince(slot.from)
        guard lived > 0 else { return nil }
        // Con menos de un día, una sola consulta parecería un ritmo.
        let rate = Double(spent.nano) / max(lived, least)
        var out = Forecast(spent: spent, perDay: Money(nano: Int64(rate * 86_400)))
        if let until = slot.until {
            let rest = max(0, until.timeIntervalSince(now))
            out.byRenewal = spent + Money(nano: Int64(rate * rest))
            out.daysLeft = max(1, Int((rest / 86_400).rounded(.up)))
            out.even = Money(nano: max(0, slot.left.nano) / Int64(out.daysLeft ?? 1))
        }
        if rate > 0, slot.left > .zero {
            let seconds = Double(slot.left.nano) / rate
            // Más allá de un año no dice nada.
            if seconds < 366 * 86_400, slot.until.map({ now.addingTimeInterval(seconds) < $0 }) ?? true { out.runsOut = now.addingTimeInterval(seconds) }
        }
        return out
    }

    /// - Parameter day: cómo se escribe una fecha.
    func line(of amount: Money, day: (Date) -> String) -> String {
        guard spent > .zero else { return even.map { "Sin gastos todavía. Alcanza para \($0.text) por día." } ?? "Sin gastos todavía." }
        if let runsOut { return "A este ritmo (\(perDay.text) por día) se termina el \(day(runsOut))\(daysLeft == nil ? "" : ", antes de renovarse")." }
        if let byRenewal { return "A este ritmo llegás con \(byRenewal.text) gastados de \(amount.text). Te quedan \((even ?? .zero).text) por día." }
        return "Vas a \(perDay.text) por día."
    }
}

/// Tres formas de usar lo de afuera, de un toque. Cambian cuánto piensa, cuánto viaja, cuánto escribe y a quién elige.
enum PowerProfile: String, CaseIterable, Identifiable, Sendable {
    case saving, balanced, full
    var id: String { rawValue }
    var title: String { self == .saving ? "Económico" : self == .balanced ? "Equilibrado" : "Máxima potencia" }
    var symbol: String { self == .saving ? "leaf" : self == .balanced ? "scalemass" : "bolt.fill" }
    var detail: String {
        switch self {
        case .saving: return "Piensa poco, contesta corto y manda afuera solo lo difícil, al más barato que alcance."
        case .balanced: return "Piensa lo justo. Lo difícil va afuera; lo demás, al iPhone."
        case .full: return "Piensa mucho, lee más charla y puede escribir largo. Lo difícil y lo intermedio van a los modelos más capaces."
        }
    }
    var effort: Effort { self == .saving ? .low : self == .balanced ? .medium : .high }
    var preference: RoutePreference { self == .saving ? .saving : self == .balanced ? .balanced : .quality }
    var maxAnswer: Int { self == .saving ? 1024 : self == .balanced ? 4096 : 8192 }
    var maxContext: Int { self == .saving ? 4000 : self == .balanced ? 12_000 : 24_000 }
    /// El tope por consulta que le hace falta con Opus 5.6.
    var perRequest: Money { self == .saving ? .usd(0.15) : self == .balanced ? .usd(0.40) : .usd(0.80) }

    /// El tope por consulta quedaría más alto: hay que preguntar antes.
    func raisesCap(_ s: HybridSettings) -> Money? { s.budget.perRequest.flatMap { $0 < perRequest ? perRequest : nil } }

    /// Nunca toca el tope por día ni por mes. El de por consulta, solo con permiso y solo para arriba hasta lo que este perfil necesita.
    func apply(_ s: inout HybridSettings, raisingCap: Bool) {
        s.effort = effort
        s.preference = preference
        s.maxAnswer = maxAnswer
        s.maxContext = maxContext
        if raisingCap, let cap = raisesCap(s) { s.budget.perRequest = cap }
    }

    /// El perfil que coincide con lo elegido. `nil`: la persona armó el suyo.
    static func current(_ s: HybridSettings) -> PowerProfile? {
        allCases.first { $0.effort == s.effort && $0.preference == s.preference && $0.maxAnswer == s.maxAnswer && $0.maxContext == s.maxContext }
    }
}
