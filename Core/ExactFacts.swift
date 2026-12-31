import Foundation

/// Cuentas y almanaque hechos por la app. Un modelo de lenguaje aproxima; acá el resultado es exacto y va como dato para la respuesta.
enum ExactFacts {
    static func notes(for text: String, now: Date, timeZone: TimeZone) -> [String] {
        guard text.count <= 600 else { return [] }
        var out: [String] = []
        if let sum = Arithmetic.solve(text) { out.append("Cuenta hecha por la app: \(sum). Usá ese resultado, no la vuelvas a hacer.") }
        if let day = calendarFact(text, now: now, timeZone: timeZone) { out.append("Calculado por la app: \(day). Usá ese dato.") }
        return out
    }

    /// «¿Cuántos días faltan para el 14 de marzo?», «¿qué día cae el 25 de mayo?»
    static func calendarFact(_ text: String, now: Date, timeZone: TimeZone) -> String? {
        let words = RequestShape.words(text)
        guard words.count <= 30, let said = DateWords.dayMonth(words) else { return nil }
        // Entre dos fechas: esto solo sabe contar hasta hoy o desde hoy.
        guard DateWords.dayMonth(words.indices.filter { !said.used.contains($0) }.map { words[$0] }) == nil else { return nil }
        let calendar = DateWords.calendar(timeZone), today = calendar.startOfDay(for: now)
        let line = " " + words.joined(separator: " ") + " "
        func has(_ options: String...) -> Bool { options.contains { line.contains(" " + $0) } }
        if has("falta", "cuanto queda", "cuantos dias quedan"), has("cuant") {
            guard let date = said.date(near: now, future: true, calendar: calendar), date >= today else { return nil }
            let days = calendar.dateComponents([.day], from: today, to: date).day ?? 0
            return "para \(said.label) (\(DateWords.long(date, timeZone: timeZone, year: true))) faltan \(days == 1 ? "1 día" : "\(days) días")" + (days >= 14 ? ", o sea \(weeks(days))" : "")
        }
        if has("cuant"), has("pasaron", "paso desde", "hace que", "desde el") {
            guard let date = said.date(near: now, future: false, calendar: calendar), date <= today else { return nil }
            let days = calendar.dateComponents([.day], from: date, to: today).day ?? 0
            let whole = calendar.dateComponents([.year, .month, .day], from: date, to: today)
            var parts: [String] = []
            if let y = whole.year, y > 0 { parts.append(y == 1 ? "1 año" : "\(y) años") }
            if let m = whole.month, m > 0 { parts.append(m == 1 ? "1 mes" : "\(m) meses") }
            if let d = whole.day, d > 0 { parts.append(d == 1 ? "1 día" : "\(d) días") }
            return "desde \(said.label) (\(DateWords.long(date, timeZone: timeZone, year: true))) pasaron \(days) días" + (days > 31 ? ", o sea \(parts.joined(separator: ", "))" : "")
        }
        if has("que dia"), has("cae", "caia", "cayo", "es ", "fue", "sera") {
            let past = has("cayo", "fue", "caia")
            guard let date = said.date(near: now, future: !past, calendar: calendar) else { return nil }
            return "\(said.label) \(date < today ? "fue" : "es") \(DateWords.long(date, timeZone: timeZone, year: true))"
        }
        return nil
    }

    private static func weeks(_ days: Int) -> String {
        let rest = days % 7
        return "\(days / 7) semanas" + (rest == 0 ? "" : rest == 1 ? " y 1 día" : " y \(rest) días")
    }
}

/// Lee una cuenta dicha o escrita y la resuelve con decimales exactos.
enum Arithmetic {
    enum Token: Equatable { case number(Decimal), plus, minus, times, over, power, open, close, percent, root, other }

    private static let phrases = ["cuanto es", "cuanto da", "cuanto son", "cuanto seria", "cuanto queda", "por ciento", "%", "="]
    private static let adds: Set<String> = ["suma", "sumame", "sumar", "sumale", "sumado", "sumando"]
    private static let verbs: Set<String> = adds.union(["resta", "restame", "restar", "restale", "raiz", "calcula", "calculame", "calcular", "calculo", "multiplica", "multiplicame", "multiplicar",
                                                        "multiplicado", "dividi", "dividime", "dividir", "dividido"])

    static func solve(_ text: String) -> String? {
        let raw = SecretGuard.fold(text)
        let asked = ["cuanto es", "cuanto da", "cuanto son", "=", "divid", "calcul", " + ", "*", "^"].contains { raw.contains($0) }
        // Fechas, horas y teléfonos llevan los mismos signos que una cuenta.
        var folded = raw
        for (shape, always) in [(#"\b\d{1,2}/\d{1,2}/\d{2,4}\b"#, true), (#"\b\d{1,2}/\d{1,2}\b"#, false), (#"\+\d{1,3}[ -]?\d[\d -]{6,}"#, true),
                                (#"\blas \d{1,2} (menos|y) \w+"#, true), (#"\bentre \d+ y \d+\b"#, true)] where always || !asked {
            folded = folded.replacingOccurrences(of: shape, with: " dato ", options: .regularExpression)
        }
        if folded.contains("cuanto queda para") || folded.contains("cuanto queda hasta") { return nil }
        let tokens = read(folded)
        guard tokens.contains(where: { if case .number = $0 { return true } else { return false } }) else { return nil }
        let words = RequestShape.words(text)
        // La cuenta sola también vale, pero «11-5555-1234» es un teléfono.
        let bare = !tokens.contains(.other) && tokens.count >= 3 && tokens.contains { [.plus, .times, .over, .power, .root, .percent].contains($0) }
        guard bare || phrases.contains(where: folded.contains) || words.contains(where: verbs.contains) else { return nil }
        var best: (length: Int, tokens: [Token], value: Decimal)?
        for start in tokens.indices where begins(tokens[start]) {
            var parser = Parser(tokens: tokens, index: start)
            guard let value = parser.expression(), parser.operations > 0, !value.isNaN, value.magnitude < Decimal(sign: .plus, exponent: 30, significand: 1) else { continue }
            let length = parser.index - start
            if length > (best?.length ?? 0) { best = (length, Array(tokens[start..<parser.index]), value) }
        }
        if let best { return "\(show(best.tokens)) \(exact(best.value) ? "=" : "≈") \(format(best.value))" }
        // «Sumame 120, 340 y 55»
        // «Sumame a la lista 2 leches y 3 panes» no pide una suma.
        let after = words.drop { !($0.first?.isNumber ?? false) }
        if words.contains(where: adds.contains), after.allSatisfy({ ($0.first?.isNumber ?? false) || ["y", "e", "mas", "con", "pesos", "dolares"].contains($0) }) {
            let numbers = tokens.compactMap { token -> Decimal? in if case .number(let n) = token { return n } else { return nil } }
            if (2...60).contains(numbers.count), !tokens.contains(where: { [.minus, .times, .over, .percent, .power].contains($0) }) {
                return numbers.map(format).joined(separator: " + ") + " = " + format(numbers.reduce(0, +))
            }
        }
        return nil
    }

    private static func begins(_ token: Token) -> Bool {
        switch token { case .number, .open, .root, .minus: return true; default: return false }
    }

    // MARK: Leer

    static func read(_ folded: String) -> [Token] {
        let chars = Array(folded)
        var out: [Token] = [], i = 0
        func next(from j: Int) -> String {
            var k = j
            while k < chars.count, chars[k] == " " { k += 1 }
            var word = ""
            while k < chars.count, chars[k].isLetter { word.append(chars[k]); k += 1 }
            return word
        }
        while i < chars.count {
            let c = chars[i]
            if c.isASCII, c.isNumber {
                var raw = ""
                while i < chars.count, (chars[i].isASCII && chars[i].isNumber) || ((chars[i] == "." || chars[i] == ",") && i + 1 < chars.count && chars[i + 1].isASCII && chars[i + 1].isNumber) { raw.append(chars[i]); i += 1 }
                // Una hora o una fecha con barras no es una cuenta.
                if i < chars.count, chars[i] == ":" { out.append(.other); i += 1; continue }
                out.append(number(raw).map(Token.number) ?? .other)
                continue
            }
            if c.isLetter {
                var word = ""
                while i < chars.count, chars[i].isLetter { word.append(chars[i]); i += 1 }
                let afterNumber: Bool = { switch out.last { case .number, .close, .percent: return true; default: return false } }()
                switch word {
                case "mas" where afterNumber: out.append(.plus)
                case "menos" where afterNumber: out.append(.minus)
                case "por" where next(from: i) == "ciento":
                    while i < chars.count, chars[i] == " " { i += 1 }
                    i += 6
                    out.append(.percent)
                case "por" where afterNumber, "x" where afterNumber, "veces" where afterNumber: out.append(.times)
                case "por" where out.last == .over: break
                case "dividido" where afterNumber, "entre" where afterNumber && out.last != .percent, "sobre" where afterNumber && out.last != .percent: out.append(.over)
                case "elevado" where afterNumber: out.append(.power)
                case "a" where afterNumber && next(from: i) == "la": out.append(.power)
                case "a" where out.last == .power, "la" where out.last == .power: break
                case "al" where afterNumber && next(from: i) == "cuadrado": out += [.power, .number(2)]; i = skip(chars, i)
                case "al" where afterNumber && next(from: i) == "cubo": out += [.power, .number(3)]; i = skip(chars, i)
                case "raiz": out.append(.root)
                case "cuadrada" where out.last == .root, "de" where out.last == .root || out.last == .percent, "el" where out.last == .plus || out.last == .minus: break
                case "pesos" where afterNumber, "dolares" where afterNumber: break
                default: if out.last != .other { out.append(.other) }
                }
                continue
            }
            switch c {
            case "+": out.append(.plus)
            case "-", "−", "–": out.append(.minus)
            case "*", "×", "·": out.append(.times)
            case "/", "÷": out.append(.over)
            case "^": out.append(.power)
            case "(": out.append(.open)
            case ")": out.append(.close)
            case "%": out.append(.percent)
            case "√": out.append(.root)
            case " ", "$", "?", "¿", "=", "\n", "\t", "!", "¡": break
            case ".", ",", ";", ":": if case .number? = out.last { out.append(.other) }
            default: if out.last != .other { out.append(.other) }
            }
            i += 1
        }
        return out
    }

    private static func skip(_ chars: [Character], _ from: Int) -> Int {
        var i = from
        while i < chars.count, chars[i] == " " { i += 1 }
        while i < chars.count, chars[i].isLetter { i += 1 }
        return i
    }

    /// «1.250,50» y «1.250» como se escriben acá; «3.5» también se entiende.
    static func number(_ raw: String) -> Decimal? {
        let dots = raw.filter { $0 == "." }.count, commas = raw.filter { $0 == "," }.count
        var clean = raw
        if commas == 1 { clean = raw.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        else if commas > 1 { return nil }
        else if dots >= 1 {
            let groups = raw.split(separator: ".")
            if groups.dropFirst().allSatisfy({ $0.count == 3 }), groups[0].count <= 3, groups[0] != "0" { clean = groups.joined() }
            else if dots > 1 { return nil }
        }
        return clean.count <= 24 ? Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX")) : nil
    }

    // MARK: Resolver

    private struct Parser {
        var tokens: [Token]
        var index: Int
        var operations = 0
        private var peek: Token? { index < tokens.count ? tokens[index] : nil }

        init(tokens: [Token], index: Int) { self.tokens = tokens; self.index = index }

        mutating func expression() -> Decimal? {
            guard var left = term() else { return nil }
            while let token = peek, token == .plus || token == .minus {
                let mark = (index, operations)
                index += 1
                // «1.000 menos el 20%»: el porcentaje es sobre lo que venía.
                if case .number(let share)? = peek, index + 1 < tokens.count, tokens[index + 1] == .percent, !startsValue(index + 2) {
                    index += 2
                    let part = left * share / 100
                    left = token == .plus ? left + part : left - part
                    operations += 1
                    continue
                }
                guard let right = term() else { (index, operations) = mark; break }
                left = token == .plus ? left + right : left - right
                operations += 1
            }
            return left
        }

        private func startsValue(_ i: Int) -> Bool {
            guard i < tokens.count else { return false }
            switch tokens[i] { case .number, .open, .root: return true; default: return false }
        }

        private mutating func term() -> Decimal? {
            guard var left = power() else { return nil }
            while let token = peek {
                let mark = (index, operations)
                if token == .percent {
                    index += 1
                    left /= 100
                    if startsValue(index) {
                        guard let right = power() else { (index, operations) = mark; left *= 100; break }
                        left *= right
                        // «Subió 15%» solo no es una cuenta.
                        operations += 1
                    }
                    continue
                }
                guard token == .times || token == .over else { break }
                index += 1
                guard let right = power(), token == .times || right != 0 else { (index, operations) = mark; break }
                left = token == .times ? left * right : left / right
                operations += 1
            }
            return left
        }

        private mutating func power() -> Decimal? {
            guard let base = value() else { return nil }
            guard peek == .power else { return base }
            let mark = index
            index += 1
            guard let raised = value(), raised >= 0, raised <= 64, let n = Int("\(raised)") else { index = mark; return base }
            var out = Decimal(1)
            for _ in 0..<n { out *= base; if out.magnitude > Decimal(sign: .plus, exponent: 34, significand: 1) { return nil } }
            operations += 1
            return out
        }

        private mutating func value() -> Decimal? {
            switch peek {
            case .number(let n)?: index += 1; return n
            case .minus?:
                index += 1
                return value().map { -$0 }
            case .root?:
                index += 1
                guard let inside = value(), inside >= 0 else { return nil }
                operations += 1
                let x = NSDecimalNumber(decimal: inside).doubleValue.squareRoot()
                let whole = Decimal(x.rounded())
                return whole * whole == inside ? whole : Decimal(string: String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), x))
            case .open?:
                index += 1
                guard let inside = expression(), peek == .close else { return nil }
                index += 1
                return inside
            default: return nil
            }
        }
    }

    // MARK: Mostrar

    private static func rounded(_ value: Decimal, _ places: Int) -> Decimal {
        var input = value, out = Decimal()
        NSDecimalRound(&out, &input, places, .plain)
        return out
    }

    private static func exact(_ value: Decimal) -> Bool { rounded(value, 4) == value }

    static func format(_ value: Decimal) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.groupingSeparator = "."
        f.decimalSeparator = ","
        f.maximumFractionDigits = 4
        return f.string(from: NSDecimalNumber(decimal: rounded(value, 4))) ?? "\(value)"
    }

    private static func show(_ tokens: [Token]) -> String {
        var out = ""
        for (i, token) in tokens.enumerated() {
            switch token {
            case .number(let n): out += format(n)
            case .plus: out += " + "
            case .minus: out += i == 0 || tokens[i - 1] == .open ? "−" : " − "
            case .times: out += " × "
            case .over: out += " ÷ "
            case .power: out += "^"
            case .open: out += "("
            case .close: out += ")"
            case .percent:
                out += "%"
                if i + 1 < tokens.count, begins(tokens[i + 1]), tokens[i + 1] != .minus { out += " de " }
            case .root: out += "√"
            case .other: break
            }
        }
        return out
    }
}
