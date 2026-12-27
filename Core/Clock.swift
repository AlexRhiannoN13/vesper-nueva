import Foundation

/// Fecha y hora del iPhone, en castellano rioplatense. La calcula la APP al enviar cada mensaje (no es una herramienta
/// del modelo): el modelo la recibe en un turno de sistema y tiene que usarla tal cual.
enum ClockLine {
    /// «sábado 5 de diciembre de 2026, 22:20, hora de Buenos Aires (UTC-3)»
    static func describe(now: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.timeZone = timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "EEEE d 'de' MMMM 'de' y"
        let date = f.string(from: now).lowercased()
        f.dateFormat = "HH:mm"
        let time = f.string(from: now)
        return "\(date), \(time), \(zoneName(timeZone)) (\(offset(timeZone, at: now)))"
    }

    /// «hora de Buenos Aires» a partir del identificador IANA; «hora UTC» para UTC/GMT.
    static func zoneName(_ tz: TimeZone) -> String {
        let id = tz.identifier
        if id == "UTC" || id == "GMT" || id.hasPrefix("Etc/") { return "hora UTC" }
        let city = id.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? id
        return "hora de \(city)"
    }

    /// «UTC-3», «UTC+5:30», «UTC»
    static func offset(_ tz: TimeZone, at date: Date) -> String {
        let seconds = tz.secondsFromGMT(for: date)
        if seconds == 0 { return "UTC" }
        let sign = seconds < 0 ? "-" : "+"
        let h = abs(seconds) / 3600, m = (abs(seconds) % 3600) / 60
        return m == 0 ? "UTC\(sign)\(h)" : String(format: "UTC%@%d:%02d", sign, h, m)
    }

    /// Turno de sistema que se arma en cada envío (nunca se guarda en la charla ni va al diagnóstico).
    static func block(now: Date, timeZone: TimeZone) -> String {
        "\(opening) (las pone la app en este mensaje): \(describe(now: now, timeZone: timeZone))."
    }

    static let opening = "Fecha y hora actuales del iPhone"

    /// Para el primer sistema: cambia una vez por día, así que no rompe la caché en cada mensaje.
    static func today(now: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.timeZone = timeZone
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "EEEE d 'de' MMMM 'de' y"
        return "Hoy es \(f.string(from: now).lowercased())."
    }

    private static let timeWords: Set<String> = [
        "hora", "horas", "horario", "hoy", "ahora", "manana", "ayer", "anoche", "dia", "dias", "fecha", "fechas", "minuto", "minutos", "rato", "semana", "semanas", "finde",
        "tarde", "noche", "temprano", "falta", "faltan", "cuando", "reloj", "mediodia", "madrugada", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo", "mes", "ano", "anos"
    ]

    /// ¿Hace falta la hora exacta para contestar esto?
    static func matters(for text: String) -> Bool { RequestShape.words(text).contains(where: timeWords.contains) }
}
