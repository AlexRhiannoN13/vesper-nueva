import Foundation

/// «Otro modelo» con el mismo control de gasto que los proveedores. En tu red, o si dijiste que no cobra, sigue como siempre.
extension RemoteSettings {
    static let account = "otro-modelo"

    private var host: String { (try? RemoteAsk.endpoint(address))?.host ?? "" }
    /// Está afuera de tu red y nadie dijo que sea gratis: se cuenta.
    var charges: Bool { !RemoteAsk.isLocal(host) && free != true }

    /// El mismo servidor, visto como un proveedor que cobra después: lo frenan los topes generales.
    func provider(_ general: Budget) -> ProviderConfig {
        var out = ProviderConfig(kind: .custom, id: Self.account, name: host, address: (try? RemoteAsk.endpoint(address))?.absoluteString ?? address)
        out.enabled = true
        out.billing = .postpaid
        out.budget.monthly = general.monthly
        return out
    }

    /// Lo que se mandaría y lo máximo que puede costar. Falla con el motivo si no se sabe el precio o no entra en un tope.
    func attempt(_ draft: RemoteDraft, settings: HybridSettings, ledger: SpendLedger) -> Result<HybridAttempt, SpendBlock> {
        let account = provider(settings.budget), id = model.isEmpty ? "default" : model
        guard let priceIn, let priceOut else {
            return .failure(SpendBlock(reason: .noPrice, message: "\(draft.host) está en internet. En Agentes, «Otro modelo», escribí cuánto cobra o marcá que no cobra: sin eso no lo mando."))
        }
        let info = ModelInfo(id: id, name: id, price: Price(input: priceIn, output: priceOut, source: .person))
        let prompt = RemotePrompt(system: RemoteAsk.system, turns: RemotePrompt.tidy(draft.messages))
        var sent = SentReceipt()
        sent.history = draft.messages.count - 1
        sent.tokens = prompt.roughTokens
        switch SpendQuote.make(account, info, prompt: prompt, answer: 1500, effort: nil, settings: settings) {
        case .failure(let block): return .failure(block)
        case .success(let quote):
            if let block = ledger.check(account, ceiling: quote.ceiling, settings: settings) { return .failure(block) }
            return .success(HybridAttempt(provider: account, model: info, prompt: prompt, sent: sent, effort: nil, quote: quote))
        }
    }
}

/// Cuánto se le pide que piense, sin que eso pueda pasarse del tope.
enum ThinkingRule {
    enum Choice: Equatable, Sendable {
        /// `lowered`: se le pidió menos de lo elegido para que el tope se cumpla.
        case send(Effort?, lowered: Bool)
        case refuse
    }

    static func choose(_ model: ModelInfo, wanted: Effort?, loose: Bool) -> Choice {
        let open = !model.capsThinking && (model.thinks ?? true) && wanted != Effort.none
        guard open, !loose else { return .send(wanted, lowered: false) }
        return model.least == Effort.none ? .send(Effort.none, lowered: true) : .refuse
    }
}

/// Lo que OpenRouter cuenta de una clave común. Es de esa clave, no el saldo de la cuenta.
struct KeyLimit: Codable, Equatable, Sendable {
    var limit: Money?
    var remaining: Money?
    var month: Money?

    static func parse(_ data: Data) -> KeyLimit? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let info = json["data"] as? [String: Any] else { return nil }
        func money(_ key: String) -> Money? { (info[key] as? NSNumber).map { .usd($0.doubleValue) } }
        let out = KeyLimit(limit: money("limit"), remaining: money("limit_remaining"), month: money("usage_monthly"))
        return out.limit == nil && out.remaining == nil && out.month == nil ? nil : out
    }

    var line: String {
        let used = month.map { " Usó \($0.text) este mes." } ?? ""
        guard let remaining else { return "Esa clave no tiene un límite puesto en OpenRouter." + used }
        return "A esa clave le quedan \(remaining.text)" + (limit.map { " de \($0.text)" } ?? "") + "." + used
    }
}
