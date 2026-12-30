import Foundation

/// Escribir de a varios tokens. Un borrador barato propone los próximos y el modelo grande los comprueba todos juntos:
/// lo que se escribe lo decide siempre el modelo grande, con el mismo muestreo de siempre. Si el borrador se equivoca, solo se pierde tiempo.
/// Cuánto conviene arriesgar depende del iPhone, del modelo, del tema y de la temperatura: por eso se mide en vivo.
struct DraftPace: Codable, Equatable, Sendable {
    /// Cuántos tokens se proponen por vuelta. 0 = de a uno, como siempre.
    static let choices = [0, 1, 2, 3, 5]
    /// Peso de lo viejo en cada vuelta nueva: el calor cambia la velocidad, así que lo medido envejece.
    static let memory = 0.94
    static let trials = 3
    static let recheck = 28

    struct Arm: Codable, Equatable, Sendable {
        var tokens = 0.0
        var milliseconds = 0.0
        var rounds = 0
        /// Tokens por segundo medidos con esta cantidad.
        var speed: Double { milliseconds > 0 ? tokens * 1000 / milliseconds : 0 }
    }

    private(set) var arms: [Arm] = Array(repeating: Arm(), count: DraftPace.choices.count)
    private(set) var rounds = 0
    private(set) var proposed = 0
    private(set) var accepted = 0
    /// Solo para medir: siempre esta cantidad.
    var fixed: Int?

    init() {}

    private enum CodingKeys: String, CodingKey { case arms }

    /// Lo guardado sirve de punto de partida: se vuelve a comprobar una vez cada cantidad que valga la pena.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try c.decode([Arm].self, forKey: .arms)
        guard saved.count == Self.choices.count, saved.allSatisfy({ $0.speed.isFinite && $0.speed >= 0 && $0.rounds >= 0 }) else { return }
        arms = saved.map { arm in
            guard arm.milliseconds > 0 else { return Arm() }
            // Poco peso: dos vueltas de verdad alcanzan para corregirlo.
            let share = min(1, 2 * 100 / arm.milliseconds)
            return Arm(tokens: arm.tokens * share, milliseconds: arm.milliseconds * share, rounds: min(arm.rounds, Self.trials))
        }
    }

    /// Qué cantidad rinde más según lo medido.
    var best: Int { arms.indices.max { arms[$0].speed < arms[$1].speed } ?? 0 }
    var bestChoice: Int { Self.choices[best] }
    var acceptance: Double { proposed > 0 ? Double(accepted) / Double(proposed) : 0 }

    /// Cuántos proponer ahora.
    func next() -> Int { fixed ?? Self.choices[arm()] }

    private func arm() -> Int {
        // Primero, unas vueltas con cada una, de menor a mayor; se corta si crecer ya no rinde.
        for index in arms.indices where arms[index].rounds < Self.trials {
            if index >= 3, arms[index - 1].speed < arms[index - 2].speed * 0.97 { break }
            return index
        }
        // De tanto en tanto se mira a los vecinos de la mejor: el tema o el calor pueden haber cambiado.
        let top = best
        if rounds % Self.recheck == Self.recheck - 1 {
            let side = (rounds / Self.recheck) % 2 == 0 ? top + 1 : top - 1
            if arms.indices.contains(side) { return side }
            return top == 0 ? 1 : 0
        }
        return top
    }

    /// - Parameters:
    ///   - asked: lo que devolvió `next()`.
    ///   - proposed: cuántos propuso de verdad el borrador (puede cortar antes si duda).
    ///   - accepted: cuántos coincidieron.
    mutating func record(asked: Int, proposed: Int, accepted: Int, milliseconds: Double) {
        guard let index = Self.choices.firstIndex(of: asked), milliseconds > 0, milliseconds.isFinite else { return }
        rounds += 1
        self.proposed += proposed
        self.accepted += accepted
        arms[index].tokens = arms[index].tokens * Self.memory + Double(accepted + 1)
        arms[index].milliseconds = arms[index].milliseconds * Self.memory + milliseconds
        arms[index].rounds += 1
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
    static let key = "vesper.nueva.draft.v1"
    static let maxModels = 12

    static func load(_ defaults: UserDefaults) -> DraftLog {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(DraftLog.self, from: $0) } ?? DraftLog()
    }

    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    mutating func keep(_ pace: DraftPace, for model: String) {
        if paces[model] == nil, paces.count >= Self.maxModels, let any = paces.keys.sorted().first { paces[any] = nil }
        paces[model] = pace
    }
}
