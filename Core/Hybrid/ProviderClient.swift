import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// La red. Sin caché, sin cookies, sin seguir desvíos. Nunca escribe en ningún registro lo que manda ni lo que recibe.
final class ProviderClient: NSObject, @unchecked Sendable {
    enum Part: Sendable {
        case head(status: Int, retryAfter: String?)
        case line(String)
        /// Cuerpo de una respuesta que no fue 200.
        case body(Data)
    }

    /// Cuánto se espera sin que llegue nada. Un modelo que piensa puede estar callado un rato.
    static let patience: TimeInterval = 120

    func stream(_ call: HTTPCall, auth: [String: String], patience: TimeInterval = ProviderClient.patience, whole: Bool = false) -> AsyncThrowingStream<Part, Error> {
        AsyncThrowingStream { continuation in
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.timeoutIntervalForRequest = patience
            config.timeoutIntervalForResource = 900
            let pipe = Pipe(continuation, whole: whole)
            let session = URLSession(configuration: config, delegate: pipe, delegateQueue: nil)
            var request = URLRequest(url: call.url, timeoutInterval: patience)
            request.httpMethod = call.method
            request.httpBody = call.body
            for (name, value) in call.headers { request.setValue(value, forHTTPHeaderField: name) }
            for (name, value) in auth { request.setValue(value, forHTTPHeaderField: name) }
            let task = session.dataTask(with: request)
            continuation.onTermination = { _ in
                task.cancel()
                session.invalidateAndCancel()
            }
            task.resume()
        }
    }

    /// Un pedido chico y entero, como la lista de modelos.
    func fetch(_ call: HTTPCall, auth: [String: String], name: String, kind: ProviderKind) async throws -> Data {
        var status = 0, wait: String?, lines: [String] = [], body = Data()
        do {
            for try await part in stream(call, auth: auth, patience: 30) {
                switch part {
                case .head(let code, let after): status = code; wait = after
                case .line(let line): lines.append(line)
                case .body(let data): body = data
                }
            }
        } catch let error as URLError { throw ProviderFailure.network(error.code, name: name) }
        guard status == 200 else { throw ProviderFailure.from(status: status, retryAfter: wait, body: body, name: name, kind: kind) }
        return Data(lines.joined(separator: "\n").utf8)
    }

    /// Un archivo entero, sin tocarle un byte: para el sonido.
    func download(_ call: HTTPCall, auth: [String: String], failed: (Int, Data) -> ProviderFailure, name: String, patience: TimeInterval = 40) async throws -> Data {
        var status = 0, body = Data()
        do {
            for try await part in stream(call, auth: auth, patience: patience, whole: true) {
                switch part {
                case .head(let code, _): status = code
                case .body(let data): body = data
                case .line: break
                }
            }
        } catch let error as URLError { throw ProviderFailure.network(error.code, name: name) }
        try Task.checkCancellation()
        guard status == 200 else { throw failed(status, body) }
        return body
    }

    private final class Pipe: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let out: AsyncThrowingStream<Part, Error>.Continuation
        private var status = 0
        private var buffer = Data()
        private static let most = 64_000_000
        private let whole: Bool

        init(_ out: AsyncThrowingStream<Part, Error>.Continuation, whole: Bool) {
            self.out = out
            self.whole = whole
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let http = response as? HTTPURLResponse
            status = http?.statusCode ?? 0
            out.yield(.head(status: status, retryAfter: http?.value(forHTTPHeaderField: "retry-after")))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard buffer.count + data.count <= Self.most else { dataTask.cancel(); return }
            buffer.append(data)
            guard status == 200, !whole else { return }
            // Se corta por renglón, en bytes: una letra con tilde puede llegar partida en dos.
            var start = buffer.startIndex
            while let end = buffer[start...].firstIndex(of: 0x0A) {
                yield(buffer[start..<end])
                start = buffer.index(after: end)
            }
            buffer = Data(buffer[start...])
        }

        private func yield(_ raw: Data) {
            let clean = raw.last == 0x0D ? raw.dropLast() : raw
            out.yield(.line(String(decoding: clean, as: UTF8.self)))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { out.finish(throwing: (error as? URLError) ?? URLError(.networkConnectionLost)) } else {
                if status == 200, !whole { if !buffer.isEmpty { yield(buffer) } } else { out.yield(.body(buffer)) }
                out.finish()
            }
            session.finishTasksAndInvalidate()
        }
    }
}
