import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Por qué no contestó un proveedor, dicho para la persona, y si pudo haber cobrado.
struct ProviderFailure: Error, Equatable, Sendable {
    enum Reason: String, Sendable {
        case badKey, noCredit, spendLimit, rateLimit, overloaded, badRequest, notFound, forbidden, offline, unreachable, lost, timeout, empty, cancelled, unknown
    }
    /// Qué se sabe del cobro cuando algo falla.
    enum Charge: String, Sendable {
        /// El proveedor lo rechazó antes de empezar.
        case none
        /// Pudo haber trabajado: se cuenta lo máximo hasta saber.
        case unknown
    }
    var reason: Reason
    var charge: Charge
    var message: String
    /// Para el diagnóstico: corto y sin texto libre.
    var code: String
    var retryAfter: Int? = nil

    /// Conviene no volver a intentarlo por un rato.
    var cooldown: TimeInterval {
        switch reason {
        case .rateLimit: return TimeInterval(min(3600, max(20, retryAfter ?? 60)))
        case .overloaded, .unreachable, .timeout, .lost: return 60
        case .noCredit, .spendLimit, .badKey, .forbidden: return 1800
        default: return 0
        }
    }

    /// Lo que respondió el servidor con un código que no es 200.
    static func from(status: Int, retryAfter: String?, body: Data, name: String, kind: ProviderKind) -> ProviderFailure {
        let said = Said(body)
        let low = (said.code + " " + said.message).lowercased()
        let wait = retryAfter.flatMap { Double($0) }.map { Int($0.rounded(.up)) }
        func make(_ reason: Reason, _ text: String, charge: Charge = .none) -> ProviderFailure {
            ProviderFailure(reason: reason, charge: charge, message: text, code: "http_\(status)", retryAfter: wait)
        }
        let broke = ["credit balance is too low", "credit_balance", "insufficient_quota", "insufficient credit", "payment required", "billing_not_active", "payment_required", "exhausted its credits", "no credits"]
        let capped = ["spend_limit", "spend limit", "usage_limit_exceeded", "blocked_api_access", "spending limit"]
        if capped.contains(where: low.contains) { return make(.spendLimit, "\(name) dice que se llegó al tope de gasto que tiene puesto tu cuenta.") }
        if status == 402 || broke.contains(where: low.contains) { return make(.noCredit, "\(name) dice que no queda saldo.") }
        let wrongKey = status == 401 || low.contains("api_key_invalid") || low.contains("api key not valid") || (status == 400 && (low.contains("incorrect api key") || low.contains("invalid api key")))
        if wrongKey { return make(.badKey, "\(name) no aceptó la clave. Revisala en Proveedores.") }
        switch status {
        case 403: return make(.forbidden, "\(name) no permite esto con tu clave." + said.tail, charge: kind == .xai ? .unknown : .none)
        case 404: return make(.notFound, "\(name) no encontró ese modelo." + said.tail)
        case 408, 504, 524: return make(.timeout, "\(name) tardó demasiado.", charge: .unknown)
        case 429: return make(.rateLimit, "\(name) pide esperar: se llegó al límite de pedidos." + (wait.map { " Probá en \($0) s." } ?? ""))
        case 500, 503, 529: return make(.overloaded, "\(name) está saturado o con problemas (\(status)).")
        case 400..<500: return make(.badRequest, "\(name) no aceptó el pedido (\(status))." + said.tail)
        case 300..<400: return make(.forbidden, "\(name) quiso mandar tu mensaje a otra dirección. No lo seguí.")
        default: return make(.overloaded, "\(name) tuvo un problema (\(status)).", charge: .unknown)
        }
    }

    /// Un servidor propio puede repetir la clave en su error, y su forma no se conoce: si aparece un pedazo, se saca lo que dijo.
    func hiding(_ secret: String?) -> ProviderFailure {
        guard let secret, !secret.isEmpty, let from = message.range(of: " Dijo: «") else { return self }
        let said = message[from.lowerBound...], letters = Array(secret), size = min(6, letters.count)
        guard (0...(letters.count - size)).contains(where: { said.contains(String(letters[$0..<($0 + size)])) }) else { return self }
        var clean = self
        clean.message = String(message[..<from.lowerBound])
        return clean
    }

    /// Un error en el medio de la respuesta, con el 200 ya dado.
    static func midway(_ raw: Any?, name: String) -> ProviderFailure {
        let said = Said(object: raw)
        let low = (said.code + " " + said.message).lowercased()
        let reason: Reason = low.contains("overload") || low.contains("unavailable") ? .overloaded : low.contains("rate") ? .rateLimit : low.contains("credit") || low.contains("quota") ? .noCredit : .unknown
        return ProviderFailure(reason: reason, charge: .unknown, message: "\(name) cortó la respuesta." + said.tail, code: "corte_" + reason.rawValue.lowercased())
    }

    static func network(_ code: URLError.Code, name: String) -> ProviderFailure {
        func make(_ reason: Reason, _ charge: Charge, _ text: String) -> ProviderFailure {
            ProviderFailure(reason: reason, charge: charge, message: text, code: "red_\(abs(code.rawValue))")
        }
        switch code {
        // No llegó a salir: no pudo cobrar.
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive: return make(.offline, .none, "No hay conexión a internet.")
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return make(.unreachable, .none, "No pude llegar a \(name).")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
             .appTransportSecurityRequiresSecureConnection:
            return make(.unreachable, .none, "La conexión con \(name) no es segura. No mandé nada.")
        case .timedOut: return make(.timeout, .unknown, "\(name) tardó demasiado.")
        case .cancelled: return make(.cancelled, .unknown, "Detuviste la respuesta.")
        default: return make(.lost, .unknown, "Se cortó la conexión con \(name).")
        }
    }

    /// Lo que dijo el servidor, limpio: puede repetir un pedazo de la clave.
    private struct Said {
        var code = ""
        var message = ""
        init(_ body: Data) { self.init(object: (try? JSONSerialization.jsonObject(with: body.prefix(65_536))) ?? String(decoding: body.prefix(300), as: UTF8.self)) }
        init(object: Any?) {
            var node = object
            if let list = node as? [Any] { node = list.first }
            if let dict = node as? [String: Any], let inner = dict["error"] { node = inner }
            if let text = node as? String { message = text } else if let dict = node as? [String: Any] {
                message = dict["message"] as? String ?? ""
                let meta = dict["metadata"] as? [String: Any], details = dict["details"] as? [[String: Any]]
                code = [dict["code"], dict["type"], dict["status"], meta?["error_type"], (dict["details"] as? [String: Any])?["error_code"]].compactMap { $0 as? String }.joined(separator: " ")
                code += " " + (details ?? []).compactMap { $0["reason"] as? String }.joined(separator: " ")
            }
        }
        /// Solo si es corto, sin etiquetas y sin nada que parezca una clave.
        var tail: String {
            let line = message.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty, !line.contains("<"), !SecretGuard.isSecret(line), line.range(of: #"(?i)\b(sk|xai|gsk|csk|aiza)[-_A-Za-z0-9*]{6,}"#, options: .regularExpression) == nil else { return "" }
            return " Dijo: «\(line.prefix(160))»."
        }
    }
}
