import Foundation

/// Una fuente de una búsqueda, para el desglose. No entra al texto que se lee.
struct SearchSource: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var title: String
    var url: String
    /// Si no es nil, la fuente no se toma como dato: está vieja o no coincide.
    var warning: String?
}

/// Lo que la app le pasa a Gemma, y la frase de respaldo si el modelo no escribe.
struct SearchBrief: Equatable {
    var sources: [SearchSource]
    var instruction: String
    var spoken: String
}

enum SearchBriefBuilder {
    static func make(query: String, via: String, hits: [SearchHit], now: Date, timeZone: TimeZone, name: String) -> SearchBrief {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = day(of: now, calendar: calendar)
        let prepared: [(SearchHit, Day?, Day?)] = hits.prefix(5).map { hit in
            let prose = days(in: hit.title + " " + hit.line, fallbackYear: today.year)
            let vote = pick(prose, today: today)
            let published = publication(hit.url)
            return (hit, vote, published)
        }
        let votes = prepared.compactMap { $0.1 }
        let majority = mode(votes, today: today)
        let sources: [SearchSource] = prepared.map { hit, vote, published in
            SearchSource(id: UUID().uuidString, title: hit.title, url: hit.url, warning: warning(vote: vote, published: published, majority: majority, today: today, timeZone: timeZone, now: now))
        }
        let vigentes = zip(prepared, sources).filter { $0.1.warning == nil }
        let aside = zip(prepared, sources).filter { $0.1.warning != nil }
        let instruction = prompt(query: query, via: via, today: today, name: name, vigentes: vigentes.map { $0.0 }, aside: aside.map { ($0.0, $0.1.warning ?? "") })
        let spoken = sentence(name: name, majority: majority, vigentes: vigentes.map { $0.0.0 }, aside: aside.count, timeZone: timeZone)
        return SearchBrief(sources: sources, instruction: instruction, spoken: spoken)
    }

    private struct Day: Hashable { var year: Int; var month: Int; var day: Int }

    private static func day(of date: Date, calendar: Calendar) -> Day {
        Day(year: calendar.component(.year, from: date), month: calendar.component(.month, from: date), day: calendar.component(.day, from: date))
    }

    private static func order(_ day: Day) -> Int { day.year * 400 + day.month * 32 + day.day }

    private static let months = ["enero": 1, "febrero": 2, "marzo": 3, "abril": 4, "mayo": 5, "junio": 6,
                                 "julio": 7, "agosto": 8, "septiembre": 9, "setiembre": 9, "octubre": 10, "noviembre": 11, "diciembre": 12]
    private static let monthName = ["", "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
    private static let weekName = ["", "domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]

    private static func days(in text: String, fallbackYear: Int) -> [Day] {
        let folded = SecretGuard.fold(text)
        let pattern = #"(\d{1,2}) de (enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre)(?: de (\d{4}))?"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = folded as NSString
        return re.matches(in: folded, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let d = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let month = months[ns.substring(with: match.range(at: 2))] ?? 0
            let year = match.range(at: 3).location == NSNotFound ? fallbackYear : (Int(ns.substring(with: match.range(at: 3))) ?? fallbackYear)
            guard (1...31).contains(d), (1...12).contains(month) else { return nil }
            return Day(year: year, month: month, day: d)
        }
    }

    private static func publication(_ url: String) -> Day? {
        let patterns = [#"/(\d{4})/(\d{2})/(\d{2})/"#, #"-(\d{4})(\d{2})(\d{2})-"#]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let match = re.firstMatch(in: url, range: NSRange(location: 0, length: (url as NSString).length)) else { continue }
            let ns = url as NSString
            let year = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let month = Int(ns.substring(with: match.range(at: 2))) ?? 0
            let day = Int(ns.substring(with: match.range(at: 3))) ?? 0
            guard (2000...2100).contains(year), (1...12).contains(month), (1...31).contains(day) else { continue }
            return Day(year: year, month: month, day: day)
        }
        return nil
    }

    /// La fecha del hecho: si hay una de hoy o futura, esa. Si no, la más reciente.
    private static func pick(_ days: [Day], today: Day) -> Day? {
        let upcoming = days.filter { order($0) >= order(today) }
        return (upcoming.isEmpty ? days : upcoming).max { order($0) < order($1) }
    }

    private static func mode(_ days: [Day], today: Day) -> Day? {
        var counts: [Day: Int] = [:]
        for day in days { counts[day, default: 0] += 1 }
        return counts.max { a, b in
            if a.value != b.value { return a.value < b.value }
            return abs(order(a.key) - order(today)) > abs(order(b.key) - order(today))
        }?.key
    }

    private static func warning(vote: Day?, published: Day?, majority: Day?, today: Day, timeZone: TimeZone, now: Date) -> String? {
        var notes: [String] = []
        if let vote, let majority, vote != majority {
            notes.append("Dice el \(phrase(vote)). Otras fuentes dicen el \(phrase(majority)).")
        } else if let vote, order(vote) < order(today) {
            notes.append("La fecha que menciona, el \(phrase(vote)), ya pasó.")
        }
        if let published, let publishedDate = date(published, timeZone: timeZone), now.timeIntervalSince(publishedDate) > 21 * 24 * 3600 {
            notes.append("La nota es vieja (\(phrase(published))).")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    private static func date(_ day: Day, timeZone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
    }

    private static func phrase(_ day: Day) -> String { "\(day.day) de \(monthName[day.month])" }

    private static func weekday(_ day: Day, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else { return phrase(day) }
        let index = calendar.component(.weekday, from: date)
        return "\(weekName[index]) \(phrase(day))"
    }

    private static func prompt(query: String, via: String, today: Day, name: String, vigentes: [(SearchHit, Day?, Day?)], aside: [((SearchHit, Day?, Day?), String)]) -> String {
        var lines = [
            "La app ya buscó en internet. Contestá la pregunta en dos o tres oraciones, en español rioplatense, como si lo estuvieras diciendo.",
            "No enumeres resultados. No copies títulos ni recortes. No escribas enlaces, URLs ni «http». No digas «Listo» ni «Busqué».",
            "No inventes horarios, rivales, lugares ni números que no estén en las fuentes vigentes.",
            "Si las vigentes coinciden, decilo como dato. Si no coinciden o falta el dato, decí que no está confirmado.",
            "Las fuentes marcadas «no usar» no son dato. Si hace falta, podés decir que hay una nota vieja que dice otra cosa, sin citarla.",
            name == "Vos" ? "No inventes un nombre." : "Si queda natural, podés decirle \(name) una vez, al principio.",
            "",
            "Hoy es el \(phrase(today)).",
            "Pregunta: \(query)",
            "Se buscó con \(via).",
            "",
            "Fuentes vigentes:"
        ]
        if vigentes.isEmpty { lines.append("- Ninguna cierra en un dato solo.") }
        for item in vigentes {
            lines.append("- \(item.0.title): \(String(item.0.line.prefix(180)))")
        }
        if !aside.isEmpty {
            lines.append("")
            lines.append("No usar:")
            for (item, note) in aside {
                lines.append("- \(item.0.title). \(note) Recorte: \(String(item.0.line.prefix(140)))")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func sentence(name: String, majority: Day?, vigentes: [SearchHit], aside: Int, timeZone: TimeZone) -> String {
        var parts: [String] = []
        let who = name == "Vos" ? "" : "\(name), "
        if let majority {
            parts.append("\(who)por las notas de ahora, sería el \(weekday(majority, timeZone: timeZone)).")
        } else {
            parts.append("\(who)hay notas, pero no cierran en una fecha sola.")
        }
        let blob = SecretGuard.fold(vigentes.map { $0.title + " " + $0.line }.joined(separator: " "))
        if blob.contains("horario a confirmar") || blob.contains("horario no") || blob.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) == nil {
            parts.append("El horario no está confirmado.")
        }
        if aside == 1 { parts.append("Hay una fuente que no coincide; quedó aparte, con aviso.") }
        else if aside > 1 { parts.append("Hay fuentes que no coinciden; quedaron aparte, con aviso.") }
        return parts.joined(separator: " ")
    }
}

enum SearchSpeak {
    /// Saca enlaces y un listado numerado. Si queda vacío, se usa la frase de respaldo.
    static func plain(_ text: String) -> String {
        let kept = text.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("http://") || trimmed.contains("https://") { return false }
            return true
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let numbered = kept.components(separatedBy: "\n").filter {
            $0.trimmingCharacters(in: .whitespaces).range(of: #"^\d+\."#, options: .regularExpression) != nil
        }
        return numbered.count >= 2 ? "" : kept
    }
}
