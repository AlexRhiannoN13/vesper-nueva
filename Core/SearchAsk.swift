import Foundation

struct SearchHit: Equatable {
    var title: String
    var url: String
    var line: String
}

/// «Busca…» al principio. Lo lee la app, no el modelo.
enum SearchAsk {
    static func extract(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6, trimmed.count <= 500 else { return nil }
        let folded = SecretGuard.fold(trimmed)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let skip: Set<String> = ["por", "favor", "vesper", "che"]
        let verbs: Set<String> = ["busca", "buscar", "buscame", "buscala", "buscalo", "googlea", "googleame"]
        var index = 0
        while index < words.count, skip.contains(words[index]) { index += 1 }
        guard index < words.count, verbs.contains(words[index]) else { return nil }
        guard let range = folded.range(of: words[index]) else { return nil }
        var query = tail(trimmed, folded: folded, after: range.upperBound)
        let foldedQuery = SecretGuard.fold(query)
        for lead in ["acerca de ", "informacion sobre ", "informacion de ", "info sobre ", "info de ", "sobre "] where foldedQuery.hasPrefix(lead) {
            if let leadRange = foldedQuery.range(of: lead) {
                let rest = tail(query, folded: foldedQuery, after: leadRange.upperBound)
                if rest.count >= 2 { query = rest }
            }
            break
        }
        guard query.count >= 2, !SecretGuard.isSecret(query) else { return nil }
        return query
    }

    private static func tail(_ original: String, folded: String, after end: String.Index) -> String {
        let offset = folded.distance(from: folded.startIndex, to: end)
        let source: String
        if folded.count == original.count, let start = original.index(original.startIndex, offsetBy: offset, limitedBy: original.endIndex) {
            source = String(original[start...])
        } else {
            source = String(folded[end...])
        }
        return source.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
}

enum SearchReport {
    /// Solo «Listo» si hay resultados reales, con el enlace.
    static func text(query: String, via: String, hits: [SearchHit]) -> String {
        let shown = hits.prefix(4).filter { $0.url.hasPrefix("https://") || $0.url.hasPrefix("http://") }
        guard !shown.isEmpty else { return "No quedó. No encontré resultados para «\(query)»." }
        var lines = ["Listo. Busqué «\(query)» con \(via). Salió de internet."]
        for (index, hit) in shown.enumerated() {
            lines.append("\(index + 1). \(plain(hit.title))")
            if !hit.line.isEmpty { lines.append(plain(hit.line)) }
            lines.append("<\(hit.url)>")
        }
        return lines.joined(separator: "\n")
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
    }
}
