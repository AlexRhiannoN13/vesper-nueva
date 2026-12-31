import Foundation

/// «¿Qué tengo mañana?», «¿a qué hora es el turno del dentista?». Contesta la app con lo que hay en el Calendario y en Recordatorios:
/// el modelo no puede saberlo, y si lo dejaran contestar lo inventaría.
struct AgendaQuery: Equatable, Sendable {
    enum Want: Equatable, Sendable { case all, reminders }
    var want: Want
    var range: DateInterval
    /// «mañana, jueves 31 de diciembre»
    var label: String
    /// Buscar algo por su nombre en vez de listar.
    var name: [String]
}

/// Un renglón de la agenda, sin depender de EventKit.
struct AgendaItem: Equatable, Sendable {
    var title: String
    var start: Date?
    var end: Date?
    var allDay = false
    var reminder = false
}

enum AgendaAsk {
    private static let nouns: Set<String> = ["agenda", "calendario", "eventos", "evento", "reuniones", "reunion", "turnos", "turno", "citas", "cita", "agendado", "agendada", "agendadas", "agendados",
                                             "anotado", "programado", "compromisos", "compromiso", "entrevista", "vuelo", "clase"]
    private static let reminders: Set<String> = ["recordatorios", "recordatorio", "pendiente", "pendientes"]

    static func parse(_ text: String, now: Date, timeZone: TimeZone) -> AgendaQuery? {
        let words = RequestShape.lead(RequestShape.words(text))
        guard (2...22).contains(words.count), !RequestShape.tellsThePast(words.filter { $0 != "era" }) else { return nil }
        let calendar = DateWords.calendar(timeZone)
        let when = range(words, now: now, calendar: calendar, timeZone: timeZone)
        let asks = text.contains("?") || text.contains("¿") || RequestShape.asksSomething(words) || ["decime", "mostrame", "contame", "leeme", "pasame", "fijate"].contains(words[0])
        guard asks else { return nil }
        func has(_ phrase: String) -> Bool { (" " + words.joined(separator: " ") + " ").contains(" " + phrase + " ") }

        let second = words[1], rest = words.dropFirst()
        /// Tiene que empezar preguntando por lo anotado. «Tengo una reunión mañana, ¿qué me pongo?» cuenta algo y pregunta otra cosa.
        let opens: Bool
        switch words[0] {
        case "que", "cuales", "cuantos", "cuantas":
            opens = ["tengo", "tenemos", "hay", "eventos", "reuniones", "turnos", "citas", "compromisos", "recordatorios", "dice", "pendientes"].contains(second)
                || (second == "me" && (rest.contains("queda") || rest.contains("quedan"))) || (second == "cosas" && has("tengo"))
        case "tengo", "tenemos", "estoy", "hay":
            opens = !text.contains(",") && text.contains("?") && !rest.contains { RequestShape.questions.contains($0) && $0 != "que" } && !has("tengo que")
        case "me": opens = second == "queda" || second == "quedan"
        case "decime", "mostrame", "contame", "leeme", "pasame", "fijate":
            opens = has("agenda") || has("calendario") || has("que tengo") || has("si tengo") || words.contains(where: reminders.contains)
        case "como": opens = has("agenda") || has("calendario")
        default: opens = false
        }

        let dated = Set(when?.2 ?? [])
        /// Lo que queda sacando la fecha, lo anotable y las palabras de relleno. Si queda algo, la pregunta es sobre eso.
        let spare = words.indices.filter { !dated.contains($0) && !known.contains(words[$0]) && !nouns.contains(words[$0]) && !reminders.contains(words[$0]) }
        let wide = DateInterval(start: now, end: calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now)
        let year = DateInterval(start: calendar.startOfDay(for: now), end: calendar.date(byAdding: .month, value: 12, to: now) ?? now)
        if opens, words.contains(where: reminders.contains) {
            guard spare.isEmpty else { return nil }
            return AgendaQuery(want: .reminders, range: when?.0 ?? DateInterval(start: .distantPast, end: .distantFuture), label: when?.1 ?? "", name: [])
        }
        // «¿Cuándo es el turno?», «¿a qué hora tengo la reunión con Raúl?». «¿Cuándo es mejor sacar turno?» no pregunta por uno.
        if words[0] == "cuando" || has("que hora") || has("que dia"), let noun = words.firstIndex(where: nouns.contains) {
            let points = words.indices.dropLast().contains { ["es", "era", "seria", "tengo", "tenemos"].contains(words[$0]) && (articles.contains(words[$0 + 1]) || nouns.contains(words[$0 + 1])) }
            guard points, !has("tengo que"), text.split(separator: "?").dropFirst().allSatisfy({ RequestShape.words(String($0)).isEmpty }) else { return nil }
            let about = words.indices.filter { $0 >= noun && !dated.contains($0) && !["es", "era", "seria", "tengo", "tenemos", "que", "dia", "hora"].contains(words[$0]) }.map { words[$0] }
            var name = MemoryRecall.contentWords(about.joined(separator: " "))
            // «¿A qué hora es la reunión de mañana?»: alcanza con contar lo de mañana.
            if when != nil, name.allSatisfy(nouns.union(["mi"]).map(MemoryRecall.stem).contains) { name = [] }
            return AgendaQuery(want: .all, range: when?.0 ?? year, label: when?.1 ?? "", name: name)
        }
        let own = has("tengo") || has("tenemos") || has("mi") || has("mis")
        guard opens, own || has("hay") || has("estoy") || has("agenda") || has("calendario") || has("queda") || has("quedan") else { return nil }
        // «¿Qué tengo que comprar mañana?» es otra cosa; «¿qué tengo que hacer mañana?», no.
        if has("tengo que"), !has("tengo que hacer") || when == nil { return nil }
        if let noun = words.firstIndex(where: nouns.contains) {
            if spare.isEmpty { return AgendaQuery(want: .all, range: when?.0 ?? wide, label: when?.1 ?? "en los próximos siete días", name: []) }
            // «¿Tengo turno con el dentista?»: se busca por nombre. «¿Tengo derecho a cambiar el vuelo?» no pregunta por la agenda.
            guard own, !has("tengo que"), spare.allSatisfy({ $0 > noun }), noun + 1 < words.count, ["con", "de", "del", "en", "para", "al"].contains(words[noun + 1]) else { return nil }
            let name = MemoryRecall.contentWords(spare.map { words[$0] }.joined(separator: " "))
            return name.isEmpty ? nil : AgendaQuery(want: .all, range: when?.0 ?? year, label: when?.1 ?? "", name: name)
        }
        guard let when else { return nil }
        // Con fecha y sin sustantivo: solo las formas que hablan del día. «¿Qué tengo en la heladera hoy?» no entra.
        let shape = words.joined(separator: " ")
        let forms = ["que tengo", "tengo algo", "tengo alguna cosa", "tengo libre", "estoy libre", "que tenemos", "tengo que hacer", "que hay", "me queda"]
        guard forms.contains(where: shape.contains), spare.isEmpty else { return nil }
        return AgendaQuery(want: .all, range: when.0, label: when.1, name: [])
    }

    private static let articles: Set<String> = ["el", "la", "los", "las", "mi", "mis", "nuestro", "nuestra", "un", "una"]
    private static let known: Set<String> = articles.union(["que", "tengo", "algo", "alguna", "algun", "estoy", "cosa", "cosas", "libre", "hacer", "para", "en", "a", "de", "del", "por", "al", "tenemos", "hay",
        "decime", "mostrame", "contame", "leeme", "pasame", "fijate", "dia", "dias", "vos", "ya", "me", "si", "queda", "quedan", "tarde", "noche", "manana", "mediodia", "cuales", "cuantos", "cuantas", "como",
        "viene", "dice", "son", "es", "proximos", "proximas", "todos", "todas", "mas", "otra", "otro"])

    private static func range(_ words: [String], now: Date, calendar: Calendar, timeZone: TimeZone) -> (DateInterval, String, [Int])? {
        let today = calendar.startOfDay(for: now)
        func add(_ unit: Calendar.Component, _ n: Int, _ date: Date) -> Date { calendar.date(byAdding: unit, value: n, to: date) ?? date }
        func at(_ i: Int) -> String { words.indices.contains(i) ? words[i] : "" }
        func one(_ start: Date, _ name: String, _ used: [Int]) -> (DateInterval, String, [Int]) {
            let long = DateWords.long(start, timeZone: timeZone)
            return (DateInterval(start: max(start, start == today ? now : start), end: add(.day, 1, start)), name.isEmpty ? "el " + long : "\(name), \(long)", used)
        }
        if let found = DateWords.dayMonth(words), let date = found.date(near: now, future: true, calendar: calendar) { return one(date, "", found.used) }
        let week = calendar.dateInterval(of: .weekOfYear, for: now) ?? DateInterval(start: today, duration: 7 * 86_400)
        for (i, word) in words.enumerated() {
            switch word {
            case "manana":
                if at(i - 1) == "pasado" { return one(add(.day, 2, today), "pasado mañana", [i - 1, i]) }
                if at(i - 1) == "la" || at(i - 1) == "esta" { continue }
                return one(add(.day, 1, today), "mañana", [i])
            case "hoy": return one(today, "hoy", [i])
            case "tarde", "noche":
                guard at(i - 1) == "esta" else { continue }
                return one(today, "hoy", [i - 1, i])
            case "finde", "fin":
                if word == "fin", at(i + 1) != "de" || at(i + 2) != "semana" { continue }
                let saturday = add(.day, -2, week.end)
                return (DateInterval(start: max(now, saturday), end: week.end), "el fin de semana", word == "fin" ? [i, i + 1, i + 2] : [i])
            case "semana", "mes":
                let unit: Calendar.Component = word == "semana" ? .weekOfYear : .month
                guard let current = calendar.dateInterval(of: unit, for: now) else { continue }
                if at(i + 1) == "que", at(i + 2) == "viene" { return (DateInterval(start: current.end, end: add(unit, 1, current.end)), word == "semana" ? "la semana que viene" : "el mes que viene", [i, i + 1, i + 2]) }
                if at(i - 1).hasPrefix("proxim") { return (DateInterval(start: current.end, end: add(unit, 1, current.end)), word == "semana" ? "la semana que viene" : "el mes que viene", [i - 1, i]) }
                if at(i - 1) == "esta" || at(i - 1) == "este" { return (DateInterval(start: now, end: current.end), word == "semana" ? "lo que queda de la semana" : "lo que queda del mes", [i - 1, i]) }
            default: break
            }
            if let day = DateWords.weekdays.firstIndex(of: word) {
                let ahead = (day + 1 - calendar.component(.weekday, from: now) + 7) % 7
                return one(add(.day, ahead == 0 ? 7 : ahead, today), "", [i] + (["que", "proximo"].contains(at(i + 1)) ? [i + 1, i + 2] : []))
            }
        }
        return nil
    }

    // MARK: Contestar

    static let maxLines = 12

    /// Los títulos los pudo escribir otra persona: van en un renglón y cortos.
    private static func title(_ raw: String) -> String {
        let flat = raw.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.isEmpty ? "Sin título" : flat.count > 90 ? String(flat.prefix(89)) + "…" : flat
    }

    /// - Returns: `nil` si se buscaba algo por su nombre y no está: ahí puede que lo sepa la memoria.
    static func say(_ query: AgendaQuery, items all: [AgendaItem], now: Date, timeZone: TimeZone) -> String? {
        let items = all.sorted { ($0.start ?? .distantFuture, $0.title) < ($1.start ?? .distantFuture, $1.title) }
        func hour(_ d: Date) -> String { Agenda.hourMinute(d, timeZone: timeZone) }
        if !query.name.isEmpty {
            // «Turno» o «reunión» pueden no estar en el título: alcanza con lo que la distingue, si se dijo.
            let noun = Set(nouns.map(MemoryRecall.stem)), own = query.name.filter { !noun.contains($0) }
            let needed = own.isEmpty ? query.name : own
            let found = items.filter { item in
                let there = Set(RequestShape.words(item.title).map(MemoryRecall.stem))
                return needed.allSatisfy { word in there.contains(word) || (word.count >= 4 && there.contains { $0.hasPrefix(word) || ($0.count >= 4 && word.hasPrefix($0)) }) }
            }
            guard let first = found.first, let start = first.start else { return nil }
            var out = "«\(title(first.title))» es el \(DateWords.long(start, timeZone: timeZone))" + (first.allDay ? ", todo el día." : " a las \(hour(start)).")
            if found.count > 1, let next = found[1].start { out += " Después hay \(found.count == 2 ? "otro" : "\(found.count - 1) más"), el \(DateWords.long(next, timeZone: timeZone))." }
            return out
        }
        let place = query.label.isEmpty ? "" : " " + (query.label.first == "l" && query.label.hasPrefix("lo que") ? "en " : "") + query.label
        guard !items.isEmpty else { return query.want == .reminders ? "No tenés recordatorios pendientes\(place)." : "No tenés nada anotado\(place)." }
        let calendar = DateWords.calendar(timeZone)
        let oneDay = query.range.duration <= 26 * 3600
        let lines = items.prefix(maxLines).map { item -> String in
            guard let start = item.start else { return "- \(title(item.title))" }
            let day = oneDay ? "" : DateWords.long(start, timeZone: timeZone) + ", "
            var clock = item.allDay ? "todo el día" : hour(start)
            if !item.allDay, let end = item.end, end > start, calendar.isDate(end, inSameDayAs: start) { clock += " a " + hour(end) }
            return "- \(day)\(clock): \(title(item.title))" + (item.reminder && query.want == .all ? " (recordatorio)" : "")
        }
        let what = query.want == .reminders ? (items.count == 1 ? "un recordatorio pendiente" : "\(items.count) recordatorios pendientes") : (items.count == 1 ? "una cosa" : "\(items.count) cosas")
        var out = "Tenés \(what)\(place):\n" + lines.joined(separator: "\n")
        if items.count > maxLines { out += "\nY \(items.count - maxLines) más." }
        return out
    }
}
