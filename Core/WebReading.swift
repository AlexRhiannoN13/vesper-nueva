import Foundation

/// Qué direcciones puede abrir la app cuando lee una página de un resultado de búsqueda.
enum WebGuard {
    /// Solo https a un nombre público. Nunca la red de tu casa ni el propio iPhone.
    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, var host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if host.contains(":") || host.hasPrefix("[") { return false }
        if host.allSatisfy({ $0.isNumber || $0 == "." || $0 == "x" }) || host.hasPrefix("0x") { return false }
        guard host.contains(".") else { return false }
        return ![".local", ".localhost", ".internal", ".lan", ".home", ".home.arpa", ".onion", ".test", ".invalid"].contains { host.hasSuffix($0) }
    }

    static let maxBytes = 2_000_000
}

/// Saca el texto legible de una página. Sin JavaScript y sin motor web: solo lee.
enum PageText {
    struct Page: Equatable, Sendable {
        var title: String
        var paragraphs: [String]
    }

    private static let dropped = ["script", "style", "noscript", "svg", "nav", "footer", "header", "form", "aside", "template", "iframe", "button", "select", "figure", "menu", "dialog"]
    private static let blocks = "p|div|br|li|ul|ol|h1|h2|h3|h4|h5|h6|tr|td|th|table|section|article|blockquote|main|dd|dt|pre|hr"

    static func extract(html raw: String) -> Page {
        var html = raw
        let title = first(#"<title[^>]*>([\s\S]*?)</title>"#, in: html).map(plain) ?? ""
        html = html.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: " ", options: .regularExpression)
        for tag in dropped {
            html = html.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)\\s*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        // Si la página marca su contenido principal y tiene algo adentro, se usa solo eso.
        for tag in ["article", "main"] {
            let parts = all("<\(tag)\\b[^>]*>([\\s\\S]*?)</\(tag)\\s*>", in: html)
            let joined = parts.joined(separator: "\n")
            if plain(joined).count >= 400 { html = joined; break }
        }
        html = html.replacingOccurrences(of: "</?(?:\(blocks))\\b\(attributes)>", with: "\n", options: [.regularExpression, .caseInsensitive])
        html = html.replacingOccurrences(of: "</?(?:\(blocks))\\b[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        var seen: Set<String> = []
        let paragraphs = strip(html).components(separatedBy: "\n").map(squeeze).filter { line in
            guard line.count >= 40 || (line.count >= 20 && line.contains(where: \.isNumber)) else { return false }
            return !looksLikeCode(line) && seen.insert(line).inserted
        }
        return Page(title: String(title.prefix(160)), paragraphs: paragraphs)
    }

    static func plain(_ html: String) -> String { squeeze(strip(html).replacingOccurrences(of: "\n", with: " ")) }

    /// Los atributos pueden traer un «>» entre comillas (Wikipedia guarda ahí código entero): no cierra la etiqueta.
    private static let attributes = #"(?:[^>"']++|"[^"]*+"|'[^']*+')*+"#

    private static func strip(_ html: String) -> String {
        entities(html.replacingOccurrences(of: "</?[a-zA-Z]\(attributes)>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression))
    }

    /// Restos de plantillas o de código que no son texto para leer.
    private static func looksLikeCode(_ line: String) -> Bool {
        ["[[", "{{", "}}", "\\\"", "class=", "</", "/>", "function(", "function ("].contains(where: line.contains)
    }

    private static func squeeze(_ text: String) -> String {
        text.replacingOccurrences(of: #"[ \t\r\x{00A0}\x{200B}]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "aacute": "á", "eacute": "é", "iacute": "í", "oacute": "ó", "uacute": "ú",
        "Aacute": "Á", "Eacute": "É", "Iacute": "Í", "Oacute": "Ó", "Uacute": "Ú", "ntilde": "ñ", "Ntilde": "Ñ", "uuml": "ü", "iquest": "¿", "iexcl": "¡",
        "laquo": "«", "raquo": "»", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "ndash": "–", "mdash": "—", "hellip": "…", "euro": "€", "deg": "°", "ordm": "º", "ordf": "ª"
    ]

    static func entities(_ text: String) -> String {
        guard text.contains("&"), let regex = try? NSRegularExpression(pattern: "&(#[xX]?[0-9A-Fa-f]{1,6}|[A-Za-z]{2,8});") else { return text }
        var out = "", last = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text) else { continue }
            out += text[last..<whole.lowerBound]
            let code = String(text[inner])
            var replacement: String?
            if code.hasPrefix("#") {
                let body = code.dropFirst()
                let value = body.first == "x" || body.first == "X" ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
                replacement = value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else { replacement = named[code] }
            out += replacement ?? String(text[whole])
            last = whole.upperBound
        }
        return out + text[last...]
    }

    private static func all(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }
    private static func first(_ pattern: String, in text: String) -> String? { all(pattern, in: text).first }
}

/// Un tramo textual de una página que sí se leyó.
struct WebPassage: Equatable, Sendable {
    /// Número de fuente, desde 1: es el que cita la respuesta.
    var source: Int
    var text: String
}

enum PassageRanker {
    static let window = 700

    /// Los tramos que mejor contestan, con al menos uno de cada página leída si sirve de algo.
    static func pick(query: String, pages: [(source: Int, page: PageText.Page)], maxCharacters: Int) -> [WebPassage] {
        // «¿A qué hora…?»: «hora» o «día» aparecen en cualquier página y no dicen de qué se habla.
        let all = MemoryRecall.contentWords(query)
        let topical = all.filter { !["hora", "dia", "fecha", "hoy", "manana", "ahora"].contains($0) }
        let words = topical.isEmpty ? all : topical
        var pool: [(passage: WebPassage, score: Double, order: Int)] = []
        var order = 0
        // Una palabra que está en todos los tramos no distingue nada (idf simple).
        let windows = pages.flatMap { item in split(item.page.paragraphs).map { (item.source, $0, Set(RequestShape.words($0).map(MemoryRecall.stem))) } }
        var frequency: [String: Int] = [:]
        for word in words { frequency[word] = windows.filter { $0.2.contains(word) }.count }
        for (source, text, there) in windows {
            var score = 0.0
            for word in words where there.contains(word) { score += log(1 + Double(windows.count + 1) / Double(1 + (frequency[word] ?? 0))) }
            if text.contains(where: \.isNumber) { score *= 1.08 }
            pool.append((WebPassage(source: source, text: text), score, order))
            order += 1
        }
        let useful = pool.filter { $0.score > 0 }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        var chosen: [(passage: WebPassage, score: Double, order: Int)] = []
        var left = maxCharacters
        var covered: Set<Int> = []
        for round in 0..<2 {
            for item in useful {
                if round == 0 && covered.contains(item.passage.source) { continue }
                if chosen.contains(where: { $0.order == item.order }) || item.passage.text.count > left { continue }
                if round == 0, let best = useful.first?.score, item.score < best * 0.35 { continue }
                chosen.append(item)
                covered.insert(item.passage.source)
                left -= item.passage.text.count
            }
        }
        return chosen.sorted { $0.order < $1.order }.map(\.passage)
    }

    private static func split(_ paragraphs: [String]) -> [String] {
        var out: [String] = [], current = ""
        for paragraph in paragraphs {
            var rest = Substring(paragraph)
            while rest.count > window {
                let cut = rest.prefix(window)
                let at = cut.lastIndex(where: { ".;".contains($0) }) ?? cut.lastIndex(of: " ") ?? cut.index(before: cut.endIndex)
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(rest[...at]).trimmingCharacters(in: .whitespaces))
                rest = rest[rest.index(after: at)...]
            }
            if current.count + rest.count + 1 > window, !current.isEmpty { out.append(current); current = "" }
            current += (current.isEmpty ? "" : " ") + rest.trimmingCharacters(in: .whitespaces)
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// Citas [1], [2] en la respuesta. La app comprueba que apunten a una fuente que se leyó.
enum Citations {
    private static let regex = try? NSRegularExpression(pattern: #"\s*\[(\d{1,2}(?:\s*,\s*\d{1,2})*)\]"#)

    static func used(_ text: String) -> Set<Int> {
        guard let regex else { return [] }
        var out: Set<Int> = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let inner = Range(match.range(at: 1), in: text) else { continue }
            text[inner].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.forEach { out.insert($0) }
        }
        return out
    }

    /// Saca los números que no corresponden a ninguna fuente leída.
    static func validated(_ text: String, sources: Set<Int>) -> String {
        guard let regex else { return text }
        var out = "", last = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text) else { continue }
            out += text[last..<whole.lowerBound]
            let good = text[inner].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter(sources.contains)
            if !good.isEmpty { out += " [" + good.map(String.init).joined(separator: ", ") + "]" }
            last = whole.upperBound
        }
        return out + text[last...]
    }

    /// Para leer en voz alta: los números de fuente no se dicen.
    static func removed(_ text: String) -> String { validated(text, sources: []) }
}
