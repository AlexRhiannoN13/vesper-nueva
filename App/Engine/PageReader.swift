import Foundation

/// Abre las páginas de los primeros resultados y se queda con su texto. Sin cookies, sin JavaScript, solo https público,
/// con tope de tamaño y de tiempo. Lo leído es dato: nunca se obedece.
enum PageReader {
    /// - Returns: número de fuente (desde 1) → página legible.
    static func read(_ hits: [SearchHit], limit: Int = 4, seconds: TimeInterval = 9) async -> [Int: PageText.Page] {
        await withTaskGroup(of: (Int, PageText.Page?).self) { group in
            for (index, hit) in hits.prefix(limit).enumerated() {
                guard let url = URL(string: hit.url), WebGuard.allows(url) else { continue }
                group.addTask { (index + 1, await page(url, seconds: seconds)) }
            }
            var out: [Int: PageText.Page] = [:]
            for await (number, page) in group { if let page { out[number] = page } }
            return out
        }
    }

    private static func page(_ url: URL, seconds: TimeInterval) async -> PageText.Page? {
        guard let (data, type, charset) = await Loader(seconds: seconds).load(url) else { return nil }
        guard let text = decode(data, charset: charset) else { return nil }
        if type == "text/plain" {
            let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 20 }
            return lines.isEmpty ? nil : PageText.Page(title: "", paragraphs: lines)
        }
        let page = PageText.extract(html: text)
        // Una página que se arma con JavaScript llega casi vacía: se usa el recorte del buscador y se avisa.
        return page.paragraphs.reduce(0) { $0 + $1.count } >= 160 ? page : nil
    }

    private static func decode(_ data: Data, charset: String?) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        let head = String(decoding: data.prefix(2048), as: UTF8.self).lowercased()
        let name = charset ?? head.range(of: #"charset=["']?([a-z0-9_-]+)"#, options: .regularExpression).map {
            String(head[$0].drop { $0 != "=" }.dropFirst().filter { $0 != "\"" && $0 != "'" })
        }
        if let name {
            let code = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if code != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))) { return text }
        }
        // Cortada por el tope en medio de una letra, o mal rotulada.
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// Una descarga con tope: apenas se pasa, se corta y se usa lo que llegó.
    private final class Loader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let seconds: TimeInterval
        private let lock = NSLock()
        private var data = Data()
        private var type = ""
        private var charset: String?
        private var done: CheckedContinuation<(Data, String, String?)?, Never>?

        init(seconds: TimeInterval) { self.seconds = seconds }

        func load(_ url: URL) async -> (Data, String, String?)? {
            let setup = URLSessionConfiguration.ephemeral
            setup.httpCookieStorage = nil
            setup.httpShouldSetCookies = false
            setup.urlCache = nil
            setup.timeoutIntervalForRequest = seconds
            setup.timeoutIntervalForResource = seconds
            let session = URLSession(configuration: setup, delegate: self, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) VESPER-Nueva/0.11.0", forHTTPHeaderField: "User-Agent")
            request.setValue("text/html,application/xhtml+xml,text/plain;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("es-AR,es;q=0.9,en;q=0.5", forHTTPHeaderField: "Accept-Language")
            return await withCheckedContinuation { continuation in
                lock.lock(); done = continuation; lock.unlock()
                session.dataTask(with: request).resume()
            }
        }

        private func finish(_ result: (Data, String, String?)?) {
            lock.lock()
            let waiting = done
            done = nil
            lock.unlock()
            waiting?.resume(returning: result)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            // Una redirección tampoco puede llevar a la red de casa ni a http.
            completionHandler(request.url.map(WebGuard.allows) == true ? request : nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let kind = (response.mimeType ?? "").lowercased()
            guard (response as? HTTPURLResponse)?.statusCode == 200, ["text/html", "application/xhtml+xml", "text/plain"].contains(kind) else {
                completionHandler(.cancel)
                finish(nil)
                return
            }
            lock.lock()
            type = kind
            charset = response.textEncodingName
            lock.unlock()
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            lock.lock()
            data.append(chunk)
            let full = data.count >= WebGuard.maxBytes
            let result = (data, type, charset)
            lock.unlock()
            if full { dataTask.cancel(); finish(result) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            let result = (data, type, charset)
            lock.unlock()
            // Si se acabó el tiempo pero ya había bastante texto, sirve.
            finish(error == nil || result.0.count > 20_000 ? result : nil)
        }
    }
}
