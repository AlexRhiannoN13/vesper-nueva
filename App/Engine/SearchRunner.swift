import Foundation
import Security

enum BraveKey {
    private static let service = "com.redskystudios.vespernueva.brave"

    static var token: String? { read("token") }
    static var isSet: Bool { token != nil }

    static func save(_ value: String) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        remove("token")
        guard clean.count >= 8 else { return false }
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "token",
                                   kSecValueData as String: Data(clean.utf8),
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                   kSecAttrSynchronizable as String: false]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func clear() { remove("token") }

    private static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    private static func remove(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

struct SearchFetch {
    var failure: String?
    var via: String
    var hits: [SearchHit]

    static func stop(_ message: String) -> SearchFetch { SearchFetch(failure: message, via: "", hits: []) }
    static func found(via: String, hits: [SearchHit]) -> SearchFetch { SearchFetch(failure: nil, via: via, hits: Array(hits.prefix(5))) }
}

/// Brave si el switch está prendido y hay clave. Si no, Wikipedia y DuckDuckGo, sin clave.
enum SearchRunner {
    static func run(query: String, brave: Bool) async -> SearchFetch {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !SecretGuard.isSecret(clean) else { return .stop("No quedó. Eso parece una clave: no la mando a internet.") }
        if brave {
            guard let key = BraveKey.token else {
                return .stop("No quedó. Brave está prendido y falta la clave. Cargala en Agentes, o apagá Brave para el modo gratis.")
            }
            switch await braveSearch(clean, key: key) {
            case .hits(let hits): return .found(via: "Brave", hits: hits)
            case .empty: return .stop("No quedó. Brave no encontró resultados para «\(clean)».")
            case .failed(let message): return .stop("No quedó. \(message)")
            }
        }
        let free = await freeSearch(clean)
        if free.hits.isEmpty {
            return .stop(free.failed ? "No quedó. No pude llegar a Wikipedia ni a DuckDuckGo." : "No quedó. No encontré resultados para «\(clean)».")
        }
        return .found(via: "el modo gratis", hits: free.hits)
    }

    private enum Outcome { case hits([SearchHit]), empty, failed(String) }

    private static func braveSearch(_ query: String, key: String) async -> Outcome {
        guard let url = endpoint("https://api.search.brave.com/res/v1/web/search", ["q": query, "count": "5", "search_lang": "es", "country": "AR"]) else {
            return .failed("No pude armar la búsqueda.")
        }
        guard let (data, code) = await get(url, headers: ["X-Subscription-Token": key]) else {
            return .failed("Sin conexión con Brave.")
        }
        if code == 401 || code == 403 { return .failed("Brave rechazó la clave.") }
        if code == 429 { return .failed("Brave dijo que se acabó la cuota.") }
        guard code == 200 else { return .failed("Brave respondió \(code).") }
        let hits = braveHits(data)
        return hits.isEmpty ? .empty : .hits(hits)
    }

    private static func freeSearch(_ query: String) async -> (hits: [SearchHit], failed: Bool) {
        async let wiki = wikiSearch(query, host: "es.wikipedia.org")
        async let duck = duckSearch(query)
        let first = await wiki
        let second = await duck
        var hits = first.hits
        var seen = Set(hits.map(\.url))
        for hit in second.hits where seen.insert(hit.url).inserted { hits.append(hit) }
        if hits.isEmpty {
            let english = await wikiSearch(query, host: "en.wikipedia.org")
            hits = english.hits
            return (hits, first.failed && second.failed && english.failed)
        }
        return (hits, false)
    }

    private static func wikiSearch(_ query: String, host: String) async -> (hits: [SearchHit], failed: Bool) {
        guard let url = endpoint("https://\(host)/w/api.php", [
            "action": "query", "list": "search", "srsearch": query, "utf8": "1", "format": "json", "srlimit": "4"
        ]) else { return ([], true) }
        guard let (data, code) = await get(url, headers: [:]), code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = json["query"] as? [String: Any],
              let rows = query["search"] as? [[String: Any]] else { return ([], true) }
        let hits: [SearchHit] = rows.compactMap { row in
            guard let title = row["title"] as? String, !title.isEmpty else { return nil }
            let slug = title.replacingOccurrences(of: " ", with: "_")
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/?#")
            let encoded = slug.addingPercentEncoding(withAllowedCharacters: allowed) ?? slug
            let snippet = strip(row["snippet"] as? String ?? "")
            return SearchHit(title: title, url: "https://\(host)/wiki/\(encoded)", line: String(snippet.prefix(160)))
        }
        return (hits, false)
    }

    private static func duckSearch(_ query: String) async -> (hits: [SearchHit], failed: Bool) {
        guard let url = endpoint("https://api.duckduckgo.com/", ["q": query, "format": "json", "no_html": "1", "skip_disambig": "1"]) else { return ([], true) }
        guard let (data, code) = await get(url, headers: [:]), code == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], true) }
        var hits: [SearchHit] = []
        if let text = json["AbstractText"] as? String, let link = json["AbstractURL"] as? String, !text.isEmpty, link.hasPrefix("http") {
            let title = (json["Heading"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "DuckDuckGo"
            hits.append(SearchHit(title: title, url: link, line: String(text.prefix(160))))
        }
        if let topics = json["RelatedTopics"] as? [[String: Any]] {
            hits.append(contentsOf: flatten(topics))
        }
        return (hits, false)
    }

    private static func flatten(_ topics: [[String: Any]]) -> [SearchHit] {
        var hits: [SearchHit] = []
        for topic in topics {
            if let nested = topic["Topics"] as? [[String: Any]] { hits.append(contentsOf: flatten(nested)); continue }
            guard let text = topic["Text"] as? String, let link = topic["FirstURL"] as? String, link.hasPrefix("http"), !text.isEmpty else { continue }
            let parts = text.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let title = parts.first ?? text
            let line = parts.count > 1 ? parts[1] : ""
            hits.append(SearchHit(title: String(title.prefix(80)), url: link, line: String(line.prefix(160))))
        }
        return hits
    }

    private static func braveHits(_ data: Data) -> [SearchHit] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let web = json["web"] as? [String: Any],
              let rows = web["results"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let title = row["title"] as? String, let link = row["url"] as? String, link.hasPrefix("http") else { return nil }
            let line = strip(row["description"] as? String ?? "")
            return SearchHit(title: title, url: link, line: String(line.prefix(160)))
        }
    }

    private static func strip(_ html: String) -> String {
        let noTags = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let quote = "&" + "quot;"
        let numbered = "&" + "#34;"
        let apos = "&" + "#039;"
        let amp = "&" + "amp;"
        let nbsp = "&" + "nbsp;"
        return noTags.replacingOccurrences(of: quote, with: "\"")
            .replacingOccurrences(of: numbered, with: "\"")
            .replacingOccurrences(of: apos, with: "'")
            .replacingOccurrences(of: amp, with: "&")
            .replacingOccurrences(of: nbsp, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func endpoint(_ base: String, _ items: [String: String]) -> URL? {
        var parts = URLComponents(string: base)
        parts?.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        return parts?.url
    }

    private static func get(_ url: URL, headers: [String: String]) async -> (Data, Int)? {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("VESPER-Nueva/0.10.12 (iOS; uso personal)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, value) in headers { req.setValue(value, forHTTPHeaderField: key) }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { return nil }
    }
}
