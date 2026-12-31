import Foundation

/// Escribir de a varios tokens. Un borrador barato propone los próximos y el modelo grande los comprueba todos juntos:
/// lo que se escribe lo decide siempre el modelo grande, con el mismo muestreo de siempre. Si el borrador se equivoca, solo se pierde tiempo.
///
/// Acá se decide cuánto arriesgar, vuelta por vuelta. Se aprende en este iPhone, con este modelo:
/// - cuánto tarda una vuelta con cada cantidad de propuestos. No es una recta: hay chips que procesan cuatro casi al costo de dos,
///   así que cada cantidad se mide aparte y la recta solo completa lo que falta. Olvida lo viejo: el calor lo mueve;
/// - cuánto tarda el borrador;
/// - cuántas veces acierta cuando dice estar así de seguro.
/// Un token se propone solo si lo que se espera ganar por milisegundo supera lo que ya se viene logrando.
struct DraftPace: Codable, Equatable, Sendable {
    /// Lo más que se propone por vuelta.
    static let limit = 5
    /// Cada cuántas vueltas con propuestas se hace una sola, para saber cuánto tarda sin ellas.
    static let plainEvery = 48

    enum Verdict: Equatable, Sendable { case stop, last, more }

    /// Confianza del borrador, de «empate» a «sin dudas». La última casilla es para lo repetido, que no trae confianza.
    private static let edges: [Float] = [0.6, 0.7, 0.8, 0.9, 0.95, 0.98, 0.995]
    private static let middles = [0.55, 0.65, 0.75, 0.85, 0.925, 0.965, 0.9875, 0.9975, 0.7]
    private static let echoSlot = 8
    private static let slots = middles.count

    /// Aciertos y casos por casilla; las primeras son del primer token propuesto, las otras de los siguientes.
    private(set) var hits: [Double] = Self.middles.map { $0 * 4 } + Self.middles.map { $0 * 4 }
    private(set) var cases: [Double] = Array(repeating: 4, count: Self.slots * 2)
    /// Sumas para la recta tiempo = sola + porToken × propuestos.
    private var fit: [Double] = [0, 0, 0, 0, 0]
    /// Lo medido con cada cantidad de propuestos: peso y promedio en ms.
    private var weights = Array(repeating: 0.0, count: Self.limit + 1)
    private var means = Array(repeating: 0.0, count: Self.limit + 1)
    private var samples = Array(repeating: 0, count: Self.limit + 1)
    /// Lo que tarda el borrador en cada token, en ms.
    private var step: Double?
    /// Velocidad lograda: rápida para decidir, lenta para mostrar.
    private var recent = Speed(), overall = Speed()
    private(set) var rounds = 0
    private var sincePlain = 0
    private(set) var proposed = 0
    private(set) var accepted = 0

    /// Solo para medir: siempre esta cantidad.
    var fixed: Int?

    private struct Speed: Codable, Equatable, Sendable {
        var tokens = 0.0
        var milliseconds = 0.0
        mutating func add(_ t: Double, _ ms: Double, keep: Double) { tokens = tokens * keep + t; milliseconds = milliseconds * keep + ms }
        var perMillisecond: Double { milliseconds > 0 ? tokens / milliseconds : 0 }
    }

    // La vuelta en curso.
    private struct Try: Equatable, Sendable { var slot: Int; var token: Int32 }
    private var tries: [Try] = []
    private var chance = 1.0
    private var sent = 0
    private var ceiling = 0
    /// Vuelta de prueba: se mandan todos, para saber cuánto tarda esa cantidad.
    private var testing = false

    private enum CodingKeys: String, CodingKey { case hits, cases, fit, step, overall, rounds, weights, means, samples }

    init() {}

    /// Lo guardado es un punto de partida: pesa poco, para corregirse en pocas vueltas si el teléfono está en otro estado.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let h = try c.decode([Double].self, forKey: .hits), n = try c.decode([Double].self, forKey: .cases)
        let f = try c.decode([Double].self, forKey: .fit)
        guard h.count == Self.slots * 2, n.count == h.count, f.count == 5, zip(h, n).allSatisfy({ $0 >= 0 && $1 > 0 && $0 <= $1 && $1.isFinite }), f.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return }
        for i in h.indices {
            let share = min(1, 12 / n[i])
            hits[i] = h[i] * share
            cases[i] = n[i] * share
        }
        if f[0] > 0 { fit = f.map { $0 * min(1, 6 / f[0]) } }
        if let w = try c.decodeIfPresent([Double].self, forKey: .weights), let m = try c.decodeIfPresent([Double].self, forKey: .means),
           w.count == Self.limit + 1, m.count == w.count, zip(w, m).allSatisfy({ $0.isFinite && $0 >= 0 && $1.isFinite && $1 >= 0 }) {
            weights = w.map { min($0, 3) }
            means = m
            if let s = try c.decodeIfPresent([Int].self, forKey: .samples), s.count == w.count { samples = s }
        }
        step = try c.decodeIfPresent(Double.self, forKey: .step).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        overall = (try? c.decode(Speed.self, forKey: .overall)) ?? Speed()
        rounds = try c.decodeIfPresent(Int.self, forKey: .rounds) ?? 0
    }

    /// (vuelta sola, lo que suma cada propuesto), en ms.
    private var cost: (alone: Double, each: Double)? {
        let (w, k, kk, t, kt) = (fit[0], fit[1], fit[2], fit[3], fit[4])
        guard w > 0, t > 0 else { return nil }
        let spread = w * kk - k * k
        if spread / (w * w) > 0.02 {
            let each = (w * kt - k * t) / spread, alone = (t - each * k) / w
            if alone > 0 { return (alone, max(each, alone * 0.02)) }
        }
        // Todavía no hay variedad: se supone que cada uno suma un 30 %.
        let alone = t / (w + 0.3 * k)
        return (alone, 0.3 * alone)
    }

    /// Lo que se espera que tarde una vuelta con `count` propuestos, en ms.
    private func milliseconds(_ count: Int, _ line: (alone: Double, each: Double)) -> Double {
        let guess = line.alone + line.each * Double(count)
        return (means[count] * weights[count] + guess) / (weights[count] + 1)
    }

    /// Lo que se gana, en tokens, mandando este (con probabilidad `reach`) y quizás más, contra dedicar ese tiempo a seguir como hasta ahora.
    /// - Returns: la mejor ganancia y cuántos más conviene pedir para lograrla.
    private func best(_ reach: Double, ask: Double, asksFirst: Bool, line: (alone: Double, each: Double)) -> (gain: Double, more: Int) {
        let rate = bar(milliseconds(0, line)), before = milliseconds(sent, line)
        let deeper = Self.slots..<(Self.slots + Self.echoSlot)
        let next = hits[deeper].reduce(0, +) / cases[deeper].reduce(0, +)
        var gained = 0.0, here = reach, out = (gain: -Double.infinity, more: 0)
        for more in 0..<max(0, ceiling - sent) {
            gained += here
            here *= next
            let value = gained - rate * (milliseconds(sent + 1 + more, line) - before + ask * Double(more + (asksFirst ? 1 : 0)))
            if value > out.gain { out = (value, more) }
        }
        return out
    }

    /// Tokens por segundo escribiendo de a uno.
    var plainSpeed: Double { cost.map { 1000 / milliseconds(0, $0) } ?? 0 }
    /// Tokens por segundo que se vienen logrando.
    var speed: Double { overall.perMillisecond * 1000 }
    /// Lo medido por cantidad, para el laboratorio.
    var table: String { zip(samples, means).enumerated().filter { $0.element.0 > 0 }.map { "\($0.offset): \(Int($0.element.1))" }.joined(separator: ", ") }
    var acceptance: Double { proposed > 0 ? Double(accepted) / Double(proposed) : 0 }
    /// Hay bastante medido como para mostrarlo.
    var settled: Bool { rounds >= 40 && speed > 0 && plainSpeed > 0 }
    var helps: Bool { speed > plainSpeed * 1.02 }

    /// Lo mínimo que tiene que rendir algo para valer la pena, en tokens por ms.
    private func bar(_ alone: Double) -> Double { max(1 / alone, recent.perMillisecond) }

    // MARK: Una vuelta

    /// - Returns: cuántos se pueden proponer; 0 = de a uno.
    mutating func begin(room: Int, draftCosts: Bool) -> Int {
        tries = []
        chance = 1
        sent = 0
        ceiling = max(0, min(Self.limit, room))
        testing = false
        if let fixed { ceiling = min(ceiling, fixed); return ceiling }
        guard let line = cost else { ceiling = 0; return 0 }
        if sincePlain >= Self.plainEvery { ceiling = 0; return 0 }
        guard draftCosts else { return ceiling }
        // Al principio, dos vueltas con cada cantidad, salteadas.
        if rounds % 3 == 1, let count = [3, 1, 2, 5, 4].first(where: { $0 <= ceiling && samples[$0] < 2 }) {
            testing = true
            ceiling = count
            return count
        }
        // Preguntarle al borrador también cuesta. Si es caro y viene errando, se le pregunta de vez en cuando.
        let alone = milliseconds(0, line), ask = step ?? alone * 0.1
        if ask <= alone * 0.15 || rounds % 8 == 0 { return ceiling }
        let first = hits[..<Self.echoSlot].reduce(0, +) / cases[..<Self.echoSlot].reduce(0, +)
        if best(first, ask: ask, asksFirst: true, line: line).gain <= 0 { ceiling = 0 }
        return ceiling
    }

    /// ¿Se manda este token propuesto? ¿Se pide otro? `confidence` nil = es una repetición.
    mutating func weigh(token: Int32, confidence: Float?) -> Verdict {
        guard sent < ceiling else { return .stop }
        let slot = (confidence.map { c in Self.edges.filter { c >= $0 }.count } ?? Self.echoSlot) + (sent > 0 ? Self.slots : 0)
        // Aunque no se mande, sirve para aprender: al comprobar se ve si habría acertado.
        tries.append(Try(slot: slot, token: token))
        if fixed == nil, !testing {
            guard let line = cost else { return .stop }
            let reach = chance * hits[slot] / cases[slot]
            let plan = best(reach, ask: confidence == nil ? 0 : step ?? line.alone * 0.1, asksFirst: false, line: line)
            guard plan.gain > 0 else { return .stop }
            chance = reach
            sent += 1
            return sent < ceiling && plan.more > 0 ? .more : .last
        }
        sent += 1
        return sent < ceiling ? .more : .last
    }

    /// - Parameters:
    ///   - chosen: lo que eligió el modelo grande, en orden. El último es el que cortó.
    ///   - verify: ms de comprobar y elegir. `draft`: ms del borrador, para `asked` tokens.
    mutating func record(chosen: [Int32], verify: Double, draft: Double, asked: Int) {
        rounds += 1
        let good = max(0, chosen.count - 1)
        proposed += sent
        accepted += good
        for (i, item) in tries.enumerated() where i < chosen.count {
            hits[item.slot] = hits[item.slot] * 0.99 + (chosen[i] == item.token ? 1 : 0)
            cases[item.slot] = cases[item.slot] * 0.99 + 1
        }
        guard verify > 0, verify.isFinite, draft >= 0, draft.isFinite else { return }
        // Un tropiezo del sistema (otra app, un cartel) no cuenta.
        if cost.map({ verify < 4 * ($0.alone + $0.each * Double(sent)) }) ?? true {
            // Lo que hace mucho que no se prueba vuelve de a poco a la recta, que sigue al calor.
            weights = weights.map { $0 * 0.997 }
            weights[sent] = min(weights[sent], 12) + 1
            samples[sent] = min(samples[sent] + 1, 1000)
            means[sent] += (verify - means[sent]) / weights[sent]
            let k = Double(sent), new = [1, k, k * k, verify, verify * k]
            fit = zip(fit, new).map { $0 * 0.97 + $1 }
            recent.add(Double(chosen.count), verify + draft, keep: 0.95)
            overall.add(Double(chosen.count), verify + draft, keep: 0.995)
        }
        if asked > 0 { step = step.map { $0 * 0.9 + draft / Double(asked) * 0.1 } ?? draft / Double(asked) }
        sincePlain = sent == 0 ? 0 : sincePlain + 1
    }
}

/// Borrador sin modelo: si lo último que se escribió ya apareció antes, lo que siguió esa vez es una buena apuesta.
/// Sirve cuando la respuesta copia: un texto pegado, una página, un nombre largo, código.
struct EchoDraft: Sendable {
    static let key = 4
    private var places: [UInt64: [Int]] = [:]
    private var indexed = 0

    init() {}

    private static func hash(_ tokens: ArraySlice<Int32>) -> UInt64 {
        tokens.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64(UInt32(bitPattern: $1))) &* 1_099_511_628_211 }
    }

    /// Mantiene el índice al día. `tokens` es lo que está en la caché; si se achicó, se empieza de nuevo.
    mutating func track(_ tokens: [Int32]) {
        if tokens.count < indexed { places = [:]; indexed = 0 }
        guard tokens.count >= Self.key else { return }
        // `end` es la posición que sigue a la clave.
        var end = max(Self.key, indexed + 1)
        while end <= tokens.count {
            let slice = tokens[(end - Self.key)..<end]
            if !slice.contains(where: { $0 < 0 }) { places[Self.hash(slice), default: []].append(end) }
            end += 1
        }
        indexed = tokens.count
    }

    /// - Parameter last: el token recién elegido, que todavía no está en la caché.
    func propose(after tokens: [Int32], last: Int32, limit: Int) -> [Int32] {
        guard limit > 0, tokens.count >= Self.key else { return [] }
        let tail = tokens.suffix(Self.key - 1) + [last]
        guard tail.count == Self.key, let found = places[Self.hash(tail[tail.startIndex..<tail.endIndex])] else { return [] }
        // La aparición más reciente que coincida de verdad y tenga algo después.
        for end in found.reversed() where end < tokens.count {
            guard tokens[(end - Self.key)..<end].elementsEqual(tail) else { continue }
            let next = tokens[end..<min(tokens.count, end + limit)].prefix { $0 >= 0 }
            if !next.isEmpty { return Array(next) }
        }
        return []
    }
}

/// Qué borrador usa un modelo.
enum DraftKind: String, Codable, Sendable, Equatable {
    /// Ninguno: no se puede volver atrás de a pocos tokens.
    case off
    /// Solo repetir lo ya escrito. No pide ningún archivo.
    case echo
    /// El acelerador de Gemma 4 (GGUF «assistant»), que lee la memoria del modelo grande.
    case assistant
    /// Las capas de predicción que trae el propio GGUF (Qwen 3.5 con MTP).
    case builtin
}

/// Recuerda en este iPhone qué cantidad rindió con cada modelo. Solo números.
struct DraftLog: Codable, Equatable, Sendable {
    var paces: [String: DraftPace] = [:]
    /// Cuántas aperturas lleva descansando el acelerador de cada modelo.
    var rests: [String: Int]?
    static let key = "vesper.nueva.draft.v1"
    static let maxModels = 12

    static func load(_ defaults: UserDefaults) -> DraftLog {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(DraftLog.self, from: $0) } ?? DraftLog()
    }

    /// Tener el acelerador cargado también cuesta: memoria y una capa más por token. Si con bastante uso no sumó, se deja afuera,
    /// y cada diez aperturas se le da otra oportunidad.
    mutating func shouldLoad(_ model: String) -> Bool {
        guard let pace = paces[model], pace.rounds >= 400, pace.settled, !pace.helps else { rests?[model] = nil; return true }
        let count = (rests?[model] ?? 0) + 1
        rests = (rests ?? [:]).merging([model: count % 10]) { $1 }
        return count >= 10
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    mutating func keep(_ pace: DraftPace, for model: String) {
        if paces[model] == nil, paces.count >= Self.maxModels, let any = paces.keys.sorted().first { paces[any] = nil }
        paces[model] = pace
    }
}
