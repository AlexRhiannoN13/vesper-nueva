import Foundation

/// Plata, en milmillonésimas de dólar. Entera a propósito: sumar miles de consultas chicas no puede perder centavos.
struct Money: Codable, Comparable, Hashable, Sendable {
    var nano: Int64

    init(nano: Int64) { self.nano = nano }
    /// Pesos no: todos los proveedores cobran en dólares.
    init(usd: Double) { nano = usd.isFinite ? Int64((min(9_000_000, max(-9_000_000, usd)) * 1_000_000_000).rounded()) : 0 }

    static let zero = Money(nano: 0)
    static func usd(_ value: Double) -> Money { Money(usd: value) }

    /// «0.00000035» por token, como lo escriben los catálogos → por millón de tokens.
    static func perMillion(perToken raw: String) -> Money? {
        guard let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), value >= 0 else { return nil }
        let scaled = value * Decimal(1_000_000) * Decimal(1_000_000_000)
        guard scaled < Decimal(Int64.max / 4) else { return nil }
        return Money(nano: NSDecimalNumber(decimal: scaled).int64Value)
    }

    static func + (a: Money, b: Money) -> Money {
        let (sum, over) = a.nano.addingReportingOverflow(b.nano)
        return Money(nano: over ? Int64.max : sum)
    }
    static func - (a: Money, b: Money) -> Money {
        let (rest, over) = a.nano.subtractingReportingOverflow(b.nano)
        return Money(nano: over ? Int64.min : rest)
    }
    static func += (a: inout Money, b: Money) { a = a + b }
    static func < (a: Money, b: Money) -> Bool { a.nano < b.nano }

    /// Precio por millón × tokens, redondeado para arriba.
    func times(tokens: Int) -> Money {
        guard tokens > 0, nano > 0 else { return .zero }
        let (product, over) = nano.multipliedReportingOverflow(by: Int64(tokens))
        if over { return Money(nano: Int64.max / 4) }
        return Money(nano: product / 1_000_000 + (product % 1_000_000 == 0 ? 0 : 1))
    }

    var usd: Double { Double(nano) / 1_000_000_000 }

    /// «US$ 0,0042». Lo chico se muestra con más decimales: redondearlo a cero sería mentir.
    var text: String {
        let value = abs(usd)
        // Un monto redondo en centavos se escribe como siempre: «0,80» y no «0,800».
        let format = nano % 10_000_000 == 0 || value >= 1 ? "%.2f" : value >= 0.01 ? "%.3f" : value >= 0.0001 ? "%.4f" : "%.6f"
        return (nano < 0 ? "−" : "") + "US$ " + String(format: format, value).replacingOccurrences(of: ".", with: ",")
    }

    /// Lo que se escribe en un campo: «5», «0,50», «1.25».
    static func parse(_ raw: String) -> Money? {
        let clean = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "US$", with: "").replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !clean.isEmpty, clean.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let value = Double(clean), value.isFinite, value <= 1_000_000 else { return nil }
        return Money(usd: value)
    }
}

/// Cuánto cobra un modelo, por millón de tokens.
struct Price: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        /// Lo dijo el proveedor en su lista de modelos.
        case provider
        /// Tabla que viene con la app, con fecha.
        case table
        /// Lo escribió la persona.
        case person
        /// Nadie lo publica: uno alto a propósito. No se guarda.
        case assumed
    }
    var input: Money
    var output: Money
    /// Entrada que el proveedor ya tenía guardada. `nil`: se cobra como entrada común.
    var cached: Money? = nil
    /// Guardar en la caché del proveedor. `nil`: no se cobra aparte.
    var cacheWrite: Money? = nil
    /// Desde cuántos tokens de entrada cambia el precio de todo el pedido.
    var longFrom: Int? = nil
    var longInput: Money? = nil
    var longOutput: Money? = nil
    var longCached: Money? = nil
    /// Monto fijo por consulta.
    var request: Money? = nil
    var source: Source = .provider
    /// Cuándo se miró, «2027-01-02».
    var checked: String? = nil

    /// El precio que corrigió la persona. Los recargos que no se ven en la pantalla siguen la misma proporción.
    func corrected(input newInput: Money, output newOutput: Money) -> Price {
        func scaled(_ extra: Money?, _ old: Money, _ new: Money) -> Money? {
            guard let extra else { return nil }
            return old > .zero ? Money(usd: extra.usd * new.usd / old.usd) : max(extra, new)
        }
        var out = self
        out.cached = scaled(cached, input, newInput)
        out.cacheWrite = scaled(cacheWrite, input, newInput)
        out.longInput = scaled(longInput, input, newInput)
        out.longCached = scaled(longCached, input, newInput)
        out.longOutput = scaled(longOutput, output, newOutput)
        out.input = newInput
        out.output = newOutput
        out.source = .person
        return out
    }

    /// Como los modelos más caros de uso común. Los «pro» cuestan varias veces más.
    static func assumed(for id: String) -> Price {
        let pro = id.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains("pro")
        var out = pro ? Price(input: .usd(30), output: .usd(180)) : Price(input: .usd(10), output: .usd(50), cacheWrite: .usd(12.5))
        out.longFrom = 200_000
        out.longInput = out.input.grown(by: 2)
        out.longOutput = out.output.grown(by: 1.5)
        out.source = .assumed
        return out
    }

    static let free = Price(input: .zero, output: .zero)
    var isFree: Bool { input == .zero && output == .zero && (request ?? .zero) == .zero }

    func cost(_ use: TokenUse) -> Money {
        let long = longFrom.map { use.totalInput >= $0 } ?? false
        let inputRate = long ? longInput ?? input : input
        let writeRate = cacheWrite.map { long && input.nano > 0 ? Money(nano: max($0.nano, Int64((Double($0.nano) / Double(input.nano) * Double(inputRate.nano)).rounded(.up)), inputRate.nano)) : $0 } ?? inputRate
        return inputRate.times(tokens: use.input)
            + (long ? longCached ?? cached ?? inputRate : cached ?? inputRate).times(tokens: use.cached)
            + writeRate.times(tokens: use.cacheWrite)
            + (long ? longOutput ?? output : output).times(tokens: use.output)
            + (request ?? .zero)
    }

    /// Lo máximo que puede salir: toda la entrada al precio más caro y la respuesta entera.
    func worst(input tokens: Int, output most: Int) -> Money {
        let long = longFrom.map { tokens >= $0 } ?? false
        var rate = max(input, cacheWrite ?? .zero)
        if long { rate = max(rate, (longInput ?? input).grown(by: cacheWrite == nil ? 1 : 1.25)) }
        return rate.times(tokens: tokens) + (long ? max(output, longOutput ?? output) : output).times(tokens: most) + (request ?? .zero)
    }
}

extension Money {
    func grown(by factor: Double) -> Money { Money(nano: Int64((Double(nano) * factor).rounded(.up))) }
}

/// Lo que informó el proveedor, con las cuatro entradas separadas (cada uno las cuenta distinto).
struct TokenUse: Codable, Equatable, Sendable {
    /// Entrada que se leyó de cero.
    var input = 0
    /// Entrada que ya estaba en la caché del proveedor.
    var cached = 0
    var cacheWrite = 0
    /// Todo lo que se cobra como salida, con el pensamiento adentro.
    var output = 0
    var reasoning = 0
    /// El proveedor dijo cuánto cobró.
    var reported: Money? = nil
    /// Veces que usó cada herramienta del proveedor que se cobra aparte.
    var used: [NativeTool: Int] = [:]
    /// Llegó el total final. Si es falso, `output` es lo último que se supo.
    var complete = false

    var totalInput: Int { input + cached + cacheWrite }
}
