import Foundation

/// Plata disponible en un proveedor, anotada por la persona: un saldo, una promoción o un crédito que se renueva cada mes.
struct Fund: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case balance, promo, monthly
        var title: String { self == .balance ? "Saldo" : self == .promo ? "Crédito promocional" : "Crédito mensual" }
    }
    var id = UUID().uuidString
    var provider: String
    var kind = Kind.balance
    var label = ""
    var amount: Money
    /// Desde cuándo vale. Lo gastado antes no se descuenta de acá.
    var starts = Date()
    /// Cuándo vence. Un crédito mensual vence solo, al empezar el siguiente.
    var ends: Date? = nil
    /// La persona comprobó que está acreditado. Sin eso, no se cuenta como disponible.
    var confirmed = true
}

/// Lo que queda de un fondo en su período actual.
struct FundSlot: Equatable, Identifiable, Sendable {
    var fund: Fund
    var from: Date
    var until: Date?
    var left: Money
    var id: String { fund.id }

    func days(from now: Date) -> Int? { until.map { max(0, Int(($0.timeIntervalSince(now) / 86_400).rounded(.down))) } }
}

enum FundBook {
    struct Charge: Equatable { var at: Date; var amount: Money }

    /// Reparte lo gastado entre los fondos: primero el que vence antes, que es como los consumen los proveedores.
    static func slots(_ funds: [Fund], charges: [Charge], now: Date, calendar: Calendar) -> [FundSlot] {
        var slots = funds.filter(\.confirmed).flatMap { periods($0, now: now, calendar: calendar) }
        for charge in charges.sorted(by: { $0.at < $1.at }) {
            var rest = charge.amount
            let order = slots.indices.filter { slots[$0].from <= charge.at && (slots[$0].until.map { charge.at < $0 } ?? true) }
                .sorted { (slots[$0].until ?? .distantFuture, slots[$0].from) < (slots[$1].until ?? .distantFuture, slots[$1].from) }
            for index in order where rest > .zero {
                let used = min(rest, max(.zero, slots[index].left))
                slots[index].left = slots[index].left - used
                rest = rest - used
            }
            // Se gastó más de lo anotado: el último queda en negativo, para que se note.
            if rest > .zero, let last = order.last { slots[last].left = slots[last].left - rest }
        }
        return slots.filter { $0.from <= now && ($0.until.map { now < $0 } ?? true) }
            .sorted { ($0.until ?? .distantFuture, $0.from) < ($1.until ?? .distantFuture, $1.from) }
    }

    /// Un crédito mensual no se acumula: cada período arranca entero y lo que sobró del anterior se pierde.
    private static func periods(_ fund: Fund, now: Date, calendar: Calendar) -> [FundSlot] {
        guard fund.kind == .monthly else { return [FundSlot(fund: fund, from: fund.starts, until: fund.ends, left: fund.amount)] }
        var out: [FundSlot] = []
        for step in 0..<240 {
            guard let from = calendar.date(byAdding: .month, value: step, to: fund.starts), let next = calendar.date(byAdding: .month, value: step + 1, to: fund.starts) else { break }
            if from > now || fund.ends.map({ from >= $0 }) ?? false { break }
            out.append(FundSlot(fund: fund, from: from, until: fund.ends.map { min($0, next) } ?? next, left: fund.amount))
        }
        return out
    }
}
