import Foundation

/// Por qué no se puede gastar. Lo lee la persona.
struct SpendBlock: Error, Equatable, Sendable {
    enum Reason: String, Sendable { case noPrice, noFunds, notEnough, needsCap, perRequest, daily, monthly, ledger }
    var reason: Reason
    var message: String
}

/// Una consulta anotada.
struct SpendEntry: Equatable, Identifiable, Sendable {
    enum State: String, Sendable {
        /// En curso: cuenta el máximo.
        case open
        /// El proveedor informó lo que cobró.
        case reported
        /// Calculado con los tokens que informó y el precio.
        case counted
        /// No se supo cuánto fue: queda el máximo posible.
        case ceiling
        /// No se cobró.
        case void

        var title: String {
            switch self {
            case .open: return "en curso"
            case .reported: return "informado"
            case .counted: return "calculado"
            case .ceiling: return "máximo posible"
            case .void: return "sin costo"
            }
        }
    }
    var id: Int64
    var at: Date
    var provider: String
    var model: String
    var thread: String?
    var message: String?
    var mode: String
    var state: State
    var cost: Money
    var use: TokenUse
    var firstMs: Int?
    var totalMs: Int?
}

/// El libro de gastos. Antes de mandar algo se aparta lo máximo que puede salir; si no entra en los topes, no se manda.
/// Después se anota lo real. Si no se sabe, queda lo máximo: el tope se cumple aunque se corte la conexión o la app se cierre.
/// Va en un archivo aparte de las charlas: volver a una versión anterior de VESPER no lo toca.
final class SpendLedger: @unchecked Sendable {
    static let fileName = "hibrido.sqlite"

    private let db: Database
    private let queue = DispatchQueue(label: "vesper.gastos")
    let calendar: Calendar

    init(path: String, calendar: Calendar = .current) throws {
        db = try Database(path: path)
        self.calendar = calendar
        _ = try? db.rows("PRAGMA journal_mode=WAL")
        // FULL: lo apartado tiene que estar en el disco antes de que salga el pedido.
        try db.script("PRAGMA synchronous=FULL;")
        try db.transaction {
            try db.script("""
            CREATE TABLE IF NOT EXISTS entries(
                id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL, thread TEXT, message TEXT,
                mode TEXT NOT NULL, state TEXT NOT NULL, cost INTEGER NOT NULL, input INTEGER NOT NULL DEFAULT 0, cached INTEGER NOT NULL DEFAULT 0,
                cache_write INTEGER NOT NULL DEFAULT 0, output INTEGER NOT NULL DEFAULT 0, reasoning INTEGER NOT NULL DEFAULT 0, first_ms INTEGER, total_ms INTEGER);
            CREATE INDEX IF NOT EXISTS entries_by_date ON entries(at);
            CREATE INDEX IF NOT EXISTS entries_by_thread ON entries(thread);
            CREATE TABLE IF NOT EXISTS funds(id TEXT PRIMARY KEY, provider TEXT NOT NULL, json TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS notes(key TEXT PRIMARY KEY, value TEXT NOT NULL, at REAL NOT NULL) WITHOUT ROWID;
            """)
        }
        // Desde la 0.16: a qué tarea y a qué agente corresponde. Una versión anterior ignora estas columnas.
        let columns = Set(try db.rows("PRAGMA table_info(entries)").compactMap { $0[1].text })
        for name in ["task", "agent"] where !columns.contains(name) { try db.script("ALTER TABLE entries ADD COLUMN \(name) TEXT;") }
        try db.script("CREATE INDEX IF NOT EXISTS entries_by_task ON entries(task);")
        // Si la app se cerró con una consulta en curso, no se sabe cuánto fue.
        try db.run("UPDATE entries SET state='ceiling' WHERE state='open'")
    }

    private func sync<T>(_ body: () throws -> T) rethrows -> T { try queue.sync(execute: body) }

    // MARK: Apartar y anotar

    /// Aparta `ceiling` si entra en todos los topes. Todo o nada, y de a uno por vez.
    func reserve(_ provider: ProviderConfig, model: String, ceiling: Money, settings: HybridSettings, thread: String?, message: String?, task: String? = nil, agent: String? = nil, now: Date = Date()) -> Result<Int64, SpendBlock> {
        sync {
            do {
                return try db.transaction {
                    if let block = try block(provider, ceiling: ceiling, settings: settings, now: now) { return .failure(block) }
                    try db.run("INSERT INTO entries(at,provider,model,thread,message,mode,state,cost,task,agent) VALUES(?,?,?,?,?,?,'open',?,?,?)",
                               [.real(now.timeIntervalSinceReferenceDate), .text(provider.id), .text(model), .optional(thread), .optional(message), .text(settings.mode.rawValue), .int(ceiling.nano), .optional(task), .optional(agent)])
                    guard let id = try db.scalar("SELECT last_insert_rowid()")?.int else { throw VesperError("gastos", "") }
                    return .success(id)
                }
            } catch {
                return .failure(SpendBlock(reason: .ledger, message: "No pude anotar el gasto, así que no mandé nada."))
            }
        }
    }

    /// Lo mismo sin apartar: sirve para mostrar y para elegir.
    func check(_ provider: ProviderConfig, ceiling: Money, settings: HybridSettings, now: Date = Date()) -> SpendBlock? {
        sync {
            do { return try block(provider, ceiling: ceiling, settings: settings, now: now) }
            catch { return SpendBlock(reason: .ledger, message: "No pude leer el registro de gastos.") }
        }
    }

    private func block(_ provider: ProviderConfig, ceiling: Money, settings: HybridSettings, now: Date) throws -> SpendBlock? {
        let name = provider.name
        if provider.billing == .postpaid, provider.budget.monthly == nil { return SpendBlock(reason: .needsCap, message: "\(name) cobra después. Ponele un tope mensual para usarlo.") }
        if provider.billing == .prepaid, ceiling > .zero {
            let slots = try slots(provider.id, now: now)
            // Sin saldo anotado, si la persona lo permitió, mandan los topes. Con saldo anotado, se respeta siempre.
            let trusted = slots.isEmpty && provider.unfunded
            if trusted, provider.budget.monthly ?? settings.budget.monthly == nil { return SpendBlock(reason: .needsCap, message: "Para usar \(name) sin anotar el saldo hace falta un tope por mes.") }
            guard !slots.isEmpty || trusted else { return SpendBlock(reason: .noFunds, message: "Falta anotar el saldo de \(name).") }
            let left = slots.reduce(Money.zero) { $0 + $1.left }
            if !trusted, left < ceiling { return SpendBlock(reason: .notEnough, message: "En \(name) quedan \(max(.zero, left).text) y esta consulta podría llegar a \(ceiling.text).") }
        }
        guard ceiling > .zero else { return nil }
        for (cap, whose) in [(provider.budget.perRequest, " en \(name)"), (settings.budget.perRequest, "")] {
            if let cap, ceiling > cap { return SpendBlock(reason: .perRequest, message: "Esta consulta podría costar \(ceiling.text) y tu tope por consulta\(whose) es \(cap.text).") }
        }
        let today = calendar.startOfDay(for: now), month = calendar.dateInterval(of: .month, for: now)?.start ?? today
        for (from, period, own, all) in [(today, "de hoy", provider.budget.daily, settings.budget.daily), (month, "del mes", provider.budget.monthly, settings.budget.monthly)] {
            for (cap, scope, whose) in [(own, provider.id as String?, " en \(name)"), (all, nil, "")] {
                guard let cap else { continue }
                let spent = try spent(since: from, provider: scope)
                if spent + ceiling > cap {
                    return SpendBlock(reason: from == today && period == "de hoy" ? .daily : .monthly,
                                      message: "Llegaría al tope \(period)\(whose): llevás \(spent.text) de \(cap.text) y esta consulta podría costar \(ceiling.text).")
                }
            }
        }
        return nil
    }

    /// Anota lo que pasó de verdad. Una consulta ya cerrada no se vuelve a tocar.
    func settle(_ id: Int64, state: SpendEntry.State, cost: Money, use: TokenUse, firstMs: Int? = nil, totalMs: Int? = nil) {
        sync {
            _ = try? db.run("UPDATE entries SET state=?,cost=?,input=?,cached=?,cache_write=?,output=?,reasoning=?,first_ms=?,total_ms=? WHERE id=? AND state='open'",
                            [.text(state.rawValue), .int(max(0, cost.nano)), .int(Int64(use.input)), .int(Int64(use.cached)), .int(Int64(use.cacheWrite)), .int(Int64(use.output)),
                             .int(Int64(use.reasoning)), .optional(firstMs), .optional(totalMs), .int(id)])
        }
    }

    // MARK: Fondos

    func funds(_ provider: String? = nil) -> [Fund] {
        sync { (try? readFunds(provider)) ?? [] }
    }
    private func readFunds(_ provider: String?) throws -> [Fund] {
        let rows = try provider.map { try db.rows("SELECT json FROM funds WHERE provider=? ORDER BY rowid", [.text($0)]) } ?? db.rows("SELECT json FROM funds ORDER BY rowid")
        return rows.compactMap { $0[0].text.flatMap { try? JSONDecoder().decode(Fund.self, from: Data($0.utf8)) } }
    }
    func save(_ fund: Fund) throws {
        let json = String(decoding: try JSONEncoder().encode(fund), as: UTF8.self)
        try sync { _ = try db.run("INSERT INTO funds(id,provider,json) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET provider=excluded.provider, json=excluded.json", [.text(fund.id), .text(fund.provider), .text(json)]) }
    }
    func deleteFund(_ id: String) { sync { _ = try? db.run("DELETE FROM funds WHERE id=?", [.text(id)]) } }

    /// Lo que queda en cada fondo de un proveedor, primero lo que vence antes.
    func slots(of provider: String, now: Date = Date()) -> [FundSlot] { sync { (try? slots(provider, now: now)) ?? [] } }

    private func slots(_ provider: String, now: Date) throws -> [FundSlot] {
        let funds = try readFunds(provider).filter(\.confirmed)
        guard let first = funds.map(\.starts).min() else { return [] }
        let charges = try db.rows("SELECT at,cost FROM entries WHERE provider=? AND at>=? AND cost>0", [.text(provider), .real(first.timeIntervalSinceReferenceDate)]).compactMap { row -> FundBook.Charge? in
            guard let at = row[0].real, let cost = row[1].int else { return nil }
            return FundBook.Charge(at: Date(timeIntervalSinceReferenceDate: at), amount: Money(nano: cost))
        }
        return FundBook.slots(funds, charges: charges, now: now, calendar: calendar)
    }

    // MARK: Sumas

    private func spent(since: Date, provider: String?) throws -> Money {
        let from = Database.Value.real(since.timeIntervalSinceReferenceDate)
        let sum = try provider.map { try db.scalar("SELECT COALESCE(SUM(cost),0) FROM entries WHERE at>=? AND provider=?", [from, .text($0)]) }
            ?? db.scalar("SELECT COALESCE(SUM(cost),0) FROM entries WHERE at>=?", [from])
        // Si no se puede leer, no se supone cero.
        guard let sum = sum?.int else { throw VesperError("gastos", "No pude leer el registro de gastos.") }
        return Money(nano: sum)
    }

    struct Totals: Equatable, Sendable {
        var cost = Money.zero
        var queries = 0
        var input = 0
        var cached = 0
        var output = 0
        /// Parte de `output` que fue pensar.
        var reasoning = 0
    }

    private func totals(_ condition: String, _ values: [Database.Value]) -> Totals {
        guard let row = (try? db.rows("SELECT COALESCE(SUM(cost),0),COUNT(*),COALESCE(SUM(input+cache_write),0),COALESCE(SUM(cached),0),COALESCE(SUM(output),0),COALESCE(SUM(reasoning),0) FROM entries WHERE state<>'void' AND \(condition)", values))?.first else { return Totals() }
        func n(_ i: Int) -> Int { Int(row[i].int ?? 0) }
        return Totals(cost: Money(nano: row[0].int ?? 0), queries: n(1), input: n(2), cached: n(3), output: n(4), reasoning: n(5))
    }

    func today(_ provider: String? = nil, now: Date = Date()) -> Totals { since(calendar.startOfDay(for: now), provider) }
    func month(_ provider: String? = nil, now: Date = Date()) -> Totals { since(calendar.dateInterval(of: .month, for: now)?.start ?? now, provider) }
    private func since(_ date: Date, _ provider: String?) -> Totals {
        sync { provider.map { totals("at>=? AND provider=?", [.real(date.timeIntervalSinceReferenceDate), .text($0)]) } ?? totals("at>=?", [.real(date.timeIntervalSinceReferenceDate)]) }
    }
    func thread(_ id: String) -> Totals { sync { totals("thread=?", [.text(id)]) } }

    /// Lo gastado en una tarea, con todos sus agentes.
    func task(_ id: String) -> Totals { sync { totals("task=?", [.text(id)]) } }
    /// Lo gastado en un pedido puntual, con sus repeticiones.
    func spent(message: String) -> Money { sync { totals("message=?", [.text(message)]).cost } }

    enum Cut: String, Sendable { case model, agent, task, mode }
    /// Este mes, repartido por modelo, agente, tarea o modo.
    func breakdown(_ by: Cut, provider: String? = nil, now: Date = Date(), limit: Int = 8) -> [(name: String, totals: Totals)] {
        let from = calendar.dateInterval(of: .month, for: now)?.start ?? now, c = by.rawValue
        var values: [Database.Value] = [.real(from.timeIntervalSinceReferenceDate)]
        if let provider { values.append(.text(provider)) }
        return sync {
            let names = ((try? db.rows("SELECT \(c) FROM entries WHERE at>=? \(provider == nil ? "" : "AND provider=? ")AND \(c) IS NOT NULL AND state<>'void' GROUP BY \(c) ORDER BY SUM(cost) DESC LIMIT \(limit)", values)) ?? []).compactMap { $0[0].text }
            return names.map { ($0, totals("at>=? \(provider == nil ? "" : "AND provider=? ")AND \(c)=?", values + [.text($0)])) }
        }
    }

    /// Lo gastado en un proveedor desde una fecha.
    func spent(_ provider: String, since: Date) -> Money { sync { (try? spent(since: since, provider: provider)) ?? .zero } }

    /// Las charlas que más costaron este mes.
    func topThreads(now: Date = Date(), limit: Int = 5) -> [(id: String, cost: Money, queries: Int)] {
        let from = calendar.dateInterval(of: .month, for: now)?.start ?? now
        return sync {
            ((try? db.rows("SELECT thread,SUM(cost),COUNT(*) FROM entries WHERE at>=? AND thread IS NOT NULL AND state<>'void' GROUP BY thread ORDER BY SUM(cost) DESC LIMIT ?",
                           [.real(from.timeIntervalSinceReferenceDate), .int(Int64(limit))])) ?? []).compactMap { row in
                row[0].text.map { ($0, Money(nano: row[1].int ?? 0), Int(row[2].int ?? 0)) }
            }
        }
    }

    /// Gasto de cada uno de los últimos días, del más viejo al de hoy.
    func daily(days: Int, now: Date = Date()) -> [(day: Date, cost: Money)] {
        let today = calendar.startOfDay(for: now)
        let starts = (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        return sync {
            starts.map { day in
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                let sum = (try? db.scalar("SELECT COALESCE(SUM(cost),0) FROM entries WHERE at>=? AND at<?", [.real(day.timeIntervalSinceReferenceDate), .real(next.timeIntervalSinceReferenceDate)]))?.int ?? 0
                return (day, Money(nano: sum))
            }
        }
    }

    func recent(limit: Int = 50) -> [SpendEntry] {
        sync {
            ((try? db.rows("SELECT id,at,provider,model,thread,message,mode,state,cost,input,cached,cache_write,output,reasoning,first_ms,total_ms FROM entries ORDER BY id DESC LIMIT ?", [.int(Int64(limit))])) ?? []).compactMap { r in
                guard let id = r[0].int, let at = r[1].real, let provider = r[2].text, let model = r[3].text, let state = r[7].text.flatMap(SpendEntry.State.init(rawValue:)) else { return nil }
                func n(_ i: Int) -> Int { Int(r[i].int ?? 0) }
                return SpendEntry(id: id, at: Date(timeIntervalSinceReferenceDate: at), provider: provider, model: model, thread: r[4].text, message: r[5].text, mode: r[6].text ?? "", state: state,
                                  cost: Money(nano: r[8].int ?? 0), use: TokenUse(input: n(9), cached: n(10), cacheWrite: n(11), output: n(12), reasoning: n(13)),
                                  firstMs: r[14].int.map(Int.init), totalMs: r[15].int.map(Int.init))
            }
        }
    }

    /// Topes que ya pasaron la marca de aviso.
    func alerts(_ settings: HybridSettings, now: Date = Date()) -> [String] {
        var out: [String] = []
        func look(_ cap: Money?, _ spent: Money, _ what: String) {
            guard let cap, cap > .zero, Double(spent.nano) >= Double(cap.nano) * settings.alertAt else { return }
            out.append(spent >= cap ? "Llegaste al tope \(what): \(cap.text)." : "Llevás \(spent.text) de \(cap.text), tu tope \(what).")
        }
        look(settings.budget.daily, today(now: now).cost, "de hoy")
        look(settings.budget.monthly, month(now: now).cost, "del mes")
        for p in settings.providers where p.enabled {
            look(p.budget.daily, today(p.id, now: now).cost, "de hoy en \(p.name)")
            look(p.budget.monthly, month(p.id, now: now).cost, "del mes en \(p.name)")
            guard p.billing == .prepaid else { continue }
            for slot in slots(of: p.id, now: now) {
                let label = slot.fund.label.isEmpty ? slot.fund.kind.title : slot.fund.label
                if let days = slot.days(from: now), days <= 7, slot.left > .zero { out.append("«\(label)» de \(p.name) vence \(days == 0 ? "hoy" : days == 1 ? "mañana" : "en \(days) días") y le quedan \(slot.left.text).") }
                if Double(slot.left.nano) <= Double(slot.fund.amount.nano) * (1 - settings.alertAt) { out.append("A «\(label)» de \(p.name) le quedan \(max(.zero, slot.left).text) de \(slot.fund.amount.text).") }
            }
        }
        return out
    }

    /// Velocidad medida de un modelo, con sus últimas respuestas.
    func speed(_ provider: String, _ model: String) -> (firstMs: Int, perSecond: Double)? {
        sync {
            let rows = (try? db.rows("SELECT first_ms,total_ms,output FROM entries WHERE provider=? AND model=? AND first_ms IS NOT NULL AND total_ms>first_ms AND output>0 ORDER BY id DESC LIMIT 20", [.text(provider), .text(model)])) ?? []
            guard !rows.isEmpty else { return nil }
            let first = rows.compactMap { $0[0].int }.sorted()[rows.count / 2]
            let rates = rows.compactMap { r -> Double? in
                guard let a = r[0].int, let b = r[1].int, let out = r[2].int, b > a else { return nil }
                return Double(out) * 1000 / Double(b - a)
            }.sorted()
            return (Int(first), rates[rates.count / 2])
        }
    }

    /// Solo números y nombres de modelos: nunca el texto de una charla.
    func csv(names: [String: String]) -> String {
        let stamp = ISO8601DateFormatter()
        var out = ["fecha,proveedor,modelo,modo,estado,usd,entrada,cache_leida,cache_escrita,salida,pensamiento,primera_palabra_ms,total_ms"]
        for e in recent(limit: 100_000).reversed() {
            func clean(_ text: String) -> String { text.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "\n", with: " ") }
            out.append([stamp.string(from: e.at), clean(names[e.provider] ?? e.provider), clean(e.model), e.mode, e.state.rawValue, String(format: "%.9f", e.cost.usd), "\(e.use.input)", "\(e.use.cached)",
                        "\(e.use.cacheWrite)", "\(e.use.output)", "\(e.use.reasoning)", e.firstMs.map(String.init) ?? "", e.totalMs.map(String.init) ?? ""].joined(separator: ","))
        }
        return out.joined(separator: "\n")
    }

    // MARK: Listas de modelos y resúmenes para mandar

    func remember<T: Encodable>(_ key: String, _ value: T, now: Date = Date()) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        sync { _ = try? db.run("INSERT INTO notes(key,value,at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value, at=excluded.at",
                               [.text(key), .text(String(decoding: data, as: UTF8.self)), .real(now.timeIntervalSinceReferenceDate)]) }
    }
    func recall<T: Decodable>(_ key: String, as type: T.Type) -> (value: T, at: Date)? {
        sync {
            guard let row = (try? db.rows("SELECT value,at FROM notes WHERE key=?", [.text(key)]))?.first, let text = row[0].text, let at = row[1].real,
                  let value = try? JSONDecoder().decode(T.self, from: Data(text.utf8)) else { return nil }
            return (value, Date(timeIntervalSinceReferenceDate: at))
        }
    }
    func forget(_ key: String) { sync { _ = try? db.run("DELETE FROM notes WHERE key=?", [.text(key)]) } }
}
