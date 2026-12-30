import Foundation

/// Fechas dichas en castellano. Lo comparten los lectores de lo hablado, de la agenda y de las cuentas de almanaque.
enum DateWords {
    static let numbers = ["un": 1, "una": 1, "uno": 1, "primero": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10,
                          "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "veinte": 20, "treinta": 30]
    static let weekdays = ["domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado"]
    static let shownWeekdays = ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]
    static let months = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]

    static func month(_ word: String) -> Int? { months.firstIndex(of: word == "setiembre" ? "septiembre" : word).map { $0 + 1 } }
    static func number(_ word: String) -> Int? { Int(word) ?? numbers[word] }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        return calendar
    }

    struct DayMonth: Equatable {
        var day: Int
        var month: Int
        var year: Int?
        var used: [Int]
        var label: String

        /// Sin año: el más cercano hacia adelante o hacia atrás.
        func date(near now: Date, future: Bool, calendar: Calendar) -> Date? {
            func make(_ y: Int) -> Date? {
                guard let d = calendar.date(from: DateComponents(year: y, month: month, day: day)), calendar.component(.day, from: d) == day else { return nil }
                return d
            }
            if let year { return make(year) }
            let today = calendar.startOfDay(for: now), this = calendar.component(.year, from: now)
            // Hasta ocho años por el 29 de febrero.
            for step in 0...8 {
                if let d = make(future ? this + step : this - step), future ? d >= today : d <= today { return d }
            }
            return nil
        }
    }

    /// «el 14 de marzo», «14 de marzo de 2027», «navidad».
    static func dayMonth(_ words: [String]) -> DayMonth? {
        for (i, word) in words.enumerated() {
            if word == "navidad" { return DayMonth(day: 25, month: 12, year: nil, used: [i], label: "Navidad") }
            if word == "nochebuena" { return DayMonth(day: 24, month: 12, year: nil, used: [i], label: "Nochebuena") }
            if word == "ano", i + 1 < words.count, words[i + 1] == "nuevo" { return DayMonth(day: 1, month: 1, year: nil, used: [i, i + 1], label: "Año Nuevo") }
            guard let month = month(word), i >= 2, words[i - 1] == "de", let day = number(words[i - 2]), (1...31).contains(day) else { continue }
            var used = [i - 2, i - 1, i], year: Int?
            if i + 2 < words.count, words[i + 1] == "de" || words[i + 1] == "del", let y = Int(words[i + 2]), (1800...2200).contains(y) { year = y; used += [i + 1, i + 2] }
            return DayMonth(day: day, month: month, year: year, used: used, label: "el \(day) de \(months[month - 1])" + (year.map { " de \($0)" } ?? ""))
        }
        return nil
    }

    static func long(_ date: Date, timeZone: TimeZone, year: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.timeZone = timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "EEEE d 'de' MMMM" + (year ? " 'de' y" : "")
        return f.string(from: date)
    }
}
