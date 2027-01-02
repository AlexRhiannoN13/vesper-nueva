import Foundation

/// Un pedazo de una respuesta con formato. Alcanza para lo que escriben los modelos; lo que no se reconoce queda como texto.
enum MarkdownBlock: Equatable, Sendable {
    case text(String)
    case heading(Int, String)
    /// Puntos o pasos. `mark` es «•» o «3.»; `depth` empieza en cero.
    case item(mark: String, depth: Int, text: String, done: Bool?)
    case code(language: String, String)
    case table(header: [String], rows: [[String]])
    case quote(String)
    case rule
}

enum Markdown {
    /// Hay algo que mostrar distinto de un texto corrido. Si no, la burbuja queda como siempre.
    static func worth(_ text: String) -> Bool {
        text.contains("```") || text.contains("**") || text.contains("`") || text.contains("](http")
            || text.split(separator: "\n", omittingEmptySubsequences: true).contains { line in
                let t = line.drop { $0 == " " }
                return t.hasPrefix("#") || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("> ") || t.hasPrefix("|") || number(t) != nil
            }
    }

    static func blocks(_ raw: String) -> [MarkdownBlock] {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [MarkdownBlock] = [], loose: [String] = [], i = 0
        func flush() {
            while loose.first?.isEmpty == true { loose.removeFirst() }
            while loose.last?.isEmpty == true { loose.removeLast() }
            if !loose.isEmpty { out.append(.text(loose.joined(separator: "\n"))) }
            loose = []
        }
        while i < lines.count {
            let line = lines[i], t = line.trimmingCharacters(in: .whitespaces), pad = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if let fence = fence(t) {
                flush()
                var body: [String] = []
                i += 1
                // Un bloque sin cerrar, mientras se escribe o si se cortó, llega hasta el final.
                while i < lines.count, !closes(lines[i], fence.mark) { body.append(strip(lines[i], pad)); i += 1 }
                i += 1
                out.append(.code(language: fence.language, body.joined(separator: "\n")))
                continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if let level = heading(t) {
                flush()
                out.append(.heading(level, String(t.dropFirst(level)).trimmingCharacters(in: CharacterSet(charactersIn: " #"))))
                i += 1
                continue
            }
            if t.count >= 3, ["-", "*", "_"].contains(where: { mark in t.allSatisfy { String($0) == mark || $0 == " " } && t.filter { String($0) == mark }.count >= 3 }) { flush(); out.append(.rule); i += 1; continue }
            if t.contains("|"), i + 1 < lines.count, let columns = divider(lines[i + 1]), cells(t).count == columns {
                flush()
                let header = cells(t)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    let row = cells(lines[i])
                    rows.append(Array((row + Array(repeating: "", count: columns)).prefix(columns)))
                    i += 1
                }
                out.append(.table(header: header, rows: rows))
                continue
            }
            if t.hasPrefix(">") {
                flush()
                var body: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    body.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out.append(.quote(body.joined(separator: "\n")))
                continue
            }
            if let (mark, rest) = bullet(t) {
                flush()
                var text = rest, done: Bool?
                for (box, value) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where text.hasPrefix(box) { text = String(text.dropFirst(box.count)); done = value }
                i += 1
                // Los renglones con sangría que siguen son del mismo punto.
                while i < lines.count {
                    let next = lines[i], body = next.trimmingCharacters(in: .whitespaces)
                    guard !body.isEmpty, next.prefix(while: { $0 == " " || $0 == "\t" }).count > pad, bullet(body) == nil, fence(body) == nil, !body.contains("|") else { break }
                    text += "\n" + body
                    i += 1
                }
                out.append(.item(mark: mark, depth: min(4, pad / 2), text: text, done: done))
                continue
            }
            loose.append(line)
            i += 1
        }
        flush()
        return out
    }

    private static func fence(_ t: String) -> (mark: String, language: String)? {
        for mark in ["```", "~~~"] where t.hasPrefix(mark) {
            let long = String(t.prefix { String($0) == String(mark.first!) }), rest = t.dropFirst(long.count).trimmingCharacters(in: .whitespaces)
            // «```hola```» en un solo renglón no abre un bloque.
            if rest.contains("`") { return nil }
            return (long, String(rest.split(separator: " ").first ?? ""))
        }
        return nil
    }
    private static func closes(_ line: String, _ mark: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix(mark) && t.allSatisfy { $0 == mark.first! }
    }
    private static func strip(_ line: String, _ pad: Int) -> String {
        var left = pad, out = Substring(line)
        while left > 0, out.first == " " { out = out.dropFirst(); left -= 1 }
        return String(out)
    }
    private static func heading(_ t: String) -> Int? {
        let level = t.prefix { $0 == "#" }.count
        return (1...6).contains(level) && t.dropFirst(level).first == " " ? level : nil
    }
    private static func number(_ t: Substring) -> String? {
        let digits = t.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(digits.count) else { return nil }
        let rest = t.dropFirst(digits.count)
        return (rest.hasPrefix(". ") || rest.hasPrefix(") ")) ? String(digits) : nil
    }
    private static func bullet(_ t: String) -> (String, String)? {
        for mark in ["- ", "* ", "+ ", "• "] where t.hasPrefix(mark) { return ("•", String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)) }
        guard let n = number(Substring(t)) else { return nil }
        return (n + ".", String(t.dropFirst(n.count + 2)).trimmingCharacters(in: .whitespaces))
    }
    /// «|---|:--:|» y cuántas columnas tiene.
    private static func divider(_ line: String) -> Int? {
        let parts = cells(line)
        guard line.contains("-"), line.contains("|"), !parts.isEmpty, parts.allSatisfy({ p in p.contains("-") && p.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " } }) else { return nil }
        return parts.count
    }
    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|"), !t.hasSuffix("\\|") { t.removeLast() }
        var out: [String] = [], now = "", escaped = false, code = false
        for c in t {
            if escaped { if c != "|" { now.append("\\") }; now.append(c); escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if c == "`" { code.toggle() }
            if c == "|", !code { out.append(now.trimmingCharacters(in: .whitespaces)); now = "" } else { now.append(c) }
        }
        if escaped { now.append("\\") }
        out.append(now.trimmingCharacters(in: .whitespaces))
        return out
    }
}
