import Foundation

/// Alarma, calendario y recordatorios. La app los ejecuta; el modelo solo confirma el recibo.
enum AgendaKind: Equatable {
    case alarm, reminder, event

    var noun: String {
        switch self {
        case .alarm: return "una alarma"
        case .reminder: return "un recordatorio"
        case .event: return "un evento en el calendario"
        }
    }
}

struct AgendaDraft: Equatable {
    var kind: AgendaKind
    var title: String
    /// Nil solo en un recordatorio sin hora.
    var when: Date?
    var ends: Date?
}

enum AgendaReading: Equatable {
    case none
    case incomplete(AgendaKind, String)
    case ready(AgendaDraft)
}

enum Agenda {
    static func parse(_ text: String, now: Date, timeZone: TimeZone) -> AgendaReading {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let folded = fold(raw)
        let words = tokens(folded)
        guard !words.isEmpty, words.count <= 40 else { return .none }
        guard let kind = kind(in: words) else { return .none }
        guard asks(words) else { return .none }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "es_AR")

        let when = moment(in: folded, now: now, calendar: calendar)
        let title = title(from: words, kind: kind)

        switch kind {
        case .alarm:
            guard let when else { return .incomplete(.alarm, "falta la hora") }
            return .ready(AgendaDraft(kind: .alarm, title: title.isEmpty ? "Alarma" : title, when: when, ends: nil))
        case .reminder:
            if title.isEmpty { return .incomplete(.reminder, "falta qué hay que recordar") }
            return .ready(AgendaDraft(kind: .reminder, title: title, when: when, ends: nil))
        case .event:
            guard let when else { return .incomplete(.event, "falta el día o la hora") }
            if title.isEmpty { return .incomplete(.event, "falta el nombre") }
            return .ready(AgendaDraft(kind: .event, title: title, when: when, ends: calendar.date(byAdding: .hour, value: 1, to: when)))
        }
    }

    static func receipt(done draft: AgendaDraft, timeZone: TimeZone, rings: Bool = false) -> String {
        let when = draft.when.map { whenLine($0, timeZone: timeZone) }
        let line: String
        switch draft.kind {
        case .alarm:
            if rings {
                line = "La app puso una alarma que suena aunque el iPhone esté en silencio, para el \(when ?? "momento pedido"): «\(draft.title)». No queda en la app Reloj."
            } else {
                line = "La app puso solo un aviso de VESPER (no suena si el iPhone está en silencio, y no es la del Reloj) para el \(when ?? "momento pedido"): «\(draft.title)»."
            }
        case .reminder:
            if let when {
                line = "La app guardó un recordatorio: «\(draft.title)», para el \(when)."
            } else {
                line = "La app guardó un recordatorio sin hora: «\(draft.title)»."
            }
        case .event:
            line = "La app creó un evento en el Calendario: «\(draft.title)», el \(when ?? "momento pedido"), una hora."
        }
        return "Pedido de agenda (lo resolvió la app, no vos): \(line) Confirmalo en una frase, con ese dato. No inventes otra hora ni digas que usaste otra app."
    }

    static func receipt(incomplete kind: AgendaKind, missing: String) -> String {
        "Pedido de agenda (lo resuelve la app, no vos): pidió \(kind.noun) pero \(missing). Preguntá solo eso. No digas que ya lo hiciste."
    }

    static func receipt(failed reason: String) -> String {
        "Pedido de agenda (lo resolvió la app, no vos): no pudo hacerlo. Motivo: \(reason). Decilo así, en una frase. No inventes que quedó hecho."
    }

    static func whenLine(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.timeZone = timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "EEEE d 'de' MMMM, HH:mm"
        return f.string(from: date).lowercased()
    }

    // MARK: Lectura

    private static let commands: Set<String> = [
        "poneme", "pone", "pon", "despertame", "desperta", "recordame", "recorda", "acordame",
        "agendame", "agenda", "anota", "anotame", "agrega", "crea", "programa", "quiero",
        "necesito", "podes", "haceme", "hace"
    ]

    private static func asks(_ words: [String]) -> Bool {
        let head = words.prefix(6)
        if head.contains(where: { commands.contains($0) }) { return true }
        if let first = words.first, ["alarma", "recordatorio", "calendario"].contains(first) { return true }
        return false
    }

    private static func kind(in words: [String]) -> AgendaKind? {
        for word in words {
            if word == "recordame" || word == "recordatorio" || word == "recorda" || word == "acordame" { return .reminder }
            if word == "alarma" || word == "despertame" || word == "desperta" { return .alarm }
            if word == "calendario" || word == "agendame" || word == "reunion" || word == "evento" { return .event }
        }
        return nil
    }

    private static func moment(in folded: String, now: Date, calendar: Calendar) -> Date? {
        if let relative = relative(in: folded, now: now) { return relative }
        guard let clock = clock(in: folded) else { return nil }
        let day = dayStart(in: folded, now: now, calendar: calendar)
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = clock.hour
        parts.minute = clock.minute
        guard let candidate = calendar.date(from: parts) else { return nil }
        if folded.contains("hoy") || folded.contains("manana") || weekday(in: folded) != nil { return candidate }
        if candidate > now { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
    }

    private static func relative(in folded: String, now: Date) -> Date? {
        if folded.contains("en media hora") { return now.addingTimeInterval(30 * 60) }
        if folded.contains("en una hora") { return now.addingTimeInterval(60 * 60) }
        if let m = firstMatch(#"en (\d+) minutos?"#, in: folded), let n = Int(m) {
            return now.addingTimeInterval(TimeInterval(n * 60))
        }
        if let h = firstMatch(#"en (\d+) horas?"#, in: folded), let n = Int(h) {
            return now.addingTimeInterval(TimeInterval(n * 3600))
        }
        return nil
    }

    private static func clock(in folded: String) -> (hour: Int, minute: Int)? {
        guard let match = folded.range(of: #"a las (\d{1,2})(?:[:.](\d{2}))?(?: de la (manana|tarde|noche))?"#, options: .regularExpression) else { return nil }
        let piece = String(folded[match])
        guard let hourRaw = firstMatch(#"(\d{1,2})"#, in: piece), var hour = Int(hourRaw), hour <= 23 else { return nil }
        let minute = Int(firstMatch(#"[:.](\d{2})"#, in: piece) ?? "") ?? 0
        if minute > 59 { return nil }
        if piece.contains("tarde"), hour < 12 { hour += 12 }
        if piece.contains("noche"), hour < 12 { hour = hour == 12 ? 0 : hour + 12 }
        if piece.contains("manana"), hour == 12 { hour = 0 }
        if hour > 23 { return nil }
        return (hour, minute)
    }

    private static func dayStart(in folded: String, now: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: now)
        if folded.contains("pasado manana") { return calendar.date(byAdding: .day, value: 2, to: start) ?? start }
        if folded.contains("manana") { return calendar.date(byAdding: .day, value: 1, to: start) ?? start }
        if let weekday = weekday(in: folded) {
            let today = calendar.component(.weekday, from: now)
            var delta = weekday - today
            if delta < 0 { delta += 7 }
            if delta == 0, let clock = clock(in: folded) {
                var parts = calendar.dateComponents([.year, .month, .day], from: now)
                parts.hour = clock.hour
                parts.minute = clock.minute
                if let candidate = calendar.date(from: parts), candidate <= now { delta = 7 }
            }
            return calendar.date(byAdding: .day, value: delta, to: start) ?? start
        }
        return start
    }

    private static func weekday(in folded: String) -> Int? {
        let names = ["domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado"]
        for (index, name) in names.enumerated() where folded.contains(name) {
            return index + 1
        }
        return nil
    }

    private static let drop: Set<String> = commands.union([
        "alarma", "recordatorio", "calendario", "reunion", "evento", "a", "las", "en", "minutos", "minuto",
        "hora", "horas", "una", "un", "de", "la", "el", "los", "manana", "hoy", "pasado", "lunes", "martes",
        "miercoles", "jueves", "viernes", "sabado", "domingo", "tarde", "noche", "media", "para", "que",
        "me", "mi", "por", "favor", "vesper"
    ])

    private static func title(from words: [String], kind: AgendaKind) -> String {
        var kept: [String] = []
        var skippingTime = false
        for word in words {
            if word == "a" || word == "en" { skippingTime = true }
            if skippingTime {
                if drop.contains(word) || Int(word) != nil { continue }
                skippingTime = false
            }
            if drop.contains(word) || (Int(word) != nil && word.count <= 2) { continue }
            kept.append(word)
        }
        let joined = kept.joined(separator: " ")
        if !joined.isEmpty { return joined }
        if kind == .alarm { return "Alarma" }
        if kind == .event, words.contains("reunion") { return "Reunión" }
        return ""
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let hit = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[hit])
    }

    private static func tokens(_ folded: String) -> [String] {
        folded.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }
}
