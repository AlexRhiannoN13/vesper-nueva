import Foundation

struct MemoryCard: Codable, Equatable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    var title: String
    var body: String
    var at: Date = Date()
}

struct MemoryGroup: Codable, Equatable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    var name: String
    var cards: [MemoryCard]
}

/// Biblioteca de fichas. Apagar no borra. La charla no la ve si la pregunta no pega.
struct MemoryLibrary: Codable, Equatable, Sendable {
    var enabled: Bool = true
    var groups: [MemoryGroup] = []
    /// Fichas que salieron al unir o actualizar. Se pueden recuperar.
    var retired: [RetiredCard] = []

    static let off = "La memoria está apagada. Activala en Memoria. No guardé nada."

    private enum CodingKeys: String, CodingKey { case enabled, groups, retired }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        groups = try c.decodeIfPresent([MemoryGroup].self, forKey: .groups) ?? []
        retired = try c.decodeIfPresent([RetiredCard].self, forKey: .retired) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(groups, forKey: .groups)
        if !retired.isEmpty { try c.encode(retired, forKey: .retired) }
    }

    /// Suma una ficha. Nunca pisa otra.
    mutating func admit(group: String, title: String, body: String) -> String {
        let clean = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return "No quedó. No había nada para guardar." }
        guard !SecretGuard.isSecret(clean) else { return "No quedó. Eso parece una clave: no la guardo." }
        let display = MemoryTitle.display(group)
        let key = MemoryTitle.key(display)
        let folded = SecretGuard.fold(clean)
        if let index = groups.firstIndex(where: { MemoryTitle.key($0.name) == key }) {
            if groups[index].cards.contains(where: { SecretGuard.fold($0.body) == folded }) {
                return "Eso ya está en \(groups[index].name). No lo dupliqué."
            }
            groups[index].cards.append(MemoryCard(title: title, body: clean))
            return "Listo. Guardé una ficha en \(groups[index].name). No pisé las anteriores."
        }
        groups.append(MemoryGroup(name: display, cards: [MemoryCard(title: title, body: clean)]))
        return "Listo. Guardé una ficha en \(display)."
    }

    mutating func rename(group id: String, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let display = MemoryTitle.display(name)
        guard !display.isEmpty else { return }
        groups[index].name = display
    }

    mutating func update(group groupID: String, card cardID: String, title: String, body: String) {
        guard let g = groups.firstIndex(where: { $0.id == groupID }),
              let c = groups[g].cards.firstIndex(where: { $0.id == cardID }) else { return }
        let clean = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2, !SecretGuard.isSecret(clean) else { return }
        groups[g].cards[c].title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? groups[g].cards[c].title : title
        groups[g].cards[c].body = clean
    }

    mutating func delete(group groupID: String, card cardID: String) {
        guard let g = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[g].cards.removeAll { $0.id == cardID }
        if groups[g].cards.isEmpty { groups.remove(at: g) }
    }

    /// Une dos fichas. Las dos originales quedan guardadas aparte.
    mutating func apply(_ merge: MemoryMerge) {
        guard let g = groups.firstIndex(where: { $0.cards.contains { $0.id == merge.newer.id } }),
              groups[g].cards.contains(where: { $0.id == merge.older.id }),
              let keep = groups[g].cards.firstIndex(where: { $0.id == merge.newer.id }) else { return }
        let reason = merge.kind == .update ? "Reemplazada por una más nueva" : "Unida con otra igual"
        retired.insert(RetiredCard(card: merge.older, group: groups[g].name, reason: reason), at: 0)
        if groups[g].cards[keep].body != merge.result {
            var before = merge.newer
            before.id = UUID().uuidString
            retired.insert(RetiredCard(card: before, group: groups[g].name, reason: "Cómo estaba antes de unirla"), at: 0)
            groups[g].cards[keep].body = merge.result
        }
        groups[g].cards.removeAll { $0.id == merge.older.id }
        if retired.count > 200 { retired.removeLast(retired.count - 200) }
    }

    mutating func restore(_ id: String) {
        guard let index = retired.firstIndex(where: { $0.id == id }) else { return }
        let item = retired.remove(at: index)
        if let g = groups.firstIndex(where: { MemoryTitle.key($0.name) == MemoryTitle.key(item.group) }) { groups[g].cards.append(item.card) }
        else { groups.append(MemoryGroup(name: item.group, cards: [item.card])) }
    }

    /// Suma las fichas de un respaldo que todavía no están. Devuelve cuántas entraron.
    mutating func absorb(_ other: MemoryLibrary) -> Int {
        var added = 0
        var known = Set(groups.flatMap(\.cards).map(\.id))
        for group in other.groups {
            let key = MemoryTitle.key(group.name)
            for card in group.cards {
                let body = SecretGuard.fold(card.body)
                let index = groups.firstIndex { MemoryTitle.key($0.name) == key }
                if let index, groups[index].cards.contains(where: { SecretGuard.fold($0.body) == body }) { continue }
                var copy = card
                if !known.insert(copy.id).inserted { copy.id = UUID().uuidString; known.insert(copy.id) }
                if let index { groups[index].cards.append(copy) } else { groups.append(MemoryGroup(name: group.name, cards: [copy])) }
                added += 1
            }
        }
        return added
    }

    func save(to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(from url: URL) -> MemoryLibrary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let library = try? decoder.decode(MemoryLibrary.self, from: data) else { return MemoryLibrary() }
        return library
    }
}

enum MemoryAsk {
    struct Order: Equatable { var group: String?; var body: String }

    /// «Memorizar» o «Memorizá» al principio. «algo de Mora» elige el grupo.
    static func extract(_ raw: String) -> Order? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10, trimmed.count <= 4000 else { return nil }
        let folded = SecretGuard.fold(trimmed)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let skip: Set<String> = ["por", "favor", "vesper", "che"]
        let verbs: Set<String> = ["memorizar", "memoriza"]
        var index = 0
        while index < words.count, skip.contains(words[index]) { index += 1 }
        guard index < words.count, verbs.contains(words[index]),
              let range = folded.range(of: words[index]) else { return nil }
        var tail = Self.tail(trimmed, folded: folded, after: range.upperBound)
        let foldedTail = SecretGuard.fold(tail)
        var group: String?
        if foldedTail.hasPrefix("algo de ") {
            let lead = "algo de "
            tail = Self.tail(tail, folded: foldedTail, after: foldedTail.range(of: lead)!.upperBound)
            let split = Self.splitGroup(tail)
            group = split.group
            tail = split.body
        }
        let body = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count >= 2, !SecretGuard.isSecret(body) else { return nil }
        return Order(group: group, body: body)
    }

    private static func splitGroup(_ text: String) -> (group: String?, body: String) {
        let folded = SecretGuard.fold(text)
        let breaks = [":", ",", " que "]
        var cut: String.Index?
        var matched = ""
        for mark in breaks {
            if let range = folded.range(of: mark), cut == nil || range.lowerBound < cut! {
                cut = range.lowerBound
                matched = mark
            }
        }
        guard let cut, let markEnd = folded.range(of: matched, range: cut..<folded.endIndex)?.upperBound else {
            return (nil, text)
        }
        let group = Self.tail(text, folded: folded, after: folded.startIndex, end: cut).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = Self.tail(text, folded: folded, after: markEnd)
        guard group.count >= 2, group.count <= 40 else { return (nil, text) }
        return (group, body)
    }

    private static func tail(_ original: String, folded: String, after end: String.Index, end stop: String.Index? = nil) -> String {
        let offset = folded.distance(from: folded.startIndex, to: end)
        let finish = stop.map { folded.distance(from: folded.startIndex, to: $0) }
        guard folded.count == original.count,
              let start = original.index(original.startIndex, offsetBy: offset, limitedBy: original.endIndex) else {
            let slice = stop == nil ? folded[end...] : folded[end..<(stop ?? folded.endIndex)]
            return String(slice).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let sourceEnd = finish.flatMap { original.index(original.startIndex, offsetBy: $0, limitedBy: original.endIndex) } ?? original.endIndex
        return String(original[start..<sourceEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MemoryTitle {
    static func key(_ name: String) -> String {
        var parts = SecretGuard.fold(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if let last = parts.last, Int(last) != nil { parts.removeLast() }
        return parts.joined(separator: " ")
    }

    static func display(_ raw: String) -> String {
        var parts = raw.split { $0.isWhitespace }.map(String.init)
        if let last = parts.last, Int(last) != nil, parts.count > 1 { parts.removeLast() }
        let name = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Nota" : name
    }

    static func groupName(hint: String?, body: String) -> String {
        if let hint {
            let shown = display(hint)
            if shown.count >= 2, shown != "Nota" { return shown }
        }
        return guess(body)
    }

    static func guess(_ body: String) -> String {
        let skip: Set<String> = ["la", "el", "los", "las", "un", "una", "mi", "su", "es", "de", "del", "al", "y", "en", "que"]
        for word in body.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) {
            let folded = SecretGuard.fold(word)
            guard word.count >= 3, !skip.contains(folded) else { continue }
            let first = word.first!
            if String(first) == String(first).uppercased(), String(first) != String(first).lowercased() { return word }
        }
        return "Nota"
    }

    static func cardTitle(_ body: String) -> String {
        let line = body.split(whereSeparator: { ".!?\n".contains($0) }).first.map(String.init) ?? body
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Nota" }
        if trimmed.count <= 42 { return trimmed }
        let cut = trimmed.prefix(42)
        if let space = cut.lastIndex(of: " ") { return String(cut[..<space]) }
        return String(cut)
    }

    static func matches(_ name: String, question: String) -> Bool {
        let tokens = key(name).split(separator: " ").map(String.init).filter { $0.count >= 3 }
        guard !tokens.isEmpty else { return false }
        let words = SecretGuard.fold(question).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return tokens.allSatisfy { words.contains($0) }
    }
}

enum MemoryLookup {
    /// Nil si no hay que mencionar la biblioteca. Nunca devuelve la ficha entera si alcanzó un pedazo.
    static func note(question: String, library: MemoryLibrary) -> String? {
        guard library.enabled else { return nil }
        let groups = library.groups.filter { MemoryTitle.matches($0.name, question: question) }
        guard !groups.isEmpty else { return nil }
        let groupWords = Set(groups.flatMap { MemoryTitle.key($0.name).split(separator: " ").map(String.init) })
        let topics = contentWords(question).filter { !groupWords.contains($0) }
        var lines: [String] = []
        if topics.isEmpty {
            let preview = groups.flatMap(\.cards).prefix(1).map { clip($0.body, 280) }.joined(separator: " ")
            if !preview.isEmpty { lines = [preview] }
        } else {
            for group in groups {
                for card in group.cards {
                    for sentence in sentences(card.body) where topics.contains(where: { SecretGuard.fold(sentence).contains($0) }) {
                        lines.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
                        if lines.count == 3 { break }
                    }
                    if lines.count == 3 { break }
                }
            }
            if lines.isEmpty {
                let all = groups.flatMap(\.cards).map(\.body).joined(separator: "\n")
                guard all.count <= 480 else { return nil }
                lines = [all]
            }
        }
        guard !lines.isEmpty else { return nil }
        return """
        Solo para esta pregunta hay un recuerdo. Usalo si responde justo lo que preguntaron. Si el dato no está, decí que no está anotado. No inventes favoritos, edades ni gustos. No copies el recuerdo ni enumeres lo demás. No digas que leíste una ficha.
        Recuerdo:
        \(lines.joined(separator: "\n"))
        """
    }

    private static let stops: Set<String> = ["que", "como", "para", "porque", "esta", "este", "esto", "tiene", "tienen", "gusta", "gustan", "gusto", "gustos", "sobre", "cuando", "donde", "cual", "favorito", "favorita", "favoritos"]

    private static func contentWords(_ text: String) -> [String] {
        SecretGuard.fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 && !stops.contains($0) }
    }

    private static func sentences(_ text: String) -> [String] {
        text.split(whereSeparator: { ".!?\n".contains($0) }).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func clip(_ text: String, _ max: Int) -> String {
        guard text.count > max else { return text }
        let cut = text.prefix(max)
        if let space = cut.lastIndex(of: " ") { return String(cut[..<space]) }
        return String(cut)
    }
}
