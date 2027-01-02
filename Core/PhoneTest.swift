import Foundation

/// La prueba de velocidad de este iPhone: siempre los mismos textos, con acelerador y sin él, sin tocar las charlas.
/// Cada texto se escribe dos veces seguidas, con y sin, y se compara esa pareja: el teléfono está igual de caliente en las dos.
/// Antes va uno que no cuenta: recién arrancado, el iPhone corre más rápido de lo que después puede sostener.
enum PhoneTest {
    enum Kind: String, CaseIterable, Sendable {
        case chat, summary, reason
        var title: String {
            switch self {
            case .chat: return "Charla"
            case .summary: return "Resumir"
            case .reason: return "Razonar"
            }
        }
        var prompt: String {
            switch self {
            case .chat: return "Contame en un par de párrafos cómo arrancarías a armar una huerta en un balcón chico: qué conviene plantar primero y qué cuidados pide."
            case .reason: return "Tres amigas salen de paseo. Ana lleva el doble de botellas que Bruna, y Carla lleva tres más que Bruna. Entre las tres llevan 19. ¿Cuántas lleva cada una? Explicá los pasos."
            case .summary: return "Resumí este texto en cinco puntos, con sus datos:\n\n" + PhoneTest.text
            }
        }
    }
    struct Step: Equatable, Sendable { var accelerated: Bool; var kind: Kind }
    /// El que no cuenta. También estrena la carga del modelo.
    static let warmUp = Step(accelerated: true, kind: .chat)
    /// Por parejas, cambiando quién va primero. En promedio, los dos lados corren en el mismo momento.
    static let pairs: [Step] = {
        var out: [Step] = []
        for round in 0..<2 {
            for (i, kind) in Kind.allCases.enumerated() {
                let first = (round + i) % 2 == 0
                out.append(Step(accelerated: first, kind: kind))
                out.append(Step(accelerated: !first, kind: kind))
            }
        }
        return out
    }()
    /// Sin un acelerador puesto no hay con qué comparar: se mide la velocidad y nada más.
    static func steps(compares: Bool) -> [Step] { compares ? pairs : Kind.allCases.map { Step(accelerated: true, kind: $0) } }
    static let maxTokens = 160

    /// Escrito para esta prueba.
    static let text = """
    La biblioteca del barrio abrió en 1962 en un galpón prestado, con 340 libros que juntaron los vecinos puerta a puerta. El primer año atendía solo los sábados y prestaba unos 25 libros por semana. En 1974 se mudó a la esquina de la plaza, a una casa de dos plantas que donó una maestra jubilada, y sumó una sala para chicos con mesas bajas y una alfombra verde.
    Durante la inundación de 1985 el agua llegó a los 80 centímetros. Se perdieron 1.200 libros y casi todo el mobiliario. Los vecinos secaron con ventiladores los que se podían salvar, y en cuatro meses la biblioteca volvió a abrir con estantes de metal, más altos, que son los que se usan todavía.
    Hoy tiene 18.500 libros, 2.300 socios y siete voluntarios. Presta unos 900 libros por mes, sobre todo novelas y libros de texto. Los martes hay un taller de lectura en voz alta para personas con poca vista, y los jueves apoyo escolar gratuito para unos 45 chicos. La sala de computadoras, con doce máquinas, se usa más en marzo y en noviembre.
    El problema más urgente es el techo. Tiene goteras en la planta alta y arreglarlo cuesta 6 millones de pesos. La comisión ya juntó 3,8 millones con rifas y una cena, y el municipio prometió poner 1,5 millones si la obra empieza antes de julio. Faltan 700.000 pesos. Si no se llega, la sala de chicos va a pasar por un tiempo a la planta baja, donde entra la mitad de las mesas.
    """

    struct Row: Sendable { var step: Step; var metrics: GenerationMetrics }

    struct Facts: Sendable {
        var version: String
        var phone: String
        var model: String
        var bytes: Int64
        var context: Int
        var precision: String
        var draft: DraftKind
        /// Segundos en cargar: la primera vez y lo común después.
        var firstLoad: Double
        var nextLoad: Double?
        var charging: Bool
        var gpu = GPUNotes()
        /// Cuánto tarda una vuelta con cada cantidad de propuestos («0: 140, 1: 150»), en ms. Con esto se ajusta cuánto arriesgar.
        var rounds = ""
    }

    /// Lo que rindió el acelerador en estos textos: aciertos y palabras parciales por vuelta. nil = no propuso nada.
    static func luck(_ rows: [Row]) -> String? {
        let proposed = rows.compactMap(\.metrics.draftProposed).reduce(0, +), accepted = rows.compactMap(\.metrics.draftAccepted).reduce(0, +)
        guard proposed > 0 else { return nil }
        let rounds = rows.compactMap(\.metrics.draftRounds).reduce(0, +), written = rows.compactMap(\.metrics.generatedTokens).reduce(0, +)
        var out = "acertó \(accepted) de \(proposed)"
        if rounds > 0 { out += ", \(String(format: "%.1f", Double(written) / Double(rounds)).replacingOccurrences(of: ".", with: ",")) por vuelta" }
        return out
    }

    /// Tokens por segundo de verdad: todos los tokens sobre todo el tiempo, no el promedio de los promedios.
    static func speed(_ rows: [Row]) -> Double? {
        var tokens = 0.0, seconds = 0.0
        for row in rows {
            guard let n = row.metrics.generatedTokens, n > 0, let rate = row.metrics.generationTPS, rate > 0 else { continue }
            tokens += Double(n)
            seconds += Double(n) / rate
        }
        return seconds > 0 ? tokens / seconds : nil
    }

    /// Cuánto más rápido fue con acelerador en cada pareja del mismo texto: 0,1 = 10 %.
    static func gains(_ rows: [Row]) -> [Double] {
        stride(from: 0, to: rows.count - 1, by: 2).compactMap { i in
            let (a, b) = (rows[i], rows[i + 1])
            guard a.step.kind == b.step.kind, a.step.accelerated != b.step.accelerated,
                  let x = a.metrics.generationTPS, let y = b.metrics.generationTPS, x > 0, y > 0 else { return nil }
            return (a.step.accelerated ? x / y : y / x) - 1
        }
    }

    /// Qué dicen las parejas. Si unas suben y otras bajan, no se declara ganador.
    static func verdict(_ gains: [Double]) -> String {
        guard let low = gains.min(), let high = gains.max(), let mid = middle(gains), gains.count > 2 else { return "No alcanza para saber si suma." }
        func percent(_ x: Double) -> String { "\(x < 0 ? "−" : "+")\(Int((abs(x) * 100).rounded())) %" }
        let range = "según el texto, entre \(percent(low)) y \(percent(high))"
        let up = gains.filter { $0 > 0.02 }.count, down = gains.filter { $0 < -0.02 }.count
        if up > 0, down == 0, mid > 0.02 { return "Acá suma: \(percent(mid)) (\(range))" }
        if down > 0, up == 0, mid < -0.02 { return "Acá resta: \(percent(mid)) (\(range))" }
        return "Sin diferencia clara (\(range))"
    }

    static func report(_ rows: [Row], facts: Facts) -> String {
        func number(_ x: Double?, _ digits: Int = 1) -> String {
            x.map { String(format: "%.\(digits)f", $0).replacingOccurrences(of: ".", with: ",") } ?? "N/D"
        }
        let on = rows.filter { $0.step.accelerated }, off = rows.filter { !$0.step.accelerated }
        let compares = facts.draft == .assistant || facts.draft == .builtin
        let heat = ["normal", "templado", "caliente", "crítico"]
        func name(_ n: Int?) -> String { n.flatMap { heat.indices.contains($0) ? heat[$0] : nil } ?? "N/D" }
        let helper: String
        switch facts.draft {
        case .assistant: helper = "el de Gemma 4"
        case .builtin: helper = "capas propias del modelo"
        case .echo: helper = "no tiene puesto. Si es un Gemma 4, se baja desde Modelos"
        case .off: helper = "ninguno"
        }
        var out = ["VESPER \(facts.version) · prueba de velocidad",
                   "\(facts.phone) · \(facts.charging ? "enchufado" : "a batería")",
                   "\(facts.model) · \(ByteFormat.short(facts.bytes)) · contexto \(facts.context) · \(facts.precision)",
                   "Acelerador: \(helper)", "",
                   "Escribiendo, en tokens por segundo\(compares ? " (con / sin acelerador)" : ""):"]
        func line(_ a: [Row], _ b: [Row]) -> String { compares ? "\(number(speed(a))) / \(number(speed(b)))" : number(speed(a)) }
        for kind in Kind.allCases {
            let (with, without) = (on.filter { $0.step.kind == kind }, off.filter { $0.step.kind == kind })
            out.append("\(kind.title): \(line(with, without))" + (compares ? luck(with).map { " · \($0)" } ?? "" : ""))
        }
        out.append("Total: \(line(on, off))")
        if compares { out.append(verdict(gains(rows))) }
        if compares, !facts.rounds.isEmpty { out.append("Milisegundos por vuelta, según cuántas propone: \(facts.rounds)") }
        // En orden: ahí se ve si baja con el calor.
        out.append("En orden: " + rows.map { number($0.metrics.generationTPS) + (compares && $0.step.accelerated ? "a" : "") }.joined(separator: " · "))
        out.append("")
        let reads = rows.filter { $0.step.kind == .summary }
        out.append("Leyendo: \(number(middle(reads.compactMap(\.metrics.prefillTPS)), 0)) tokens por segundo")
        out.append("Primera palabra en charla: \(number(middle(rows.filter { $0.step.kind == .chat }.compactMap(\.metrics.firstTokenMs)).map { $0 / 1000 })) s")
        out.append("Cargar el modelo: \(number(facts.firstLoad)) s la primera vez" + (facts.nextLoad.map { ", \(number($0)) s después" } ?? ""))
        if let gpu = facts.gpu.line { out.append(gpu) }
        func memory(_ part: [Row]) -> String {
            let peak = part.compactMap(\.metrics.footprintSampledPeakBytes).max().flatMap { Int64(exactly: $0) }
            let free = part.compactMap(\.metrics.duringMinBytes).min()
            return "\(peak.map(ByteFormat.short) ?? "N/D") usados, \(free.map(ByteFormat.short) ?? "N/D") libres"
        }
        if compares {
            out.append("Memoria con acelerador: \(memory(on))")
            out.append("Memoria sin acelerador: \(memory(off))")
        } else { out.append("Memoria: \(memory(rows))") }
        out.append("Temperatura: \(name(rows.first?.metrics.thermalStart)) al empezar, \(name(rows.compactMap(\.metrics.thermalMaxObserved).max())) como máximo")
        return out.joined(separator: "\n")
    }

    static func middle(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted(), n = v.count
        return n % 2 == 1 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2
    }
}

/// Lo que el motor cuenta de la GPU al abrirse. Sirve para saber si conviene llevar sus funciones ya compiladas.
struct GPUNotes: Equatable, Sendable {
    /// Segundos en preparar las funciones de la GPU.
    var seconds: Double?
    /// Si usa los aceleradores neuronales de la GPU, que están desde el A19.
    var neural: Bool?

    /// - Parameter text: una línea del registro de llama.cpp. Las demás no se miran ni se guardan.
    mutating func read(_ text: String) {
        if text.contains("ggml_metal_library_compile_all: loaded"), let tail = text.components(separatedBy: " in ").last,
           let value = Double(tail.prefix { $0.isNumber || $0 == "." }) { seconds = value }
        if text.contains("has tensor"), let value = text.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespacesAndNewlines) {
            neural = value == "true"
        }
    }

    var line: String? {
        let parts = [seconds.map { "preparar sus funciones, \(String(format: "%.1f", $0).replacingOccurrences(of: ".", with: ",")) s" },
                     neural.map { "aceleradores neuronales, \($0 ? "sí" : "no")" }].compactMap { $0 }
        return parts.isEmpty ? nil : "GPU: " + parts.joined(separator: "; ")
    }
}
