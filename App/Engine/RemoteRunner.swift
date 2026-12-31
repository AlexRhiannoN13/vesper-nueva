import Foundation
import Security

/// La clave del servidor, si pide una. Vive en el Llavero de este iPhone.
enum RemoteKey {
    /// Una clave por servidor: si se cambia la dirección, la del anterior no va al nuevo.
    static func place(_ address: String) -> String? {
        guard let url = try? RemoteAsk.endpoint(address), let host = url.host else { return nil }
        return "\(url.scheme ?? "")://\(host.lowercased()):\(url.port ?? 0)"
    }

    private static func query(_ place: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.redskystudios.vespernueva.servidor", kSecAttrAccount as String: place]
    }

    static func save(_ value: String, for address: String) -> Bool {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let place = place(address) else { return false }
        clear(for: address)
        guard clean.count >= 4 else { return false }
        var item = query(place)
        item[kSecValueData as String] = Data(clean.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func clear(for address: String) { if let place = place(address) { SecItemDelete(query(place) as CFDictionary) } }

    static func value(for address: String) -> String? {
        guard let place = place(address) else { return nil }
        var ask = query(place)
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(ask as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum RemoteRunner {
    /// Manda exactamente `draft` y va entregando la respuesta. Sin caché, sin cookies y sin seguir desvíos a otro lugar.
    static func ask(_ draft: RemoteDraft, settings: RemoteSettings, cancel: CancelFlag, onText: @escaping @MainActor (String) -> Void) async throws -> String {
        var request = URLRequest(url: try RemoteAsk.endpoint(settings.address), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = RemoteKey.value(for: settings.address) { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try RemoteAsk.body(draft, model: settings.model)
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw VesperError("servidor_\(status)", RemoteAsk.explain(status: status, host: draft.host)) }
            var out = ""
            lines: for try await line in bytes.lines {
                if cancel.isCancelled { break }
                switch RemoteAsk.piece(line) {
                case .text(let more):
                    out += more
                    let seen = ReplySanitizer.parse(out, streaming: true).visible
                    await onText(seen)
                case .failed(let why): throw VesperError("servidor_error", "\(draft.host) dijo: \(String(why.prefix(160)))")
                case .done: break lines
                case .nothing: continue
                }
            }
            return ReplySanitizer.parse(out, streaming: false).visible
        } catch let error as VesperError {
            throw error
        } catch {
            throw VesperError("servidor_sin_respuesta", "No pude hablar con \(draft.host). ¿Está prendido y en la misma red?")
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
