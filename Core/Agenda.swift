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
    /// Hora en la que está ahora, si hay que mover un evento.
    var shiftFrom: Date?
    /// El día lo dijo la persona (hoy, mañana, un día). Si no, el evento se mueve dentro de su mismo día.
    var pinDay: Bool
    /// Toca uno que ya existe (mover una reunión, o ponerle alerta a un recordatorio).
    var editing: Bool
    /// Aviso a la hora. No es lo mismo que urgente.
    var alert: Bool
    /// Prioridad alta. Sin hora, no se convierte en alarma.
    var urgent: Bool

    init(kind: AgendaKind, title: String, when: Date?, ends: Date?, shiftFrom: Date? = nil, pinDay: Bool = false, editing: Bool = false, alert: Bool = false, urgent: Bool = false) {
        self.kind = kind
        self.title = title
        self.when = when
        self.ends = ends
        self.shiftFrom = shiftFrom
        self.pinDay = pinDay
        self.editing = editing
        self.alert = alert
        self.urgent = urgent
    }
}

/// Mover un evento conserva la duración: 15:00–16:00 pasado a las 16:00 queda 16:00–17:00.
enum AgendaEdit {
    static func shifted(start: Date, end: Date, to newStart: Date) -> (start: Date, end: Date) {
        let duration = max(0, end.timeIntervalSince(start))
        return (newStart, newStart.addingTimeInterval(duration))
    }
}

enum AgendaReading: Equatable {
    case none
    case incomplete(AgendaKind, String)
    case ready(AgendaDraft)
}

enum Agenda {
    static func parse(_ text: String, now: Date, timeZone: TimeZone) -> AgendaReading {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = straightened(typed)
        let folded = fold(raw)
        let words = tokens(folded)
        guard !words.isEmpty, words.count <= 60 else { return .none }
        guard let kind = kind(in: words, folded: folded) else { return .none }
        guard asks(words) else { return .none }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "es_AR")

        let when = moment(in: folded, now: now, calendar: calendar)
        let title = title(from: words, kind: kind, raw: raw)
        let namedDay = folded.contains("hoy") || folded.contains("manana") || weekday(in: folded) != nil
        let editing = isShift(words) || touchesExisting(words)
        let urgent = words.contains { ["urgente", "urgencia", "prioritario", "prioridad"].contains($0) }
        let alert = wantsAlert(folded, words: words, kind: kind, hasWhen: when != nil)

        switch kind {
        case .alarm:
            guard let when else { return .incomplete(.alarm, "falta la hora") }
            return .ready(AgendaDraft(kind: .alarm, title: title.isEmpty ? "Alarma" : title, when: when, ends: nil))
        case .reminder:
            if alert, when == nil { return .incomplete(.reminder, "falta a qué hora avisar") }
            if title.isEmpty { return .incomplete(.reminder, "falta qué hay que recordar") }
            return .ready(AgendaDraft(kind: .reminder, title: title, when: when, ends: nil, editing: editing, alert: alert, urgent: urgent))
        case .event:
            if editing {
                let times = clocks(in: folded)
                if times.isEmpty { return .incomplete(.event, "falta a qué hora pasarla") }
                let destination = date(at: times.last!, in: folded, now: now, calendar: calendar)
                let origin = times.count >= 2 ? date(at: times[0], in: folded, now: now, calendar: calendar) : nil
                guard let destination else { return .incomplete(.event, "falta a qué hora pasarla") }
                let name = title.isEmpty ? "Reunión" : title
                return .ready(AgendaDraft(kind: .event, title: name, when: destination, ends: nil, shiftFrom: origin, pinDay: namedDay, editing: true))
            }
            let times = clocks(in: folded)
            let when = times.first.flatMap { date(at: $0, in: folded, now: now, calendar: calendar) } ?? moment(in: folded, now: now, calendar: calendar)
            guard let when else { return .incomplete(.event, "falta el día o la hora") }
            if title.isEmpty { return .incomplete(.event, "falta el nombre") }
            let end = rangeEnd(in: folded, start: when, now: now, calendar: calendar) ?? calendar.date(byAdding: .hour, value: 1, to: when)
            return .ready(AgendaDraft(kind: .event, title: title, when: when, ends: end))
        }
    }

    static func receipt(done draft: AgendaDraft, timeZone: TimeZone, rings: Bool = false, updated: Bool = false) -> String {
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
            var text = updated ? "La app actualizó el recordatorio" : "La app guardó un recordatorio"
            text += ": «\(draft.title)»"
            if draft.urgent { text += ", marcado urgente" }
            if draft.alert, let when {
                text += ", con una alerta el \(when)."
            } else {
                text += ", sin alerta."
                if draft.urgent { text += " No le puse alarma porque no dijiste a qué hora avisar." }
            }
            line = text
        case .event:
            if draft.editing {
                line = "La app movió «\(draft.title)» a \(when ?? "la hora pedida") y conservó la duración. No lo dejó empezando a la hora vieja."
            } else {
                let end = draft.ends.map { whenLine($0, timeZone: timeZone) }
                line = "La app creó un evento en el Calendario: «\(draft.title)», de \(when ?? "el momento pedido") a \(end ?? "una hora después")."
            }
        }
        return "Pedido de agenda (ya quedó hecho): \(line) Respondé una sola frase que empiece con «Quedó», con ese nombre y esa hora. No digas «no puedo» ni «la app se encarga»."
    }

    /// Lo que se muestra y se lee. No pasa por el modelo: el modelo contradecía el resultado.
    static func say(done draft: AgendaDraft, timeZone: TimeZone, rings: Bool = false) -> String {
        switch draft.kind {
        case .alarm:
            let when = draft.when.map { whenLine($0, timeZone: timeZone) } ?? "la hora pedida"
            if rings { return "Listo, alarma para el \(when). Suena aunque esté en silencio." }
            return "Listo, aviso para el \(when). No suena si el iPhone está en silencio."
        case .reminder:
            var line = "Listo, recordatorio «\(draft.title)»"
            if draft.urgent { line += ", urgente" }
            if draft.alert, let when = draft.when {
                line += ", con alerta el \(whenLine(when, timeZone: timeZone))."
            } else {
                line += ", sin alerta."
                if draft.urgent { line += " No tiene alarma porque no dijiste la hora." }
            }
            return line
        case .event:
            let start = draft.when
            let end = draft.ends
            if let start, let end {
                return "Listo, «\(draft.title)» el \(span(start, end, timeZone: timeZone))."
            }
            return "Listo, «\(draft.title)»."
        }
    }

    static func sayMoved(title: String, start: Date, end: Date, timeZone: TimeZone) -> String {
        "Listo, «\(title)» pasó al \(whenLine(start, timeZone: timeZone)) y termina a las \(hourMinute(end, timeZone: timeZone))."
    }

    static func say(incomplete missing: String) -> String {
        let sentence = missing.prefix(1).uppercased() + missing.dropFirst()
        return "Todavía no. \(sentence)."
    }

    static func say(failed reason: String) -> String {
        "No quedó. \(reason)."
    }

    private static func span(_ start: Date, _ end: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = whenLine(start, timeZone: timeZone)
        if calendar.isDate(start, inSameDayAs: end) {
            let startClock = hourMinute(start, timeZone: timeZone)
            let endClock = hourMinute(end, timeZone: timeZone)
            let date = day.replacingOccurrences(of: ", \(startClock)", with: "")
            return "\(date), de \(startClock) a \(endClock)"
        }
        return "\(day) a \(whenLine(end, timeZone: timeZone))"
    }

    static func receiptMoved(title: String, start: Date, end: Date, timeZone: TimeZone) -> String {
        let line = "La app movió «\(title)» a \(whenLine(start, timeZone: timeZone)) y termina a las \(hourMinute(end, timeZone: timeZone)). La duración quedó igual."
        return "Pedido de agenda (ya quedó hecho): \(line) Respondé una sola frase que empiece con «Quedó», con ese nombre y esa hora. No digas «no puedo» ni «la app se encarga»."
    }

    static func receipt(incomplete kind: AgendaKind, missing: String) -> String {
        "Pedido de agenda (todavía no está hecho): pidió \(kind.noun) pero \(missing). Preguntá solo eso. No digas que ya quedó."
    }

    static func receipt(failed reason: String) -> String {
        "Pedido de agenda (no quedó hecho): Motivo: \(reason). Decilo en una frase. No inventes que quedó."
    }

    static func whenLine(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.timeZone = timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "EEEE d 'de' MMMM, HH:mm"
        return f.string(from: date).lowercased()
    }

    static func hourMinute(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    // MARK: Lectura

    private static let commands: Set<String> = [
        "poneme", "pone", "pon", "despertame", "desperta", "recordame", "recorda", "acordame",
        "agendame", "agenda", "anota", "anotame", "agrega", "crea", "programa", "quiero",
        "necesito", "podes", "haceme", "hace", "programame", "creame", "agregame"
    ]

    /// Órdenes que no se confunden con otra cosa: «poneme», «recordame».
    private static let clear: Set<String> = ["poneme", "despertame", "recordame", "acordame", "agendame", "anotame", "haceme", "programame", "creame", "agregame"]
    /// Sin tilde pueden ser un relato («mi jefe pone reuniones»): valen solo al principio o después de decir cuándo.
    private static let bare: Set<String> = ["pone", "pon", "desperta", "recorda", "agenda", "anota", "agrega", "crea", "programa"]
    private static let moments: Set<String> = ["hoy", "manana", "tarde", "noche", "mediodia", "medianoche", "media", "cuarto", "horas",
                                               "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"]

    private static func asks(_ words: [String]) -> Bool {
        let lead = RequestShape.lead(words)
        guard let first = lead.first, !RequestShape.asksSomething(lead) else { return false }
        let head = Array(lead.prefix(8))
        for (index, word) in head.enumerated() {
            let previous = index > 0 ? head[index - 1] : nil
            if clear.contains(word), previous != "no", previous != "ni" { return true }
            if bare.contains(word) {
                if index == 0 { return true }
                if let previous, moments.contains(previous) || Int(previous) != nil || hourValue(previous) != nil { return true }
            }
        }
        let nouns: Set<String> = ["alarma", "recordatorio", "evento", "turno", "reunion"]
        // «Hacé un recordatorio», «quiero una alarma». «Hace una semana tuve una reunión» no.
        if first == "hace", lead.count > 2, ["un", "una"].contains(lead[1]), nouns.contains(lead[2]) { return true }
        if RequestShape.softeners.contains(first), lead.count > 2, ["un", "una"].contains(lead[1]), ["alarma", "recordatorio"].contains(lead[2]) { return true }
        if isShift(words) || touchesExisting(words) { return true }
        if ["alarma", "recordatorio"].contains(first) { return true }
        return false
    }

    /// «¿Podés ponerme una alarma…?» es «poneme una alarma…»: se lee igual, sin que el verbo quede en el nombre.
    private static func straightened(_ raw: String) -> String {
        let pieces = RequestShape.pieces(raw)
        let words = pieces.map(\.folded)
        var index = RequestShape.leadIndex(words)
        guard index < words.count, RequestShape.softeners.contains(words[index]) else { return raw }
        index += 1
        while index < words.count, ["que", "me", "te"].contains(words[index]) { index += 1 }
        guard index + 1 < words.count else { return raw }
        let orders: [String: String] = [
            "poner": "poneme", "ponerme": "poneme", "pongas": "poneme", "crear": "creame", "crearme": "creame", "crees": "creame",
            "hacer": "haceme", "hacerme": "haceme", "hagas": "haceme", "programar": "programame", "programes": "programame",
            "agendar": "agendame", "agendarme": "agendame", "agendes": "agendame", "anotar": "anotame", "anotarme": "anotame", "anotes": "anotame",
            "recordar": "recordame", "recordarme": "recordame", "recuerdes": "recordame", "acordar": "acordame", "acordarme": "acordame",
            "despertar": "despertame", "despertarme": "despertame", "despiertes": "despertame",
            "mover": "mueve", "moverme": "mueve", "muevas": "mueve", "pasar": "pasa", "pasarme": "pasa", "pases": "pasa",
            "cambiar": "cambia", "cambiarme": "cambia", "cambies": "cambia", "reprogramar": "reprograma", "reprogrames": "reprograma"
        ]
        guard let order = orders[words[index]] else { return raw }
        return order + " " + String(raw[pieces[index + 1].range.lowerBound...])
    }

    private static func kind(in words: [String], folded: String) -> AgendaKind? {
        let reminder = words.contains { ["recordame", "recordatorio", "recorda", "acordame"].contains($0) }
        let alarm = words.contains { ["alarma", "despertame", "desperta"].contains($0) }
        let event = words.contains { ["calendario", "agendame", "reunion", "evento", "turno"].contains($0) }
        if reminder { return .reminder }
        if alarm { return .alarm }
        if event { return .event }
        if movesByName(words, folded: folded) { return .event }
        return nil
    }

    /// «Cambia el horario de Ir de compras para las 12» no dice «turno» ni «reunión».
    /// Igual es un evento, si el pedido empieza por el verbo y nombra un horario.
    private static func movesByName(_ words: [String], folded: String) -> Bool {
        guard isShift(words) else { return false }
        if words.contains(where: { ["horario", "hora", "reunion", "turno", "evento", "calendario"].contains($0) }) { return true }
        return clock(in: folded) != nil || namedClock(in: folded) != nil
    }

    private static let shiftWords: Set<String> = [
        "pasa", "pasala", "pasalo", "pasame", "cambia", "cambiala", "cambialo", "cambiame",
        "mueve", "movela", "movelo", "moveme", "corre", "correla", "correlo", "reprograma", "adelanta", "atrasa"
    ]

    private static func isShift(_ words: [String]) -> Bool {
        // Al principio y como orden. «¿Qué pasa con la reunión de las 8?» no mueve nada.
        let lead = RequestShape.lead(words)
        guard let first = lead.first, shiftWords.contains(first), !RequestShape.tellsThePast(words) else { return false }
        guard lead.count > 1, lead[1] != "que" else { return false }
        // «Corre el rumor», «pasa el tiempo», «cambia el humor»: el verbo cuenta algo, no pide nada.
        return !lead.dropFirst().prefix(2).contains { ["rumor", "rumores", "riesgo", "peligro", "tiempo", "viento", "vida", "humor", "clima", "gente"].contains($0) }
    }

    private static func touchesExisting(_ words: [String]) -> Bool {
        RequestShape.lead(words).prefix(3).contains { ["agregale", "sumale", "marcalo", "marcala", "pasale"].contains($0) }
    }

    private static func wantsAlert(_ folded: String, words: [String], kind: AgendaKind, hasWhen: Bool) -> Bool {
        guard kind == .reminder else { return false }
        if folded.contains("sin alarma") || folded.contains("sin aviso") || folded.contains("sin alerta") { return false }
        let asked = words.contains { ["alarma", "aviso", "avisame", "avisa", "notificacion", "notificame", "alerta", "alertame"].contains($0) }
        if asked { return true }
        return hasWhen
    }

    private static func moment(in folded: String, now: Date, calendar: Calendar) -> Date? {
        if let relative = relative(in: folded, now: now) { return relative }
        guard let clock = clock(in: folded) ?? namedClock(in: folded) else { return nil }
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
        clocks(in: folded).first
    }

    private static func clocks(in folded: String) -> [(hour: Int, minute: Int)] {
        let names = hourNames.joined(separator: "|")
        let pattern = "las (\\d{1,2}|\(names))(?:[:.](\\d{2}))?(?: y (media|cuarto))?(?: de la (manana|tarde|noche))?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(folded.startIndex..., in: folded)
        var found: [(Int, Int)] = []
        regex.enumerateMatches(in: folded, range: range) { match, _, _ in
            guard let match else { return }
            func group(_ index: Int) -> String? {
                let hit = match.range(at: index)
                guard hit.location != NSNotFound, let span = Range(hit, in: folded) else { return nil }
                return String(folded[span])
            }
            guard let raw = group(1), var hour = hourValue(raw) else { return }
            var minute = Int(group(2) ?? "") ?? 0
            switch group(3) {
            case "media": minute = 30
            case "cuarto": minute = 15
            default: break
            }
            guard minute <= 59 else { return }
            switch group(4) {
            case "tarde" where hour < 12: hour += 12
            case "noche" where hour < 12: hour = hour == 12 ? 0 : hour + 12
            case "manana" where hour == 12: hour = 0
            default: break
            }
            if hour <= 23 { found.append((hour, minute)) }
        }
        if found.isEmpty, let named = namedClock(in: folded) { found.append(named) }
        return found
    }

    private static let hourNames = ["diecinueve", "dieciocho", "diecisiete", "dieciseis", "veintiuna", "veintiuno", "veintidos", "veintitres", "catorce", "quince", "trece", "doce", "once", "diez", "nueve", "ocho", "siete", "veinte", "cinco", "cuatro", "tres", "seis", "dos", "una"]

    private static func hourValue(_ raw: String) -> Int? {
        if let number = Int(raw), number <= 23 { return number }
        let names = ["una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciseis": 16, "diecisiete": 17, "dieciocho": 18, "diecinueve": 19, "veinte": 20, "veintiuno": 21, "veintiuna": 21, "veintidos": 22, "veintitres": 23]
        return names[raw]
    }

    private static func namedClock(in folded: String) -> (hour: Int, minute: Int)? {
        if folded.contains("medianoche") { return (0, 0) }
        if folded.contains("mediodia") { return (12, 0) }
        return nil
    }

    private static func date(at clock: (hour: Int, minute: Int), in folded: String, now: Date, calendar: Calendar) -> Date? {
        let day = dayStart(in: folded, now: now, calendar: calendar)
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = clock.hour
        parts.minute = clock.minute
        return calendar.date(from: parts)
    }

    /// «de las 15 a las 16» al crear: la segunda hora es el fin, no un desplazamiento.
    private static func rangeEnd(in folded: String, start: Date, now: Date, calendar: Calendar) -> Date? {
        let times = clocks(in: folded)
        guard times.count >= 2, let end = date(at: times[1], in: folded, now: now, calendar: calendar) else { return nil }
        if end > start { return end }
        return calendar.date(byAdding: .day, value: 1, to: end)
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

    private static let drop: Set<String> = commands.union(shiftWords).union([
        "agregale", "sumale", "marcalo", "marcala", "pasale",
        "alarma", "recordatorio", "calendario", "reunion", "evento", "turno", "las", "minutos", "minuto",
        "hora", "horas", "manana", "hoy", "pasado", "lunes", "martes",
        "miercoles", "jueves", "viernes", "sabado", "domingo", "tarde", "noche", "media", "que",
        "me", "mi", "por", "favor", "vesper", "urgente", "urgencia", "prioritario", "prioridad",
        "aviso", "avisame", "avisa", "alerta", "alertame", "notificacion", "notificame", "sin",
        "diga", "decir", "nombre", "titulo", "titulado", "titulada", "llamado", "llamada", "llame", "llama",
        "caracter", "mediodia", "medianoche", "horario", "vos", "se", "es"
    ])

    /// El nombre es lo que va entre comillas, lo que sigue a «que diga» o «que se llame»,
    /// o lo que queda dicho. Por voz no hay comillas: «ir de compras» se guarda así, con el «de».
    private static func title(from words: [String], kind: AgendaKind, raw: String) -> String {
        if let exact = quoted(in: raw) { return exact }
        if let introduced = introduced(in: raw) { return introduced }
        let pieces = spokenPieces(raw)
        let kindWords: Set<String> = ["reunion", "evento", "turno", "alarma", "recordatorio"]
        let bridges: Set<String> = ["de", "del", "el", "la", "los", "las", "un", "una", "con", "y", "a", "al", "en", "para"]
        func timeNumber(at index: Int) -> Bool {
            let word = pieces[index].folded
            let isHour = hourValue(word) != nil || (Int(word) != nil && word.count <= 2)
            return isHour && index > 0 && pieces[index - 1].folded == "las"
        }
        let hasMatter = pieces.indices.contains { index in
            let word = pieces[index].folded
            if kindWords.contains(word) || drop.contains(word) || bridges.contains(word) || timeNumber(at: index) { return false }
            return true
        }
        var keep = Array(repeating: false, count: pieces.count)
        for index in pieces.indices {
            let word = pieces[index].folded
            let next = index + 1 < pieces.count ? pieces[index + 1].folded : nil
            if isTimeGlue(word, next: next) || drop.contains(word) || timeNumber(at: index) { continue }
            if kindWords.contains(word), !hasMatter { continue }
            keep[index] = true
        }
        while let first = keep.firstIndex(of: true), bridges.contains(pieces[first].folded) { keep[first] = false }
        while let last = keep.lastIndex(of: true), bridges.contains(pieces[last].folded) { keep[last] = false }
        let joined = pieces.enumerated().filter { keep[$0.offset] }.map(\.element.text).joined(separator: " ")
        if !joined.isEmpty { return joined }
        if kind == .alarm { return "Alarma" }
        if kind == .event, words.contains("reunion") { return "Reunión" }
        if kind == .event, words.contains("turno") { return "Turno" }
        return ""
    }

    private static func spokenPieces(_ raw: String) -> [(text: String, folded: String)] {
        var pieces: [(String, String)] = []
        var index = raw.startIndex
        while index < raw.endIndex {
            if raw[index].isLetter || raw[index].isNumber {
                let start = index
                while index < raw.endIndex, raw[index].isLetter || raw[index].isNumber {
                    index = raw.index(after: index)
                }
                let text = String(raw[start..<index])
                pieces.append((text, fold(text)))
            } else {
                index = raw.index(after: index)
            }
        }
        return pieces
    }

    private static func isTimeGlue(_ word: String, next: String?) -> Bool {
        guard let next, ["a", "en", "para", "de", "por", "al"].contains(word) else { return false }
        if next == "las" { return true }
        if ["manana", "hoy", "mediodia", "medianoche", "media", "cuarto"].contains(next) { return true }
        if ["lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"].contains(next) { return true }
        if hourValue(next) != nil { return true }
        if let number = Int(next), number <= 23, next.count <= 2 { return true }
        return false
    }

    private static func quoted(in raw: String) -> String? {
        let patterns = [
            "«([^»]{1,80})»",
            "\"([^\"]{1,80})\"",
            "“([^”]{1,80})”",
            "‘([^’]{1,80})’"
        ]
        for pattern in patterns {
            guard let hit = firstMatch(pattern, in: raw) else { continue }
            let title = hit.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
        }
        return nil
    }

    private static func introduced(in raw: String) -> String? {
        let folded = fold(raw)
        guard folded.count == raw.count else { return nil }
        let markers = ["que se llame", "se llama", "que diga", "el titulo es", "el nombre es", "con el nombre de", "con el titulo de", "con el nombre", "con el titulo", "con nombre", "con titulo", "titulado", "titulada", "llamado", "llamada"]
        guard let marker = markers.first(where: { folded.contains($0) }), let range = folded.range(of: marker) else { return nil }
        let offset = folded.distance(from: folded.startIndex, to: range.upperBound)
        guard let start = raw.index(raw.startIndex, offsetBy: offset, limitedBy: raw.endIndex) else { return nil }
        var rest = raw[start...].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let restFold = fold(rest)
        if restFold.count == rest.count, let cut = restFold.range(of: " a las ") ?? restFold.range(of: " al mediodia") ?? restFold.range(of: " a la medianoche") {
            let end = rest.index(rest.startIndex, offsetBy: restFold.distance(from: restFold.startIndex, to: cut.lowerBound))
            rest = rest[..<end].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        }
        guard !rest.isEmpty, rest.count <= 80 else { return nil }
        return rest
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
