import XCTest
@testable import VesperNuevaCore

final class HybridMoneyTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Argentina/Buenos_Aires")!
        return c
    }()
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func ledger() throws -> SpendLedger { try SpendLedger(path: ":memory:", calendar: calendar) }
    private func provider(_ kind: ProviderKind = .openai, billing: Billing = .prepaid) -> ProviderConfig {
        var p = ProviderConfig(kind: kind)
        p.billing = billing
        p.enabled = true
        return p
    }
    private func settings(_ perRequest: Double? = nil, _ daily: Double? = nil, _ monthly: Double? = nil) -> HybridSettings {
        var s = HybridSettings()
        s.budget = Budget(perRequest: perRequest.map(Money.usd), daily: daily.map(Money.usd), monthly: monthly.map(Money.usd))
        return s
    }
    private func ticket(_ r: Result<Int64, SpendBlock>, file: StaticString = #filePath, line: UInt = #line) -> Int64 {
        switch r { case .success(let id): return id; case .failure(let b): XCTFail(b.message, file: file, line: line); return -1 }
    }
    private func reason(_ r: Result<Int64, SpendBlock>) -> SpendBlock.Reason? { if case .failure(let b) = r { return b.reason }; return nil }

    func testCacheWritesKeepTheirSurchargeInLongPrompts() {
        var haiku = Price(input: .usd(0.10), output: .usd(0.50), cached: .usd(0.01), cacheWrite: .usd(0.125))
        haiku.longFrom = 100_000
        haiku.longInput = .usd(0.50)
        haiku.longCached = .usd(0.05)
        haiku.longOutput = .usd(2.50)
        XCTAssertEqual(haiku.cost(TokenUse(cacheWrite: 1_000_000)), .usd(0.625))
    }

    func testMoneyIsExact() {
        XCTAssertEqual(Money.perMillion(perToken: "0.00000035"), .usd(0.35))
        XCTAssertEqual(Money.perMillion(perToken: "0"), .zero)
        XCTAssertNil(Money.perMillion(perToken: "-1"))
        XCTAssertNil(Money.perMillion(perToken: "gratis"))
        XCTAssertEqual(Money.usd(4).times(tokens: 1_000_000), .usd(4))
        // Un token de un modelo barato no se redondea a cero.
        XCTAssertEqual(Money.usd(0.01).times(tokens: 1).nano, 10)
        XCTAssertEqual(Money(nano: 1).times(tokens: 1).nano, 1)
        XCTAssertGreaterThan(Money(nano: Int64.max / 2).times(tokens: 1000), .usd(1_000_000))
        XCTAssertEqual(Money.usd(0.0042).text, "US$ 0,0042")
        XCTAssertEqual(Money.usd(12.5).text, "US$ 12,50")
        XCTAssertEqual(Money.zero.text, "US$ 0,00")
        XCTAssertEqual(Money.parse("0,50"), .usd(0.5))
        XCTAssertEqual(Money.parse("US$ 3"), .usd(3))
        for bad in ["", "-2", "abc", "1.2.3", "1e9"] { XCTAssertNil(Money.parse(bad), bad) }
    }

    func testCachedTokensAreNotChargedTwice() {
        let price = Price(input: .usd(4), output: .usd(20), cached: .usd(0.2), cacheWrite: .usd(5))
        let cost = price.cost(TokenUse(input: 1000, cached: 200, cacheWrite: 50, output: 300))
        XCTAssertEqual(cost.nano, 4_000_000 + 40_000 + 250_000 + 6_000_000)
        XCTAssertGreaterThanOrEqual(price.worst(input: 1250, output: 300), cost)
    }

    func testLongRequestsCostMore() {
        let price = Price(input: .usd(2), output: .usd(6), cached: .usd(0.5), longFrom: 200_000, longInput: .usd(4), longOutput: .usd(12), longCached: .usd(1))
        XCTAssertEqual(price.cost(TokenUse(input: 199_999, output: 1000)), Money.usd(2).times(tokens: 199_999) + Money.usd(6).times(tokens: 1000))
        // Lo que ya estaba en la caché también cuenta para llegar al umbral.
        XCTAssertEqual(price.cost(TokenUse(input: 150_000, cached: 50_000, output: 1000)), Money.usd(4).times(tokens: 150_000) + Money.usd(1).times(tokens: 50_000) + Money.usd(12).times(tokens: 1000))
        XCTAssertGreaterThanOrEqual(price.worst(input: 200_000, output: 1000), price.cost(TokenUse(input: 200_000, output: 1000)))
    }

    func testNothingLeavesWithoutABalance() throws {
        let book = try ledger(), p = provider()
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil)), .noFunds)
        // Un crédito sin comprobar no es saldo.
        try book.save(Fund(provider: p.id, kind: .monthly, amount: .usd(100), starts: Date(timeIntervalSinceNow: -60), confirmed: false))
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil)), .noFunds)
        // Uno que empieza mañana, tampoco.
        try book.save(Fund(provider: p.id, kind: .promo, amount: .usd(5), starts: Date(timeIntervalSinceNow: 86_400)))
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil)), .noFunds)
        try book.save(Fund(provider: p.id, amount: .usd(0.015), starts: Date(timeIntervalSinceNow: -60)))
        _ = ticket(book.reserve(p, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil))
        // La primera sigue en curso: lo apartado ya no está disponible.
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil)), .notEnough)
    }

    func testCapsHoldWhileAQueryIsOpenAndAfterACrash() throws {
        let path = NSTemporaryDirectory() + "gastos-\(UUID().uuidString).sqlite"
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        let p = provider(), now = Date()
        do {
            let book = try SpendLedger(path: path, calendar: calendar)
            try book.save(Fund(provider: p.id, amount: .usd(50), starts: now.addingTimeInterval(-3600)))
            _ = ticket(book.reserve(p, model: "m", ceiling: .usd(0.6), settings: settings(nil, 1), thread: "t", message: "a", now: now))
            XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.6), settings: settings(nil, 1), thread: "t", message: "b", now: now)), .daily)
        }
        // La app se cerró en el medio: lo apartado sigue contando.
        let again = try SpendLedger(path: path, calendar: calendar)
        XCTAssertEqual(again.recent().first?.state, .ceiling)
        XCTAssertEqual(again.today(now: now).cost, .usd(0.6))
        XCTAssertEqual(reason(again.reserve(p, model: "m", ceiling: .usd(0.6), settings: settings(nil, 1), thread: "t", message: "c", now: now)), .daily)
        XCTAssertEqual(again.slots(of: p.id, now: now).first?.left, .usd(49.4))
    }

    func testEveryCapBlocks() throws {
        let book = try ledger(), now = date(2027, 1, 15)
        var p = provider()
        try book.save(Fund(provider: p.id, amount: .usd(500), starts: date(2026, 12, 1)))
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.2), settings: settings(0.1), thread: nil, message: nil, now: now)), .perRequest)
        p.budget.perRequest = .usd(0.05)
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.06), settings: settings(), thread: nil, message: nil, now: now)), .perRequest)
        p.budget = Budget(daily: .usd(1), monthly: .usd(2))
        let yesterday = ticket(book.reserve(p, model: "m", ceiling: .usd(0.9), settings: settings(), thread: nil, message: nil, now: date(2027, 1, 14)))
        book.settle(yesterday, state: .counted, cost: .usd(0.9), use: TokenUse())
        let today = ticket(book.reserve(p, model: "m", ceiling: .usd(0.9), settings: settings(), thread: nil, message: nil, now: now))
        book.settle(today, state: .counted, cost: .usd(0.9), use: TokenUse())
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.2), settings: settings(), thread: nil, message: nil, now: now)), .daily)
        // Mañana el día está limpio, pero el mes no.
        XCTAssertEqual(reason(book.reserve(p, model: "m", ceiling: .usd(0.3), settings: settings(), thread: nil, message: nil, now: date(2027, 1, 16))), .monthly)
        // El mes que viene se puede otra vez.
        _ = ticket(book.reserve(p, model: "m", ceiling: .usd(0.3), settings: settings(), thread: nil, message: nil, now: date(2027, 2, 1)))
        // Los topes generales suman a todos.
        let other = provider(.cerebras)
        try book.save(Fund(provider: other.id, amount: .usd(500), starts: date(2026, 12, 1)))
        XCTAssertEqual(reason(book.reserve(other, model: "m", ceiling: .usd(0.3), settings: settings(nil, 1), thread: nil, message: nil, now: now)), .daily)
    }

    func testPayLaterNeedsACapAndFreePlansDoNotSpend() throws {
        let book = try ledger()
        var later = provider(.groq, billing: .postpaid)
        XCTAssertEqual(reason(book.reserve(later, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil)), .needsCap)
        later.budget.monthly = .usd(1)
        _ = ticket(book.reserve(later, model: "m", ceiling: .usd(0.01), settings: settings(), thread: nil, message: nil))
        _ = ticket(book.reserve(provider(.groq, billing: .free), model: "m", ceiling: .zero, settings: settings(0, 0, 0), thread: nil, message: nil))
    }

    func testMonthlyCreditDoesNotAccumulate() {
        let fund = Fund(provider: "a", kind: .monthly, amount: .usd(100), starts: date(2027, 1, 6, 9))
        let charges = [FundBook.Charge(at: date(2027, 1, 10), amount: .usd(30)), FundBook.Charge(at: date(2027, 2, 10), amount: .usd(5)), FundBook.Charge(at: date(2027, 1, 2), amount: .usd(99))]
        func left(_ now: Date) -> FundSlot? { FundBook.slots([fund], charges: charges.filter { $0.at <= now }, now: now, calendar: calendar).first }
        XCTAssertNil(left(date(2027, 1, 5)), "todavía no empezó")
        XCTAssertEqual(left(date(2027, 1, 20))?.left, .usd(70), "lo gastado antes de que empiece no cuenta")
        XCTAssertEqual(left(date(2027, 1, 20))?.until, date(2027, 2, 6, 9))
        XCTAssertEqual(left(date(2027, 2, 7))?.left, .usd(100), "arranca entero y no suma lo que sobró")
        XCTAssertEqual(left(date(2027, 2, 20))?.left, .usd(95))
    }

    func testTheCreditThatExpiresFirstIsSpentFirst() {
        let soon = Fund(provider: "a", kind: .promo, label: "vence", amount: .usd(5), starts: date(2027, 1, 1), ends: date(2027, 1, 20))
        let forever = Fund(provider: "a", amount: .usd(10), starts: date(2027, 1, 1))
        let slots = FundBook.slots([forever, soon], charges: [.init(at: date(2027, 1, 5), amount: .usd(7))], now: date(2027, 1, 6), calendar: calendar)
        XCTAssertEqual(slots.map(\.left), [.zero, .usd(8)])
        XCTAssertEqual(slots.first?.fund.label, "vence")
        // Vencida, no cuenta más.
        XCTAssertEqual(FundBook.slots([forever, soon], charges: [], now: date(2027, 1, 21), calendar: calendar).map(\.left), [.usd(10)])
    }

    func testSumsExportAndAlerts() throws {
        let book = try ledger(), p = provider(), now = Date()
        try book.save(Fund(provider: p.id, label: "Promo", amount: .usd(1), starts: now.addingTimeInterval(-9000), ends: now.addingTimeInterval(3 * 86_400)))
        let id = ticket(book.reserve(p, model: "gpt-6-luna", ceiling: .usd(0.9), settings: settings(nil, 1), thread: "charla", message: "r1", now: now))
        book.settle(id, state: .reported, cost: .usd(0.85), use: TokenUse(input: 10, cached: 5, output: 20), firstMs: 300, totalMs: 1300)
        book.settle(id, state: .void, cost: .zero, use: TokenUse())
        XCTAssertEqual(book.thread("charla").cost, .usd(0.85), "una consulta cerrada no se reescribe")
        XCTAssertEqual(book.today(p.id, now: now).output, 20)
        XCTAssertEqual(book.daily(days: 7, now: now).last?.cost, .usd(0.85))
        XCTAssertEqual(book.topThreads(now: now).first?.id, "charla")
        XCTAssertEqual(book.speed(p.id, "gpt-6-luna")?.perSecond ?? 0, 20, accuracy: 0.01)
        var s = settings(nil, 1)
        s.providers = [p]
        let alerts = book.alerts(s, now: now).joined(separator: "\n")
        XCTAssertTrue(alerts.contains("tu tope de hoy"), alerts)
        XCTAssertTrue(alerts.contains("vence en"), alerts)
        XCTAssertTrue(alerts.contains("le quedan US$ 0,150 de US$ 1,00"), alerts)
        let csv = book.csv(names: [p.id: "OpenAI"])
        XCTAssertEqual(csv.split(separator: "\n").count, 2)
        XCTAssertTrue(csv.contains("OpenAI,gpt-6-luna"))
        book.remember("lista", ["a", "b"])
        XCTAssertEqual(book.recall("lista", as: [String].self)?.value, ["a", "b"])
    }

    func testTheAnswerIsShortenedToFitTheCap() {
        let model = ModelInfo(id: "claude-opus-5-6", name: "Opus", context: 1_000_000, maxOutput: 128_000, price: Price(input: .usd(4), output: .usd(20), cacheWrite: .usd(5)), efforts: [.low], thinks: true)
        let prompt = RemotePrompt(system: String(repeating: "a", count: 3000), turns: [PromptMessage(role: .user, content: "hola")])
        var s = settings(0.15)
        func quote(_ info: ModelInfo = model, _ effort: Effort? = .low) -> Result<SpendQuote, SpendBlock> { SpendQuote.make(provider(.anthropic), info, prompt: prompt, answer: 4096, effort: effort, settings: s) }
        guard case .success(let q) = quote() else { return XCTFail("tenía que entrar") }
        XCTAssertLessThanOrEqual(q.ceiling, .usd(0.15))
        XCTAssertTrue(q.trimmed)
        XCTAssertGreaterThan(q.maxOutput, 6000)
        s.budget.perRequest = .usd(0.02)
        guard case .failure(let b) = quote() else { return XCTFail("no tenía que entrar") }
        XCTAssertEqual(b.reason, .perRequest)
        // Sin precio no hay forma de respetar un tope.
        var unknown = model
        unknown.price = nil
        guard case .failure(let none) = quote(unknown) else { return XCTFail("sin precio no se manda") }
        XCTAssertEqual(none.reason, .noPrice)
        // Si el proveedor no frena lo que piensa, se aparta bastante más.
        s.budget.perRequest = nil
        var loose = model
        loose.capsThinking = false
        guard case .success(let big) = quote(loose), case .success(let tight) = quote() else { return XCTFail("") }
        XCTAssertGreaterThan(big.ceiling, tight.ceiling + .usd(0.4))
    }
}
